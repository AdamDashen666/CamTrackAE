import ARKit
import SceneKit
import UIKit

/// Draws over the live AR picture: detected planes (faint white grid with an outline), placed markers
/// (white square, cross and the AE layer name, at constant screen size) and, optionally, ARKit's feature points.
/// Setters are called on the main thread; SceneKit calls the delegate methods on its render thread.
final class SceneVisualizer: NSObject, ARSCNViewDelegate {
    weak var session: ARSession?

    private let lock = NSLock()
    private var _showPlanes = true
    private var _showMarkers = true
    private var _showFeaturePoints = false
    private var _viewHeight: Float = 800
    private var labelDetails: [String: String] = [:]

    // SceneKit threads (guarded by nodeLock: ARKit's node callbacks and the render loop may run on different threads).
    private let nodeLock = NSLock()
    private var markerNodes: [SCNNode] = []
    private var planeNodes: [SCNNode] = []
    /// When each plane's overlay was last rebuilt.
    private var lastFill: [ObjectIdentifier: CFTimeInterval] = [:]
    private let featureNode = SCNNode()
    private var featureInstalled = false
    private var lastFeatureUpdate: TimeInterval = 0

    var showPlanes: Bool {
        get { locked { _showPlanes } }
        set { locked { _showPlanes = newValue } }
    }

    var showMarkers: Bool {
        get { locked { _showMarkers } }
        set { locked { _showMarkers = newValue } }
    }

    var showFeaturePoints: Bool {
        get { locked { _showFeaturePoints } }
        set { locked { _showFeaturePoints = newValue } }
    }

    /// Height of the AR view in points (keeps markers at a constant size on screen).
    var viewHeight: Float {
        get { locked { _viewHeight } }
        set { locked { _viewHeight = max(1, newValue) } }
    }

    /// The text after the layer name on a marker's label, e.g. "3.90 米". Set before adding the anchor.
    func setDetail(_ detail: String, forMarker name: String) {
        locked { labelDetails[name] = detail }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: ARSCNViewDelegate

    func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        if let plane = anchor as? ARPlaneAnchor {
            let node = SCNNode()
            node.name = "plane"
            fill(node, with: plane)
            node.isHidden = !showPlanes
            nodeLock.lock()
            planeNodes.append(node)
            nodeLock.unlock()
            return node
        }
        if let name = anchor.name, name.hasPrefix(ARCaptureController.nullPrefix) {
            let detail = locked { labelDetails[name] ?? "" }
            let node = SCNNode()
            let marker = SceneGeometry.markerNode(name: name, detail: detail)
            node.addChildNode(marker)
            node.isHidden = !showMarkers
            nodeLock.lock()
            markerNodes.append(marker)
            nodeLock.unlock()
            return node
        }
        return nil
    }

    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let plane = anchor as? ARPlaneAnchor else { return }
        // ARKit updates a growing plane many times a second, and this runs on the render thread right before a
        // frame: rebuild a plane's overlay at most four times a second.
        let now = CACurrentMediaTime()
        let key = ObjectIdentifier(node)
        nodeLock.lock()
        let due = now - (lastFill[key] ?? 0) >= 0.25
        if due { lastFill[key] = now }
        nodeLock.unlock()
        guard due else { return }
        fill(node, with: plane)
        node.isHidden = !showPlanes
    }

    func renderer(_ renderer: SCNSceneRenderer, didRemove node: SCNNode, for anchor: ARAnchor) {
        nodeLock.lock()
        markerNodes.removeAll { $0.parent == nil || $0.parent === node }
        planeNodes.removeAll { $0 === node }
        lastFill[ObjectIdentifier(node)] = nil
        nodeLock.unlock()
    }

    private func fill(_ node: SCNNode, with plane: ARPlaneAnchor) {
        node.childNodes.forEach { $0.removeFromParentNode() }
        let geometry = plane.geometry
        let triangles = geometry.triangleIndices.map { UInt32(max(0, Int($0))) }
        if geometry.vertices.count >= 3, triangles.count >= 3 {
            node.addChildNode(SCNNode(geometry: SceneGeometry.planeFill(vertices: geometry.vertices, triangles: triangles)))
        }
        if let edge = SceneGeometry.loop(geometry.boundaryVertices, color: Palette.white(0.78)) {
            node.addChildNode(SCNNode(geometry: edge))
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let (planes, markers, features, height) = locked { (_showPlanes, _showMarkers, _showFeaturePoints, _viewHeight) }
        nodeLock.lock()
        let planeList = planeNodes
        let markerList = markerNodes
        nodeLock.unlock()
        for node in planeList { node.isHidden = !planes }

        if let pov = renderer.pointOfView, let camera = pov.camera {
            let eye = pov.simdWorldPosition
            let forward = pov.simdWorldFront
            let yScale = Float(camera.projectionTransform.m22)
            for marker in markerList {
                marker.parent?.isHidden = !markers
                let s = ScreenScale.worldPerPoint(position: marker.simdWorldPosition, cameraPosition: eye, cameraForward: forward,
                                                  projectionYScale: yScale, viewportHeight: height, contentScale: 1)
                marker.simdScale = SIMD3(repeating: s)
            }
        }

        if !featureInstalled, let root = renderer.scene?.rootNode {
            root.addChildNode(featureNode)
            featureInstalled = true
        }
        featureNode.isHidden = !features
        guard features, time - lastFeatureUpdate > 1.0 / 15 else { return }
        lastFeatureUpdate = time
        let points = session?.currentFrame?.rawFeaturePoints?.points ?? []
        featureNode.geometry = points.isEmpty ? nil
            : SceneGeometry.points(points, color: Palette.points.withAlphaComponent(0.95), minRadius: 1.4, maxRadius: 1.4)
    }
}
