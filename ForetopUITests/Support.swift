import XCTest

/// Starts the app against a test server. See CONTRIBUTING.md for the environment these tests need.
@MainActor class FlowCase: XCTestCase {
    var app: XCUIApplication!
    private static let environment = ProcessInfo.processInfo.environment
    static var openURL: String? { environment["LAB_OPEN_URL"] }
    static func value(_ name: String) -> String { environment[name] ?? "" }

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipIf(Self.openURL == nil, "No test server")
    }

    func launch(seeded: Bool = true, _ extra: [String: String] = [:]) {
        app = XCUIApplication()
        let url = Self.openURL ?? ""
        app.launchEnvironment = ["SEED_SERVERS": seeded ? #"[{"profile":{"id":"11111111-2222-3333-4444-555555555555","name":"Home","url":"\#(url)","username":"","pinnedCertificates":[]},"secrets":{"password":"","headers":[]}}]"# : "[]"].merging(extra) { $1 }
        app.launch()
    }

    @discardableResult
    func wait(_ element: XCUIElement, _ seconds: Double = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), "\(element) didn't appear", file: file, line: line)
        return element
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) { wait(element, file: file, line: line).tap() }

    func type(_ text: String, into element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        tap(element, file: file, line: line)
        element.typeText(text)
    }

    /// Scrolls until the element can be tapped.
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 where !(element.exists && element.isHittable && element.frame.maxY < app.frame.maxY - 100) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, "\(element) wasn't found by scrolling", file: file, line: line)
    }

    /// Reads from the server directly, to check what the app really changed.
    func server(_ path: String) async throws -> Any {
        let url = try XCTUnwrap(URL(string: "\(Self.openURL ?? "")/api/\(path)"))
        return try await JSONSerialization.jsonObject(with: URLSession.shared.data(from: url).0, options: .fragmentsAllowed)
    }

    func config(_ path: String...) async throws -> Any? {
        var value: Any? = try await server("config")
        for key in path { value = (value as? [String: Any])?[key] }
        return value
    }

    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
