import CryptoKit
import Foundation
import Security

nonisolated enum ClientIdentity {
    enum ImportError: LocalizedError {
        case wrongPassword, unreadable

        var errorDescription: String? {
            switch self {
            case .wrongPassword: String(localized: "That password doesn't open this certificate.")
            case .unreadable: String(localized: "This file isn't a certificate bundle Foretop can read. Export it as .p12 or .pfx, including the private key.")
            }
        }
    }

    /// Opens a PKCS#12 bundle in memory. Nothing is added to the system keychain.
    static func open(_ data: Data, password: String) throws -> (identity: SecIdentity, chain: [SecCertificate]) {
        let options: [CFString: Any] = [
            kSecImportExportPassphrase: password,
            kSecImportToMemoryOnly: true,
        ]
        var items: CFArray?
        switch SecPKCS12Import(data as CFData, options as CFDictionary, &items) {
        case errSecSuccess: break
        case errSecAuthFailed, errSecPkcs12VerifyFailure: throw ImportError.wrongPassword
        default: throw ImportError.unreadable
        }
        guard let first = (items as? [[String: Any]])?.first,
              let value = first[kSecImportItemIdentity as String] else { throw ImportError.unreadable }
        let identity = value as! SecIdentity
        return (identity, first[kSecImportItemCertChain as String] as? [SecCertificate] ?? [])
    }

    static func certificate(from data: Data, password: String) throws -> ClientCertificate {
        let (identity, _) = try open(data, password: password)
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        guard let certificate else { throw ImportError.unreadable }
        return ClientCertificate(
            data: data, password: password,
            commonName: SecCertificateCopySubjectSummary(certificate) as String? ?? String(localized: "Client certificate"),
            expires: SecCertificateCopyNotValidAfterDate(certificate) as Date?)
    }
}

/// Describes a server certificate the system doesn't trust, so the user can decide.
nonisolated struct UntrustedCertificate: Hashable, Sendable {
    var host: String
    var summary: String
    var fingerprint: String

    var displayFingerprint: String {
        stride(from: 0, to: fingerprint.count, by: 2).map { offset in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: offset)
            return String(fingerprint[start..<fingerprint.index(start, offsetBy: 2)])
        }.joined(separator: ":")
    }
}

/// Answers TLS challenges for one server: presents the client certificate, checks pins,
/// and keeps secrets from following a redirect to another host.
nonisolated final class ServerTrustDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let pins: Set<String>
    private let hosts: Set<String>
    private let credential: URLCredential?
    private var _untrusted: UntrustedCertificate?
    private var _clientCertificateRequested = false

    init(profile: ServerProfile, secrets: ServerSecrets) {
        pins = profile.pinnedCertificates
        hosts = Set([profile.url.host(), profile.localURL?.host()].compactMap { $0?.lowercased() })
        credential = secrets.certificate.flatMap { stored in
            guard let (identity, chain) = try? ClientIdentity.open(stored.data, password: stored.password) else { return nil }
            // CFNetwork reads past the end of an empty list, so leave it out when there are no intermediates.
            let intermediates = Array(chain.dropFirst())
            return URLCredential(identity: identity, certificates: intermediates.isEmpty ? nil : intermediates, persistence: .forSession)
        }
    }

    /// The last certificate that was rejected, for the "trust this server?" prompt.
    var untrusted: UntrustedCertificate? { lock.withLock { _untrusted } }
    var clientCertificateRequested: Bool { lock.withLock { _clientCertificateRequested } }
    var hasClientCertificate: Bool { credential != nil }

    private func answer(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard hosts.contains(space.host.lowercased()) else { return (.performDefaultHandling, nil) }
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            lock.withLock { _clientCertificateRequested = true }
            return credential.map { (.useCredential, $0) } ?? (.performDefaultHandling, nil)
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
            if SecTrustEvaluateWithError(trust, nil) { return (.useCredential, URLCredential(trust: trust)) }
            guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
                return (.cancelAuthenticationChallenge, nil)
            }
            let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02X", $0) }.joined()
            if pins.contains(fingerprint) { return (.useCredential, URLCredential(trust: trust)) }
            lock.withLock {
                _untrusted = UntrustedCertificate(
                    host: space.host,
                    summary: SecCertificateCopySubjectSummary(leaf) as String? ?? space.host,
                    fingerprint: fingerprint)
            }
            return (.cancelAuthenticationChallenge, nil)
        default:
            return (.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        answer(challenge)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        answer(challenge)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Not the async version of this method: Swift 6.4 crashes while compiling it.
        completionHandler(redirect(task, to: request))
    }

    private func redirect(_ task: URLSessionTask, to request: URLRequest) -> URLRequest? {
        guard let from = task.originalRequest?.url, let to = request.url else { return nil }
        // Following to another host would leak headers, and is almost always an SSO login page.
        guard from.host()?.lowercased() == to.host()?.lowercased(),
              !(from.scheme == "https" && to.scheme == "http") else { return nil }
        var next = request
        for (name, value) in task.originalRequest?.allHTTPHeaderFields ?? [:] where next.value(forHTTPHeaderField: name) == nil {
            next.setValue(value, forHTTPHeaderField: name)
        }
        return next
    }
}

extension URLRequest {
    nonisolated mutating func apply(_ headers: [CustomHeader]) {
        for header in headers { setValue(header.value, forHTTPHeaderField: header.name) }
    }
}
