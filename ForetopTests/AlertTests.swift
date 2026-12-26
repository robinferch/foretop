import CryptoKit
import Foundation
import Testing
import UserNotifications
@testable import Foretop

/// Reads an alert encrypted the way Frigate does it.
@Suite(.serialized) struct AlertTests {
    private nonisolated static let address = ProcessInfo.processInfo.environment["DEMO_URL"]

    @Test func showsWhatTheServerSent() async throws {
        let content = try await deliver(PushMessage(title: "Person detected", message: "Front Door", direct_url: "/review?id=1", image: nil, id: "1", type: "alert"), to: "http://127.0.0.1:1")
        #expect(content.title == "Person detected")
        #expect(content.body == "Front Door")
        #expect(content.userInfo["url"] as? String == "/review?id=1")
    }

    @Test(.enabled(if: Self.address != nil)) func attachesThePicture() async throws {
        let content = try await deliver(PushMessage(title: "Person detected", message: "Front Door", direct_url: "/", image: "/clips/review/thumb-door-6.jpg", id: "1", type: "alert"), to: Self.address!)
        #expect(content.attachments.count == 1)
    }

    @Test func keepsTheNeutralTextIfItCannotRead() async throws {
        let content = try await deliver(PushMessage(title: "Secret", message: "", direct_url: nil, image: nil, id: nil, type: nil), to: "http://127.0.0.1:1", otherKeys: true)
        #expect(content.title == "Frigate")
    }

    private func deliver(_ message: PushMessage, to address: String, otherKeys: Bool = false) async throws -> UNNotificationContent {
        let saved = ProfileStore.load(), keys = WebPushDecryptor.makeKeys()
        let profile = ServerProfile(name: "Home", url: try #require(URL(string: address)), username: "reviewer")
        ProfileStore.save([profile])
        defer {
            ProfileStore.removeSecrets(for: profile.id)
            ProfileStore.save(saved)
        }
        try #require(ProfileStore.setSecrets(ServerSecrets(password: "demo", push: keys), for: profile.id))
        let content = UNMutableNotificationContent()
        content.title = "Frigate"
        content.userInfo = ["server": profile.id.uuidString, "body": try encrypt(JSONEncoder().encode(message), for: otherKeys ? WebPushDecryptor.makeKeys() : keys).base64EncodedString()]
        await AlertReader.fill(content)
        return content
    }

    /// RFC 8291, the sender's side.
    private func encrypt(_ text: Data, for keys: PushKeys) throws -> Data {
        let sender = P256.KeyAgreement.PrivateKey(), publicKey = try WebPushDecryptor.publicKey(of: keys)
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let shared = try sender.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: publicKey))
        let input = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: keys.authSecret, sharedInfo: Data("WebPush: info\0".utf8) + publicKey + sender.publicKey.x963Representation, outputByteCount: 32)
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: input, salt: salt, info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
        let nonce = HKDF<SHA256>.deriveKey(inputKeyMaterial: input, salt: salt, info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
        let box = try AES.GCM.seal(text + [2], using: key, nonce: AES.GCM.Nonce(data: nonce.withUnsafeBytes { Data($0) }))
        return salt + [0, 0, 16, 0, 65] + sender.publicKey.x963Representation + box.ciphertext + box.tag
    }
}
