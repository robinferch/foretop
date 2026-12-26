import XCTest

@MainActor final class ManageTests: FlowCase {
    func testChangeAndSaveASetting() async throws {
        launch(["OPEN_ROUTE": "section:snapshots"])
        let toggle = wait(app.switches["enabled"].firstMatch)
        let before = try await config("snapshots", "enabled") as? Bool
        (toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle).tap()
        tap(app.buttons["save-settings"])
        wait(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Saved'")).firstMatch)
        let after = try await config("snapshots", "enabled") as? Bool
        XCTAssertEqual(after, before.map { !$0 })
        (toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle).tap()
        tap(app.buttons["save-settings"])
        try await Task.sleep(for: .seconds(3))
        let restored = try await config("snapshots", "enabled") as? Bool
        XCTAssertEqual(restored, before)
    }

    func testAddAndDeleteUser() async throws {
        launch(["OPEN_ROUTE": "users"])
        tap(app.buttons["Add User"])
        type("guest", into: app.textFields["Username"])
        type("GuestPass123!", into: app.secureTextFields["Password"])
        type("GuestPass123!", into: app.secureTextFields["Password again"])
        shot("new-user")
        tap(app.buttons["Add"])
        wait(app.staticTexts["guest"])
        tap(app.buttons["Options for guest"])
        tap(app.buttons["Delete"])
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["guest"].waitForNonExistence(timeout: 8))
        let names = (try await server("users") as? [[String: Any]])?.compactMap { $0["username"] as? String }
        XCTAssertEqual(names?.contains("guest"), false)
    }

    func testDrawZone() async throws {
        launch(["OPEN_ROUTE": "masks:street"])
        tap(app.buttons["add-Zones"])
        shot("zone")
        type("Kerb", into: app.textFields["Name"])
        tap(app.buttons["Save"])
        let row = wait(app.buttons["Kerb"])
        let zones = try await config("cameras", "street", "zones") as? [String: Any]
        XCTAssertNotNil(zones?["kerb"])
        row.swipeLeft()
        tap(app.buttons["Delete"])
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Kerb"].waitForNonExistence(timeout: 8))
    }

    func testAddTrigger() async throws {
        launch(["OPEN_ROUTE": "triggers"])
        tap(app.buttons["add-trigger-driveway"])
        type("Ladder", into: app.textFields["Name"])
        // By picture: Frigate 0.18.4 can't create triggers from a description.
        tap(app.buttons["A picture"])
        tap(app.buttons["Choose Object"])
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pick-'")).firstMatch)
        shot("trigger")
        tap(app.buttons["Save"])
        let row = wait(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Ladder'")).firstMatch, 30)
        let triggers = try await config("cameras", "driveway", "semantic_search", "triggers") as? [String: Any]
        XCTAssertNotNil(triggers?["ladder"])
        row.swipeLeft()
        tap(app.buttons["Delete"])
        XCTAssertTrue(row.waitForNonExistence(timeout: 15))
    }

    func testAddCameraByAddress() async throws {
        launch(["OPEN_ROUTE": "cameraManagement"])
        tap(app.buttons["Add Camera"])
        type("Back Door", into: app.textFields["Camera name"])
        tap(app.descendants(matching: .any)["Use a known address"].firstMatch)
        tap(app.buttons["Brand, Dahua, Amcrest"].exists ? app.buttons["Brand, Dahua, Amcrest"] : app.buttons.containing(NSPredicate(format: "label CONTAINS 'Brand'")).firstMatch)
        tap(app.buttons["Other"])
        type("rtsp://cams:8554/entrance", into: app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'rtsp'")).firstMatch)
        tap(app.buttons["Next"])
        wait(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '×'")).firstMatch, 30)
        shot("wizard")
        tap(app.buttons["Save"])
        wait(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Back Door'")).firstMatch, 20)
        let roles = try await config("cameras", "back_door", "ffmpeg", "inputs") as? [[String: Any]]
        XCTAssertEqual(Set(roles?.first?["roles"] as? [String] ?? []), ["detect", "record"])
        tap(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Back Door'")).firstMatch)
        // Deleting a camera that is following an object must not stop the server's detection.
        for _ in 0..<30 {
            if let open = try await server("events?camera=back_door&in_progress=1") as? [Any], !open.isEmpty { break }
            try await Task.sleep(for: .seconds(1))
        }
        reveal(app.buttons["Delete Camera"])
        app.buttons["Delete Camera"].tap()
        type("back_door", into: app.textFields["back_door"])
        tap(app.buttons["Delete"])
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Back Door'")).firstMatch.waitForNonExistence(timeout: 30))
        let deleted = Date.now.timeIntervalSince1970
        var isDetecting = false
        for _ in 0..<60 where !isDetecting {
            try await Task.sleep(for: .seconds(1))
            isDetecting = (try await server("events?after=\(deleted)&limit=1") as? [Any])?.isEmpty == false
        }
        XCTAssertTrue(isDetecting)
    }
}
