import XCTest

/// In the simulator ARKit is unavailable, so the app shows its fallback screen; in UI-testing mode it
/// generates two demo takes, which these tests open and export.
final class CamTrackUITests: UITestCase {
    func testLibraryExportFlow() {
        let library = app.buttons["openLibrary"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["arUnsupported"].exists)
        XCTAssertFalse(app.buttons["recordButton"].isEnabled)
        snap("01-capture")

        library.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "takeRow-"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 120), "demo takes should appear in the library")
        snap("02-library")

        row.tap()
        let export = app.buttons["exportAE"]
        XCTAssertTrue(export.waitForExistence(timeout: 20))
        snap("03-detail")

        export.tap()
        let status = app.staticTexts["exportStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "label CONTAINS %@", "已生成"), evaluatedWith: status)
        waitForExpectations(timeout: 60)
        let scriptFile = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Demo_", "_AE.jsx"))
            .firstMatch
        XCTAssertTrue(scriptFile.waitForExistence(timeout: 10), "the file list should show the .jsx script")
        snap("04-exported")
    }

    func testSettingsOpen() {
        let settings = app.buttons["openSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 10))
        snap("01-settings")
    }
}
