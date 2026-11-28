import CoreGraphics
import Foundation
import simd

/// The phone camera as the 3D view draws it.
struct CameraPose3D {
    /// ARKit camera-to-world transform (sensor orientation: +X = right of the sensor image, camera looks along -Z).
    var transform: simd_float4x4
    /// fx, fy, cx, cy in sensor pixels.
    var intrinsics: SIMD4<Float>
    /// Sensor image width and height in pixels.
    var sensorSize: SIMD2<Float>
    /// How the picture is shown (portrait takes are rotated 90 degrees).
    var rotation: DisplayRotation
    var limited: Bool

    var position: SIMD3<Float> { SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z) }
    var forward: SIMD3<Float> { -SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z) }
}

/// A detected plane: polygon in anchor space plus its world transform.
struct PlanePiece {
    var transform: simd_float4x4
    var vertices: [SIMD3<Float>]
    var triangles: [UInt32]
    /// Closed outline, anchor space.
    var boundary: [SIMD3<Float>]
    var version: Int
}

/// One block of the scanned scene mesh (anchor space plus its world transform).
struct MeshPiece {
    var transform: simd_float4x4
    var vertices: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var triangles: [UInt32]
    var version: Int
}

struct Marker3D: Equatable {
    var name: String
    var position: SIMD3<Float>
    /// Second part of the label, e.g. "3.90 米".
    var detail: String
}

struct PathPoint: Equatable {
    var position: SIMD3<Float>
    var limited: Bool
}

/// Everything the 3D view draws. Each part carries a version so the renderer only rebuilds what changed.
struct Scene3DState {
    var points: [SIMD3<Float>] = []
    var pointsVersion = 0
    var planes: [UUID: PlanePiece] = [:]
    var planesVersion = 0
    var meshes: [UUID: MeshPiece] = [:]
    var meshVersion = 0
    var markers: [Marker3D] = []
    var markersVersion = 0
    var path: [PathPoint] = []
    var pathVersion = 0
    /// The path of an earlier take is drawn fainter.
    var pathDimmed = true
    var camera: CameraPose3D?
    var recording = false
    /// New mesh blocks flash green while scanning.
    var scanning = false
    var showPlanes = true
}

/// Thread-safe holder of the 3D scene: ARKit callbacks write it, the SceneKit render thread reads snapshots.
final class Scene3DModel {
    private let lock = NSLock()
    private var state = Scene3DState()

    func snapshot() -> Scene3DState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func update(_ body: (inout Scene3DState) -> Void) {
        lock.lock()
        body(&state)
        lock.unlock()
    }
}

enum Matrix3D {
    static func rotationZ(degrees: Float) -> simd_float4x4 {
        let a = degrees * .pi / 180
        let c = cos(a), s = sin(a)
        return simd_float4x4(columns: (SIMD4(c, s, 0, 0), SIMD4(-s, c, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))
    }

    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }

    /// Camera-to-world transform looking from `eye` at `target` (SceneKit cameras look along -Z).
    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        var z = eye - target
        if simd_length(z) < 1e-5 { z = SIMD3(0, 0, 1) }
        z = simd_normalize(z)
        var x = simd_cross(up, z)
        if simd_length(x) < 1e-4 { x = simd_cross(SIMD3(0, 0, -1), z) }
        if simd_length(x) < 1e-4 { x = SIMD3(1, 0, 0) }
        x = simd_normalize(x)
        let y = simd_cross(z, x)
        return simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(eye, 1)))
    }

    /// OpenGL-style perspective projection (camera looks along -Z).
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let ys = 1 / tan(fovY * 0.5)
        let xs = ys / max(aspect, 0.01)
        let a = (far + near) / (near - far)
        let b = 2 * far * near / (near - far)
        return simd_float4x4(columns: (SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0), SIMD4(0, 0, a, -1), SIMD4(0, 0, b, 0)))
    }

    /// Projection of a pinhole camera for a picture of `size` pixels (origin top-left), same convention as `perspective`.
    static func projection(fx: Float, fy: Float, cx: Float, cy: Float, size: SIMD2<Float>, near: Float, far: Float) -> simd_float4x4 {
        let w = max(size.x, 1), h = max(size.y, 1)
        let a = (far + near) / (near - far)
        let b = 2 * far * near / (near - far)
        return simd_float4x4(columns: (SIMD4(2 * fx / w, 0, 0, 0),
                                       SIMD4(0, 2 * fy / h, 0, 0),
                                       SIMD4(1 - 2 * cx / w, 2 * cy / h - 1, a, -1),
                                       SIMD4(0, 0, b, 0)))
    }

    /// Maps the full view onto a sub-rectangle (normalized, origin top-left) in clip space.
    static func viewportMapping(_ rect: CGRect) -> simd_float4x4 {
        let sx = Float(rect.width), sy = Float(rect.height)
        let tx = Float(rect.midX) * 2 - 1
        let ty = 1 - Float(rect.midY) * 2
        return simd_float4x4(columns: (SIMD4(sx, 0, 0, 0), SIMD4(0, sy, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(tx, ty, 0, 1)))
    }

    static func mix(_ a: simd_float4x4, _ b: simd_float4x4, _ t: Float) -> simd_float4x4 {
        simd_float4x4(columns: (a.columns.0 + (b.columns.0 - a.columns.0) * t,
                                a.columns.1 + (b.columns.1 - a.columns.1) * t,
                                a.columns.2 + (b.columns.2 - a.columns.2) * t,
                                a.columns.3 + (b.columns.3 - a.columns.3) * t))
    }

    /// The phone's own view: same pose, lens and framing as the live picture shown in `viewfinder`.
    static func followCamera(_ c: CameraPose3D, viewfinder: CGRect) -> (transform: simd_float4x4, projection: simd_float4x4) {
        let k = AEMath.displayIntrinsics(CameraIntrinsics(fx: Double(c.intrinsics.x), fy: Double(c.intrinsics.y),
                                                          cx: Double(c.intrinsics.z), cy: Double(c.intrinsics.w)),
                                         sensorWidth: Double(c.sensorSize.x), sensorHeight: Double(c.sensorSize.y),
                                         rotation: c.rotation)
        let size = c.rotation.swapsAxes ? SIMD2(c.sensorSize.y, c.sensorSize.x) : c.sensorSize
        let lens = projection(fx: Float(k.fx), fy: Float(k.fy), cx: Float(k.cx), cy: Float(k.cy), size: size, near: 0.02, far: 300)
        let transform = c.transform * rotationZ(degrees: Float(c.rotation.rawValue))
        return (transform, viewportMapping(viewfinder) * lens)
    }
}
