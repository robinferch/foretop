import Foundation

/// Read-only view over `/api/config`.
nonisolated struct FrigateConfig: Hashable, Sendable {
    let raw: JSONValue

    var version: String { raw["version"].string ?? "" }
    var groups: [CameraGroup] {
        (raw["camera_groups"].object ?? [:]).map { name, value in
            CameraGroup(name: name, cameras: value["cameras"].strings, icon: value["icon"].string ?? "", order: value["order"].int ?? 0)
        }.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    /// Every configured camera, in dashboard order. Hidden internal cameras are skipped.
    var cameras: [CameraConfig] {
        (raw["cameras"].object ?? [:])
            .filter { !$0.key.hasPrefix("_replay_") }
            .map { CameraConfig(name: $0.key, raw: $0.value) }
            .sorted { ($0.order, $0.title) < ($1.order, $1.title) }
    }

    func camera(_ name: String) -> CameraConfig? {
        let value = raw["cameras"][name]
        return value.isNull ? nil : CameraConfig(name: name, raw: value)
    }

    func title(of camera: String) -> String { self.camera(camera)?.title ?? camera.plainName }

    func zoneTitle(_ zone: String, camera: String) -> String {
        raw["cameras"][camera]["zones"][zone]["friendly_name"].string ?? zone.plainName
    }

    var zones: [String] {
        Array(Set((raw["cameras"].object ?? [:]).values.flatMap { $0["zones"].keys })).sorted()
    }

    var trackedLabels: [String] {
        let objects = cameras.flatMap { $0.raw["objects"]["track"].strings }
        let audio = cameras.filter { $0.raw["audio"]["enabled"].bool == true }.flatMap { $0.raw["audio"]["listen"].strings }
        return Array(Set(objects + audio)).sorted()
    }

    var birdseyeEnabled: Bool { raw["birdseye"]["enabled"].bool ?? false }
    var birdseyeRestream: Bool { raw["birdseye"]["restream"].bool ?? false }
    var birdseyeAspect: Double { (raw["birdseye"]["width"].double ?? 16) / max(raw["birdseye"]["height"].double ?? 9, 1) }
    var semanticSearch: Bool { raw["semantic_search"]["enabled"].bool ?? false }
    var faceRecognition: Bool { raw["face_recognition"]["enabled"].bool ?? false }
    var plus: Bool { raw["plus"]["enabled"].bool ?? false }
    var audioTranscription: Bool { raw["audio_transcription"]["enabled"].bool ?? false }
    var classificationModels: [String] { raw["classification"]["custom"].keys }
    var chatEnabled: Bool {
        (raw["genai"].object ?? [:]).values.contains { $0["roles"].strings.contains("chat") || $0["roles"].strings.contains("tools") }
    }
    var descriptionsEnabled: Bool { !(raw["genai"].object ?? [:]).isEmpty }
    var lpr: Bool { raw["lpr"]["enabled"].bool ?? false }
    var notificationsConfigured: Bool {
        raw["notifications"]["enabled"].bool == true || cameras.contains { $0.raw["notifications"]["enabled"].bool == true }
    }
    var notificationEmail: String? { raw["notifications"]["email"].string.flatMap { $0.isEmpty ? nil : $0 } }
    var go2rtcStreams: [String] { raw["go2rtc"]["streams"].keys }

    func supports(_ major: Int, _ minor: Int) -> Bool {
        let parts = version.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard parts.count >= 2 else { return true }
        return (parts[0], parts[1]) >= (major, minor)
    }
}

nonisolated struct CameraGroup: Identifiable, Hashable, Sendable {
    var name: String
    var cameras: [String]
    var icon: String
    var order: Int
    var id: String { name }

    /// Frigate stores Lucide icon names; map the usual ones to SF Symbols.
    var symbol: String {
        let map: [(String, String)] = [
            ("car", "car.fill"), ("truck", "truck.box.fill"), ("house", "house.fill"), ("home", "house.fill"), ("tree", "tree.fill"),
            ("door", "door.left.hand.closed"), ("warehouse", "door.garage.closed"), ("garage", "door.garage.closed"), ("dog", "dog.fill"), ("cat", "cat.fill"),
            ("bird", "bird.fill"), ("baby", "figure.child"), ("bed", "bed.double.fill"), ("sofa", "sofa.fill"),
            ("cook", "frying.pan.fill"), ("building", "building.2.fill"), ("store", "storefront.fill"), ("sun", "sun.max.fill"),
            ("moon", "moon.fill"), ("shield", "shield.fill"), ("camera", "video.fill"), ("video", "video.fill"), ("cctv", "web.camera.fill"),
            ("bike", "bicycle"), ("person", "person.fill"), ("user", "person.fill"), ("flower", "camera.macro"), ("fence", "square.split.1x2.fill"),
            ("star", "star.fill"), ("package", "shippingbox.fill"), ("factory", "building.columns.fill"), ("circle", "circle.fill"),
        ]
        let lowered = icon.lowercased()
        return map.first { lowered.contains($0.0) }?.1 ?? "square.grid.2x2.fill"
    }
}

nonisolated struct CameraConfig: Identifiable, Hashable, Sendable {
    let name: String
    let raw: JSONValue
    var id: String { name }

    var title: String { raw["friendly_name"].string.flatMap { $0.isEmpty ? nil : $0 } ?? name.plainName }
    var order: Int { raw["ui"]["order"].int ?? 0 }
    var onDashboard: Bool { raw["ui"]["dashboard"].bool ?? true }
    var inReview: Bool { raw["ui"]["review"].bool ?? true }
    var isEnabled: Bool { raw["enabled"].bool ?? true }
    var detectSize: CGSize { CGSize(width: raw["detect"]["width"].double ?? 1280, height: raw["detect"]["height"].double ?? 720) }
    var aspect: Double { detectSize.height > 0 ? detectSize.width / detectSize.height : 16 / 9 }
    var hasPTZ: Bool { !(raw["onvif"]["host"].string ?? "").isEmpty }
    var recordsInConfig: Bool { raw["record"]["enabled_in_config"].bool ?? raw["record"]["enabled"].bool ?? false }
    var hasAudioDetection: Bool { raw["audio"]["enabled_in_config"].bool ?? false }
    var transcriptionInConfig: Bool { raw["audio_transcription"]["enabled_in_config"].bool ?? false }
    var autotrackingInConfig: Bool { raw["onvif"]["autotracking"]["enabled_in_config"].bool ?? false }
    var objectDescriptionsInConfig: Bool { raw["objects"]["genai"]["enabled_in_config"].bool ?? false }
    var reviewDescriptionsInConfig: Bool { raw["review"]["genai"]["enabled_in_config"].bool ?? false }

    /// Live streams as (label, go2rtc name).
    var streams: [(label: String, name: String)] {
        let map = raw["live"]["streams"].object ?? [:]
        if map.isEmpty { return [(title, raw["live"]["stream_name"].string ?? name)] }
        return map.map { ($0.key, $0.value.string ?? name) }.sorted { $0.0 < $1.0 }
    }
}
