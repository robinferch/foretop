import XCTest

/// Runs Apple's accessibility audit on the main screens. Needs the demo server in `STORE_URL`.
@MainActor final class AccessibilityTests: XCTestCase {
    func testAudit() async throws {
        let server = ProcessInfo.processInfo.environment["STORE_URL"] ?? ""
        try XCTSkipIf(server.isEmpty, "Needs the demo server")
        continueAfterFailure = true
        let screens: [(String, [String: String])] = [
            ("live", [:]), ("camera", ["OPEN_LINK": "/#path"]), ("review", ["OPEN_LINK": "/review"]), ("explore", ["OPEN_LINK": "/explore"]), ("exports", ["OPEN_LINK": "/export"]),
            ("settings", ["OPEN_ROUTE": "settings"]), ("section", ["OPEN_ROUTE": "cameraSection:path:detect"]), ("masks", ["OPEN_ROUTE": "masks:path"]),
            ("notifications", ["OPEN_ROUTE": "notifications"]), ("system", ["OPEN_ROUTE": "system"]), ("app", ["OPEN_ROUTE": "app"]), ("about", ["OPEN_ROUTE": "about"]),
        ]
        for (name, environment) in screens {
            let app = XCUIApplication()
            app.launchEnvironment = ["SEED_SERVERS": #"[{"profile":{"id":"11111111-2222-3333-4444-555555555555","name":"Home","url":"\#(server)","username":"reviewer","pinnedCertificates":[]},"secrets":{"password":"demo","headers":[]}}]"#].merging(environment) { $1 }
            app.launch()
            try await Task.sleep(for: .seconds(5))
            // Contrast can't be judged on top of video. Text sizes report the system's own fields and lists, so check those by eye.
            try app.performAccessibilityAudit(for: [.elementDetection, .hitRegion, .sufficientElementDescription, .trait]) { issue in
                guard issue.element != nil else { return true }
                print("AUDIT \(name) | \(issue.compactDescription) | \(issue.element?.elementType.rawValue ?? 0) \(issue.element?.identifier ?? "") \(issue.element?.label ?? "") \(issue.element?.frame ?? .zero)")
                return false
            }
        }
    }
}
