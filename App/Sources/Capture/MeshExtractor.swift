import ARKit
import simd

/// Copies LiDAR mesh anchors out of ARKit's Metal buffers.
enum MeshExtractor {
    /// World-space triangle lists (for scene_mesh.obj).
    static func extract(_ anchors: [ARMeshAnchor]) -> [MeshData] {
        anchors.compactMap { extract($0) }
    }

    static func extract(_ anchor: ARMeshAnchor) -> MeshData? {
        let local = vectors(anchor.geometry.vertices)
        let flat = indices(anchor.geometry.faces)
        guard !local.isEmpty, flat.count >= 3 else { return nil }
        let world = local.map { p -> SIMD3<Float> in
            let w = anchor.transform * SIMD4<Float>(p.x, p.y, p.z, 1)
            return SIMD3(w.x, w.y, w.z)
        }
        var faces: [SIMD3<UInt32>] = []
        faces.reserveCapacity(flat.count / 3)
        var i = 0
        while i + 2 < flat.count {
            faces.append(SIMD3(flat[i], flat[i + 1], flat[i + 2]))
            i += 3
        }
        return MeshData(vertices: world, faces: faces)
    }

    /// Anchor-space block for the 3D view.
    static func piece(_ anchor: ARMeshAnchor, version: Int) -> MeshPiece? {
        let vertices = vectors(anchor.geometry.vertices)
        let normals = vectors(anchor.geometry.normals)
        let triangles = indices(anchor.geometry.faces)
        guard !vertices.isEmpty, triangles.count >= 3 else { return nil }
        return MeshPiece(transform: anchor.transform, vertices: vertices,
                         normals: normals.count == vertices.count ? normals : [], triangles: triangles, version: version)
    }

    static func vectors(_ source: ARGeometrySource) -> [SIMD3<Float>] {
        guard source.count > 0, source.componentsPerVector >= 3 else { return [] }
        let data = source.buffer.contents()
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(source.count)
        for i in 0..<source.count {
            let base = source.offset + source.stride * i
            out.append(SIMD3(data.load(fromByteOffset: base, as: Float.self),
                             data.load(fromByteOffset: base + 4, as: Float.self),
                             data.load(fromByteOffset: base + 8, as: Float.self)))
        }
        return out
    }

    /// Triangle indices, three per face.
    static func indices(_ element: ARGeometryElement) -> [UInt32] {
        guard element.count > 0, element.indexCountPerPrimitive == 3 else { return [] }
        let data = element.buffer.contents()
        let bytes = element.bytesPerIndex
        let total = element.count * 3
        var out: [UInt32] = []
        out.reserveCapacity(total)
        for n in 0..<total {
            let offset = n * bytes
            out.append(bytes == 4 ? data.load(fromByteOffset: offset, as: UInt32.self)
                                  : UInt32(data.load(fromByteOffset: offset, as: UInt16.self)))
        }
        return out
    }

    static func area(vertices: [SIMD3<Float>], triangles: [UInt32]) -> Float {
        var total: Float = 0
        let count = vertices.count
        var i = 0
        while i + 2 < triangles.count {
            let a = Int(triangles[i]), b = Int(triangles[i + 1]), c = Int(triangles[i + 2])
            i += 3
            guard a < count, b < count, c < count else { continue }
            total += simd_length(simd_cross(vertices[b] - vertices[a], vertices[c] - vertices[a])) * 0.5
        }
        return total
    }
}
