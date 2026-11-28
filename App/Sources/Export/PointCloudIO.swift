import Foundation
import simd

/// ASCII PLY point clouds (points.ply) and a small OBJ reader for the scene mesh, both in ARKit world space.
enum PointCloudIO {
    static func writePLY(_ points: [SIMD3<Float>], to url: URL) throws {
        var text = "ply\nformat ascii 1.0\n"
        text += "comment CamTrack feature points: ARKit world space, meters, +Y up (same space as camera.json)\n"
        text += "element vertex \(points.count)\nproperty float x\nproperty float y\nproperty float z\nend_header\n"
        text.reserveCapacity(text.utf8.count + points.count * 28)
        for p in points {
            text += String(format: "%.4f %.4f %.4f\n", Double(p.x), Double(p.y), Double(p.z))
        }
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    /// Reads the vertices of an ASCII PLY file (x y z as the first three properties).
    static func readPLY(_ url: URL, limit: Int = 400_000) -> [SIMD3<Float>] {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return [] }
        var points: [SIMD3<Float>] = []
        var inBody = false
        var expected = 0
        text.enumerateLines { line, stop in
            if !inBody {
                if line.hasPrefix("element vertex") {
                    expected = Int(line.split(separator: " ").last ?? "") ?? 0
                    points.reserveCapacity(min(expected, limit))
                } else if line == "end_header" {
                    inBody = true
                }
                return
            }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count >= 3, let x = Float(parts[0]), let y = Float(parts[1]), let z = Float(parts[2]) {
                points.append(SIMD3(x, y, z))
            }
            if points.count >= limit || (expected > 0 && points.count >= expected) { stop = true }
        }
        return points
    }

    /// Reads "v" and "f" records of an OBJ file into one triangle mesh (polygons are fanned).
    static func readOBJ(_ url: URL, triangleLimit: Int = 1_500_000) -> MeshData? {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
        var vertices: [SIMD3<Float>] = []
        var faces: [SIMD3<UInt32>] = []
        text.enumerateLines { line, stop in
            if line.hasPrefix("v ") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                if parts.count >= 4, let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) {
                    vertices.append(SIMD3(x, y, z))
                }
            } else if line.hasPrefix("f ") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true).dropFirst()
                let indices: [UInt32] = parts.compactMap { token in
                    guard let first = token.split(separator: "/").first, let value = Int(first) else { return nil }
                    let index = value > 0 ? value - 1 : vertices.count + value
                    return index >= 0 ? UInt32(index) : nil
                }
                if indices.count >= 3 {
                    for k in 1..<(indices.count - 1) {
                        faces.append(SIMD3(indices[0], indices[k], indices[k + 1]))
                    }
                }
                if faces.count >= triangleLimit { stop = true }
            }
        }
        let count = UInt32(vertices.count)
        faces.removeAll { $0.x >= count || $0.y >= count || $0.z >= count }
        guard !vertices.isEmpty, !faces.isEmpty else { return nil }
        return MeshData(vertices: vertices, faces: faces)
    }

    /// Total surface area of the meshes, square meters.
    static func area(of meshes: [MeshData]) -> Double {
        var total = 0.0
        for mesh in meshes {
            total += Double(area(vertices: mesh.vertices, faces: mesh.faces))
        }
        return total
    }

    static func area(vertices: [SIMD3<Float>], faces: [SIMD3<UInt32>]) -> Float {
        var total: Float = 0
        let count = vertices.count
        for f in faces {
            let a = Int(f.x), b = Int(f.y), c = Int(f.z)
            guard a < count, b < count, c < count else { continue }
            total += simd_length(simd_cross(vertices[b] - vertices[a], vertices[c] - vertices[a])) * 0.5
        }
        return total
    }
}
