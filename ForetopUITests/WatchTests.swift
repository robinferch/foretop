import XCTest

@MainActor final class WatchTests: FlowCase {
    func testLiveVideoAndCameraControls() async throws {
        launch(["OPEN_LINK": "/#driveway"])
        tap(app.buttons["Turn Sound On"])
        wait(app.buttons["Turn Sound Off"])
        let detect = app.switches["Object detection"]
        reveal(detect)
        XCTAssertEqual(detect.value as? String, "1")
        detect.switches.firstMatch.tap()
        expect(detect, "0")
        detect.switches.firstMatch.tap()
        expect(detect, "1")
    }

    private func expect(_ element: XCUIElement, _ value: String) {
        expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
        waitForExpectations(timeout: 8)
    }

    func testReviewPlaysAndMarks() async throws {
        launch(["OPEN_LINK": "/review"])
        tap(app.descendants(matching: .any)["review-item"].firstMatch)
        let clock = wait(app.staticTexts["clock"])
        let button = wait(app.buttons["play-pause"])
        if button.label == "Play" { button.tap() }
        let before = clock.label
        try await Task.sleep(for: .seconds(4))
        XCTAssertNotEqual(clock.label, before, "The recording doesn't play")
        shot("recording")
    }

    func testExportRecording() async throws {
        launch(["OPEN_LINK": "/export"])
        let before = (try await server("exports") as? [Any])?.count ?? 0
        tap(app.buttons["Add"].exists ? app.buttons["Add"] : app.buttons["New"])
        tap(app.buttons["New Export"])
        shot("export-sheet")
        tap(app.buttons["Export"].firstMatch)
        for _ in 0..<30 {
            try await Task.sleep(for: .seconds(1))
            if let items = try await server("exports") as? [[String: Any]], items.count > before, items.allSatisfy({ $0["in_progress"] as? Bool == false }) { break }
        }
        let after = (try await server("exports") as? [Any])?.count ?? 0
        XCTAssertEqual(after, before + 1)
        shot("exports")
    }

    func testObjectNameAndFavourite() async throws {
        // Frigate keeps rewriting objects that are still in view, so take one that has left.
        let finished = try await server("events?limit=50&in_progress=0&has_snapshot=1") as? [[String: Any]]
        let untouched = finished?.first { $0["retain_indefinitely"] as? Bool != true && !($0["sub_label"] is String) }
        let id = try XCTUnwrap(untouched?["id"] as? String)
        launch(["OPEN_LINK": "/explore?event_id=\(id)"])
        tap(app.buttons["Name"])
        shot("name-sheet")
        let field = wait(app.textFields.firstMatch)
        field.tap()
        field.typeText("Tester")
        tap(app.buttons["Save"])
        wait(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Tester'")).firstMatch)
        tap(app.buttons["Add to Favourites"])
        wait(app.buttons["Remove from Favourites"])
        shot("object")
        // Frigate answers before it has stored the name.
        var named: [String: Any]?
        for _ in 0..<10 {
            named = try await server("events/\(id)") as? [String: Any]
            if named?["sub_label"] is String { break }
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(named?["sub_label"] as? String, "Tester")
        XCTAssertEqual(named?["retain_indefinitely"] as? Bool, true)
    }
}
