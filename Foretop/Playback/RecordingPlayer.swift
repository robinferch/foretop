import AVFoundation
import AVKit
import Observation
import SwiftUI

/// Maps between wall-clock time and position in a recording playlist, which skips gaps.
nonisolated struct RecordingMap: Equatable, Sendable {
    private struct Piece: Equatable { var start: Double, end: Double, offset: Double }
    private var pieces: [Piece] = []
    private(set) var duration = 0.0

    init(segments: [RecordingSegment] = [], from start: Double = 0, to end: Double = .infinity) {
        for segment in segments.sorted(by: { $0.start_time < $1.start_time }) {
            let from = max(segment.start_time, start), to = min(segment.end_time, end)
            guard to > from else { continue }
            pieces.append(Piece(start: from, end: to, offset: duration))
            duration += to - from
        }
    }

    var isEmpty: Bool { pieces.isEmpty }
    var firstTime: Double? { pieces.first?.start }
    var lastTime: Double? { pieces.last?.end }

    /// Position in the playlist. Times inside a gap snap forward to the next recording.
    func position(at time: Double) -> Double? {
        guard let piece = pieces.first(where: { $0.end > time }) else { return nil }
        return piece.offset + max(time - piece.start, 0)
    }

    func time(at position: Double) -> Double? {
        guard let piece = pieces.last(where: { $0.offset <= position + 0.001 }) ?? pieces.first else { return nil }
        return min(piece.start + max(position - piece.offset, 0), piece.end)
    }
}

/// Plays a camera's recordings by wall-clock time, one hour at a time.
@Observable final class RecordingPlayer {
    private(set) var time: Double
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var problem: String?
    private(set) var camera: String
    var speed: Float = 1 { didSet { if isPlaying { player.rate = speed } } }
    var isMuted = true {
        didSet {
            player.isMuted = isMuted
            if !isMuted { AudioSession.activatePlayback() }
        }
    }

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private let session: ServerSession
    @ObservationIgnored private var map = RecordingMap()
    @ObservationIgnored private var chunk = 0.0..<0.0
    @ObservationIgnored private var observers: [Any] = []
    @ObservationIgnored private var tokens: [NSKeyValueObservation] = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isSeeking = false

    init(session: ServerSession, camera: String, time: Double) {
        self.session = session
        self.camera = camera
        self.time = time
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = true
        observers.append(player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] position in
            MainActor.assumeIsolated { self?.tick(position.seconds) }
        })
        tokens.append(player.observe(\.timeControlStatus) { [weak self] player, _ in
            let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor in if let self, self.isPlaying { self.isLoading = waiting } }
        })
    }

    func close() {
        generation += 1
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let observer = observers.first { player.removeTimeObserver(observer) }
        observers = []
        tokens = []
    }

    private func tick(_ position: Double) {
        guard !isSeeking, isPlaying, let next = map.time(at: position) else { return }
        time = next
    }

    func change(camera: String) async {
        self.camera = camera
        chunk = 0..<0
        await seek(to: time, play: isPlaying)
    }

    func play() {
        isPlaying = true
        player.playImmediately(atRate: speed)
    }

    func pause() {
        isPlaying = false
        isLoading = false
        player.pause()
    }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to target: Double, play: Bool) async {
        let target = min(target, Date.now.timeIntervalSince1970 - 2)
        time = target
        generation += 1
        let current = generation
        problem = nil
        if !chunk.contains(target) || map.isEmpty {
            isLoading = true
            guard await load(target, generation: current) else { return }
        }
        guard current == generation else { return }
        guard let position = map.position(at: target) else { return await advance(play: play) }
        isSeeking = true
        // A tight tolerance lands on the event; slower than a loose one, but this isn't used while scrubbing.
        await player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600))
        guard current == generation else { return }
        isSeeking = false
        isLoading = false
        if let real = map.time(at: position) { time = real }
        if play { self.play() } else { pause() }
    }

    private func load(_ target: Double, generation current: Int) async -> Bool {
        let start = (target / 3600).rounded(.down) * 3600
        let end = min(start + 3600, Date.now.timeIntervalSince1970)
        do {
            let segments = try await session.client.get("\(camera)/recordings", ["after": "\(start)", "before": "\(end)"], as: [RecordingSegment].self)
            guard current == generation else { return false }
            map = RecordingMap(segments: segments, from: start, to: end)
            chunk = start..<end
            guard !map.isEmpty else {
                player.replaceCurrentItem(with: nil)
                problem = String(localized: "Nothing was recorded at this time.")
                isLoading = false
                isPlaying = false
                return false
            }
            let item = AVPlayerItem(url: session.mediaURL("vod/\(camera)/start/\(start)/end/\(end)/index.m3u8"))
            item.preferredForwardBufferDuration = 8
            player.replaceCurrentItem(with: item)
            player.isMuted = isMuted
            if observers.count > 1 { NotificationCenter.default.removeObserver(observers.removeLast()) }
            observers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.advance(play: true) }
            })
            for _ in 0..<200 where item.status == .unknown {
                try await Task.sleep(for: .milliseconds(50))
                guard current == generation else { return false }
            }
            if item.status != .readyToPlay {
                problem = String(localized: "This recording couldn't be played. \(item.error?.localizedDescription ?? "")")
                isLoading = false
                isPlaying = false
                chunk = 0..<0
                return false
            }
            return true
        } catch {
            guard current == generation, !(error is CancellationError) else { return false }
            problem = error.localizedDescription
            isLoading = false
            isPlaying = false
            return false
        }
    }

    /// Continues with the next hour, or stops at the live edge.
    private func advance(play: Bool) async {
        let next = chunk.upperBound
        guard next + 5 < Date.now.timeIntervalSince1970 else { return pause() }
        await seek(to: next, play: play)
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspect

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        return view
    }

    func updateUIView(_ view: Host, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class Host: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Low-resolution previews that Frigate prepares for scrubbing: hourly clips, plus single
/// frames for the current hour.
@Observable final class ScrubSource {
    private(set) var frame: UIImage?
    private(set) var usesClip = false
    private(set) var isMissing = false
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private let session: ServerSession
    @ObservationIgnored let camera: String
    @ObservationIgnored private var clips: [PreviewClip] = []
    @ObservationIgnored private var frames: [(time: Double, name: String)] = []
    @ObservationIgnored private var current: PreviewClip?
    @ObservationIgnored private var target: Double?
    @ObservationIgnored private var isBusy = false

    init(session: ServerSession, camera: String) {
        self.session = session
        self.camera = camera
        player.isMuted = true
        player.allowsExternalPlayback = false
    }

    func load(from start: Double, to end: Double) async {
        // Frigate answers 404 when a range has no previews yet, which is normal for a new server.
        clips = (try? await session.client.get("preview/\(camera)/start/\(start)/end/\(end)", as: [PreviewClip].self)) ?? []
        let covered = clips.map(\.end).max() ?? start
        let names = (try? await session.client.get("preview/\(camera)/start/\(max(covered, end - 7200))/end/\(end)/frames", as: [String].self)) ?? []
        frames = names.compactMap { name in
            guard let dash = name.lastIndex(of: "-"), let time = Double(name[name.index(after: dash)...].replacingOccurrences(of: ".webp", with: "")) else { return nil }
            return (time, name)
        }
    }

    /// Shows the preview closest to a time. Calls made while one is loading collapse into the last.
    func show(_ time: Double) {
        target = time
        guard !isBusy else { return }
        isBusy = true
        Task {
            while let next = target {
                target = nil
                await render(next)
            }
            isBusy = false
        }
    }

    private func render(_ time: Double) async {
        if let clip = clips.first(where: { $0.start <= time && time < $0.end }) {
            if current != clip {
                current = clip
                let item = AVPlayerItem(url: session.mediaURL(clip.src))
                player.replaceCurrentItem(with: item)
                for _ in 0..<60 where item.status == .unknown { try? await Task.sleep(for: .milliseconds(50)) }
            }
            let tolerance = CMTime(seconds: 1, preferredTimescale: 600)
            await player.seek(to: CMTime(seconds: time - clip.start, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance)
            frame = nil
            usesClip = true
            isMissing = false
        } else if let nearest = nearestFrame(time) {
            if let image = try? await ImageLoader.shared.image(session.client, "api/preview/\(nearest)/thumbnail.webp", maxPixels: 640) {
                frame = image
                usesClip = false
                isMissing = false
            }
        } else {
            frame = nil
            usesClip = false
            isMissing = true
        }
    }

    private func nearestFrame(_ time: Double) -> String? {
        guard !frames.isEmpty else { return nil }
        var low = 0, high = frames.count
        while low < high {
            let middle = (low + high) / 2
            if frames[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        let match = frames[max(low - 1, 0)]
        return abs(match.time - time) < 120 ? match.name : nil
    }

    /// Hides the last preview until the next one is there.
    func reset() {
        frame = nil
        usesClip = false
        isMissing = false
    }

    func close() { player.replaceCurrentItem(with: nil) }
}

/// Covers the video while scrubbing. Until the first preview has loaded, the video stays visible.
struct ScrubPreview: View {
    let source: ScrubSource
    var body: some View {
        ZStack {
            Color.black.opacity(source.usesClip || source.isMissing || source.frame != nil ? 1 : 0)
            PlayerLayerView(player: source.player).opacity(source.usesClip ? 1 : 0)
            if let frame = source.frame { Image(uiImage: frame).resizable().aspectRatio(contentMode: .fit) }
            if source.isMissing { VideoMessage(symbol: "photo", text: String(localized: "No preview")) }
        }
    }
}
