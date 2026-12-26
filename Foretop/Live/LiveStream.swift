import AVFoundation
import AVKit
import Observation

/// Plays one go2rtc stream over its MSE WebSocket, with no browser involved. Birdseye without
/// restreaming and cameras outside go2rtc come as MPEG-1 from Frigate itself.
@Observable final class LiveStream {
    enum Phase: Equatable { case idle, connecting, playing, failed(String) }

    struct Statistics: Equatable {
        var kind = "MSE"
        var kilobytesPerSecond = 0.0
        var frames = 0
        var framesPerSecond = 0.0
        var size = CGSize.zero
        var codec = ""
    }

    let name: String
    private(set) var phase = Phase.idle
    private(set) var statistics = Statistics()
    private(set) var hasAudio = false
    private(set) var aspect: Double?
    var isMuted = true { didSet { audioChanged() } }

    @ObservationIgnored let layer = AVSampleBufferDisplayLayer()
    @ObservationIgnored private let client: APIClient
    @ObservationIgnored private var audio = AVSampleBufferAudioRenderer()
    @ObservationIgnored private var synchronizer = AVSampleBufferRenderSynchronizer()
    @ObservationIgnored private var audioRunning = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pip: PictureInPicture?
    @ObservationIgnored private var bytes = 0
    @ObservationIgnored private var framesAtLastTick = 0
    @ObservationIgnored private var lastTick = ContinuousClock.now
    @ObservationIgnored private var needsKeyframe = true

    @ObservationIgnored private let isMPEG1: Bool

    init(client: APIClient, name: String, isMPEG1: Bool = false) {
        self.client = client
        self.name = name
        self.isMPEG1 = isMPEG1
        if isMPEG1 { statistics.kind = "MPEG-1" }
        layer.videoGravity = .resizeAspect
        synchronizer.addRenderer(audio)
    }

    func start() {
        guard task == nil else { return }
        phase = .connecting
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    try await self.play()
                    failures = 0
                } catch is CancellationError {
                    return
                } catch {
                    if self.statistics.frames > 0, failures == 0 { self.statistics.frames = 0 }
                    failures += 1
                    if Task.isCancelled { return }
                    // One silent retry covers brief drops; after that say what happened, but keep trying.
                    if failures > 1 { self.phase = .failed(error.localizedDescription) } else { self.phase = .connecting }
                }
                try? await Task.sleep(for: .seconds(min(Double(failures) * 2 + 1, 15)))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        phase = .idle
        layer.sampleBufferRenderer.flush(removingDisplayedImage: false, completionHandler: nil)
        stopAudio()
    }

    private func play() async throws {
        let socket = isMPEG1 ? client.webSocket("live/jsmpeg/\(name)") : client.webSocket("live/mse/api/ws", ["src": name])
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        try await withTaskCancellationHandler {
            try await receive(socket)
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    private func receive(_ socket: URLSessionWebSocketTask) async throws {
        let codecs = "avc1.640029,avc1.64002A,avc1.640033,hvc1.1.6.L153.B0,mp4a.40.2,mp4a.40.5,flac,opus"
        let watchdog = Watchdog(seconds: 12) { socket.cancel(with: .goingAway, reason: nil) }
        defer { watchdog.stop() }
        do {
            if isMPEG1 { return try await receivePictures(socket, watchdog) }
            try await socket.send(.string(#"{"type":"mse","value":"\#(codecs)"}"#))
            var demuxer = FMP4Demuxer()
            needsKeyframe = true
            while true {
                try Task.checkCancellation()
                switch try await socket.receive() {
                case .string(let text):
                    let message = JSONValue.parse(text) ?? .null
                    if message["type"].string == "error" {
                        throw APIError.unexpected(Self.explain(message["value"].string ?? ""))
                    }
                    statistics.codec = (message["value"].string ?? "").components(separatedBy: "codecs=").last?.trimmingCharacters(in: ["\""]) ?? ""
                case .data(let data):
                    watchdog.feed()
                    bytes += data.count
                    for sample in demuxer.append(data) { enqueue(sample) }
                    if hasAudio != demuxer.hasAudio { hasAudio = demuxer.hasAudio }
                    updateStatistics(demuxer.videoFormat)
                @unknown default: break
                }
            }
        } catch let error where !(error is CancellationError) && !Task.isCancelled {
            let status = (socket.response as? HTTPURLResponse)?.statusCode
            if status == 401 { try await client.login() }
            if let error = error as? APIError { throw error }
            if status == 403 { throw APIError.unexpected(String(localized: "Your account can't view this stream.")) }
            if watchdog.expired { throw APIError.unexpected(String(localized: "The camera isn't sending video.")) }
            throw APIError.unexpected(String(localized: "The live connection was interrupted."))
        }
    }

    private func receivePictures(_ socket: URLSessionWebSocketTask, _ watchdog: Watchdog) async throws {
        let decoder = MPEG1Decoder()
        while true {
            try Task.checkCancellation()
            guard case .data(let data) = try await socket.receive() else { continue }
            watchdog.feed()
            bytes += data.count
            var format: CMFormatDescription?
            for frame in await decoder.decode(data) {
                enqueue(.video(frame.buffer, keyframe: true))
                format = frame.buffer.formatDescription
            }
            updateStatistics(format)
        }
    }

    private static func explain(_ message: String) -> String {
        if message.contains("codecs not matched") { return String(localized: "This stream uses a format iPhone can't play. Pick another stream.") }
        if message.contains("stream not found") { return String(localized: "go2rtc has no stream with this name.") }
        return String(localized: "The camera isn't reachable right now.")
    }

    private func enqueue(_ sample: FMP4Demuxer.Sample) {
        switch sample {
        case .video(let buffer, let keyframe):
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                renderer.flush()
                needsKeyframe = true
            }
            // Joining mid-GOP would show smeared frames.
            if needsKeyframe {
                guard keyframe else { return }
                needsKeyframe = false
            }
            renderer.enqueue(buffer)
            statistics.frames += 1
            if phase != .playing { phase = .playing }
        case .audio(let buffer):
            guard !isMuted else { return }
            let time = buffer.presentationTimeStamp
            if audio.status == .failed { audio.flush(); audioRunning = false }
            let lead = CMTimeGetSeconds(time - synchronizer.currentTime())
            // Start slightly behind the live edge, and jump back to it after a stall.
            if !audioRunning || lead < 0 || lead > 1.5 {
                audio.flush()
                synchronizer.setRate(1, time: time - CMTime(seconds: 0.25, preferredTimescale: 1000))
                audioRunning = true
            }
            audio.enqueue(buffer)
        }
    }

    private func updateStatistics(_ format: CMFormatDescription?) {
        let elapsed = lastTick.duration(to: .now) / .seconds(1)
        guard elapsed >= 1 else { return }
        statistics.kilobytesPerSecond = Double(bytes) / elapsed / 1000
        statistics.framesPerSecond = Double(statistics.frames - framesAtLastTick) / elapsed
        framesAtLastTick = statistics.frames
        bytes = 0
        lastTick = .now
        if let format {
            let size = CMVideoFormatDescriptionGetDimensions(format)
            statistics.size = CGSize(width: Int(size.width), height: Int(size.height))
            if size.height > 0, aspect == nil { aspect = Double(size.width) / Double(size.height) }
        }
    }

    // MARK: Audio

    private func audioChanged() {
        if isMuted { stopAudio() } else { AudioSession.activatePlayback() }
    }

    private func stopAudio() {
        guard audioRunning else { return }
        synchronizer.rate = 0
        audio.flush()
        audioRunning = false
    }

    // MARK: Picture in Picture

    func preparePictureInPicture() {
        guard pip == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        pip = PictureInPicture(layer: layer)
    }

    var canUsePictureInPicture: Bool { pip != nil }
    var isPictureInPictureActive: Bool { pip?.controller.isPictureInPictureActive ?? false }

    func togglePictureInPicture() {
        guard let controller = pip?.controller else { return }
        AudioSession.activatePlayback()
        controller.isPictureInPictureActive ? controller.stopPictureInPicture() : controller.startPictureInPicture()
    }
}

private final class Watchdog {
    private var timer: Task<Void, Never>?
    private let seconds: Double
    private let action: () -> Void
    private(set) var expired = false

    init(seconds: Double, action: @escaping () -> Void) {
        self.seconds = seconds
        self.action = action
        feed()
    }

    private var last = ContinuousClock.now
    func feed() {
        last = .now
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if last.duration(to: .now) > .seconds(seconds) {
                    expired = true
                    action()
                    return
                }
            }
        }
    }
    func stop() { timer?.cancel() }
}

enum AudioSession {
    static func activatePlayback() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playAndRecord else { return }
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

private final class PictureInPicture: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate {
    private(set) var controller: AVPictureInPictureController!

    init(layer: AVSampleBufferDisplayLayer) {
        super.init()
        controller = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
        controller.requiresLinearPlayback = true
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime) async {}
}
