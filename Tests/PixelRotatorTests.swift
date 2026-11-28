import XCTest
import CoreVideo
@testable import CamTrackAE

final class PixelRotatorTests: XCTestCase {
    /// The rotated pixels must land exactly where AEMath.displayPoint says (luma and chroma planes).
    func testRotationMatchesDisplayMapping() throws {
        let width = 8
        let height = 6
        for rotation in DisplayRotation.allCases {
            let source = try XCTUnwrap(makeBiPlanarBuffer(width: width, height: height))
            fillPlane(source, plane: 0, value: 10)
            fillPlane(source, plane: 1, value: 128)
            setPlaneByte(source, plane: 0, x: 1, y: 4, value: 200)
            // Chroma sample (0, 2) holds Cb = 50, Cr = 60.
            setPlaneByte(source, plane: 1, x: 0, y: 2, value: 50, byteOffset: 0, bytesPerElement: 2)
            setPlaneByte(source, plane: 1, x: 0, y: 2, value: 60, byteOffset: 1, bytesPerElement: 2)

            let size = AEMath.displaySize(width: width, height: height, rotation: rotation)
            let destination = try XCTUnwrap(makeBiPlanarBuffer(width: size.width, height: size.height))
            XCTAssertTrue(PixelRotator.rotate(source, into: destination, rotation: rotation), "rotation \(rotation)")

            let luma = AEMath.displayPoint(x: 1.5, y: 4.5, sensorWidth: Double(width), sensorHeight: Double(height), rotation: rotation)
            let lx = Int(floor(luma.x)), ly = Int(floor(luma.y))
            for y in 0..<size.height {
                for x in 0..<size.width {
                    let value = planeByte(destination, plane: 0, x: x, y: y)
                    XCTAssertEqual(value, (x == lx && y == ly) ? 200 : 10, "luma (\(x),\(y)) rotation \(rotation)")
                }
            }

            let chroma = AEMath.displayPoint(x: 0.5, y: 2.5, sensorWidth: Double(width / 2), sensorHeight: Double(height / 2), rotation: rotation)
            let cx = Int(floor(chroma.x)), cy = Int(floor(chroma.y))
            XCTAssertEqual(planeByte(destination, plane: 1, x: cx, y: cy, byteOffset: 0, bytesPerElement: 2), 50, "Cb rotation \(rotation)")
            XCTAssertEqual(planeByte(destination, plane: 1, x: cx, y: cy, byteOffset: 1, bytesPerElement: 2), 60, "Cr rotation \(rotation)")
        }
    }

    func testRejectsMismatchedSizes() throws {
        let source = try XCTUnwrap(makeBiPlanarBuffer(width: 8, height: 6))
        let wrong = try XCTUnwrap(makeBiPlanarBuffer(width: 8, height: 6))
        XCTAssertFalse(PixelRotator.rotate(source, into: wrong, rotation: .r90))
    }
}
