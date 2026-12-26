import Foundation

nonisolated enum Severity: String, Codable, Sendable, CaseIterable {
    case alert, detection
    case motion = "significant_motion"
}

nonisolated struct ReviewItem: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let camera: String
    let severity: Severity
    let start_time: Double
    var end_time: Double?
    let thumb_path: String
    var has_been_reviewed: Bool
    let data: Details

    enum CodingKeys: CodingKey { case id, camera, severity, start_time, end_time, thumb_path, has_been_reviewed, data }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        camera = try values.decode(String.self, forKey: .camera)
        severity = try values.decode(Severity.self, forKey: .severity)
        start_time = try values.decode(Double.self, forKey: .start_time)
        end_time = try values.decodeIfPresent(Double.self, forKey: .end_time)
        thumb_path = try values.decode(String.self, forKey: .thumb_path)
        // Only lists say whether the item was reviewed.
        has_been_reviewed = try values.decodeIfPresent(Bool.self, forKey: .has_been_reviewed) ?? false
        data = try values.decode(Details.self, forKey: .data)
    }

    struct Details: Decodable, Hashable, Sendable {
        var detections: [String]?
        var objects: [String]?
        var sub_labels: [String]?
        var zones: [String]?
        var audio: [String]?
        var metadata: Metadata?
    }

    struct Metadata: Decodable, Hashable, Sendable {
        var title: String?
        var scene: String?
        var shortSummary: String?
        var confidence: Double?
        var potential_threat_level: Int?
        var other_concerns: [String]?
    }

    var start: Date { Date(timeIntervalSince1970: start_time) }
    var end: Date? { end_time.map(Date.init(timeIntervalSince1970:)) }
    var thumbnailPath: String { thumb_path.mediaPath }
    /// Object labels without Frigate's internal "-verified" duplicates.
    var labels: [String] {
        let objects = (data.objects ?? []).filter { !$0.hasSuffix("-verified") }
        return Array(Set(objects + (data.audio ?? []))).sorted()
    }
    var title: String {
        if let title = data.metadata?.title, !title.isEmpty { return title }
        let names = Array(Set(data.sub_labels ?? [])).sorted() + labels.map(\.labelName.inSentence)
        guard !names.isEmpty else { return String(localized: "Motion") }
        let text = names.formatted(.list(type: .and))
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

extension String {
    /// Turns an on-disk path from the API into a URL path.
    nonisolated var mediaPath: String { replacingOccurrences(of: "/media/frigate/", with: "") }
    /// "front_door" → "Front door". For names people chose.
    nonisolated var plainName: String {
        let text = replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    /// "license_plate" → "License plate", or its name in the app's language. For names Frigate defines.
    nonisolated var labelName: String {
        // The table answers with the key itself in English, and for names it doesn't know.
        let name = Bundle.main.localizedString(forKey: self, value: nil, table: "Labels")
        return name == self ? plainName : name
    }
    /// A setting's title or explanation from Frigate's schema, in the app's language.
    nonisolated var settingText: String { isEmpty ? "" : Bundle.main.localizedString(forKey: self, value: self, table: "Settings") }
    /// Written in the middle of a sentence. German keeps its capitals.
    nonisolated var inSentence: String { Self.isGerman ? self : lowercased() }
    /// "Privacy" → "Privacy.de" when the app is shown in German.
    nonisolated var localizedFile: String { Self.isGerman ? self + ".de" : self }
    private nonisolated static var isGerman: Bool { Bundle.main.preferredLocalizations.first == "de" }
}

nonisolated struct TrackedObject: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let camera: String
    let label: String
    var sub_label: String?
    let start_time: Double
    var end_time: Double?
    var zones: [String]
    var has_clip: Bool
    var has_snapshot: Bool
    var retain_indefinitely: Bool?
    var plus_id: String?
    var false_positive: Bool?
    var search_distance: Double?
    var search_source: String?
    var data: JSONValue

    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        id = try box.decode(String.self, forKey: .id)
        camera = try box.decode(String.self, forKey: .camera)
        label = try box.decode(String.self, forKey: .label)
        // Older servers send [name, score] here.
        if let text = try? box.decodeIfPresent(String.self, forKey: .sub_label) { sub_label = text } else {
            sub_label = (try? box.decodeIfPresent(JSONValue.self, forKey: .sub_label))?.array?.first?.string
        }
        start_time = try box.decode(Double.self, forKey: .start_time)
        end_time = try box.decodeIfPresent(Double.self, forKey: .end_time)
        zones = (try? box.decodeIfPresent([String].self, forKey: .zones)) ?? []
        has_clip = (try? box.decodeIfPresent(Bool.self, forKey: .has_clip)) ?? false
        has_snapshot = (try? box.decodeIfPresent(Bool.self, forKey: .has_snapshot)) ?? false
        retain_indefinitely = try? box.decodeIfPresent(Bool.self, forKey: .retain_indefinitely)
        plus_id = try? box.decodeIfPresent(String.self, forKey: .plus_id)
        false_positive = try? box.decodeIfPresent(Bool.self, forKey: .false_positive)
        search_distance = try? box.decodeIfPresent(Double.self, forKey: .search_distance)
        search_source = try? box.decodeIfPresent(String.self, forKey: .search_source)
        data = (try? box.decodeIfPresent(JSONValue.self, forKey: .data)) ?? .null
    }

    private enum Keys: String, CodingKey {
        case id, camera, label, sub_label, start_time, end_time, zones, has_clip, has_snapshot
        case retain_indefinitely, plus_id, false_positive, search_distance, search_source, data
    }

    var start: Date { Date(timeIntervalSince1970: start_time) }
    var end: Date? { end_time.map(Date.init(timeIntervalSince1970:)) }
    var score: Double? { data["top_score"].double ?? data["score"].double }
    var plate: String? { data["recognized_license_plate"].string }
    var description: String { data["description"].string ?? "" }
    var title: String { sub_label ?? plate ?? label.labelName }
    var isAudio: Bool { data["type"].string == "audio" }

    func changed(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }
    var thumbnailPath: String { "api/events/\(id)/thumbnail.webp" }
    /// Path points in 0...1 image coordinates.
    var path: [(point: CGPoint, time: Double)] {
        (data["path_data"].array ?? []).compactMap { entry in
            guard let pair = entry.array, pair.count == 2, let xy = pair[0].array, xy.count == 2,
                  let x = xy[0].double, let y = xy[1].double, let time = pair[1].double else { return nil }
            return (CGPoint(x: x, y: y), time)
        }
    }
}

nonisolated struct LifecycleEntry: Decodable, Identifiable, Hashable, Sendable {
    let timestamp: Double
    let camera: String
    let class_type: String
    let data: JSONValue
    var id: String { "\(timestamp)-\(class_type)-\(data["attribute"].string ?? "")" }

    /// x, y, width, height in 0...1.
    var box: CGRect? { Self.rect(data["box"]) }
    static func rect(_ value: JSONValue) -> CGRect? {
        guard let numbers = value.array?.compactMap(\.double), numbers.count == 4 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}

nonisolated struct RecordingSegment: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let start_time: Double
    let end_time: Double
    var duration: Double?
    var motion: Double?
    var objects: Double?
}

nonisolated struct MotionSample: Decodable, Hashable, Sendable {
    let start_time: Double
    let motion: Double?
    let camera: String?
}

nonisolated struct TimeSpan: Decodable, Hashable, Sendable {
    let start_time: Double
    let end_time: Double
}

nonisolated struct PreviewClip: Decodable, Hashable, Sendable {
    let camera: String
    let src: String
    let start: Double
    let end: Double
}

nonisolated struct ExportItem: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let camera: String
    var name: String
    let date: Double
    let video_path: String
    let thumb_path: String
    let in_progress: Bool
    var export_case_id: String?

    enum CodingKeys: String, CodingKey {
        case id, camera, name, date, video_path, thumb_path, in_progress
        case export_case_id = "export_case"
    }
}

nonisolated struct ExportCase: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var description: String?
    let created_at: Double
    let updated_at: Double
}

nonisolated struct ExportJob: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let status: String
    let camera: String
    var name: String?
    var error_message: String?
    var current_step: String?
    var progress_percent: Double?
}

nonisolated struct UserProfile: Decodable, Hashable, Sendable {
    var username: String?
    var role: String?
    var allowed_cameras: [String]?
}

nonisolated struct FrigateUser: Decodable, Identifiable, Hashable, Sendable {
    let username: String
    let role: String?
    var id: String { username }
}

nonisolated struct PTZInfo: Decodable, Hashable, Sendable {
    var features: [String]?
    var presets: [String]?
    var isAvailable: Bool { !(features ?? []).isEmpty }
    func has(_ prefix: String) -> Bool { (features ?? []).contains { $0.hasPrefix(prefix) } }
}
