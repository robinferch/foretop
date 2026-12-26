import Foundation
import Observation

/// Live state of one camera, fed by Frigate's WebSocket.
@Observable final class CameraState {
    let name: String
    var toggles: [CameraToggle: Bool] = [:]
    var motion = false
    var objects: [ActiveObject] = []
    var audioLabels: [String] = []
    var audioRMS: Double = 0
    var transcription = ""
    var notificationsSuspendedUntil: Date?
    var motionThreshold: Double?
    var contourArea: Double?
    var improveContrast: Bool?

    init(name: String) { self.name = name }

    var isActive: Bool { motion || objects.contains { !$0.stationary } }
    var isEnabled: Bool { toggles[.enabled] ?? true }
}

struct ActiveObject: Identifiable, Hashable {
    let id: String
    var label: String
    var subLabel: String?
    var stationary: Bool
    var score: Double
    var area: Double
    var ratio: Double
}

/// Per-camera switches and the topics Frigate uses for them.
enum CameraToggle: String, CaseIterable, Identifiable {
    case enabled, detect, recordings, snapshots, audio
    case transcription = "audio_transcription"
    case autotracker = "ptz_autotracker"
    case reviewAlerts = "review_alerts"
    case reviewDetections = "review_detections"
    case objectDescriptions = "object_descriptions"
    case reviewDescriptions = "review_descriptions"
    case notifications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .enabled: String(localized: "Camera on")
        case .detect: String(localized: "Object detection")
        case .recordings: String(localized: "Recording")
        case .snapshots: String(localized: "Snapshots")
        case .audio: String(localized: "Audio detection")
        case .transcription: String(localized: "Live transcription")
        case .autotracker: String(localized: "Autotracking")
        case .reviewAlerts: String(localized: "Alerts")
        case .reviewDetections: String(localized: "Detections")
        case .objectDescriptions: String(localized: "Object descriptions")
        case .reviewDescriptions: String(localized: "Review descriptions")
        case .notifications: String(localized: "Notifications")
        }
    }

    var symbol: String {
        switch self {
        case .enabled: "power"
        case .detect: "viewfinder"
        case .recordings: "record.circle"
        case .snapshots: "photo"
        case .audio: "waveform"
        case .transcription: "captions.bubble"
        case .autotracker: "scope"
        case .reviewAlerts: "exclamationmark.triangle"
        case .reviewDetections: "eye"
        case .objectDescriptions: "text.below.photo"
        case .reviewDescriptions: "text.bubble"
        case .notifications: "bell"
        }
    }

    /// Key in the `camera_activity` snapshot.
    var snapshotKey: String {
        switch self {
        case .recordings: "record"
        case .autotracker: "autotracking"
        case .reviewAlerts: "alerts"
        case .reviewDetections: "detections"
        default: rawValue
        }
    }
}

struct SocketMessage: Identifiable, Hashable {
    let id: Int
    let date: Date
    let topic: String
    let payload: String
}

/// Keeps the WebSocket to Frigate open and turns its messages into observable state.
@Observable final class EventSocket {
    enum Status { case connecting, connected, offline }

    private(set) var status = Status.connecting
    private(set) var cameras: [String: CameraState] = [:]
    private(set) var stats: JSONValue = .null
    private(set) var jobs: JSONValue = .null
    private(set) var modelState: JSONValue = .null
    private(set) var reindex: JSONValue = .null
    private(set) var transcriptionState = "idle"
    private(set) var latestTrigger: JSONValue = .null
    /// Bumped on every review change so lists can refresh.
    private(set) var reviewRevision = 0
    private(set) var lastReview: JSONValue = .null
    private(set) var eventRevision = 0
    private(set) var lastObjectUpdate: JSONValue = .null
    private(set) var restarting = false
    private(set) var log: [SocketMessage] = []
    var recordsLog = false { didSet { if !recordsLog { log = [] } } }

    @ObservationIgnored private let client: APIClient
    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var counter = 0
    @ObservationIgnored private var lastActivity = ""

    init(client: APIClient) { self.client = client }

    func camera(_ name: String) -> CameraState {
        if let state = cameras[name] { return state }
        let state = CameraState(name: name)
        cameras[name] = state
        return state
    }

    /// Creates state objects up front, so that views never write while they render.
    func prepare(_ names: [String]) { for name in names where cameras[name] == nil { cameras[name] = CameraState(name: name) } }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            var delay = 1.0
            while !Task.isCancelled {
                guard let self else { return }
                let opened = await self.run()
                if Task.isCancelled { return }
                self.status = .offline
                delay = opened ? 1 : min(delay * 2, 20)
                try? await Task.sleep(for: .seconds(delay))
                self.status = .connecting
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        status = .offline
    }

    /// Returns whether the socket ever opened.
    private func run() async -> Bool {
        let socket = client.webSocket("ws")
        task = socket
        socket.resume()
        var opened = false
        let keepAlive = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                socket.sendPing { _ in }
            }
        }
        defer {
            keepAlive.cancel()
            socket.cancel(with: .goingAway, reason: nil)
        }
        lastActivity = ""
        try? await socket.send(.string(Self.encode(topic: "onConnect", payload: "")))
        for topic in ["modelState", "jobState", "embeddingsReindexProgress", "audioTranscriptionState"] { send(topic, "") }
        do {
            while !Task.isCancelled {
                let message = try await socket.receive()
                if !opened {
                    opened = true
                    status = .connected
                    restarting = false
                }
                if case .string(let text) = message, let value = JSONValue.parse(text) {
                    receive(topic: value["topic"].string ?? "", payload: value["payload"])
                }
            }
        } catch {
            // The proxy or Frigate refused the upgrade: the session has probably expired.
            if (socket.response as? HTTPURLResponse)?.statusCode == 401 { try? await client.login() }
        }
        return opened
    }

    private static func encode(topic: String, payload: JSONValue) -> String {
        let message: JSONValue = ["topic": .string(topic), "payload": payload, "retain": false]
        return String(decoding: (try? JSONEncoder().encode(message)) ?? Data(), as: UTF8.self)
    }

    func send(_ topic: String, _ payload: JSONValue) {
        guard let task else { return }
        Task { try? await task.send(.string(Self.encode(topic: topic, payload: payload))) }
    }

    func set(_ toggle: CameraToggle, _ on: Bool, camera name: String) {
        camera(name).toggles[toggle] = on
        send("\(name)/\(toggle.rawValue)/set", .string(on ? "ON" : "OFF"))
    }

    func requestJobs() { send("jobState", "") }
    func requestModels() { send("modelState", "") }
    func restart() {
        restarting = true
        send("restart", "")
    }

    private func receive(topic: String, payload: JSONValue) {
        if recordsLog, topic != "camera_activity" {
            counter += 1
            let text = payload.string ?? String(decoding: (try? JSONEncoder().encode(payload)) ?? Data(), as: UTF8.self)
            log.append(SocketMessage(id: counter, date: .now, topic: topic, payload: text))
            if log.count > 600 { log.removeFirst(100) }
        }
        // Most payloads are JSON inside a string.
        func parsed() -> JSONValue { payload.object != nil ? payload : (payload.string.flatMap(JSONValue.parse) ?? .null) }

        switch topic {
        case "camera_activity":
            let text = payload.string ?? ""
            guard text != lastActivity || payload.object != nil else { return }
            lastActivity = text
            for (name, value) in parsed().object ?? [:] { apply(snapshot: value, to: camera(name)) }
        case "stats": stats = parsed()
        case "events": handle(event: parsed())
        case "reviews":
            lastReview = parsed()
            reviewRevision += 1
        case "job_state": jobs = parsed()
        case "model_state": modelState = parsed()
        case "embeddings_reindex_progress": reindex = parsed()
        case "audio_transcription_state": transcriptionState = payload.string?.trimmingCharacters(in: ["\""]) ?? "idle"
        case "triggers": latestTrigger = parsed()
        case "tracked_object_update":
            lastObjectUpdate = parsed()
            eventRevision += 1
        case "audio_detections":
            for (name, value) in parsed().object ?? [:] {
                camera(name).audioLabels = (value.array ?? []).compactMap { $0["label"].string }
            }
        default: handle(cameraTopic: topic, payload: payload)
        }
    }

    private func apply(snapshot: JSONValue, to state: CameraState) {
        let config = snapshot["config"]
        for toggle in CameraToggle.allCases {
            if let on = config[toggle.snapshotKey].bool, state.toggles[toggle] != on { state.toggles[toggle] = on }
        }
        setSuspended(config["notifications_suspended"], state)
        if let motion = snapshot["motion"].bool { state.motion = motion }
        state.objects = (snapshot["objects"].array ?? []).map(Self.object)
        state.audioLabels = (snapshot["audio_detections"].array ?? []).compactMap { $0["label"].string }
    }

    private func setSuspended(_ value: JSONValue, _ state: CameraState) {
        let time = value.double ?? 0
        let date = Date(timeIntervalSince1970: time)
        state.notificationsSuspendedUntil = time > 0 && date > .now ? date : nil
    }

    private static func object(_ value: JSONValue) -> ActiveObject {
        ActiveObject(id: value["id"].string ?? UUID().uuidString, label: value["label"].string ?? "", subLabel: value["sub_label"].string,
                     stationary: value["stationary"].bool ?? false, score: value["score"].double ?? 0,
                     area: value["area"].double ?? 0, ratio: value["ratio"].double ?? 0)
    }

    private func handle(event: JSONValue) {
        let after = event["after"]
        guard let name = after["camera"].string, let id = after["id"].string else { return }
        let state = camera(name)
        if event["type"].string == "end" || !after["end_time"].isNull {
            state.objects.removeAll { $0.id == id }
            eventRevision += 1
            return
        }
        guard after["false_positive"].bool != true else { return }
        let object = Self.object(after)
        if let index = state.objects.firstIndex(where: { $0.id == id }) {
            if state.objects[index] != object { state.objects[index] = object }
        } else {
            state.objects.append(object)
        }
        if event["type"].string == "new" { eventRevision += 1 }
    }

    private func handle(cameraTopic topic: String, payload: JSONValue) {
        let parts = topic.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2, let state = cameras[parts[0]] else { return }
        let on = payload.string == "ON"
        switch parts[1] {
        case "motion": state.motion = on
        case "audio/rms": state.audioRMS = payload.double ?? 0
        case "audio/transcription": state.transcription = payload.string ?? ""
        case "notifications/suspended": setSuspended(payload, state)
        case "motion_threshold/state": state.motionThreshold = payload.double
        case "motion_contour_area/state": state.contourArea = payload.double
        case "improve_contrast/state": state.improveContrast = on
        default:
            if parts[1].hasSuffix("/state"), let toggle = CameraToggle(rawValue: String(parts[1].dropLast(6))) {
                state.toggles[toggle] = on
            }
        }
    }
}
