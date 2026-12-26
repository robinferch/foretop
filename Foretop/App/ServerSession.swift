import Foundation
import Observation

/// One signed-in server: its client, live socket and configuration.
@Observable final class ServerSession: Identifiable {
    enum Phase: Equatable { case connecting, ready, failed(APIError) }

    let profile: ServerProfile
    @ObservationIgnored let client: APIClient
    let socket: EventSocket
    private(set) var phase = Phase.connecting
    private(set) var config = FrigateConfig(raw: .null)
    private(set) var user = UserProfile()
    private(set) var version = ""
    /// Shown as a banner when a change only applies after a restart.
    var restartNeeded = false

    var id: UUID { profile.id }

    init(profile: ServerProfile, secrets: ServerSecrets) {
        self.profile = profile
        client = APIClient(profile: profile, secrets: secrets)
        socket = EventSocket(client: client)
        MediaProxy.shared.register(client)
    }

    var isAdmin: Bool { user.role == nil || user.role == "admin" }
    var role: String { user.role ?? "admin" }

    /// Cameras this account may see.
    var cameras: [CameraConfig] {
        let all = config.cameras
        guard let allowed = user.allowed_cameras, !allowed.isEmpty, !isAdmin else { return all }
        return all.filter { allowed.contains($0.name) }
    }

    func title(_ camera: String) -> String { config.title(of: camera) }

    func connect() async {
        if phase != .ready { phase = .connecting }
        do {
            version = try await client.connect()
            async let profile = client.get("profile", as: UserProfile.self)
            async let config = client.get("config", as: JSONValue.self)
            user = (try? await profile) ?? UserProfile()
            apply(try await config)
            phase = .ready
            socket.start()
        } catch is CancellationError {
        } catch let error as APIError {
            phase = .failed(error)
        } catch {
            phase = .failed(.unexpected(error.localizedDescription))
        }
    }

    private func apply(_ raw: JSONValue) {
        config = FrigateConfig(raw: raw)
        socket.prepare(config.cameras.map(\.name))
    }

    func reloadConfig() async {
        if let raw = try? await client.get("config", as: JSONValue.self) { apply(raw) }
    }

    func suspend() { socket.stop() }

    /// Writes settings the way Frigate's own settings page does.
    func save(_ change: JSONValue, topic: String? = nil, restart: Bool = false) async throws {
        var body: JSONValue = ["config_data": change, "requires_restart": .number(restart ? 1 : 0)]
        if let topic { body["update_topic"] = .string(topic) }
        try await client.call(.put, "config/set", body: body)
        if restart { restartNeeded = true }
        await reloadConfig()
    }

    /// Removes a key from the YAML file. `path` is dot separated.
    func removeConfig(_ path: [String], topic: String? = nil) async throws {
        var change = JSONValue.object([:])
        change[path: path] = ""
        try await save(change, topic: topic)
    }

    func mediaURL(_ path: String) -> URL { MediaProxy.shared.url(for: client, path: path) }
}
