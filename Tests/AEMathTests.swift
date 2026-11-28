import XCTest
import simd
@testable import CamTrackAE

final class AEMathTests: XCTestCase {
    func testEulerDecompositionRoundTrips() {
        var rng = SeededGenerator(seed: 1)
        for _ in 0..<2000 {
            let m = randomRotation(&rng)
            let euler = AEMath.aeEuler(m, previous: nil)
            XCTAssertLessThan(maxAbsDifference(AEMath.matrix(aeEulerDegrees: euler), m), 1e-9)
            XCTAssertLessThan(maxAbsDifference(AEMath.matrix(aeEulerDegrees: AEMath.wrap360(euler)), m), 1e-9)
            let other = AEMath.eulerSolutions(m, previousZ: nil)
            for solution in other {
                XCTAssertLessThan(maxAbsDifference(AEMath.matrix(aeEulerDegrees: solution), m), 1e-9)
            }
        }
    }

    /// Values measured in After Effects (orientation [20, 35, 10]): camera axes from toWorldVec() * 1000.
    func testMatchesAfterEffectsMeasurement() {
        let m = AEMath.matrix(aeEulerDegrees: SIMD3(20, 35, 10))
        XCTAssertEqual(m.columns.0.x * 1000, 806.707284111599, accuracy: 1e-6)
        XCTAssertEqual(m.columns.0.y * 1000, 356.370271716822, accuracy: 1e-6)
        XCTAssertEqual(m.columns.0.z * 1000, -471.405968564004, accuracy: 1e-6)
        XCTAssertEqual(m.columns.1.x * 1000, -142.244259722924, accuracy: 1e-6)
        XCTAssertEqual(m.columns.1.y * 1000, 891.351200112589, accuracy: 1e-6)
        XCTAssertEqual(m.columns.1.z * 1000, 430.417946458701, accuracy: 1e-6)
        XCTAssertEqual(m.columns.2.x * 1000, 573.576436351046, accuracy: 1e-6)
        XCTAssertEqual(m.columns.2.y * 1000, -280.166499593236, accuracy: 1e-6)
        XCTAssertEqual(m.columns.2.z * 1000, 769.751131320057, accuracy: 1e-6)
        // And the projection of world point [900, 500, 800] by a camera at [1000, 600, -900] with zoom 1500.
        let p = AEMath.aeProject(SIMD3(900, 500, 800), cameraPosition: SIMD3(1000, 600, -900), cameraRotation: m,
                                 zoom: 1500, compWidth: 1920, compHeight: 1080)
        XCTAssertEqual(p?.x ?? 0, -116.069567305693, accuracy: 1e-6)
        XCTAssertEqual(p?.y ?? 0, 1310.14700700574, accuracy: 1e-6)
    }

    func testGimbalLockStillReconstructs() {
        for y in [90.0, -90.0] {
            let m = AEMath.matrix(aeEulerDegrees: SIMD3(25, y, 40))
            let euler = AEMath.aeEuler(m, previous: SIMD3(20, y, 35))
            XCTAssertLessThan(maxAbsDifference(AEMath.matrix(aeEulerDegrees: euler), m), 1e-6)
        }
    }

    func testEulerSequenceStaysContinuous() {
        var previous: SIMD3<Double>?
        for i in 0...720 {
            let yaw = AEMath.radians(Double(i))
            let ar = AEMath.ry(yaw) * AEMath.rx(AEMath.radians(-20)) * AEMath.rz(AEMath.radians(8 * sin(Double(i) / 30)))
            let ae = AEMath.aeCameraRotation(arRotation: ar, rotation: .r0)
            let euler = AEMath.aeEuler(ae, previous: previous)
            XCTAssertLessThan(maxAbsDifference(AEMath.matrix(aeEulerDegrees: euler), ae), 1e-9)
            if let p = previous {
                let jump = abs(euler.x - p.x) + abs(euler.y - p.y) + abs(euler.z - p.z)
                XCTAssertLessThan(jump, 20, "jump at step \(i)")
            }
            previous = euler
        }
    }

    func testIdentityCameraLooksAlongAEPositiveZ() {
        let r = AEMath.aeCameraRotation(arRotation: matrix_identity_double3x3, rotation: .r0)
        XCTAssertLessThan(maxAbsDifference(r, matrix_identity_double3x3), 1e-12)
        let euler = AEMath.aeEuler(r, previous: nil)
        XCTAssertEqual(euler.x, 0, accuracy: 1e-9)
        XCTAssertEqual(euler.y, 0, accuracy: 1e-9)
        XCTAssertEqual(euler.z, 0, accuracy: 1e-9)
        let p = AEMath.aePosition(SIMD3(1, 2, -3), pixelsPerMeter: 100, origin: SIMD3(960, 540, 0))
        XCTAssertEqual(p, SIMD3(1060, 340, 300))
    }

    func testAECameraReproducesARKitProjection() {
        var rng = SeededGenerator(seed: 7)
        let sensorW = 1920.0
        let sensorH = 1440.0
        let k = CameraIntrinsics(fx: 1452.5, fy: 1452.5, cx: 964.25, cy: 716.5)
        for rotation in DisplayRotation.allCases {
            let size = AEMath.displaySize(width: Int(sensorW), height: Int(sensorH), rotation: rotation)
            let compW = Double(size.width)
            let compH = Double(size.height)
            let kd = AEMath.displayIntrinsics(k, sensorWidth: sensorW, sensorHeight: sensorH, rotation: rotation)
            let origin = SIMD3<Double>(compW / 2, compH / 2, 0)
            for _ in 0..<200 {
                let r = randomRotation(&rng)
                let c = SIMD3(Double.random(in: -3...3, using: &rng), Double.random(in: -1...2, using: &rng), Double.random(in: -3...3, using: &rng))
                let m = AEMath.transform(rotation: r, translation: c)
                let local = SIMD3(Double.random(in: -1...1, using: &rng), Double.random(in: -0.8...0.8, using: &rng), -Double.random(in: 0.5...6, using: &rng))
                let world = c + r * local
                guard let sensorPoint = AEMath.arProject(world, cameraTransform: m, intrinsics: k) else {
                    XCTFail("point behind the ARKit camera")
                    continue
                }
                let display = AEMath.displayPoint(x: sensorPoint.x, y: sensorPoint.y, sensorWidth: sensorW, sensorHeight: sensorH, rotation: rotation)
                let euler = AEMath.aeEuler(AEMath.aeCameraRotation(arRotation: r, rotation: rotation), previous: nil)
                let aeRotation = AEMath.matrix(aeEulerDegrees: euler)
                let camera = AEMath.aePosition(c, pixelsPerMeter: 100, origin: origin)
                let point = AEMath.aePosition(world, pixelsPerMeter: 100, origin: origin)
                guard let projected = AEMath.aeProject(point, cameraPosition: camera, cameraRotation: aeRotation,
                                                       zoom: kd.fx, compWidth: compW, compHeight: compH) else {
                    XCTFail("point behind the AE camera")
                    continue
                }
                // The plate is shifted so footage pixel `display` sits at display + (W/2 - cx', H/2 - cy').
                XCTAssertEqual(projected.x, display.x + compW / 2 - kd.cx, accuracy: 1e-6, "rotation \(rotation)")
                XCTAssertEqual(projected.y, display.y + compH / 2 - kd.cy, accuracy: 1e-6, "rotation \(rotation)")
            }
        }
    }

    func testDisplayRotationFromGravity() {
        XCTAssertEqual(AEMath.displayRotation(cameraRotation: matrix_identity_double3x3, fallback: .r270), .r0)
        // Camera +X (image right) pointing down: portrait, rotate 90 degrees clockwise.
        XCTAssertEqual(AEMath.displayRotation(cameraRotation: AEMath.rz(AEMath.radians(-90)), fallback: .r0), .r90)
        XCTAssertEqual(AEMath.displayRotation(cameraRotation: AEMath.rz(AEMath.radians(90)), fallback: .r0), .r270)
        XCTAssertEqual(AEMath.displayRotation(cameraRotation: AEMath.rz(AEMath.radians(180)), fallback: .r0), .r180)
        // Looking straight down at the floor: undecided, use the fallback.
        XCTAssertEqual(AEMath.displayRotation(cameraRotation: AEMath.rx(AEMath.radians(-90)), fallback: .r90), .r90)
    }

    func testDisplayPointMatchesPixelIndexRotation() {
        // Pixel centers map onto pixel centers for every rotation.
        let w = 8.0, h = 6.0
        let expected: [DisplayRotation: (Int, Int)] = [.r0: (1, 4), .r90: (1, 1), .r180: (6, 1), .r270: (4, 6)]
        for rotation in DisplayRotation.allCases {
            let p = AEMath.displayPoint(x: 1.5, y: 4.5, sensorWidth: w, sensorHeight: h, rotation: rotation)
            XCTAssertEqual(Int(floor(p.x)), expected[rotation]?.0)
            XCTAssertEqual(Int(floor(p.y)), expected[rotation]?.1)
        }
    }
}
