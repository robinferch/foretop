import Foundation
import Network

/// Loopback HTTP server that lets AVPlayer play protected media.
///
/// AVPlayer has no supported way to send custom headers, present a client certificate or accept a
/// pinned self-signed certificate. It plays `http://127.0.0.1` instead, and this forwards each
/// request through the server's own `URLSession`. Only GET is supported, only on loopback, and
/// only below a random path that changes on every launch.
nonisolated final class MediaProxy: @unchecked Sendable {
    static let shared = MediaProxy()

    private let queue = DispatchQueue(label: "foretop.media-proxy")
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private var listener: NWListener?
    private var clients: [String: APIClient] = [:]
    private let port = Locked<UInt16>(0)

    func register(_ client: APIClient) {
        queue.sync { clients[client.profile.id.uuidString] = client }
    }

    /// Starts listening, or resumes after iOS reclaimed the socket in the background.
    func start() {
        queue.sync {
            if let listener, case .ready = listener.state { return }
            listener?.cancel()
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            // Reuse the old port so players that are already open keep working.
            let wanted = NWEndpoint.Port(rawValue: port.value) ?? .any
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: wanted)
            guard let listener = try? NWListener(using: parameters) else { return }
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { [port] state in
                switch state {
                case .ready:
                    port.value = listener.port?.rawValue ?? 0
                    ready.signal()
                case .failed, .cancelled: ready.signal()
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            // A separate queue, because this one is blocked until the port is known.
            listener.start(queue: DispatchQueue(label: "foretop.media-proxy.listener"))
            _ = ready.wait(timeout: .now() + 1)
            self.listener = listener
        }
    }

    func url(for client: APIClient, path: String) -> URL {
        let clean = path.hasPrefix("/") ? path : "/" + path
        return URL(string: "http://127.0.0.1:\(port.value)/\(token)/\(client.profile.id.uuidString)")!.appendingServerPath(clean)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
            guard let self else { return connection.cancel() }
            let buffer = buffer + (data ?? Data())
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if done || error != nil || buffer.count > 65_536 {
                connection.cancel()
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    private func handle(_ connection: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count >= 2, start[0] == "GET" || start[0] == "HEAD" else { return Self.fail(connection, 405) }
        let target = String(start[1])
        let parts = target.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 3, parts[0] == token, let client = clients[String(parts[1])],
              !parts[2].contains("..") else { return Self.fail(connection, 404) }

        var request = client.request(client.url(String(parts[2])))
        request.httpMethod = String(start[0])
        request.timeoutInterval = 60
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2, pair[0].lowercased() == "range" {
                request.setValue(pair[1].trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "Range")
            }
        }
        // The byte stream must reach the player unchanged, so don't let URLSession decompress it.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        Relay(connection: connection, client: client, request: request, queue: queue).start(retryLogin: true)
    }

    fileprivate static func fail(_ connection: NWConnection, _ status: Int) {
        connection.send(content: Data("HTTP/1.1 \(status) Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// Streams one upstream response into one local connection, pausing when the player is behind.
nonisolated private final class Relay: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let connection: NWConnection
    private let client: APIClient
    private let request: URLRequest
    private let queue: DispatchQueue
    private var task: URLSessionDataTask?
    private var pending = 0
    private var paused = false
    private var retryLogin = false
    private var discarded = false

    init(connection: NWConnection, client: APIClient, request: URLRequest, queue: DispatchQueue) {
        self.connection = connection
        self.client = client
        self.request = request
        self.queue = queue
    }

    func start(retryLogin: Bool) {
        self.retryLogin = retryLogin
        discarded = false
        let task = client.session.dataTask(with: request)
        task.delegate = self
        self.task = task
        connection.stateUpdateHandler = { [weak task] state in
            switch state {
            case .failed, .cancelled: task?.cancel()
            default: break
            }
        }
        task.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        if http.statusCode == 401, retryLogin, !client.profile.username.isEmpty {
            discarded = true
            completionHandler(.cancel)
            Task { [self] in
                do {
                    try await client.login()
                    queue.async { self.start(retryLogin: false) }
                } catch { MediaProxy.fail(connection, 401) }
            }
            return
        }
        var head = "HTTP/1.1 \(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode))\r\n"
        for name in ["Content-Type", "Content-Range", "Accept-Ranges", "Content-Length"] {
            if name == "Content-Length", http.value(forHTTPHeaderField: "Content-Encoding") != nil { continue }
            if let value = http.value(forHTTPHeaderField: name) { head += "\(name): \(value)\r\n" }
        }
        head += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        queue.async { [self] in
            pending += data.count
            if pending > 4 << 20, !paused { paused = true; dataTask.suspend() }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if error != nil { return dataTask.cancel() }
                pending -= data.count
                if paused, pending < 1 << 20 { paused = false; dataTask.resume() }
            })
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard !discarded else { return }
        queue.async { [self] in
            if error != nil, task.response == nil { return MediaProxy.fail(connection, 502) }
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in connection.cancel() })
        }
    }
}
