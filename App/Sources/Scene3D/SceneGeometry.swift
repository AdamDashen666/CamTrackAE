import SceneKit
import UIKit
import simd

/// Colors of the "dark cockpit" design: white for normal, amber for limited tracking, red only while recording,
/// green only for feature points, RGB only for axes.
enum Palette {
    static let ink = UIColor(red: 0.961, green: 0.965, blue: 0.973, alpha: 1)
    static let tally = UIColor(red: 1.0, green: 0.231, blue: 0.188, alpha: 1)
    static let caution = UIColor(red: 1.0, green: 0.690, blue: 0.125, alpha: 1)
    static let points = UIColor(red: 0.188, green: 0.820, blue: 0.345, alpha: 1)
    static let axisX = UIColor(red: 1.0, green: 0.373, blue: 0.341, alpha: 1)
    static let axisY = UIColor(red: 0.239, green: 0.863, blue: 0.518, alpha: 1)
    static let axisZ = UIColor(red: 0.357, green: 0.549, blue: 1.0, alpha: 1)
    static let mesh = UIColor(red: 0.84, green: 0.86, blue: 0.90, alpha: 1)

    /// SceneKit blends in linear light, so a faint overlay looks much brighter than the same alpha in the design
    /// (which blends in sRGB). This alpha makes white over black look like `a` does in the design.
    static func linearAlpha(_ a: CGFloat) -> CGFloat {
        a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
    }

    /// White at the design's alpha, for SceneKit.
    static func white(_ a: CGFloat) -> UIColor {
        UIColor(white: 1, alpha: linearAlpha(a))
    }
}

/// Geometry builders shared by the live AR overlay and the 3D view.
enum SceneGeometry {
    // MARK: Materials

    static func flatMaterial(_ color: UIColor, writesDepth: Bool = true, readsDepth: Bool = true) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.isDoubleSided = true
        m.writesToDepthBuffer = writesDepth
        m.readsFromDepthBuffer = readsDepth
        return m
    }

    // MARK: Sources

    static func vertexSource(_ vertices: [SIMD3<Float>]) -> SCNGeometrySource {
        let data = vertices.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .vertex, vectorCount: vertices.count, usesFloatComponents: true,
                                 componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD3<Float>>.stride)
    }

    static func normalSource(_ normals: [SIMD3<Float>]) -> SCNGeometrySource {
        let data = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .normal, vectorCount: normals.count, usesFloatComponents: true,
                                 componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD3<Float>>.stride)
    }

    static func uvSource(_ uvs: [SIMD2<Float>]) -> SCNGeometrySource {
        let data = uvs.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .texcoord, vectorCount: uvs.count, usesFloatComponents: true,
                                 componentsPerVector: 2, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD2<Float>>.stride)
    }

    static func colorSource(_ colors: [SIMD4<Float>]) -> SCNGeometrySource {
        let data = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .color, vectorCount: colors.count, usesFloatComponents: true,
                                 componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                 dataStride: MemoryLayout<SIMD4<Float>>.stride)
    }

    static func element(_ indices: [UInt32], type: SCNGeometryPrimitiveType) -> SCNGeometryElement {
        let data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let perPrimitive: Int
        switch type {
        case .triangles: perPrimitive = 3
        case .line: perPrimitive = 2
        default: perPrimitive = 1
        }
        return SCNGeometryElement(data: data, primitiveType: type, primitiveCount: indices.count / perPrimitive,
                                  bytesPerIndex: MemoryLayout<UInt32>.size)
    }

    // MARK: Points

    private static var cachedIndices = Data()
    private static let indexLock = NSLock()

    /// 0, 1, 2 … as UInt32 bytes (shared, grows as needed).
    private static func sequentialIndices(_ count: Int) -> Data {
        indexLock.lock()
        defer { indexLock.unlock() }
        let needed = count * MemoryLayout<UInt32>.size
        if cachedIndices.count < needed {
            let capacity = max(count, Int(Double(cachedIndices.count / 4) * 1.5), 4096)
            let values = (0..<UInt32(capacity)).map { $0 }
            cachedIndices = values.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        return cachedIndices.prefix(needed)
    }

    /// Screen-sized dots (radius in points, clamped by SceneKit).
    static func points(_ points: [SIMD3<Float>], color: UIColor, minRadius: CGFloat, maxRadius: CGFloat) -> SCNGeometry {
        let element = SCNGeometryElement(data: Data(sequentialIndices(points.count)), primitiveType: .point,
                                         primitiveCount: points.count, bytesPerIndex: MemoryLayout<UInt32>.size)
        element.pointSize = 0.012
        element.minimumPointScreenSpaceRadius = minRadius
        element.maximumPointScreenSpaceRadius = maxRadius
        let geometry = SCNGeometry(sources: [vertexSource(points)], elements: [element])
        geometry.materials = [flatMaterial(color)]
        return geometry
    }

    // MARK: Lines and flat strokes

    /// One-pixel lines between vertex pairs.
    static func lines(_ vertices: [SIMD3<Float>], color: UIColor, writesDepth: Bool = true) -> SCNGeometry {
        let indices = (0..<UInt32(vertices.count)).map { $0 }
        let geometry = SCNGeometry(sources: [vertexSource(vertices)], elements: [element(indices, type: .line)])
        geometry.materials = [flatMaterial(color, writesDepth: writesDepth)]
        return geometry
    }

    /// Closed outline as one-pixel lines.
    static func loop(_ outline: [SIMD3<Float>], color: UIColor) -> SCNGeometry? {
        guard outline.count >= 2 else { return nil }
        var vertices: [SIMD3<Float>] = []
        vertices.reserveCapacity(outline.count * 2)
        for i in 0..<outline.count {
            vertices.append(outline[i])
            vertices.append(outline[(i + 1) % outline.count])
        }
        return lines(vertices, color: color, writesDepth: false)
    }

    /// Strokes of `width` in the XY plane (used for billboarded marks drawn in screen points).
    static func strokes(_ segments: [(SIMD2<Float>, SIMD2<Float>)], width: Float, color: UIColor) -> SCNGeometry {
        var vertices: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for (a, b) in segments {
            let d = b - a
            let length = simd_length(d)
            guard length > 0 else { continue }
            let n = SIMD2(-d.y, d.x) / length * (width / 2)
            let base = UInt32(vertices.count)
            vertices.append(SIMD3(a.x + n.x, a.y + n.y, 0))
            vertices.append(SIMD3(a.x - n.x, a.y - n.y, 0))
            vertices.append(SIMD3(b.x - n.x, b.y - n.y, 0))
            vertices.append(SIMD3(b.x + n.x, b.y + n.y, 0))
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        let geometry = SCNGeometry(sources: [vertexSource(vertices)], elements: [element(indices, type: .triangles)])
        geometry.materials = [flatMaterial(color, writesDepth: false, readsDepth: false)]
        return geometry
    }

    // MARK: Surfaces

    static func triangles(vertices: [SIMD3<Float>], normals: [SIMD3<Float>]? = nil, uvs: [SIMD2<Float>]? = nil,
                          colors: [SIMD4<Float>]? = nil, indices: [UInt32]) -> SCNGeometry {
        var sources = [vertexSource(vertices)]
        if let normals = normals, normals.count == vertices.count { sources.append(normalSource(normals)) }
        if let uvs = uvs, uvs.count == vertices.count { sources.append(uvSource(uvs)) }
        if let colors = colors, colors.count == vertices.count { sources.append(colorSource(colors)) }
        return SCNGeometry(sources: sources, elements: [element(indices, type: .triangles)])
    }

    /// Faint fill with a 25 cm grid, mapped from the plane's own XZ coordinates.
    static func planeFill(vertices: [SIMD3<Float>], triangles: [UInt32]) -> SCNGeometry {
        let uvs = vertices.map { SIMD2($0.x / 0.25, $0.z / 0.25) }
        let geometry = SceneGeometry.triangles(vertices: vertices, uvs: uvs, indices: triangles)
        let material = flatMaterial(.white, writesDepth: false)
        material.diffuse.contents = gridImage
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        material.diffuse.mipFilter = .linear
        material.diffuse.magnificationFilter = .linear
        material.diffuse.minificationFilter = .linear
        geometry.materials = [material]
        return geometry
    }

    /// One grid cell: a faint white fill and a brighter line along two edges (tiles into a grid).
    static let gridImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            Palette.white(0.07).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            Palette.white(0.30).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 2))
            context.fill(CGRect(x: 0, y: 0, width: 2, height: size.height))
        }
    }()

    // MARK: Markers

    /// A marker drawn at constant screen size: a 16 pt square with a cross, and the label "Null_01  3.90 米".
    /// The node faces the camera; call `ScreenScale.apply` every frame to keep its size in points.
    static func markerNode(name: String, detail: String) -> SCNNode {
        let root = SCNNode()
        root.name = "marker:" + name
        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .all
        root.constraints = [billboard]

        let h: Float = 8
        let reach: Float = 14
        let square: [(SIMD2<Float>, SIMD2<Float>)] = [
            (SIMD2(-h, -h), SIMD2(h, -h)), (SIMD2(h, -h), SIMD2(h, h)), (SIMD2(h, h), SIMD2(-h, h)), (SIMD2(-h, h), SIMD2(-h, -h)),
            (SIMD2(0, -reach), SIMD2(0, reach)), (SIMD2(-reach, 0), SIMD2(reach, 0))
        ]
        let shadow = SCNNode(geometry: strokes(square, width: 3.2, color: UIColor(white: 0, alpha: 0.5)))
        shadow.renderingOrder = 900
        let box = SCNNode(geometry: strokes(square, width: 1.5, color: .white))
        box.renderingOrder = 901
        root.addChildNode(shadow)
        root.addChildNode(box)

        let image = labelImage(title: name, detail: detail)
        let plane = SCNPlane(width: image.size.width, height: image.size.height)
        let material = flatMaterial(.white, writesDepth: false, readsDepth: false)
        material.diffuse.contents = image
        plane.materials = [material]
        let label = SCNNode(geometry: plane)
        label.name = "label"
        label.renderingOrder = 902
        label.simdPosition = SIMD3(12 + Float(image.size.width) / 2, 11 + Float(image.size.height) / 2, 0)
        root.addChildNode(label)
        return root
    }

    static func labelImage(title: String, detail: String) -> UIImage {
        let titleFont = UIFont.systemFont(ofSize: 13, weight: .semibold, width: .condensed)
        let detailFont = UIFont.systemFont(ofSize: 13, weight: .medium, width: .condensed)
        let titleText = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: Palette.ink])
        let detailText = NSAttributedString(string: detail, attributes: [.font: detailFont, .foregroundColor: Palette.ink.withAlphaComponent(0.68)])
        let titleSize = titleText.size()
        let detailSize = detail.isEmpty ? .zero : detailText.size()
        let gap: CGFloat = detail.isEmpty ? 0 : 6
        let size = CGSize(width: ceil(titleSize.width + gap + detailSize.width + 14), height: 21)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor(red: 0.063, green: 0.071, blue: 0.086, alpha: 0.86).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8).fill()
            titleText.draw(at: CGPoint(x: 7, y: (size.height - titleSize.height) / 2))
            if !detail.isEmpty {
                detailText.draw(at: CGPoint(x: 7 + titleSize.width + gap, y: (size.height - detailSize.height) / 2))
            }
        }
    }

    // MARK: Phone

    /// The phone's view frustum in its display frame (+X right, +Y up of the picture), depth `depth` meters.
    static func phoneNode(aspect: Float, tanHalfHeight: Float, depth: Float, recording: Bool) -> SCNNode {
        let color = recording ? Palette.tally : Palette.ink
        let hy = tanHalfHeight * depth
        let hx = hy * aspect
        let o = SIMD3<Float>(0, 0, 0)
        let c = [SIMD3<Float>(-hx, -hy, -depth), SIMD3<Float>(hx, -hy, -depth), SIMD3<Float>(hx, hy, -depth), SIMD3<Float>(-hx, hy, -depth)]
        var segments: [SIMD3<Float>] = []
        for corner in c { segments += [o, corner] }
        for i in 0..<4 { segments += [c[i], c[(i + 1) % 4]] }
        // A short tick on the top edge shows which way is up in the picture.
        segments += [SIMD3(-hx * 0.25, hy, -depth), SIMD3(0, hy * 1.25, -depth), SIMD3(0, hy * 1.25, -depth), SIMD3(hx * 0.25, hy, -depth)]
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: lines(segments, color: color)))
        let fill = triangles(vertices: c, indices: [0, 1, 2, 0, 2, 3])
        fill.materials = [flatMaterial(recording ? Palette.tally.withAlphaComponent(Palette.linearAlpha(0.2)) : Palette.white(0.12),
                                       writesDepth: false)]
        root.addChildNode(SCNNode(geometry: fill))
        let dot = SCNSphere(radius: CGFloat(depth * 0.06))
        dot.segmentCount = 12
        dot.materials = [flatMaterial(color)]
        root.addChildNode(SCNNode(geometry: dot))
        return root
    }

    // MARK: Path

    /// The camera path as a thin cross-shaped ribbon (visible from any side); amber where tracking was limited.
    static func path(_ path: [PathPoint], width: Float) -> SCNGeometry? {
        guard path.count >= 2 else { return nil }
        var vertices: [SIMD3<Float>] = []
        var colors: [SIMD4<Float>] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(path.count * 8)
        let normal = SIMD4<Float>(0.96, 0.965, 0.973, 0.9)
        let amber = SIMD4<Float>(1.0, 0.69, 0.125, 1)
        let up = SIMD3<Float>(0, 1, 0)
        for i in 0..<(path.count - 1) {
            let a = path[i].position, b = path[i + 1].position
            let d = b - a
            guard simd_length(d) > 1e-5 else { continue }
            var side = simd_cross(d, up)
            if simd_length(side) < 1e-6 { side = SIMD3(1, 0, 0) }
            side = simd_normalize(side) * (width / 2)
            let lift = simd_normalize(simd_cross(side, d)) * (width / 2)
            let color = path[i + 1].limited ? amber : normal
            for offset in [side, lift] {
                let base = UInt32(vertices.count)
                vertices += [a + offset, a - offset, b - offset, b + offset]
                colors += [color, color, color, color]
                indices += [base, base + 1, base + 2, base, base + 2, base + 3]
            }
        }
        guard !indices.isEmpty else { return nil }
        let geometry = triangles(vertices: vertices, colors: colors, indices: indices)
        geometry.materials = [flatMaterial(.white)]
        return geometry
    }

    // MARK: Ground grid and axes

    static func groundGrid(center: SIMD2<Float>, y: Float, halfSize: Float, step: Float) -> SCNNode {
        var minor: [SIMD3<Float>] = []
        var major: [SIMD3<Float>] = []
        let count = Int(halfSize / step)
        for i in -count...count {
            let offset = Float(i) * step
            let line = [SIMD3(center.x + offset, y, center.y - halfSize), SIMD3(center.x + offset, y, center.y + halfSize),
                        SIMD3(center.x - halfSize, y, center.y + offset), SIMD3(center.x + halfSize, y, center.y + offset)]
            if i % 2 == 0 { major += line } else { minor += line }
        }
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: lines(minor, color: Palette.white(0.06), writesDepth: false)))
        root.addChildNode(SCNNode(geometry: lines(major, color: Palette.white(0.12), writesDepth: false)))
        return root
    }

    static func axesNode(length: Float) -> SCNNode {
        let root = SCNNode()
        let axes: [(SIMD3<Float>, UIColor)] = [(SIMD3(length, 0, 0), Palette.axisX), (SIMD3(0, length, 0), Palette.axisY), (SIMD3(0, 0, length), Palette.axisZ)]
        for (end, color) in axes {
            root.addChildNode(SCNNode(geometry: lines([SIMD3(0, 0, 0), end], color: color)))
        }
        return root
    }
}

/// Keeps nodes drawn in "screen points" at a constant size on screen.
enum ScreenScale {
    /// World units per screen point at `position` for a camera with `projectionYScale` (m22) and a viewport
    /// `viewportHeight` pixels high on a screen with `contentScale` pixels per point.
    static func worldPerPoint(position: SIMD3<Float>, cameraPosition: SIMD3<Float>, cameraForward: SIMD3<Float>,
                              projectionYScale: Float, viewportHeight: Float, contentScale: Float) -> Float {
        let depth = max(simd_dot(position - cameraPosition, cameraForward), 0.05)
        guard projectionYScale > 0, viewportHeight > 0 else { return 0.001 }
        return 2 * depth * contentScale / (projectionYScale * viewportHeight)
    }
}
