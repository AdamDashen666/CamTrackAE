import Foundation
import simd

/// Deterministic random numbers (SplitMix64) for generated scenes.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func float(_ range: ClosedRange<Float>) -> Float {
        Float.random(in: range, using: &self)
    }
}

/// A small living room in ARKit world space (meters, +Y up, the AR session started where the phone is):
/// floor 1.35 m below the phone, a table, a sofa and two walls. Shown when ARKit is unavailable (the simulator),
/// so the capture screen and the 3D view can be tried and tested without a camera.
final class SimulatedRoom {
    static let shared = SimulatedRoom()

    let floorY: Float
    let points: [SIMD3<Float>]
    let planes: [(UUID, PlanePiece)]
    let meshPieces: [(UUID, MeshPiece)]
    let markers: [SIMD3<Float>]
    let path: [PathPoint]
    let camera: CameraPose3D
    let portraitTransform: simd_float4x4
    let aimPoint: SIMD3<Float>
    let aimDistance: Float

    private init() {
        var rng = SplitMix64(seed: 20261128)
        let floorY: Float = -1.35
        self.floorY = floorY
        var cloud: [SIMD3<Float>] = []

        func scatter(_ count: Int, _ make: (inout SplitMix64) -> SIMD3<Float>) {
            for _ in 0..<count { cloud.append(make(&rng)) }
        }
        // Floor (denser under the table), back wall with a picture, side wall, table top and legs, sofa.
        scatter(1500) { r in SIMD3(r.float(-2.4...2.4), floorY + r.float(-0.01...0.01), r.float(-4.1...0.8)) }
        scatter(500) { r in SIMD3(r.float(-1.2...1.2), floorY + r.float(-0.01...0.01), r.float(-2.6...(-0.4))) }
        scatter(1100) { r in SIMD3(r.float(-2.4...2.4), r.float(floorY...1.3), -4.2 + r.float(-0.01...0.01)) }
        scatter(320) { r in
            let t = r.float(0...1)
            switch Int(r.float(0...3.99)) {
            case 0: return SIMD3(-0.6 + 1.2 * t, 0.9, -4.19)
            case 1: return SIMD3(-0.6 + 1.2 * t, 0.1, -4.19)
            case 2: return SIMD3(-0.6, 0.1 + 0.8 * t, -4.19)
            default: return SIMD3(0.6, 0.1 + 0.8 * t, -4.19)
            }
        }
        scatter(500) { r in SIMD3(-2.45 + r.float(-0.01...0.01), r.float(floorY...1.3), r.float(-4.1...0.6)) }
        scatter(650) { r in SIMD3(r.float(-0.6...0.6), -0.62 + r.float(-0.005...0.005), r.float(-2.0...(-1.1))) }
        scatter(260) { r in
            let t = r.float(0...1)
            let edge = Int(r.float(0...3.99))
            let x: Float = edge == 0 ? -0.6 : edge == 1 ? 0.6 : -0.6 + 1.2 * t
            let z: Float = edge == 2 ? -2.0 : edge == 3 ? -1.1 : -2.0 + 0.9 * t
            return SIMD3(x, -0.62, z)
        }
        for (lx, lz) in [(-0.55, -1.95), (0.55, -1.95), (-0.55, -1.15), (0.55, -1.15)] as [(Float, Float)] {
            scatter(40) { r in SIMD3(lx + r.float(-0.02...0.02), r.float(floorY...(-0.64)), lz + r.float(-0.02...0.02)) }
        }
        scatter(520) { r in SIMD3(r.float(1.2...2.3), -0.86 + r.float(-0.01...0.01), r.float(-3.6...(-2.4))) }
        scatter(300) { r in SIMD3(2.3 + r.float(-0.01...0.01), r.float(-0.86...(-0.35)), r.float(-3.6...(-2.4))) }
        scatter(260) { r in SIMD3(r.float(1.2...2.3), r.float(floorY...(-0.86)), -2.4 + r.float(-0.01...0.01)) }
        points = cloud

        func rectPlane(_ transform: simd_float4x4, halfX: Float, halfZ: Float) -> PlanePiece {
            let v = [SIMD3<Float>(-halfX, 0, -halfZ), SIMD3(halfX, 0, -halfZ), SIMD3(halfX, 0, halfZ), SIMD3(-halfX, 0, halfZ)]
            return PlanePiece(transform: transform, vertices: v, triangles: [0, 1, 2, 0, 2, 3], boundary: v, version: 1)
        }
        let wallAxes = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(0, 0.0, -4.18, 1)))
        planes = [
            (UUID(), rectPlane(Matrix3D.translation(SIMD3(0, floorY, -1.7)), halfX: 2.2, halfZ: 2.3)),
            (UUID(), rectPlane(Matrix3D.translation(SIMD3(0, -0.62, -1.55)), halfX: 0.58, halfZ: 0.43)),
            (UUID(), rectPlane(wallAxes, halfX: 2.2, halfZ: 1.25))
        ]

        // The scanned mesh, in blocks of about one square meter (the order they appear while scanning).
        var pieces: [(UUID, MeshPiece)] = []
        func grid(origin: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>, normal: SIMD3<Float>, steps: Int, noise: Float) -> MeshPiece {
            var vertices: [SIMD3<Float>] = []
            var triangles: [UInt32] = []
            for j in 0...steps {
                for i in 0...steps {
                    let a = Float(i) / Float(steps), b = Float(j) / Float(steps)
                    vertices.append(origin + u * a + v * b + normal * rng.float(-noise...noise))
                }
            }
            let row = UInt32(steps + 1)
            for j in 0..<UInt32(steps) {
                for i in 0..<UInt32(steps) {
                    let k = j * row + i
                    triangles += [k, k + 1, k + row + 1, k, k + row + 1, k + row]
                }
            }
            return MeshPiece(transform: matrix_identity_float4x4, vertices: vertices,
                             normals: Array(repeating: normal, count: vertices.count), triangles: triangles, version: 1)
        }
        let up = SIMD3<Float>(0, 1, 0)
        let order: [(Float, Float)] = [(-1, -2), (0, -2), (-1, -3), (0, -3), (-2, -2), (1, -2), (-1, -1), (0, -1),
                                       (1, -3), (-2, -3), (1, -1), (-2, -1), (-1, -4), (0, -4), (1, -4), (-2, -4)]
        for (x, z) in order {
            pieces.append((UUID(), grid(origin: SIMD3(x, floorY, z), u: SIMD3(1, 0, 0), v: SIMD3(0, 0, 1), normal: up, steps: 4, noise: 0.008)))
        }
        pieces.append((UUID(), grid(origin: SIMD3(-0.6, -0.62, -2.0), u: SIMD3(1.2, 0, 0), v: SIMD3(0, 0, 0.9), normal: up, steps: 4, noise: 0.003)))
        for x in [-2.0, -1.0, 0.0, 1.0] as [Float] {
            for y in [floorY, floorY + 1.0] {
                pieces.append((UUID(), grid(origin: SIMD3(x, y, -4.2), u: SIMD3(1, 0, 0), v: SIMD3(0, 1, 0),
                                            normal: SIMD3(0, 0, 1), steps: 4, noise: 0.006)))
            }
        }
        pieces.append((UUID(), grid(origin: SIMD3(1.2, -0.86, -3.6), u: SIMD3(1.1, 0, 0), v: SIMD3(0, 0, 1.2), normal: up, steps: 4, noise: 0.02)))
        meshPieces = pieces

        markers = [SIMD3(0.12, -0.62, -1.7), SIMD3(-0.9, floorY, -1.9)]

        var trail: [PathPoint] = []
        for i in 0..<60 {
            let t = Float(i) / 59
            trail.append(PathPoint(position: SIMD3(-0.55 + 1.1 * t, 0.03 * sin(t * 6), 0.55 - 0.35 * t), limited: (26...33).contains(i)))
        }
        path = trail

        // Landscape: the phone 1.35 m above the floor, looking at the table 20 degrees down.
        let tilt = simd_float4x4(simd_quatf(angle: -20 * .pi / 180, axis: SIMD3(1, 0, 0)))
        var landscape = tilt
        landscape.columns.3 = SIMD4(0, 0, 0.2, 1)
        camera = CameraPose3D(transform: landscape, intrinsics: SIMD4(2900, 2900, 1920, 1080),
                              sensorSize: SIMD2(3840, 2160), rotation: .r0, limited: false)
        // Portrait: sensor +X points down, +Y right.
        let upright = simd_float4x4(columns: (SIMD4(0, -1, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))
        var portrait = tilt * upright
        portrait.columns.3 = SIMD4(0, 0, 0.2, 1)
        portraitTransform = portrait

        let eye = SIMD3<Float>(0, 0, 0.2)
        let forward = -SIMD3<Float>(landscape.columns.2.x, landscape.columns.2.y, landscape.columns.2.z)
        let t = (-0.62 - eye.y) / forward.y
        aimPoint = eye + forward * t
        aimDistance = t
    }
}
