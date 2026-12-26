import CryptoKit
import Foundation

/// Decrypts RFC 8291 (`aes128gcm`) Web Push messages, so the relay never sees their content.
nonisolated enum WebPushDecryptor {
    enum Failure: Error { case malformed }

    static func makeKeys() -> PushKeys {
        PushKeys(privateKey: P256.KeyAgreement.PrivateKey().rawRepresentation,
                 authSecret: SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) })
    }

    static func publicKey(of keys: PushKeys) throws -> Data {
        try P256.KeyAgreement.PrivateKey(rawRepresentation: keys.privateKey).publicKey.x963Representation
    }

    static func decrypt(_ body: Data, keys: PushKeys) throws -> Data {
        let body = Data(body)
        guard body.count > 21 else { throw Failure.malformed }
        let salt = body[0..<16]
        let recordSize = body[16..<20].reduce(0) { $0 << 8 | Int($1) }
        let keyLength = Int(body[20])
        guard body.count > 21 + keyLength + 16, recordSize > 17 else { throw Failure.malformed }
        let serverKeyData = body[21..<(21 + keyLength)]
        let record = body[(21 + keyLength)...]
        guard record.count <= recordSize else { throw Failure.malformed }

        let privateKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: keys.privateKey)
        let serverKey = try P256.KeyAgreement.PublicKey(x963Representation: serverKeyData)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: serverKey)
        let info = Data("WebPush: info\0".utf8) + privateKey.publicKey.x963Representation + serverKeyData
        let input = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: keys.authSecret, sharedInfo: info, outputByteCount: 32)
        let contentKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: input, salt: salt, info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
        let nonce = HKDF<SHA256>.deriveKey(inputKeyMaterial: input, salt: salt, info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce.withUnsafeBytes { Data($0) }),
                                        ciphertext: record.dropLast(16), tag: record.suffix(16))
        let padded = try AES.GCM.open(box, using: contentKey)
        // Padding is a 0x02 delimiter (last record) followed by zeros.
        guard let end = padded.lastIndex(where: { $0 != 0 }), padded[end] == 2 else { throw Failure.malformed }
        return padded[padded.startIndex..<end]
    }
}

nonisolated struct PushMessage: Codable, Sendable {
    var title: String
    var message: String
    var direct_url: String?
    var image: String?
    var id: String?
    var type: String?
}

extension Data {
    nonisolated init?(base64URL text: String) {
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        self.init(base64Encoded: base)
    }
    nonisolated var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
