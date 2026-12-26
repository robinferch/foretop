import Foundation
import Observation
import UIKit
import UserNotifications

/// Connects this device to Frigate's Web Push through a relay that forwards to Apple.
/// The relay sees only encrypted messages: the keys never leave the device's Keychain.
@Observable final class PushRegistration {
    static let shared = PushRegistration()

    struct Record: Codable, Hashable {
        var relay: URL
        var endpoint: String
        var token: String
    }

    enum Failure: LocalizedError {
        case denied, badRelay, relay(Int, String?), token(String)
        var errorDescription: String? {
            switch self {
            case .denied: String(localized: "Notifications are off for Foretop. Turn them on in iOS Settings.")
            case .badRelay: String(localized: "Enter the relay's public https address.")
            case .relay(401, _), .relay(403, _): String(localized: "The relay didn't accept the access key.")
            case .relay(let status, let text): text ?? String(localized: "The relay answered with an error (\(status)).")
            case .token(let text): String(localized: "Apple didn't give this device a push address. \(text)")
            }
        }
    }

    private(set) var records: [String: Record]
    @ObservationIgnored private var waiting: [CheckedContinuation<String, any Error>] = []
    @ObservationIgnored private var token: String?
    @ObservationIgnored private let defaults = ProfileStore.defaults
    private static let key = "push"

    /// Set when the app ships with a relay run by its publisher.
    static var defaultRelay: String { Bundle.main.object(forInfoDictionaryKey: "PushRelayURL") as? String ?? "" }
    private static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    private init() { records = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:] }

    func isOn(_ server: UUID) -> Bool { records[server.uuidString] != nil }

    // MARK: Apple's token

    func received(token data: Data) {
        let text = data.map { String(format: "%02x", $0) }.joined()
        token = text
        let pending = waiting
        waiting = []
        for item in pending { item.resume(returning: text) }
    }

    func failed(_ error: any Error) {
        let pending = waiting
        waiting = []
        for item in pending { item.resume(throwing: Failure.token(error.localizedDescription)) }
    }

    private func deviceToken() async throws -> String {
        if let token { return token }
        return try await withCheckedThrowingContinuation {
            waiting.append($0)
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    // MARK: Turning alerts on and off

    func enable(_ session: ServerSession, relay address: String, accessKey: String) async throws {
        guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) else { throw Failure.denied }
        guard let relay = ServerProfile.normalizedURL(from: address), relay.scheme == "https" else { throw Failure.badRelay }
        let token = try await deviceToken()
        if let old = records[session.id.uuidString] { await revoke(old) }

        var secrets = ProfileStore.secrets(for: session.id)
        let keys = WebPushDecryptor.makeKeys()
        let body: JSONValue = ["token": .string(token), "environment": .string(Self.environment), "server": .string(session.id.uuidString)]
        guard let endpoint = try await Self.post(relay.appending(path: "v1/register"), body, accessKey: accessKey)["endpoint"].string else { throw Failure.relay(200, String(localized: "This address isn't a Foretop relay.")) }

        // The extension must be able to read the keys before the first alert arrives.
        secrets.push = keys
        ProfileStore.setSecrets(secrets, for: session.id)
        let subscription: JSONValue = ["endpoint": .string(endpoint), "keys": ["p256dh": .string(try WebPushDecryptor.publicKey(of: keys).base64URL), "auth": .string(keys.authSecret.base64URL)]]
        do { try await session.client.call(.post, "notifications/register", body: ["sub": subscription]) } catch {
            await revoke(Record(relay: relay, endpoint: endpoint, token: token))
            throw error
        }
        store(Record(relay: relay, endpoint: endpoint, token: token), for: session.id)
        defaults.set(address, forKey: "pushRelay")
        Keychain.set(accessKey, for: "pushRelayKey")
    }

    /// Frigate has no way to remove one device, so the relay answers "gone" from now on and Frigate drops it.
    func disable(_ server: UUID) async {
        guard let record = records[server.uuidString] else { return }
        store(nil, for: server)
        var secrets = ProfileStore.secrets(for: server)
        if secrets.push != nil { secrets.push = nil; ProfileStore.setSecrets(secrets, for: server) }
        await revoke(record)
        if records.isEmpty { UIApplication.shared.unregisterForRemoteNotifications(); token = nil }
    }

    /// Apple changes the token now and then, for example after restoring a backup.
    func refresh(_ session: ServerSession) async {
        guard let record = records[session.id.uuidString], let current = try? await deviceToken(), current != record.token else { return }
        try? await enable(session, relay: record.relay.absoluteString, accessKey: Self.accessKey)
    }

    static var accessKey: String { Keychain.get(String.self, for: "pushRelayKey") ?? "" }

    private func store(_ record: Record?, for server: UUID) {
        records[server.uuidString] = record
        defaults.set(try? JSONEncoder().encode(records), forKey: Self.key)
    }

    private func revoke(_ record: Record) async {
        _ = try? await Self.post(record.relay.appending(path: "v1/unregister"), ["endpoint": .string(record.endpoint)], accessKey: Self.accessKey)
    }

    private static func post(_ url: URL, _ body: JSONValue, accessKey: String) async throws -> JSONValue {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !accessKey.isEmpty { request.setValue("Bearer \(accessKey)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let value = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.relay(status, value["error"].string) }
        return value
    }
}
