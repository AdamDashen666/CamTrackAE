import Combine
import Foundation
import simd
import UIKit

/// Loads a recorded take (camera path, markers, planes, feature points, scene mesh) into a 3D model,
/// and moves the phone along the path when the detail page's ribbon is scrubbed.
final class TakeReplay: ObservableObject {
    let model = Scene3DModel()
    private(set) lazy var viewer = Scene3DController(model: model, allowsFollow: false, initialMode: .orbit,
                                                     background: UIColor(red: 0.110, green: 0.110, blue: 0.118, alpha: 1))
    @Published private(set) var info: TakeInfo?
    @Published private(set) var pointCount = 0
    @Published private(set) var loading = false
    private var loadedName: String?

    func load(_ take: TakeSummary) {
        guard loadedName != take.name else { return }
        loadedName = take.name
        loading = true
        let directory = TakeStorage.directory(for: take.name)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let info = try? TakeStorage.loadInfo(in: directory) else {
                DispatchQueue.main.async { self.loading = false }
                return
            }
            let points = info.pointsFile.map { PointCloudIO.readPLY(directory.appendingPathComponent($0)) } ?? []
            let mesh = info.meshFile.flatMap { PointCloudIO.readOBJ(directory.appendingPathComponent($0)) }
            let state = Self.makeState(info: info, points: points, mesh: mesh)
            DispatchQueue.main.async {
                self.model.update { $0 = state }
                self.info = info
                self.pointCount = points.count
                self.loading = false
            }
        }
    }

    /// Puts the phone at frame `index` of the take.
    func show(frame index: Int) {
        guard let info = info, !info.frames.isEmpty else { return }
        let frame = info.frames[min(max(0, index), info.frames.count - 1)]
        let pose = Self.pose(frame, info: info)
        model.update { $0.camera = pose }
    }

    static func pose(_ frame: FrameSample, info: TakeInfo) -> CameraPose3D {
        let m = AEMath.float4x4(AEMath.matrix(columnMajor: frame.m))
        let k = frame.k.count == 4 ? SIMD4(frame.k[0], frame.k[1], frame.k[2], frame.k[3])
            : SIMD4(Float(info.sensorWidth), Float(info.sensorWidth), Float(info.sensorWidth) / 2, Float(info.sensorHeight) / 2)
        return CameraPose3D(transform: m, intrinsics: k, sensorSize: SIMD2(Float(info.sensorWidth), Float(info.sensorHeight)),
                            rotation: info.rotation, limited: frame.s != 0)
    }

    static func makeState(info: TakeInfo, points: [SIMD3<Float>], mesh: MeshData?) -> Scene3DState {
        var s = Scene3DState()
        s.points = points
        s.pointsVersion = 1

        for record in info.planes {
            let m = AEMath.float4x4(AEMath.matrix(columnMajor: record.m))
            let center = record.center.count == 3 ? SIMD3(record.center[0], record.center[1], record.center[2]) : SIMD3<Float>(0, 0, 0)
            let c = cos(record.rotationY), sn = sin(record.rotationY)
            let ry = simd_float4x4(columns: (SIMD4(c, 0, -sn, 0), SIMD4(0, 1, 0, 0), SIMD4(sn, 0, c, 0), SIMD4(0, 0, 0, 1)))
            let transform = m * Matrix3D.translation(center) * ry
            let hx = record.width / 2, hz = record.height / 2
            let v = [SIMD3<Float>(-hx, 0, -hz), SIMD3(hx, 0, -hz), SIMD3(hx, 0, hz), SIMD3(-hx, 0, hz)]
            s.planes[UUID()] = PlanePiece(transform: transform, vertices: v, triangles: [0, 1, 2, 0, 2, 3], boundary: v, version: 1)
        }
        s.planesVersion = 1

        if let mesh = mesh {
            var normals = [SIMD3<Float>](repeating: SIMD3(0, 0, 0), count: mesh.vertices.count)
            var triangles: [UInt32] = []
            triangles.reserveCapacity(mesh.faces.count * 3)
            for f in mesh.faces {
                let a = Int(f.x), b = Int(f.y), c = Int(f.z)
                let n = simd_cross(mesh.vertices[b] - mesh.vertices[a], mesh.vertices[c] - mesh.vertices[a])
                normals[a] += n
                normals[b] += n
                normals[c] += n
                triangles += [f.x, f.y, f.z]
            }
            normals = normals.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
            s.meshes[UUID()] = MeshPiece(transform: matrix_identity_float4x4, vertices: mesh.vertices, normals: normals,
                                         triangles: triangles, version: 1)
            s.meshVersion = 1
        }

        s.markers = info.nulls.map { record in
            let m = AEMath.matrix(columnMajor: record.m)
            let p = AEMath.translationPart(m)
            return Marker3D(name: record.name, position: SIMD3(Float(p.x), Float(p.y), Float(p.z)), detail: "")
        }
        s.markersVersion = 1

        let frames = info.frames
        let step = max(1, frames.count / 3000)
        var path: [PathPoint] = []
        var i = 0
        while i < frames.count {
            let m = AEMath.matrix(columnMajor: frames[i].m)
            let p = AEMath.translationPart(m)
            path.append(PathPoint(position: SIMD3(Float(p.x), Float(p.y), Float(p.z)), limited: frames[i].s != 0))
            i += step
        }
        s.path = path
        s.pathDimmed = false
        s.pathVersion = 1
        if let first = frames.first { s.camera = pose(first, info: info) }
        return s
    }
}
