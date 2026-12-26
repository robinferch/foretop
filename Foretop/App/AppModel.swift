import Foundation
import Observation
import SwiftUI

enum AppTab: String, Hashable, CaseIterable {
    case live, review, explore, exports, more
}

enum Route: Hashable {
    case camera(String)
    case birdseye
    case recording(camera: String, time: Double)
    case review(String)
    case object(String)
    case similar(String)
    case exportCase(String)
    case tool(Tool)
    case setting(SettingsPage)
}

struct Toast: Equatable, Identifiable {
    enum Kind { case success, failure, info }
    let id = UUID()
    var kind: Kind
    var text: String
}

@Observable final class AppModel {
    private(set) var servers: [ServerProfile]
    private(set) var session: ServerSession?
    var tab: AppTab = .live
    var paths: [AppTab: [Route]] = [:]
    var toast: Toast?
    /// How many sheets are open on top of each other.
    var sheetDepth = 0
    var editingServer: ServerProfile?
    var isAddingServer = false

    @ObservationIgnored private var showsTabs = false
    @ObservationIgnored private var pending: (route: Route, tab: AppTab)?
    @ObservationIgnored private let defaults = ProfileStore.defaults
    private static let selectedKey = "selectedServer"

    init() {
        #if DEBUG
        Self.seed()
        #endif
        servers = ProfileStore.load()
        MediaProxy.shared.start()
        let selected = defaults.string(forKey: Self.selectedKey).flatMap(UUID.init(uuidString:))
        if let profile = servers.first(where: { $0.id == selected }) ?? servers.first { open(profile) }
    }

    func open(_ profile: ServerProfile) {
        session?.suspend()
        paths = [:]
        showsTabs = false
        defaults.set(profile.id.uuidString, forKey: Self.selectedKey)
        let next = ServerSession(profile: profile, secrets: ProfileStore.secrets(for: profile.id))
        session = next
        Task {
            await next.connect()
            await PushRegistration.shared.refresh(next)
        }
    }

    func save(_ profile: ServerProfile, secrets: ServerSecrets) {
        guard ProfileStore.setSecrets(secrets, for: profile.id) else {
            show(.failure, String(localized: "The sign-in details couldn't be stored in the Keychain."))
            return
        }
        if let index = servers.firstIndex(where: { $0.id == profile.id }) { servers[index] = profile } else { servers.append(profile) }
        ProfileStore.save(servers)
        open(profile)
    }

    func remove(_ profile: ServerProfile) {
        servers.removeAll { $0.id == profile.id }
        ProfileStore.save(servers)
        Task {
            await PushRegistration.shared.disable(profile.id)
            ProfileStore.removeSecrets(for: profile.id)
        }
        guard session?.id == profile.id else { return }
        session?.suspend()
        session = nil
        ImageLoader.shared.clear()
        if let next = servers.first { open(next) }
    }

    /// Pin a self-signed certificate after the user compared its fingerprint.
    func trust(_ certificate: UntrustedCertificate) {
        guard let current = session?.profile, let index = servers.firstIndex(where: { $0.id == current.id }) else { return }
        servers[index].pinnedCertificates.insert(certificate.fingerprint)
        ProfileStore.save(servers)
        open(servers[index])
    }

    func show(_ kind: Toast.Kind, _ text: String) { toast = Toast(kind: kind, text: text) }

    /// Runs an action and reports the outcome in one place.
    @discardableResult
    func perform(_ success: String? = nil, _ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            if let success { show(.success, success) }
            return true
        } catch is CancellationError { return false } catch {
            show(.failure, error.localizedDescription)
            return false
        }
    }

    func navigate(_ route: Route, in target: AppTab) {
        guard showsTabs else { return pending = (route, target) }
        tab = target
        // A stack that's only just being created would drop its first path.
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            paths[target] = [route]
        }
    }

    /// A link opened while connecting waits until there are tabs to show it in.
    func tabsAppeared() {
        showsTabs = true
        guard let (route, target) = pending else { return }
        pending = nil
        navigate(route, in: target)
    }

    func binding(for tab: AppTab) -> Binding<[Route]> {
        Binding { self.paths[tab] ?? [] } set: { self.paths[tab] = $0 }
    }

    /// Opens Frigate web links from notifications and `foretop://` URLs.
    func open(link: String, serverID: UUID? = nil) {
        if let serverID, session?.id != serverID, let profile = servers.first(where: { $0.id == serverID }) { open(profile) }
        guard let parts = URLComponents(string: link) else { return }
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let path = parts.scheme == "foretop" ? "/" + (parts.host ?? "") + parts.path : parts.path
        if path.hasPrefix("/review"), let id = query["id"] { navigate(.review(id), in: .review) }
        else if path.hasPrefix("/review"), let shared = query["timestamp"], let split = shared.lastIndex(of: "_"), let time = Double(shared[shared.index(after: split)...]) {
            navigate(.recording(camera: String(shared[..<split]), time: time), in: .review)
        }
        else if path.hasPrefix("/review") { tab = .review }
        else if path.hasPrefix("/explore"), let id = query["event_id"] { navigate(.object(id), in: .explore) }
        else if path.hasPrefix("/explore") { tab = .explore }
        else if path.hasPrefix("/export") { tab = .exports }
        else if let camera = parts.fragment, !camera.isEmpty { navigate(camera == "birdseye" ? .birdseye : .camera(camera), in: .live) }
        else { tab = .live }
    }
}

extension UITextContentType {
    /// Offers a strong password. Off in tests, where the suggestion swallows typed text.
    static var suggestedPassword: UITextContentType? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["SEED_SERVERS"] != nil { return .oneTimeCode }
        #endif
        return .newPassword
    }
}

#if DEBUG
/// Lets tests and screenshots start with servers already set up: `SEED_SERVERS` holds JSON, `OPEN_LINK` a link.
extension AppModel {
    struct Seed: Codable { var profile: ServerProfile; var secrets: ServerSecrets }

    static func seed() {
        guard let text = ProcessInfo.processInfo.environment["SEED_SERVERS"] else { return }
        ProfileStore.load().forEach { ProfileStore.removeSecrets(for: $0.id) }
        let seeds = (try? JSONDecoder().decode([Seed].self, from: Data(text.utf8))) ?? []
        ProfileStore.save(seeds.map(\.profile))
        for seed in seeds where !ProfileStore.setSecrets(seed.secrets, for: seed.profile.id) { print("Keychain refused", seed.profile.name) }
    }

    func openLaunchLink() {
        let environment = ProcessInfo.processInfo.environment
        if let route = environment["OPEN_ROUTE"].flatMap(Self.route) { navigate(route, in: .more) }
        else if let link = environment["OPEN_LINK"] { open(link: link) }
    }

    private static func route(_ text: String) -> Route? {
        let parts = text.split(separator: ":").map(String.init)
        guard let first = parts.first else { return nil }
        if let tool = Tool(rawValue: first) { return .tool(tool) }
        let argument = parts.count > 1 ? parts[1] : ""
        switch first {
        case "settings": return .setting(.index)
        case "cameraManagement": return .setting(.cameraManagement)
        case "cameraSettings": return .setting(.camera(argument))
        case "section": return .setting(.section(argument))
        case "cameraSection": return .setting(.cameraSection(argument, parts.count > 2 ? parts[2] : "detect"))
        case "masks": return .setting(.masks(argument))
        case "motionTuner": return .setting(.motionTuner(argument))
        case "regionGrid": return .setting(.regionGrid(argument))
        case "notifications": return .setting(.notifications)
        case "users": return .setting(.users)
        case "roles": return .setting(.roles)
        case "triggers": return .setting(.triggers)
        case "plus": return .setting(.plus)
        case "profiles": return .setting(.profiles)
        case "mediaSync": return .setting(.mediaSync)
        case "streams": return .setting(.streams)
        default: return nil
        }
    }
}
#endif
