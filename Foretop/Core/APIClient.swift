import Foundation

nonisolated enum APIError: LocalizedError, Equatable {
    case unreachable(String)
    case untrusted(UntrustedCertificate)
    case clientCertificateRequired
    case clientCertificateRejected
    case proxyBlocked(status: Int)
    case loginRequired
    case badCredentials
    case rateLimited
    case forbidden
    case server(status: Int, message: String)
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let reason): reason
        case .untrusted(let certificate): String(localized: "\(certificate.host) uses a certificate your iPhone doesn't recognise.")
        case .clientCertificateRequired: String(localized: "This server asks for a client certificate. Add one to connect.")
        case .clientCertificateRejected: String(localized: "The server didn't accept your client certificate. Check that it's current and issued for this server.")
        case .proxyBlocked(let status): String(localized: "Something in front of Frigate blocked the request (\(status)). Check your custom headers.")
        case .loginRequired: String(localized: "Frigate needs a username and password.")
        case .badCredentials: String(localized: "Frigate didn't accept that username and password.")
        case .rateLimited: String(localized: "Too many sign-in attempts. Wait a minute, then try again.")
        case .forbidden: String(localized: "Your Frigate account isn't allowed to do this.")
        case .server(_, let message): message
        case .unexpected(let message): message
        }
    }
}

nonisolated enum HTTPMethod: String, Sendable { case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE" }

/// Talks to one Frigate server. Every request, socket and media stream goes through here so
/// that client certificate, custom headers and Frigate login are always applied together.
nonisolated final class APIClient: Sendable {
    let profile: ServerProfile
    let secrets: ServerSecrets
    let session: URLSession
    let trust: ServerTrustDelegate
    private let gate = LoginGate()
    private let base: Locked<URL>

    init(profile: ServerProfile, secrets: ServerSecrets) {
        self.profile = profile
        self.secrets = secrets
        trust = ServerTrustDelegate(profile: profile, secrets: secrets)
        base = Locked(profile.url)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 12
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "Foretop"]
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    var baseURL: URL { base.value }

    func url(_ path: String, _ query: [String: String?] = [:]) -> URL {
        baseURL.appendingServerPath(path, query: Self.items(query))
    }

    private static func items(_ query: [String: String?]) -> [URLQueryItem] {
        query.compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }.sorted { $0.name < $1.name }
    }

    func request(_ url: URL, method: HTTPMethod = .get) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        if method != .get { request.setValue("1", forHTTPHeaderField: "X-CSRF-TOKEN") }
        // Frigate's web server otherwise repeats answers for a few seconds, which hides a change just made.
        request.setValue("1", forHTTPHeaderField: "X-Cache-Bypass")
        request.apply(secrets.activeHeaders)
        return request
    }

    // MARK: Connecting

    /// Picks the reachable address and signs in. Returns the server version.
    @discardableResult
    func connect() async throws -> String {
        if let local = profile.localURL {
            if let version = try? await probe(local, timeout: 2.5) { return version }
        }
        return try await probe(profile.url, timeout: 15)
    }

    private func probe(_ candidate: URL, timeout: TimeInterval) async throws -> String {
        base.value = candidate
        var request = request(candidate.appendingServerPath("api/version"))
        request.timeoutInterval = timeout
        let data = try await perform(request)
        let version = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard version.count < 40, version.first?.isNumber == true else {
            throw APIError.unexpected(String(localized: "This address answers, but it isn't a Frigate server."))
        }
        return version
    }

    func login() async throws {
        guard !profile.username.isEmpty else { throw APIError.loginRequired }
        try await gate.run { [self] in
            var request = request(url("api/login"), method: .post)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["user": profile.username, "password": secrets.password])
            let (data, response) = try await send(request)
            switch response.statusCode {
            case 200: return
            case 429: throw APIError.rateLimited
            // A proxy in front of Frigate also answers 401, but not with Frigate's JSON.
            case let status where (status == 400 || status == 401) && (try? JSONValue.parse(data))?["message"].string != nil: throw APIError.badCredentials
            default: throw APIError.proxyBlocked(status: response.statusCode)
            }
        }
    }

    // MARK: Requests

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.unexpected(String(localized: "The server sent an invalid response.")) }
            return (data, http)
        } catch let error as URLError {
            throw describe(error)
        }
    }

    func describe(_ error: URLError) -> any Error {
        switch error.code {
        case .cancelled:
            if let certificate = trust.untrusted { return APIError.untrusted(certificate) }
            return CancellationError()
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            if let certificate = trust.untrusted { return APIError.untrusted(certificate) }
            return APIError.unreachable(String(localized: "The server's certificate isn't valid."))
        case .clientCertificateRequired:
            return trust.hasClientCertificate ? APIError.clientCertificateRejected : APIError.clientCertificateRequired
        case .clientCertificateRejected: return APIError.clientCertificateRejected
        case .secureConnectionFailed, .networkConnectionLost:
            // TLS 1.3 servers drop the connection after the handshake when the certificate is missing or wrong.
            if trust.clientCertificateRequested {
                return trust.hasClientCertificate ? APIError.clientCertificateRejected : APIError.clientCertificateRequired
            }
            return APIError.unreachable(error.code == .secureConnectionFailed
                ? String(localized: "A secure connection couldn't be made. Check whether the address should start with http or https.")
                : String(localized: "The connection was lost."))
        case .timedOut: return APIError.unreachable(String(localized: "The server took too long to answer."))
        case .cannotFindHost, .dnsLookupFailed: return APIError.unreachable(String(localized: "No server was found at this address."))
        case .cannotConnectToHost: return APIError.unreachable(String(localized: "Nothing answered at this address and port."))
        case .notConnectedToInternet: return APIError.unreachable(String(localized: "You're offline, or Foretop isn't allowed to use the local network."))
        default: return APIError.unreachable(error.localizedDescription)
        }
    }

    /// Runs a request, signing in once if Frigate asks for it.
    func perform(_ request: URLRequest) async throws -> Data {
        var (data, response) = try await send(request)
        if response.statusCode == 401, !profile.username.isEmpty {
            try await login()
            (data, response) = try await send(request)
        }
        return try validate(data, response)
    }

    private func validate(_ data: Data, _ response: HTTPURLResponse) throws -> Data {
        let isHTML = response.mimeType == "text/html"
        switch response.statusCode {
        case 200..<300:
            if isHTML { throw APIError.proxyBlocked(status: response.statusCode) }
            return data
        case 300..<400: throw APIError.proxyBlocked(status: response.statusCode)
        case 401: throw APIError.loginRequired
        case 403 where isHTML || (try? JSONValue.parse(data)) == nil: throw APIError.proxyBlocked(status: 403)
        case 403: throw APIError.forbidden
        case 502, 503, 504: throw APIError.server(status: response.statusCode, message: String(localized: "Frigate isn't responding. It may still be starting."))
        default:
            let body = try? JSONValue.parse(data)
            let message = body?["message"].string ?? body?["detail"].string ?? body?["detail"].array?.first?["msg"].string
            throw APIError.server(status: response.statusCode, message: message ?? String(localized: "Frigate returned an error (\(response.statusCode))."))
        }
    }

    func data(_ path: String, _ query: [String: String?] = [:]) async throws -> Data {
        try await perform(request(url(path, query)))
    }

    func get<T: Decodable & Sendable>(_ path: String, _ query: [String: String?] = [:], as type: T.Type = T.self) async throws -> T {
        let data = try await data("api/" + path, query)
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw APIError.unexpected(String(localized: "Frigate sent data this version of Foretop doesn't understand (\(path))."))
        }
    }

    @discardableResult
    func call(_ method: HTTPMethod, _ path: String, _ query: [String: String?] = [:], body: JSONValue? = nil, timeout: TimeInterval = 60) async throws -> JSONValue {
        var request = request(url("api/" + path, query), method: method)
        request.timeoutInterval = timeout
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data = try await perform(request)
        return (try? JSONValue.parse(data)) ?? .string(String(decoding: data, as: UTF8.self))
    }

    @discardableResult
    func upload(_ path: String, file: Data, filename: String, mimeType: String) async throws -> JSONValue {
        let boundary = "foretop-\(UUID().uuidString)"
        var request = request(url("api/" + path), method: .post)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mimeType)\r\n\r\n".utf8)
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return try JSONValue.parse(try await perform(request))
    }

    /// The raw editor sends YAML as plain text.
    func saveConfigFile(_ text: String, option: String) async throws {
        var request = request(url("api/config/save", ["save_option": option]), method: .post)
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(text.utf8)
        _ = try await perform(request)
    }

    /// Downloads to a temporary file named for sharing.
    func download(_ path: String, filename: String) async throws -> URL {
        var request = request(url(path))
        request.timeoutInterval = 300
        for attempt in 0..<2 {
            let (file, response): (URL, URLResponse)
            do { (file, response) = try await session.download(for: request) } catch let error as URLError { throw describe(error) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0, !profile.username.isEmpty {
                try await login()
                continue
            }
            guard status == 200, response.mimeType != "text/html" else {
                throw APIError.server(status: status, message: status == 404 ? String(localized: "This file isn't available any more.") : String(localized: "The download failed (\(status))."))
            }
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: filename.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "."))
            try FileManager.default.moveItem(at: file, to: target)
            return target
        }
        throw APIError.loginRequired
    }

    /// Reads a response line by line, for chat answers and log streaming.
    func lines(_ method: HTTPMethod, _ path: String, _ query: [String: String?] = [:], body: JSONValue? = nil) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = request(url("api/" + path, query), method: method)
                    request.timeoutInterval = 600
                    if let body {
                        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        request.httpBody = try JSONEncoder().encode(body)
                    }
                    var (bytes, response) = try await session.bytes(for: request)
                    if (response as? HTTPURLResponse)?.statusCode == 401, !profile.username.isEmpty {
                        try await login()
                        (bytes, response) = try await session.bytes(for: request)
                    }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        let parsed = JSONValue.parse(text)
                        throw APIError.server(status: status, message: parsed?["error"].string ?? parsed?["message"].string ?? String(localized: "Frigate returned an error (\(status))."))
                    }
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch let error as URLError {
                    continuation.finish(throwing: describe(error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Sockets

    func webSocket(_ path: String, _ query: [String: String?] = [:]) -> URLSessionWebSocketTask {
        let http = url(path, query)
        var parts = URLComponents(url: http, resolvingAgainstBaseURL: false)!
        parts.scheme = http.scheme == "https" ? "wss" : "ws"
        var request = URLRequest(url: parts.url!)
        request.apply(secrets.activeHeaders)
        // Cookies aren't matched to ws:// URLs reliably, so attach the session explicitly.
        let cookies = session.configuration.httpCookieStorage?.cookies(for: http) ?? []
        if !cookies.isEmpty {
            request.httpShouldHandleCookies = false
            let own = request.value(forHTTPHeaderField: "Cookie")
            let jar = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
            request.setValue([own, jar].compactMap(\.self).joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 16 << 20
        return task
    }
}

/// Collapses simultaneous sign-ins into one request.
private actor LoginGate {
    private var running: Task<Void, any Error>?
    private var lastSuccess: ContinuousClock.Instant?

    func run(_ work: @escaping @Sendable () async throws -> Void) async throws {
        if let running { return try await running.value }
        // A burst of 401s that raced the previous sign-in shouldn't sign in again.
        if let lastSuccess, lastSuccess.duration(to: .now) < .seconds(2) { return }
        let task = Task { try await work() }
        running = task
        defer { running = nil }
        try await task.value
        lastSuccess = .now
    }
}

nonisolated final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    func update<T>(_ change: (inout Value) -> T) -> T { lock.withLock { change(&stored) } }
}
