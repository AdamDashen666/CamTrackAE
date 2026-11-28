import XCTest
@testable import CamTrackAE

final class InfoPlistTests: XCTestCase {
    func testFileSharingAndPermissionTextsArePresent() {
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertEqual(info["UIFileSharingEnabled"] as? Bool, true, "takes must be visible in the Files app")
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)
        XCTAssertFalse((info["NSCameraUsageDescription"] as? String ?? "").isEmpty)
        XCTAssertFalse((info["NSMicrophoneUsageDescription"] as? String ?? "").isEmpty)
    }

    func testSettingsRoundTrip() throws {
        var settings = CaptureSettings()
        settings.fpsOverride = 24
        settings.codec = .hevc
        settings.export.pixelsPerMeter = 1000
        settings.export.rotationMode = .xyzRotation
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(CaptureSettings.self, from: data), settings)
        XCTAssertEqual(CaptureSettings.effectiveFPS(override: 24, native: 30), 24)
        XCTAssertEqual(CaptureSettings.effectiveFPS(override: 60, native: 30), 30)
        XCTAssertEqual(CaptureSettings.effectiveFPS(override: 0, native: 60), 60)
    }
}
