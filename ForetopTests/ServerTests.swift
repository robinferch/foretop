import Foundation
import Testing
@testable import Foretop

/// Runs against a real test server when the environment names one, see CONTRIBUTING.md.
private nonisolated enum Lab {
    static let values = ProcessInfo.processInfo.environment
    static var isAvailable: Bool { values["LAB_HEADER_URL"] != nil }

    static func client(_ name: String, user: String = "", password: String = "", header: Bool = false, certificate: Bool = false, pins: Set<String> = []) throws -> APIClient {
        let url = try #require(values[name].flatMap(URL.init))
        var secrets = ServerSecrets(password: password)
        if header { secrets.headers = [CustomHeader(name: values["LAB_HEADER_NAME"] ?? "", value: values["LAB_HEADER_VALUE"] ?? "")] }
        if certificate { secrets.certificate = try ClientIdentity.certificate(from: #require(values["LAB_P12"].flatMap { Data(base64Encoded: $0) }), password: values["LAB_P12_PASSWORD"] ?? "") }
        return APIClient(profile: ServerProfile(name: "Lab", url: url, username: user, pinnedCertificates: pins), secrets: secrets)
    }

    static func user(_ name: String, header: Bool = true, certificate: Bool = false, pins: Set<String> = []) throws -> APIClient {
        try client(name, user: values["LAB_USER"] ?? "", password: values["LAB_PASSWORD"] ?? "", header: header, certificate: certificate, pins: pins)
    }

    /// Accepts the test server's own certificate, like tapping "Trust" in the app.
    static func pin(_ name: String) async throws -> String {
        do {
            try await user(name, certificate: true).connect()
        } catch APIError.untrusted(let certificate) { return certificate.fingerprint }
        throw APIError.unexpected("The server should have used its own certificate.")
    }
}

@Suite(.enabled(if: Lab.isAvailable), .serialized) struct ServerTests {
    @Test func headersOpenTheProxyAndLoginOpensFrigate() async throws {
        let client = try Lab.user("LAB_HEADER_URL")
        #expect(try await client.connect().first?.isNumber == true)
        #expect(try await client.get("profile", as: JSONValue.self)["username"].string == Lab.values["LAB_USER"])
    }

    @Test func missingHeaderIsBlamedOnTheProxy() async throws {
        await #expect(throws: APIError.proxyBlocked(status: 403)) { try await Lab.user("LAB_HEADER_URL", header: false).connect() }
    }

    @Test func missingLoginIsAskedFor() async throws {
        await #expect(throws: APIError.loginRequired) { try await Lab.client("LAB_HEADER_URL", header: true).connect() }
    }

    @Test func wrongPasswordIsNamed() async throws {
        await #expect(throws: APIError.badCredentials) { try await Lab.client("LAB_HEADER_URL", user: "admin", password: "wrong", header: true).connect() }
    }

    @Test func certificateHeaderAndLoginWorkTogether() async throws {
        let client = try await Lab.user("LAB_MTLS_URL", certificate: true, pins: [Lab.pin("LAB_MTLS_URL")])
        #expect(try await client.connect().first?.isNumber == true)
        let socket = client.webSocket("ws")
        socket.resume()
        try await socket.send(.string(#"{"topic":"onConnect","payload":"","message":""}"#))
        _ = try await socket.receive()
        socket.cancel(with: .normalClosure, reason: nil)
    }

    @Test func missingCertificateIsNamed() async throws {
        let pin = try await Lab.pin("LAB_MTLS_URL")
        await #expect(throws: APIError.clientCertificateRequired) { try await Lab.user("LAB_MTLS_URL", pins: [pin]).connect() }
    }

    @Test func wrongCertificatePasswordIsRefused() throws {
        let data = try #require(Lab.values["LAB_P12"].flatMap { Data(base64Encoded: $0) })
        #expect(throws: (any Error).self) { try ClientIdentity.certificate(from: data, password: "nope") }
    }

    @Test func otherCertificateIsNotTrusted() async throws {
        do {
            try await Lab.user("LAB_MTLS_URL", certificate: true, pins: ["00"]).connect()
            Issue.record("An unknown server certificate was accepted")
        } catch APIError.untrusted {}
    }
}
