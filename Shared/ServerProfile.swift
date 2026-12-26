import Foundation

/// A header sent with every request, before Frigate's own authentication sees it.
nonisolated struct CustomHeader: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var value: String

    var isValid: Bool {
        !name.isEmpty
            && name.unicodeScalars.allSatisfy { Self.tokenCharacters.contains($0) }
            && !value.contains(where: \.isNewline)
    }

    /// RFC 9110 `token` characters.
    private static let tokenCharacters = CharacterSet(
        charactersIn: "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
}

/// PKCS#12 bundle used for mutual TLS.
nonisolated struct ClientCertificate: Codable, Hashable, Sendable {
    var data: Data
    var password: String
    var commonName: String
    var expires: Date?
}

/// Everything secret about a server. Only ever stored in the Keychain.
nonisolated struct ServerSecrets: Codable, Hashable, Sendable {
    var password = ""
    var headers: [CustomHeader] = []
    var certificate: ClientCertificate?
    var push: PushKeys?

    var activeHeaders: [CustomHeader] { headers.filter(\.isValid) }
}

/// Key pair for the encrypted Web Push messages Frigate sends to this device.
nonisolated struct PushKeys: Codable, Hashable, Sendable {
    var privateKey: Data
    var authSecret: Data
}

nonisolated struct ServerProfile: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var url: URL
    /// Optional address tried first, for example a LAN address.
    var localURL: URL?
    var username: String = ""
    /// SHA-256 of a self-signed certificate the user explicitly trusted.
    var pinnedCertificates: Set<String> = []

    /// Turns what people actually type ("192.168.1.5:8971") into a base URL.
    static func normalizedURL(from input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = (text.contains(":5000") ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.url
    }
}

extension URL {
    /// Joins a server-relative path while keeping any sub-path the server lives under.
    nonisolated func appendingServerPath(_ path: String, query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents(url: self, resolvingAgainstBaseURL: false)!
        let base = parts.percentEncodedPath.hasSuffix("/") ? String(parts.percentEncodedPath.dropLast()) : parts.percentEncodedPath
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let pieces = trimmed.split(separator: "?", maxSplits: 1)
        var allowed = CharacterSet.urlPathAllowed
        allowed.insert(charactersIn: "%")
        allowed.remove(charactersIn: ";")
        parts.percentEncodedPath = base + "/" + (String(pieces.first ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        if !query.isEmpty {
            parts.queryItems = query
            // "+" is legal in a query but servers read it as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        } else if pieces.count == 2 {
            parts.percentEncodedQuery = String(pieces[1])
        }
        return parts.url!
    }
}
