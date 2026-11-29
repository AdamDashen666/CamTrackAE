import XCTest

/// In the simulator ARKit is unavailable, so the capture screen shows a simulated room (recording disabled);
/// in UI-testing mode the app also generates two demo takes, which the library tests open and export.
/// Waits are generous (20 s): on a busy CI runner one read of the UI can take several seconds,
/// although the app itself updates at once (checked in the screen recordings). A wait returns as soon as it holds.
final class CamTrackUITests: UITestCase {
    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testCaptureScreenPortrait() {
        XCUIDevice.shared.orientation = .portrait
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["arUnsupported"].exists)
        XCTAssertFalse(app.buttons["recordButton"].isEnabled)
        XCTAssertTrue(app.staticTexts["aimText"].exists, "the reticle says what it points at")
        snap("01-capture")

        let count = app.staticTexts["markerCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        let before = Int(count.label) ?? 0
        app.buttons["addMarker"].tap()
        expectation(for: NSPredicate(format: "label == %@", "\(before + 1)"), evaluatedWith: count)
        waitForExpectations(timeout: 20)
        app.buttons["undoMarker"].tap()
        expectation(for: NSPredicate(format: "label == %@", "\(before)"), evaluatedWith: count)
        waitForExpectations(timeout: 20)

        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.buttons["panelDone"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["fps-30"].exists)
        snap("02-panel")
        app.buttons["panelDone"].tap()

        app.buttons["mode3D"].tap()
        let scan = app.buttons["scanButton"]
        XCTAssertTrue(scan.waitForExistence(timeout: 20), "in the 3D view the big button scans")
        sleep(1)
        snap("03-3d-follow")
        app.buttons["preset-orbit"].tap()
        sleep(1)
        snap("04-3d-orbit")
        app.buttons["preset-top"].tap()
        sleep(1)
        snap("05-3d-top")
        app.buttons["preset-follow"].tap()

        scan.tap()
        sleep(3)
        snap("06-scanning")
        scan.tap()
        let back = app.buttons["scanBack"]
        XCTAssertTrue(back.waitForExistence(timeout: 20))
        app.buttons["preset-orbit"].tap()
        sleep(1)
        snap("07-scanned")
        back.tap()
        XCTAssertTrue(app.buttons["recordButton"].waitForExistence(timeout: 20))
        sleep(1)
        snap("08-after-scan")
    }

    func testCaptureScreenLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        sleep(1)
        snap("01-landscape")
        app.buttons["mode3D"].tap()
        XCTAssertTrue(app.buttons["scanButton"].waitForExistence(timeout: 20))
        sleep(1)
        snap("02-landscape-3d")
        app.buttons["preset-orbit"].tap()
        sleep(1)
        snap("03-landscape-orbit")
        app.buttons["mode3D"].tap()
        XCTAssertTrue(app.buttons["recordButton"].waitForExistence(timeout: 20))
        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.buttons["panelDone"].waitForExistence(timeout: 20))
        sleep(1)
        snap("04-landscape-panel")
        app.buttons["panelDone"].tap()
    }

    /// A stopped AR session (the app fakes one in the simulator): the card says why, shows the codes and retries.
    func testSessionFailureShowsRetry() {
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app.launchEnvironment["SIMULATE_SESSION_FAILURE"] = "1"
        app.launch()
        let retry = app.buttons["retrySession"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20), "a stopped session offers a retry")
        let codes = app.staticTexts["sessionFailureCodes"]
        XCTAssertTrue(codes.exists)
        XCTAssertEqual(codes.label, "ARKit 102 · AVFoundation -11819")
        XCTAssertEqual(app.staticTexts["trackingState"].label, "相机停止")
        snap("01-session-failure")
        retry.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: retry)
        waitForExpectations(timeout: 20)
        XCTAssertEqual(app.staticTexts["trackingState"].label, "跟踪稳定")
        snap("02-after-retry")
    }

    func testLibraryExportFlow() {
        XCUIDevice.shared.orientation = .portrait
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        library.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "takeRow-"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 120), "demo takes should appear in the library")
        snap("01-library")

        row.tap()
        let send = app.buttons["sendToComputer"]
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        snap("02-detail")

        app.buttons["hero-3d"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["heroLegend"].waitForExistence(timeout: 20), "the 3D replay should open")
        let scrubber = app.descendants(matching: .any)["scrubber"]
        XCTAssertTrue(scrubber.waitForExistence(timeout: 20), "the tracking ribbon should be on the detail page")
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        sleep(2)
        snap("03-detail-3d")

        let ppm = app.buttons["ppm-1000"]
        XCTAssertTrue(ppm.waitForExistence(timeout: 20))
        app.swipeUp()
        ppm.tap()
        let status = app.staticTexts["exportStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        expectation(for: NSPredicate(format: "label CONTAINS %@", "重新生成"), evaluatedWith: status)
        waitForExpectations(timeout: 60)
        app.swipeUp()
        let scriptFile = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Demo_", "_AE.jsx"))
            .firstMatch
        XCTAssertTrue(scriptFile.waitForExistence(timeout: 20), "the file list should show the .jsx script")
        snap("04-exported")
        app.buttons["ppm-100"].tap()
    }
}
