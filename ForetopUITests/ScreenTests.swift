import XCTest

/// Full screen, Birdseye and its switch, and search. Needs the demo server in `STORE_URL`.
@MainActor final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private func launch(_ environment: [String: String] = [:], arguments: [String] = []) throws {
        let server = ProcessInfo.processInfo.environment["STORE_URL"] ?? ""
        try XCTSkipIf(server.isEmpty, "Needs the demo server")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + arguments
        app.launchEnvironment = ["SEED_SERVERS": #"[{"profile":{"id":"11111111-2222-3333-4444-555555555555","name":"Home","url":"\#(server)","username":"reviewer","pinnedCertificates":[]},"secrets":{"password":"demo","headers":[]}}]"#].merging(environment) { $1 }
        app.launch()
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    /// Keeps a picture and says how bright the middle of the screen is, from 0 to 255.
    @discardableResult private func shot(_ name: String) throws -> Double {
        let screenshot = XCUIScreen.main.screenshot(), attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(screenshot.image.cgImage), side = min(image.width, image.height) / 3
        let middle = try XCTUnwrap(image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)))
        var pixels = [UInt8](repeating: 0, count: 64)
        let context = CGContext(data: &pixels, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        context?.interpolationQuality = .medium
        context?.draw(middle, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        return pixels.reduce(0) { $0 + Double($1) } / 64
    }

    private var isWide: Bool { app.frame.width > app.frame.height }

    func testCamera() async throws {
        try launch(["OPEN_LINK": "/#path"])
        let enter = app.buttons["Full Screen"], leave = app.buttons["Exit Full Screen"]
        XCTAssertTrue(enter.waitForExistence(timeout: 20))
        await pause(2)
        try shot("before")

        enter.tap()
        XCTAssertTrue(leave.waitForExistence(timeout: 3))
        await pause(1.5)
        XCTAssertGreaterThan(try shot("full"), 30, "The picture is black")
        XCTAssertEqual(isWide, isPhone, "A phone turns to landscape, an iPad stays as it is")
        XCTAssertFalse(app.buttons["ToggleSidebar"].exists)

        await pause(4)
        XCTAssertFalse(leave.isHittable, "The controls hide on their own")
        try shot("hidden")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        await pause(1)
        leave.tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 3))
        await pause(1.5)
        XCTAssertFalse(isWide)
        try shot("exited")

        // Turning a phone opens full screen by itself, and there's a way back from there too.
        if !isPhone { enter.tap() }
        XCUIDevice.shared.orientation = .landscapeLeft
        await pause(2)
        XCTAssertGreaterThan(try shot("landscape"), 30, "The picture is black")
        XCTAssertFalse(app.buttons["ToggleSidebar"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        await pause(1)
        if !leave.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        leave.tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["history"].isHittable)
        XCUIDevice.shared.orientation = .portrait
        await pause(1.5)
        try shot("back")
    }

    func testBirdseye() async throws {
        try launch(arguments: ["-live.birdseye", "YES"])
        let tile = app.buttons["Birdseye, all cameras in one view"]
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        tile.tap()
        XCTAssertTrue(app.buttons["Full Screen"].waitForExistence(timeout: 5))
        await pause(3)
        try shot("birdseye")
        app.buttons["Full Screen"].tap()
        await pause(2)
        XCTAssertGreaterThan(try shot("birdseyefull"), 15, "The picture is black")
        app.buttons["Exit Full Screen"].tap()
        XCTAssertTrue(app.buttons["Full Screen"].waitForExistence(timeout: 3))

        try launch(["OPEN_ROUTE": "app"])
        let toggle = app.switches["Show Birdseye"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        try shot("setting")
        if toggle.value as? String == "1" { toggle.switches.firstMatch.tap() }
        XCTAssertEqual(toggle.value as? String, "0")
        try launch()
        XCTAssertTrue(app.descendants(matching: .any)["camera-path"].waitForExistence(timeout: 20))
        await pause(1)
        XCTAssertFalse(tile.exists)
        app.buttons["Dashboard Options"].tap()
        await pause(1)
        try shot("options")
        app.buttons["Birdseye"].tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
    }

    func testSearch() async throws {
        try launch(["OPEN_LINK": "/explore"])
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 20) { app.navigationBars.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("courier with a parcel\n")
        await pause(4)
        try shot("search")
        XCTAssertFalse(app.staticTexts["Cat"].exists, "Only couriers match")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Person'")).firstMatch.exists)
    }
}
