import Foundation
import simd

struct MeshData {
    /// World-space vertices (ARKit world, meters).
    var vertices: [SIMD3<Float>]
    /// Triangles, zero-based vertex indices.
    var faces: [SIMD3<UInt32>]
}

enum OBJWriter {
    static func write(_ meshes: [MeshData], to url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var buffer = "# CamTrack scene mesh: ARKit world space, meters, +Y up (same space as camera.json)\n"
        func flush(force: Bool) throws {
            if force || buffer.utf8.count > 1_000_000 {
                try handle.write(contentsOf: Data(buffer.utf8))
                buffer = ""
            }
        }
        var base: UInt32 = 1
        for (index, mesh) in meshes.enumerated() {
            buffer += "o mesh_\(index)\n"
            for v in mesh.vertices {
                buffer += String(format: "v %.4f %.4f %.4f\n", Double(v.x), Double(v.y), Double(v.z))
                try flush(force: false)
            }
            for f in mesh.faces {
                buffer += "f \(f.x + base) \(f.y + base) \(f.z + base)\n"
                try flush(force: false)
            }
            base += UInt32(mesh.vertices.count)
        }
        try flush(force: true)
    }
}
