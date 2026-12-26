import AVFoundation
import Observation
import SwiftUI
import WebRTC

/// WebRTC session used for two-way talk, and as an optional low-latency player.
@Observable final class TalkSession: NSObject {
    enum Phase: Equatable { case connecting, connected, failed(String) }

    private(set) var phase = Phase.connecting
    var isMicrophoneOn: Bool { didSet { microphone?.isEnabled = isMicrophoneOn } }
    var isSpeakerOn = true { didSet { remoteAudio?.isEnabled = isSpeakerOn } }

    @ObservationIgnored let renderer = RTCMTLVideoView()
    @ObservationIgnored private let client: APIClient
    @ObservationIgnored private let stream: String
    @ObservationIgnored private var peer: RTCPeerConnection?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var microphone: RTCAudioTrack?
    @ObservationIgnored private var remoteAudio: RTCAudioTrack?
    @ObservationIgnored private var remoteVideo: RTCVideoTrack?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    init(client: APIClient, stream: String, microphone: Bool) {
        self.client = client
        self.stream = stream
        isMicrophoneOn = microphone
        super.init()
        renderer.videoContentMode = .scaleAspectFit
    }

    func start() {
        guard peer == nil else { return }
        let configuration = RTCConfiguration()
        configuration.bundlePolicy = .maxBundle
        configuration.sdpSemantics = .unifiedPlan
        // Same public STUN server the Frigate web client uses to find a route outside the home network.
        configuration.iceServers = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peer = Self.factory.peerConnection(with: configuration, constraints: constraints, delegate: self) else {
            phase = .failed(String(localized: "WebRTC couldn't start."))
            return
        }
        self.peer = peer

        if isMicrophoneOn {
            configureAudio()
            let track = Self.factory.audioTrack(with: Self.factory.audioSource(with: constraints), trackId: "microphone")
            microphone = track
            let sendOnly = RTCRtpTransceiverInit()
            sendOnly.direction = .sendOnly
            peer.addTransceiver(with: track, init: sendOnly)
        }
        let receiveOnly = RTCRtpTransceiverInit()
        receiveOnly.direction = .recvOnly
        remoteVideo = peer.addTransceiver(of: .video, init: receiveOnly)?.receiver.track as? RTCVideoTrack
        remoteAudio = peer.addTransceiver(of: .audio, init: receiveOnly)?.receiver.track as? RTCAudioTrack
        remoteVideo?.add(renderer)

        let socket = client.webSocket("live/webrtc/api/ws", ["src": stream])
        self.socket = socket
        socket.resume()
        tasks.append(Task { [weak self] in await self?.negotiate(peer, socket) })
        tasks.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, !Task.isCancelled, phase == .connecting else { return }
            phase = .failed(String(localized: "No direct connection to go2rtc. Talking needs port 8555 to be reachable from this network."))
        })
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        remoteVideo?.remove(renderer)
        socket?.cancel(with: .goingAway, reason: nil)
        peer?.close()
        peer = nil
        if microphone != nil {
            microphone = nil
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback)
        }
    }

    private func configureAudio() {
        let audio = RTCAudioSession.sharedInstance()
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        try? audio.setCategory(.playAndRecord, with: [.defaultToSpeaker, .allowBluetoothHFP])
        try? audio.setMode(.voiceChat)
        try? audio.setActive(true)
    }

    private func negotiate(_ peer: RTCPeerConnection, _ socket: URLSessionWebSocketTask) async {
        do {
            let offer = try await peer.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            try await peer.setLocalDescription(offer)
            try await send(socket, type: "webrtc/offer", value: offer.sdp)
            while !Task.isCancelled {
                guard case .string(let text) = try await socket.receive(), let message = JSONValue.parse(text) else { continue }
                let value = message["value"].string ?? ""
                switch message["type"].string {
                case "webrtc/answer": try await peer.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: value))
                case "webrtc/candidate" where !value.isEmpty:
                    try? await peer.add(RTCIceCandidate(sdp: value, sdpMLineIndex: 0, sdpMid: "0"))
                case "error":
                    phase = .failed(isMicrophoneOn ? String(localized: "This camera doesn't accept audio from Frigate.") : String(localized: "This stream can't be played over WebRTC."))
                default: break
                }
            }
        } catch {
            guard !Task.isCancelled, phase != .connected else { return }
            phase = .failed(String(localized: "The live connection was interrupted."))
        }
    }

    private func send(_ socket: URLSessionWebSocketTask, type: String, value: String) async throws {
        let message: JSONValue = ["type": .string(type), "value": .string(value)]
        try await socket.send(.string(String(decoding: try JSONEncoder().encode(message), as: UTF8.self)))
    }

    fileprivate func found(candidate: String) {
        guard let socket else { return }
        Task { try? await send(socket, type: "webrtc/candidate", value: candidate) }
    }

    fileprivate func changed(_ state: RTCIceConnectionState) {
        switch state {
        case .connected, .completed: phase = .connected
        case .failed: phase = .failed(String(localized: "No direct connection to go2rtc. Talking needs port 8555 to be reachable from this network."))
        default: break
        }
    }

    static func requestMicrophone() async -> Bool { await AVAudioApplication.requestRecordPermission() }
}

extension TalkSession: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor in changed(newState) }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let text = candidate.sdp
        Task { @MainActor in found(candidate: text) }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

struct TalkVideoView: UIViewRepresentable {
    let session: TalkSession
    func makeUIView(context: Context) -> RTCMTLVideoView { session.renderer }
    func updateUIView(_ view: RTCMTLVideoView, context: Context) {}
}
