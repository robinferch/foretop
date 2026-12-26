import XCTest

@MainActor final class ConnectTests: FlowCase {
    private func fill(_ address: String, header: Bool) {
        launch(seeded: false)
        tap(app.buttons["Connect to Frigate"])
        type(address, into: app.textFields["address"])
        type(Self.value("LAB_USER"), into: app.textFields["username"])
        type(Self.value("LAB_PASSWORD"), into: app.secureTextFields["password"])
        guard header else { return }
        app.swipeUp()
        reveal(app.buttons["add-header"])
        // The first tap can land while the keyboard is still moving away.
        for _ in 0..<3 where !app.buttons["Custom Header"].waitForExistence(timeout: 2) { app.buttons["add-header"].tap() }
        tap(app.buttons["Custom Header"])
        type(Self.value("LAB_HEADER_NAME"), into: app.textFields["header-name"])
        type(Self.value("LAB_HEADER_VALUE"), into: app.secureTextFields["header-value"])
    }

    func testProxyHeaderThenLogin() {
        fill(Self.value("LAB_HEADER_URL"), header: true)
        tap(app.buttons["save"])
        wait(app.buttons["camera-driveway"], 20)
    }

    func testMissingHeaderIsExplained() {
        fill(Self.value("LAB_HEADER_URL"), header: false)
        tap(app.buttons["save"])
        app.swipeUp()
        XCTAssertTrue(wait(app.staticTexts["problem"]).label.contains("custom headers"))
    }

    func testOwnCertificateNeedsConsent() {
        fill("https://127.0.0.1:18971", header: false)
        tap(app.buttons["save"])
        tap(app.buttons["Trust This Certificate"])
        wait(app.buttons["camera-driveway"], 20)
    }
}
