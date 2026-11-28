import Foundation
import simd

/// Clockwise rotation applied to the ARKit sensor image so the delivered video is upright.
enum DisplayRotation: Int, Codable, CaseIterable {
    case r0 = 0
    case r90 = 90
    case r180 = 180
    case r270 = 270

    var swapsAxes: Bool { self == .r90 || self == .r270 }

    var label: String {
        switch self {
        case .r0: return "横屏"
        case .r90: return "竖屏"
        case .r180: return "横屏（倒置）"
        case .r270: return "竖屏（倒置）"
        }
    }
}

struct CameraIntrinsics: Equatable {
    var fx: Double
    var fy: Double
    var cx: Double
    var cy: Double
}

/// Coordinate conversion between ARKit and After Effects.
///
/// ARKit world: right-handed, meters, +Y up, +Z toward the viewer. The camera looks along its local -Z,
/// local +X is the right and local +Y the top of the sensor image.
///
/// After Effects: right-handed, pixels, +X right, +Y down, +Z away from the viewer; a camera looks along
/// its local +Z. A layer's rotation matrix is Rx(x) * Ry(y) * Rz(z) (Z applied first), Orientation is applied
/// outside X/Y/Z Rotation (R = O * Rot), and a one-node camera projects u = W/2 + zoom * x/z, v = H/2 + zoom * y/z.
/// These conventions were measured in After Effects with toComp() / toWorldVec() (error < 1e-12).
enum AEMath {
    /// ARKit axes -> AE axes (flip Y and Z). A proper rotation (180 degrees about X).
    static let axisFlip = simd_double3x3(diagonal: SIMD3<Double>(1, -1, -1))

    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    static func rx(_ a: Double) -> simd_double3x3 {
        let c = cos(a), s = sin(a)
        return simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, c, s), SIMD3(0, -s, c)))
    }

    static func ry(_ a: Double) -> simd_double3x3 {
        let c = cos(a), s = sin(a)
        return simd_double3x3(columns: (SIMD3(c, 0, -s), SIMD3(0, 1, 0), SIMD3(s, 0, c)))
    }

    static func rz(_ a: Double) -> simd_double3x3 {
        let c = cos(a), s = sin(a)
        return simd_double3x3(columns: (SIMD3(c, s, 0), SIMD3(-s, c, 0), SIMD3(0, 0, 1)))
    }

    // MARK: Euler angles in the After Effects convention

    /// Rotation matrix for AE angles in degrees: Rx(x) * Ry(y) * Rz(z).
    static func matrix(aeEulerDegrees e: SIMD3<Double>) -> simd_double3x3 {
        rx(radians(e.x)) * ry(radians(e.y)) * rz(radians(e.z))
    }

    /// The Euler solutions (degrees) of R = Rx * Ry * Rz. Two solutions in general, one at gimbal lock.
    static func eulerSolutions(_ m: simd_double3x3, previousZ: Double?) -> [SIMD3<Double>] {
        // simd matrices are indexed m[column][row].
        let r00 = m[0][0], r01 = m[1][0], r02 = m[2][0]
        let r10 = m[0][1], r11 = m[1][1], r12 = m[2][1]
        let r22 = m[2][2]
        let sy = min(1, max(-1, r02))
        let y = asin(sy)
        if cos(y) > 1e-7 {
            let x = atan2(-r12, r22)
            let z = atan2(-r01, r00)
            let first = SIMD3(degrees(x), degrees(y), degrees(z))
            let second = SIMD3(degrees(x) + 180, 180 - degrees(y), degrees(z) + 180)
            return [first, second]
        }
        // Gimbal lock (y = +-90 degrees): only x +- z is defined; keep z from the previous frame.
        let z = radians(previousZ ?? 0)
        let x = sy > 0 ? atan2(r10, r11) - z : z - atan2(r10, r11)
        return [SIMD3(degrees(x), degrees(y), degrees(z))]
    }

    /// AE Euler angles (degrees) for `m`. Without `previous` the principal solution is returned;
    /// with `previous` the solution and the 360-degree wrap closest to it are chosen (continuous curves).
    static func aeEuler(_ m: simd_double3x3, previous: SIMD3<Double>?) -> SIMD3<Double> {
        let solutions = eulerSolutions(m, previousZ: previous?.z)
        guard let p = previous else {
            let s = solutions[0]
            return SIMD3(wrap180(s.x), s.y, wrap180(s.z))
        }
        var best = solutions[0]
        var bestDistance = Double.infinity
        for s in solutions {
            let u = SIMD3(unwrap(s.x, near: p.x), unwrap(s.y, near: p.y), unwrap(s.z, near: p.z))
            let distance = abs(u.x - p.x) + abs(u.y - p.y) + abs(u.z - p.z)
            if distance < bestDistance {
                bestDistance = distance
                best = u
            }
        }
        return best
    }

    static func unwrap(_ value: Double, near reference: Double) -> Double {
        value + 360 * ((reference - value) / 360).rounded()
    }

    static func wrap360(_ value: Double) -> Double {
        var x = value.truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        if x >= 360 { x -= 360 }
        return x
    }

    static func wrap360(_ v: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(wrap360(v.x), wrap360(v.y), wrap360(v.z))
    }

    static func wrap180(_ value: Double) -> Double {
        wrap360(value + 180) - 180
    }

    // MARK: Delivered image orientation

    /// Columns: the AE camera axes (+X right, +Y down, +Z forward of the delivered image) in ARKit camera space.
    static func cameraLocalAxes(_ rotation: DisplayRotation) -> simd_double3x3 {
        switch rotation {
        case .r0: return simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 0, -1)))
        case .r90: return simd_double3x3(columns: (SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1)))
        case .r180: return simd_double3x3(columns: (SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, -1)))
        case .r270: return simd_double3x3(columns: (SIMD3(0, -1, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, -1)))
        }
    }

    static func displaySize(width: Int, height: Int, rotation: DisplayRotation) -> (width: Int, height: Int) {
        rotation.swapsAxes ? (height, width) : (width, height)
    }

    /// Maps a sensor-image point (pixels, origin top-left) into the delivered (rotated) image.
    static func displayPoint(x: Double, y: Double, sensorWidth w: Double, sensorHeight h: Double, rotation: DisplayRotation) -> SIMD2<Double> {
        switch rotation {
        case .r0: return SIMD2(x, y)
        case .r90: return SIMD2(h - y, x)
        case .r180: return SIMD2(w - x, h - y)
        case .r270: return SIMD2(y, w - x)
        }
    }

    static func displayIntrinsics(_ k: CameraIntrinsics, sensorWidth w: Double, sensorHeight h: Double, rotation: DisplayRotation) -> CameraIntrinsics {
        let c = displayPoint(x: k.cx, y: k.cy, sensorWidth: w, sensorHeight: h, rotation: rotation)
        if rotation.swapsAxes {
            return CameraIntrinsics(fx: k.fy, fy: k.fx, cx: c.x, cy: c.y)
        }
        return CameraIntrinsics(fx: k.fx, fy: k.fy, cx: c.x, cy: c.y)
    }

    /// Rotation that makes the sensor image upright, from gravity (world -Y) seen in camera space.
    static func displayRotation(cameraRotation r: simd_double3x3, fallback: DisplayRotation) -> DisplayRotation {
        let g = r.transpose * SIMD3<Double>(0, -1, 0)
        let gx = g.x          // image +x = camera +X
        let gy = -g.y         // image +y (down) = camera -Y
        if max(abs(gx), abs(gy)) < 0.35 { return fallback }   // camera points at the floor or the sky
        if abs(gy) >= abs(gx) { return gy > 0 ? .r0 : .r180 }
        return gx > 0 ? .r90 : .r270
    }

    // MARK: ARKit -> AE

    static func aeCameraRotation(arRotation r: simd_double3x3, rotation: DisplayRotation) -> simd_double3x3 {
        axisFlip * r * cameraLocalAxes(rotation)
    }

    static func aeObjectRotation(arRotation r: simd_double3x3) -> simd_double3x3 {
        axisFlip * r * axisFlip
    }

    static func aePosition(_ p: SIMD3<Double>, pixelsPerMeter s: Double, origin: SIMD3<Double>) -> SIMD3<Double> {
        origin + s * SIMD3(p.x, -p.y, -p.z)
    }

    /// Comp-space projection of an AE world point through a one-node AE camera.
    static func aeProject(_ point: SIMD3<Double>, cameraPosition c: SIMD3<Double>, cameraRotation r: simd_double3x3,
                          zoom: Double, compWidth: Double, compHeight: Double) -> SIMD2<Double>? {
        let q = r.transpose * (point - c)
        guard q.z > 1e-9 else { return nil }
        return SIMD2(compWidth / 2 + zoom * q.x / q.z, compHeight / 2 + zoom * q.y / q.z)
    }

    /// ARKit pinhole projection into the sensor image (pixels, origin top-left).
    static func arProject(_ point: SIMD3<Double>, cameraTransform m: simd_double4x4, intrinsics k: CameraIntrinsics) -> SIMD2<Double>? {
        let q = rotationPart(m).transpose * (point - translationPart(m))
        guard q.z < -1e-9 else { return nil }
        return SIMD2(k.fx * q.x / -q.z + k.cx, k.fy * -q.y / -q.z + k.cy)
    }

    // MARK: Matrix helpers

    static func rotationPart(_ m: simd_double4x4) -> simd_double3x3 {
        simd_double3x3(columns: (SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                 SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                 SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)))
    }

    static func translationPart(_ m: simd_double4x4) -> SIMD3<Double> {
        SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    static func transform(rotation r: simd_double3x3, translation t: SIMD3<Double>) -> simd_double4x4 {
        simd_double4x4(columns: (SIMD4(r.columns.0, 0), SIMD4(r.columns.1, 0), SIMD4(r.columns.2, 0), SIMD4(t, 1)))
    }

    static func matrix(columnMajor a: [Float]) -> simd_double4x4 {
        guard a.count == 16 else { return matrix_identity_double4x4 }
        func column(_ i: Int) -> SIMD4<Double> {
            SIMD4(Double(a[i * 4]), Double(a[i * 4 + 1]), Double(a[i * 4 + 2]), Double(a[i * 4 + 3]))
        }
        return simd_double4x4(columns: (column(0), column(1), column(2), column(3)))
    }

    static func columnMajor(_ m: simd_float4x4) -> [Float] {
        [m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
         m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
         m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
         m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w]
    }

    static func columnMajor(_ m: simd_double4x4) -> [Float] {
        columnMajor(float4x4(m))
    }

    static func double4x4(_ m: simd_float4x4) -> simd_double4x4 {
        func convert(_ v: SIMD4<Float>) -> SIMD4<Double> { SIMD4(Double(v.x), Double(v.y), Double(v.z), Double(v.w)) }
        return simd_double4x4(columns: (convert(m.columns.0), convert(m.columns.1), convert(m.columns.2), convert(m.columns.3)))
    }

    static func float4x4(_ m: simd_double4x4) -> simd_float4x4 {
        func convert(_ v: SIMD4<Double>) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(v.w)) }
        return simd_float4x4(columns: (convert(m.columns.0), convert(m.columns.1), convert(m.columns.2), convert(m.columns.3)))
    }
}
