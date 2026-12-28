import Foundation
import Observation

enum StreamingMode: String, Codable, CaseIterable, Identifiable {
    case smart, continuous, stills
    var id: String { rawValue }
    var title: String {
        switch self {
        case .smart: String(localized: "When something moves")
        case .continuous: String(localized: "Always")
        case .stills: String(localized: "Never, pictures only")
        }
    }
}

struct TileLayout: Codable, Hashable, Identifiable {
    var camera: String
    var isWide = false
    var id: String { camera }
}

/// Dashboard preferences that Frigate's web client also keeps per device rather than on the server.
@Observable final class LivePreferences {
    static let shared = LivePreferences()

    var mode: StreamingMode { didSet { store(mode.rawValue, "live.mode") } }
    var cameraModes: [String: StreamingMode] { didSet { encode(cameraModes, "live.cameraModes") } }
    var streams: [String: String] { didSet { encode(streams, "live.streams") } }
    var layouts: [String: [TileLayout]] { didSet { encode(layouts, "live.layouts") } }
    var showsAlerts: Bool { didSet { store(showsAlerts, "live.alerts") } }
    var showsBirdseye: Bool { didSet { store(showsBirdseye, "live.birdseye") } }
    var showsStatistics: Bool { didSet { store(showsStatistics, "live.statistics") } }
    var playsInBackground: Bool { didSet { store(playsInBackground, "live.background") } }

    private init() {
        let defaults = UserDefaults.standard
        func decode<T: Decodable>(_ key: String, _ fallback: T) -> T {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
        }
        mode = defaults.string(forKey: "live.mode").flatMap(StreamingMode.init) ?? .smart
        cameraModes = decode("live.cameraModes", [:])
        streams = decode("live.streams", [:])
        layouts = decode("live.layouts", [:])
        showsAlerts = defaults.object(forKey: "live.alerts") as? Bool ?? true
        showsBirdseye = defaults.object(forKey: "live.birdseye") as? Bool ?? true
        showsStatistics = defaults.bool(forKey: "live.statistics")
        playsInBackground = defaults.bool(forKey: "live.background")
    }

    private func store(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
    private func encode(_ value: some Encodable, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }

    static func key(_ server: UUID, _ name: String) -> String { "\(server)/\(name)" }

    func mode(for camera: String, server: UUID) -> StreamingMode { cameraModes[Self.key(server, camera)] ?? mode }

    /// The go2rtc stream to use: the user's choice, else the last listed one on the dashboard
    /// (usually the sub stream) or the first one in the full view.
    func stream(for camera: CameraConfig, server: UUID, dashboard: Bool) -> String {
        if let chosen = streams[Self.key(server, camera.name) + (dashboard ? "/tile" : "")], camera.streams.contains(where: { $0.name == chosen }) { return chosen }
        return (dashboard ? camera.streams.first { $0.label.localizedCaseInsensitiveContains("sub") } : nil)?.name ?? camera.streams.first?.name ?? camera.name
    }

    func setStream(_ name: String, for camera: String, server: UUID, dashboard: Bool) {
        streams[Self.key(server, camera) + (dashboard ? "/tile" : "")] = name
    }

    /// Applies the saved order and appends cameras added since.
    func arrange(_ cameras: [CameraConfig], group: String, server: UUID) -> [(camera: CameraConfig, isWide: Bool)] {
        let saved = layouts[Self.key(server, group)] ?? []
        let known = saved.compactMap { tile in cameras.first { $0.name == tile.camera }.map { ($0, tile.isWide) } }
        let rest = cameras.filter { camera in !saved.contains { $0.camera == camera.name } }.map { ($0, false) }
        return known + rest
    }
}
