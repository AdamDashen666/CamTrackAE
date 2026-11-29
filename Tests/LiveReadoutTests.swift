import XCTest
import Combine
@testable import CamTrackAE

final class LiveReadoutTests: XCTestCase {
    /// ARKit reports many times a second; the readout only publishes when what the screen shows changes
    /// (every publish redraws the views observing it).
    func testPublishesOnlyWhatTheScreenShows() {
        let live = LiveReadout()
        var changes = 0
        let token = live.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        live.setCameraPosition(SIMD3(0.101, 0, 0))
        XCTAssertEqual(changes, 1)
        live.setCameraPosition(SIMD3(0.104, 0.002, -0.001))
        XCTAssertEqual(changes, 1, "same centimetres on screen")
        live.setCameraPosition(SIMD3(0.106, 0, 0))
        XCTAssertEqual(changes, 2)

        var aim = AimInfo(surface: "桌面", distance: 1.421, onPlane: true, point: .zero)
        live.setAim(aim)
        XCTAssertEqual(changes, 3)
        aim.distance = 1.4249
        aim.point = SIMD3(1, 2, 3)
        live.setAim(aim)
        XCTAssertEqual(changes, 3, "still “桌面 1.42 米”")
        aim.onPlane = false
        live.setAim(aim)
        XCTAssertEqual(changes, 4)
        live.setAim(nil)
        live.setAim(nil)
        XCTAssertEqual(changes, 5)

        live.setCounts(points: 120, planes: 2)
        let afterCounts = changes
        live.setCounts(points: 120, planes: 2)
        XCTAssertEqual(changes, afterCounts)

        live.setScan(coverage: 0.25, meshArea: 3.02)
        let afterScan = changes
        live.setScan(coverage: 0.25, meshArea: 3.04)
        XCTAssertEqual(changes, afterScan, "mesh area is shown to 0.1 m²")
        XCTAssertEqual(live.meshArea, 3.02)

        live.setRecording(frames: 10, runs: [TrackRun(limited: false, count: 10)])
        let afterRecording = changes
        live.setRecording(frames: 10, runs: [TrackRun(limited: false, count: 10)])
        XCTAssertEqual(changes, afterRecording)
        live.resetRecording()
        XCTAssertEqual(live.recordedFrames, 0)
        XCTAssertEqual(live.trackRuns, [])
    }

    func testNaNPositionDoesNotCrash() {
        let live = LiveReadout()
        live.setCameraPosition(SIMD3(.nan, 0, 0))
        live.setCameraPosition(SIMD3(.nan, 0, 0))
        XCTAssertNotNil(live.cameraPosition)
    }
}
