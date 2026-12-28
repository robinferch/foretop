import XCTest

/// Takes the pictures and plays the tour for the App Store. Needs the demo server: see Marketing/AppStore/README.md.
@MainActor final class StoreTests: XCTestCase {
    private var app: XCUIApplication!
    private var isSidebarHidden = false
    private var isGerman: Bool { Self.value("STORE_LANGUAGE") == "de" }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private static func value(_ name: String) -> String { ProcessInfo.processInfo.environment[name] ?? "" }

    override func setUp() async throws {
        continueAfterFailure = true
        try XCTSkipIf(Self.value("STORE_URL").isEmpty, "Only for App Store pictures")
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
    }

    private func launch(_ extra: [String: String] = [:], url: String? = nil, secrets: String = "") {
        app = XCUIApplication()
        app.launchArguments = isGerman ? ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] : ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = [
            "TZ": Self.value("STORE_TIMEZONE"),
            "SEED_SERVERS": #"[{"profile":{"id":"11111111-2222-3333-4444-555555555555","name":"\#(isGerman ? "Zuhause" : "Home")","url":"\#(url ?? Self.value("STORE_URL"))","username":"reviewer","pinnedCertificates":[]},"secrets":{"password":"demo"\#(secrets.contains("headers") ? secrets : #","headers":[]"# + secrets)}}]"#,
        ].merging(extra) { $1 }
        app.launch()
        // The cameras get more room without the sidebar. It stays hidden once it is.
        guard isPad, !isSidebarHidden else { return }
        let sidebar = app.buttons["ToggleSidebar"].firstMatch
        if sidebar.waitForExistence(timeout: 6) { sidebar.tap() }
        isSidebarHidden = true
    }

    /// Lets visitors appear on cameras. Returns their object IDs.
    @discardableResult
    private func stage(_ visits: String) async throws -> [String] {
        let url = try XCTUnwrap(URL(string: "\(Self.value("STORE_URL"))/stage?\(visits)"))
        return try JSONDecoder().decode([String].self, from: await URLSession.shared.data(from: url).0)
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPictures() async throws {
        try await stage("clear&path=-1500&door=-1483&gate=-1420&garden=-300")
        launch()
        await pause(7)
        try await stage("path=0&garden=1")
        await pause(6)
        shot("live")

        launch(["OPEN_LINK": "/#path"])
        let full = app.buttons[isGerman ? "Vollbild" : "Full Screen"]
        XCTAssertTrue(full.waitForExistence(timeout: 15))
        await pause(3)
        try await stage("path=0")
        await pause(5)
        shot("camera")

        // The next courier comes once this one has left.
        await pause(8)
        try await stage("path=0")
        await pause(2)
        full.tap()
        await pause(2.5)
        shot("full")
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait

        launch(["OPEN_LINK": "/review"])
        await pause(6)
        shot("review")

        let doors = try await stage("door=-600"), door = try XCTUnwrap(doors.last)
        let start = try XCTUnwrap(Double(door.split(separator: "-")[0]))
        launch(["OPEN_LINK": "/review?timestamp=door_\(start + 3.8)"])
        let play = app.buttons["play-pause"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        await pause(2.5)
        play.tap()
        await pause(2)
        shot("recording")

        let cats = try await stage("garden=-4000"), cat = try XCTUnwrap(cats.last)
        launch(["OPEN_LINK": "/explore?event_id=\(cat)"])
        await pause(5)
        shot("object")

        launch(["OPEN_LINK": "/explore"])
        await pause(4)
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText(isGerman ? "Kurier mit Paket\n" : "courier with a parcel\n")
            await pause(4)
        }
        shot("search")

        launch(["OPEN_ROUTE": "masks:path"])
        await pause(5)
        shot("zones")

        launch(["OPEN_ROUTE": "settings"])
        await pause(4)
        shot("settings")
    }

    /// The connection form, with a header and a certificate in front of the sign-in.
    func testProxy() async throws {
        let headers = #","headers":[{"id":"21111111-2222-3333-4444-555555555555","name":"CF-Access-Client-Id","value":"0123456789abcdef"},{"id":"31111111-2222-3333-4444-555555555555","name":"CF-Access-Client-Secret","value":"0123456789abcdef0123"}],"certificate":{"data":"AA==","password":"","commonName":"\#(isGerman ? "Mias iPhone" : "Mia’s iPhone")","expires":870000000}"#
        launch(url: "https://frigate.example.com", secrets: headers)
        let edit = app.buttons[isGerman ? "Server bearbeiten" : "Edit Server"]
        XCTAssertTrue(edit.waitForExistence(timeout: 30))
        edit.tap()
        XCTAssertTrue(app.textFields["address"].waitForExistence(timeout: 5))
        await pause(1.5)
        shot("server")
        app.swipeUp(velocity: .slow)
        await pause(1.5)
        shot("proxy")
    }

    /// The tour in the videos. A screen recording runs meanwhile; the marks in the log say where to cut.
    func testTour() async throws {
        let visits = try await stage("clear&path=-1500&door=-1483&gate=-1420&garden=-300")
        launch()
        await pause(6)
        try await stage("path=0&garden=1")
        mark("live")
        await pause(9)

        let tile = app.descendants(matching: .any)["camera-path"].firstMatch
        try await stage("path=1")
        await pause(1)
        mark("camera")
        tile.tap()
        await pause(8)

        launch(["OPEN_LINK": "/review"])
        await pause(4)
        mark("review")
        await pause(1.5)
        app.descendants(matching: .any)["review-item"].firstMatch.tap()
        await pause(8)

        // Opens a few minutes after the courier left and scrubs back to them.
        let door = try XCTUnwrap(visits.first { $0.hasSuffix("door") }), start = try XCTUnwrap(Double(door.split(separator: "-")[0]))
        launch(["OPEN_LINK": "/review?timestamp=door_\(start + (isPad ? 384 : 390))"])
        XCTAssertTrue(app.buttons["play-pause"].waitForExistence(timeout: 15))
        await pause(4)
        mark("scrub")
        let rail = app.descendants(matching: .any)["timeline"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        rail.press(forDuration: 0.05, thenDragTo: rail.withOffset(CGVector(dx: 0, dy: 130)), withVelocity: 60, thenHoldForDuration: 0.3)
        await pause(8)

        launch(["OPEN_LINK": "/explore"])
        await pause(4)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        mark("search")
        field.tap()
        field.typeText(isGerman ? "Kurier mit Paket\n" : "courier with a parcel\n")
        await pause(isPad ? 12 : 6)
        mark("end")
    }

    /// Both devices watch the same visit, for the header video. The visit is staged from outside.
    func testHeader() async throws {
        launch(isPad ? [:] : ["OPEN_LINK": "/#path"])
        await pause(4)
        await pause(1)
        mark("ready")
        await pause(40)
    }

    private func mark(_ name: String) { print("MARK \(name) \(Date.now.timeIntervalSince1970)") }
}
