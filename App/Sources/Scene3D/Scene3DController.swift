import SceneKit
import SwiftUI
import UIKit
import simd

/// Renders a Scene3DModel with SceneKit: green feature points, plane outlines, the scanned mesh, markers,
/// the phone's frustum and its path. Camera presets: "follow" (the phone's own view, same framing as the
/// live picture), "top" and "orbit" (drag to rotate, pinch to zoom, double-tap to reset).
/// Published properties and public methods are main-thread only; scene updates run on SceneKit's render thread.
final class Scene3DController: NSObject, ObservableObject, SCNSceneRendererDelegate {
    enum Mode: String, CaseIterable, Identifiable {
        case follow
        case top
        case orbit

        var id: String { rawValue }

        var title: String {
            switch self {
            case .follow: return "跟随"
            case .top: return "俯视"
            case .orbit: return "自由"
            }
        }
    }

    @Published private(set) var mode: Mode
    /// Frames drawn so far (updated about once a second; shown in UI-test screenshots).
    @Published private(set) var renderedFrames = 0

    let model: Scene3DModel
    let allowsFollow: Bool
    private(set) lazy var view: SCNView = makeView()

    private let scene = SCNScene()
    private let cameraNode = SCNNode()
    private let pointsNode = SCNNode()
    private let planesRoot = SCNNode()
    private let meshRoot = SCNNode()
    private let markersRoot = SCNNode()
    private let pathNode = SCNNode()
    private let phoneRoot = SCNNode()
    private let phoneBody = SCNNode()
    private let gridRoot = SCNNode()

    // Render-thread state.
    private var appliedPoints = -1
    private var lastPointsBuild: TimeInterval = -10
    private var appliedPlanes = -1
    private var appliedShowPlanes = true
    private var appliedMesh = -1
    private var appliedMarkers = -1
    private var appliedPath = -1
    private var appliedPathDimmed = true
    private var planeNodes: [UUID: (node: SCNNode, version: Int)] = [:]
    private var meshNodes: [UUID: (node: SCNNode, version: Int)] = [:]
    private var phoneKey = ""
    private var gridKey = ""
    private var lastPosition = SIMD3<Float>(0, 0, 0)
    private var lastOrientation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
    private var lastProjection = matrix_identity_float4x4
    private var hasPose = false
    private var transition: (position: SIMD3<Float>, orientation: simd_quatf, projection: simd_float4x4, start: TimeInterval)?
    private var targetCenter = SIMD3<Float>(0, -0.6, -2)
    private var targetRadius: Float = 2
    private var lastBoundsTime: TimeInterval = -10
    private var lastTime: TimeInterval?
    private var meshLoaded = false
    private var frameCounter = 0
    private var lastStatsTime: TimeInterval = 0

    // Shared between the main thread (gestures, presets, layout) and the render thread.
    private let lock = NSLock()
    private var shared: Shared

    private struct Shared {
        var mode: Mode
        var yaw: Float = 0.62
        var pitch: Float = 0.42
        var distance: Float = 4.8
        var autoDistance = true
        /// Where the live picture sits inside the view (normalized, origin top-left); the follow camera frames it the same way.
        var viewfinder = CGRect(x: 0, y: 0, width: 1, height: 1)
        var viewHeight: Float = 400
        var wantsTransition = false
        var snap = true
        var center = SIMD3<Float>(0, -0.6, -2)
        var radius: Float = 2
        var eye = SIMD3<Float>(0, 0, 0)
    }

    private let background: UIColor

    init(model: Scene3DModel, allowsFollow: Bool, initialMode: Mode, background: UIColor = .black) {
        self.model = model
        self.allowsFollow = allowsFollow
        self.background = background
        let start = allowsFollow ? initialMode : (initialMode == .follow ? .orbit : initialMode)
        mode = start
        shared = Shared(mode: start)
        super.init()
    }

    private func makeView() -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        v.backgroundColor = background
        // 30 fps is enough for a view that follows the camera (ARKit delivers 30 or 60 frames a second) and halves
        // the GPU load next to the live AR view. UI tests run two simulators side by side on one CI machine, recording
        // the screen: there a 4× multisampled view made UI queries time out.
        let light = AppBootstrap.isUITesting
        v.antialiasingMode = light ? .none : .multisampling4X
        v.preferredFramesPerSecond = light ? 15 : 30
        v.allowsCameraControl = false
        // One accessibility element instead of SceneKit's element per node (that list makes UI-test snapshots slow).
        v.isAccessibilityElement = true
        v.accessibilityLabel = "3D 视图"
        buildScene()
        v.scene = scene
        v.pointOfView = cameraNode
        v.delegate = self
        // Paused until shown (setActive), so the hidden 3D view costs nothing.
        v.rendersContinuously = false
        v.isPlaying = false

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        v.addGestureRecognizer(pan)
        v.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:))))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        v.addGestureRecognizer(doubleTap)
        return v
    }

    private func buildScene() {
        scene.background.contents = background
        let camera = SCNCamera()
        camera.zNear = 0.02
        camera.zFar = 400
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 550
        scene.rootNode.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 650
        sun.simdOrientation = simd_quatf(angle: -1.0, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: 0.6, axis: SIMD3(0, 1, 0))
        scene.rootNode.addChildNode(sun)

        for node in [gridRoot, meshRoot, planesRoot, pathNode, pointsNode, phoneRoot, markersRoot] {
            scene.rootNode.addChildNode(node)
        }
        scene.rootNode.addChildNode(SceneGeometry.axesNode(length: 0.35))
        phoneRoot.addChildNode(phoneBody)
        phoneRoot.isHidden = true
    }

    // MARK: Main thread

    func setMode(_ newMode: Mode, animated: Bool = true) {
        let m = (!allowsFollow && newMode == .follow) ? .orbit : newMode
        lock.lock()
        if m == .orbit && shared.mode != .orbit { enterOrbitLocked(keepView: false) }
        shared.mode = m
        shared.wantsTransition = animated
        shared.snap = !animated
        lock.unlock()
        if mode != m { mode = m }
    }

    /// The 3D view's size and, for the follow camera, where the live picture sits inside it (both in points).
    func setLayout(viewSize: CGSize, viewfinder: CGRect) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        let normalized = CGRect(x: viewfinder.minX / viewSize.width, y: viewfinder.minY / viewSize.height,
                                width: viewfinder.width / viewSize.width, height: viewfinder.height / viewSize.height)
        lock.lock()
        shared.viewfinder = normalized
        shared.viewHeight = Float(viewSize.height)
        lock.unlock()
    }

    /// Pauses rendering while the view is hidden.
    func setActive(_ active: Bool) {
        view.isPlaying = active
        view.rendersContinuously = active
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: g.view)
        g.setTranslation(.zero, in: g.view)
        lock.lock()
        if shared.mode != .orbit { enterOrbitLocked(keepView: true) }
        shared.yaw -= Float(t.x) * 0.008
        shared.pitch = min(1.45, max(-1.2, shared.pitch + Float(t.y) * 0.006))
        lock.unlock()
        if mode != .orbit { mode = .orbit }
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        let s = Float(g.scale)
        g.scale = 1
        lock.lock()
        if shared.mode != .orbit { enterOrbitLocked(keepView: true) }
        if shared.autoDistance {
            shared.distance = max(2.5, shared.radius * 2.4)
            shared.autoDistance = false
        }
        shared.distance = min(80, max(0.4, shared.distance / max(s, 0.01)))
        lock.unlock()
        if mode != .orbit { mode = .orbit }
    }

    @objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
        lock.lock()
        shared.yaw = 0.62
        shared.pitch = 0.42
        shared.autoDistance = true
        shared.mode = .orbit
        shared.wantsTransition = true
        lock.unlock()
        if mode != .orbit { mode = .orbit }
    }

    /// Switches to orbit. With keepView the orbit starts where the camera is now, so a drag continues smoothly.
    private func enterOrbitLocked(keepView: Bool) {
        if keepView {
            let offset = shared.eye - shared.center
            let d = simd_length(offset)
            if d > 0.05 {
                shared.yaw = atan2(offset.x, offset.z)
                shared.pitch = min(1.45, max(-1.2, asin(max(-1, min(1, offset.y / d)))))
                shared.distance = min(80, max(0.4, d))
                shared.autoDistance = false
            }
        }
        shared.mode = .orbit
        shared.wantsTransition = true
    }

    // MARK: Render thread

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let state = model.snapshot()
        let dt = Float(min(0.1, max(0, time - (lastTime ?? time))))
        lastTime = time
        frameCounter += 1
        // The frame count is only shown in UI-test screenshots; publishing it would redraw the 3D layer every second.
        if AppBootstrap.isUITesting && time - lastStatsTime >= 1 {
            lastStatsTime = time
            let frames = frameCounter
            DispatchQueue.main.async { self.renderedFrames = frames }
        }
        applyContent(state, time: time)

        lock.lock()
        if shared.center != targetCenter || shared.radius != targetRadius {
            let k = min(1, dt * 3)
            shared.center += (targetCenter - shared.center) * k
            shared.radius += (targetRadius - shared.radius) * k
        }
        let control = shared
        shared.wantsTransition = false
        shared.snap = false
        lock.unlock()

        let viewport = renderer.currentViewport
        let aspect = viewport.height > 0 ? Float(viewport.width / viewport.height) : 1
        let goal = desiredPose(state, control: control, aspect: aspect)
        let goalPosition = SIMD3(goal.transform.columns.3.x, goal.transform.columns.3.y, goal.transform.columns.3.z)
        let goalOrientation = simd_quatf(goal.transform)

        if control.snap || !hasPose {
            transition = nil
        } else if control.wantsTransition {
            transition = (lastPosition, lastOrientation, lastProjection, time)
        }
        var position = goalPosition
        var orientation = goalOrientation
        var projection = goal.projection
        if let t = transition {
            let raw = Float((time - t.start) / 0.5)
            if raw >= 1 {
                transition = nil
            } else {
                let k = 1 - pow(1 - max(0, raw), 3)
                position = t.position + (goalPosition - t.position) * k
                orientation = simd_slerp(t.orientation, goalOrientation, k)
                projection = Matrix3D.mix(t.projection, goal.projection, k)
            }
        }
        cameraNode.simdPosition = position
        cameraNode.simdOrientation = orientation
        cameraNode.camera?.projectionTransform = SCNMatrix4(projection)
        lastPosition = position
        lastOrientation = orientation
        lastProjection = projection
        hasPose = true

        lock.lock()
        shared.eye = position
        lock.unlock()

        let forward = orientation.act(SIMD3<Float>(0, 0, -1))
        updatePhone(state, mode: control.mode, eye: position)
        let yScale = projection.columns.1.y
        for node in markersRoot.childNodes {
            let s = ScreenScale.worldPerPoint(position: node.simdPosition, cameraPosition: position, cameraForward: forward,
                                              projectionYScale: yScale, viewportHeight: control.viewHeight, contentScale: 1)
            node.simdScale = SIMD3(repeating: s)
        }
    }

    private func desiredPose(_ s: Scene3DState, control: Shared, aspect: Float) -> (transform: simd_float4x4, projection: simd_float4x4) {
        if control.mode == .follow, allowsFollow, let camera = s.camera {
            return Matrix3D.followCamera(camera, viewfinder: control.viewfinder)
        }
        let lens = Matrix3D.perspective(fovY: 50 * .pi / 180, aspect: aspect, near: 0.02, far: 400)
        let center = control.center
        if control.mode == .top {
            let height = max(3, control.radius * 2.8)
            return (Matrix3D.lookAt(eye: center + SIMD3(0, height, 0.001), target: center, up: SIMD3(0, 0, -1)), lens)
        }
        let distance = control.autoDistance ? max(2.5, control.radius * 2.4) : control.distance
        let direction = SIMD3(cos(control.pitch) * sin(control.yaw), sin(control.pitch), cos(control.pitch) * cos(control.yaw))
        return (Matrix3D.lookAt(eye: center + direction * distance, target: center, up: SIMD3(0, 1, 0)), lens)
    }

    private func updatePhone(_ s: Scene3DState, mode: Mode, eye: SIMD3<Float>) {
        guard let camera = s.camera else {
            phoneRoot.isHidden = true
            return
        }
        let size = camera.rotation.swapsAxes ? SIMD2(camera.sensorSize.y, camera.sensorSize.x) : camera.sensorSize
        let fy = camera.rotation.swapsAxes ? camera.intrinsics.x : camera.intrinsics.y
        let aspect = size.y > 0 ? size.x / size.y : 1.333
        let tanHalf = fy > 0 ? (size.y / 2) / fy : 0.4
        let key = "\(Int(aspect * 100))|\(Int(tanHalf * 100))|\(s.recording)"
        if key != phoneKey {
            phoneKey = key
            phoneBody.childNodes.forEach { $0.removeFromParentNode() }
            phoneBody.addChildNode(SceneGeometry.phoneNode(aspect: aspect, tanHalfHeight: tanHalf, depth: 0.16, recording: s.recording))
        }
        phoneRoot.simdTransform = camera.transform * Matrix3D.rotationZ(degrees: Float(camera.rotation.rawValue))
        let distance = simd_length(eye - camera.position)
        phoneBody.simdScale = SIMD3(repeating: min(5, max(1, distance / 3)))
        phoneRoot.isHidden = mode == .follow && transition == nil && allowsFollow
    }

    private func applyContent(_ s: Scene3DState, time: TimeInterval) {
        // Rebuilding the cloud (up to 150 000 points) costs a frame: at most twice a second.
        if s.pointsVersion != appliedPoints && time - lastPointsBuild >= 0.5 {
            appliedPoints = s.pointsVersion
            lastPointsBuild = time
            pointsNode.geometry = s.points.isEmpty ? nil
                : SceneGeometry.points(s.points, color: Palette.points, minRadius: 1.1, maxRadius: 2.2)
        }
        if s.planesVersion != appliedPlanes || s.showPlanes != appliedShowPlanes {
            appliedPlanes = s.planesVersion
            appliedShowPlanes = s.showPlanes
            syncPlanes(s.planes)
            planesRoot.isHidden = !s.showPlanes
        }
        if s.meshVersion != appliedMesh {
            appliedMesh = s.meshVersion
            syncMeshes(s.meshes, flash: s.scanning && meshLoaded)
            meshLoaded = true
        }
        if s.markersVersion != appliedMarkers {
            appliedMarkers = s.markersVersion
            markersRoot.childNodes.forEach { $0.removeFromParentNode() }
            for marker in s.markers {
                let node = SceneGeometry.markerNode(name: marker.name, detail: marker.detail)
                node.simdPosition = marker.position
                markersRoot.addChildNode(node)
            }
        }
        if s.pathVersion != appliedPath || s.pathDimmed != appliedPathDimmed {
            appliedPath = s.pathVersion
            appliedPathDimmed = s.pathDimmed
            pathNode.geometry = SceneGeometry.path(s.path, width: 0.014)
            pathNode.opacity = s.pathDimmed ? 0.45 : 1
        }
        if time - lastBoundsTime > 1 {
            lastBoundsTime = time
            updateBounds(s)
            updateGrid(s)
        }
    }

    private func syncPlanes(_ planes: [UUID: PlanePiece]) {
        for (id, entry) in planeNodes where planes[id] == nil {
            entry.node.removeFromParentNode()
            planeNodes[id] = nil
        }
        for (id, piece) in planes where planeNodes[id]?.version != piece.version {
            planeNodes[id]?.node.removeFromParentNode()
            let node = SCNNode()
            node.simdTransform = piece.transform
            if !piece.vertices.isEmpty, piece.triangles.count >= 3 {
                node.addChildNode(SCNNode(geometry: SceneGeometry.planeFill(vertices: piece.vertices, triangles: piece.triangles)))
            }
            if let edge = SceneGeometry.loop(piece.boundary, color: Palette.white(0.72)) {
                node.addChildNode(SCNNode(geometry: edge))
            }
            planesRoot.addChildNode(node)
            planeNodes[id] = (node, piece.version)
        }
    }

    private func syncMeshes(_ meshes: [UUID: MeshPiece], flash: Bool) {
        for (id, entry) in meshNodes where meshes[id] == nil {
            entry.node.removeFromParentNode()
            meshNodes[id] = nil
        }
        for (id, piece) in meshes where meshNodes[id]?.version != piece.version {
            meshNodes[id]?.node.removeFromParentNode()
            guard !piece.vertices.isEmpty, piece.triangles.count >= 3 else { continue }
            let geometry = SceneGeometry.triangles(vertices: piece.vertices, normals: piece.normals, indices: piece.triangles)
            let fill = SCNMaterial()
            fill.lightingModel = .lambert
            fill.diffuse.contents = Palette.mesh.withAlphaComponent(Palette.linearAlpha(0.24))
            fill.emission.contents = UIColor.black
            fill.isDoubleSided = true
            fill.writesToDepthBuffer = false
            geometry.materials = [fill]
            let node = SCNNode(geometry: geometry)
            node.simdTransform = piece.transform
            if let wireGeometry = geometry.copy() as? SCNGeometry {
                let wire = SceneGeometry.flatMaterial(Palette.white(0.16), writesDepth: false)
                wire.fillMode = .lines
                wireGeometry.materials = [wire]
                node.addChildNode(SCNNode(geometry: wireGeometry))
            }
            meshRoot.addChildNode(node)
            meshNodes[id] = (node, piece.version)
            if flash {
                let duration: CGFloat = 0.9
                node.runAction(SCNAction.customAction(duration: TimeInterval(duration)) { target, elapsed in
                    let k = max(0, 1 - elapsed / duration)
                    let material = target.geometry?.firstMaterial
                    material?.emission.contents = UIColor(red: 0.19 * k, green: 0.82 * k, blue: 0.35 * k, alpha: 1)
                    material?.diffuse.contents = Palette.mesh.withAlphaComponent(Palette.linearAlpha(0.24 + 0.3 * k))
                })
            }
        }
    }

    /// Center and size of what there is to look at (points, path, phone, mesh), for the top and orbit cameras.
    private func updateBounds(_ s: Scene3DState) {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var any = false
        func add(_ p: SIMD3<Float>) {
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return }
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
            any = true
        }
        let step = max(1, s.points.count / 4000)
        var i = 0
        while i < s.points.count {
            add(s.points[i])
            i += step
        }
        let pathStep = max(1, s.path.count / 500)
        i = 0
        while i < s.path.count {
            add(s.path[i].position)
            i += pathStep
        }
        if let camera = s.camera { add(camera.position) }
        for piece in s.meshes.values {
            add(SIMD3(piece.transform.columns.3.x, piece.transform.columns.3.y, piece.transform.columns.3.z))
        }
        for marker in s.markers { add(marker.position) }
        guard any else { return }
        targetCenter = (lo + hi) / 2
        let extent = hi - lo
        targetRadius = max(1, max(extent.x, extent.z) / 2)
    }

    private func updateGrid(_ s: Scene3DState) {
        var floor: Float?
        for piece in s.planes.values where piece.transform.columns.1.y > 0.9 {
            let y = piece.transform.columns.3.y
            floor = min(floor ?? y, y)
        }
        if floor == nil, let camera = s.camera { floor = camera.position.y - 1.4 }
        let y = floor ?? -1.4
        let cx = (targetCenter.x).rounded()
        let cz = (targetCenter.z).rounded()
        let key = "\(Int(cx))|\(Int(cz))|\(Int((y * 20).rounded()))"
        guard key != gridKey else { return }
        gridKey = key
        gridRoot.childNodes.forEach { $0.removeFromParentNode() }
        gridRoot.addChildNode(SceneGeometry.groundGrid(center: SIMD2(cx, cz), y: y, halfSize: 8, step: 0.5))
    }
}

/// Hosts a Scene3DController's SCNView in SwiftUI.
struct Scene3DContainer: UIViewRepresentable {
    let controller: Scene3DController

    func makeUIView(context: Context) -> SCNView { controller.view }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}
