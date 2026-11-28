import ARKit

/// Copies LiDAR mesh anchors into world-space triangle lists.
enum MeshExtractor {
    static func extract(_ anchors: [ARMeshAnchor]) -> [MeshData] {
        anchors.compactMap { (anchor: ARMeshAnchor) -> MeshData? in
            let geometry = anchor.geometry
            let vertices = geometry.vertices
            let faces = geometry.faces
            guard vertices.count > 0, faces.count > 0, faces.indexCountPerPrimitive == 3 else { return nil }

            let vertexData = vertices.buffer.contents()
            var points: [SIMD3<Float>] = []
            points.reserveCapacity(vertices.count)
            for i in 0..<vertices.count {
                let base = vertices.offset + vertices.stride * i
                let x = vertexData.load(fromByteOffset: base, as: Float.self)
                let y = vertexData.load(fromByteOffset: base + 4, as: Float.self)
                let z = vertexData.load(fromByteOffset: base + 8, as: Float.self)
                let world = anchor.transform * SIMD4<Float>(x, y, z, 1)
                points.append(SIMD3(world.x, world.y, world.z))
            }

            let indexData = faces.buffer.contents()
            let bytes = faces.bytesPerIndex
            var triangles: [SIMD3<UInt32>] = []
            triangles.reserveCapacity(faces.count)
            for i in 0..<faces.count {
                var triangle = SIMD3<UInt32>(0, 0, 0)
                for corner in 0..<3 {
                    let offset = (i * 3 + corner) * bytes
                    triangle[corner] = bytes == 4
                        ? indexData.load(fromByteOffset: offset, as: UInt32.self)
                        : UInt32(indexData.load(fromByteOffset: offset, as: UInt16.self))
                }
                triangles.append(triangle)
            }
            return MeshData(vertices: points, faces: triangles)
        }
    }
}
