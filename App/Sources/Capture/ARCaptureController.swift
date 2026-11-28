import ARKit
import AVFoundation
import Combine
import ImageIO
import SceneKit
import UIKit

struct FPSMeter {
    private var lastTimestamp: TimeInterval?
    private(set) var fps: Double = 0

    mutating func add(_ timestamp: TimeInterval) {
        defer { lastTimestamp = timestamp }
        guard let previous = lastTimestamp else { return }
        let dt = timestamp - previous
        guard dt > 0.002, dt < 0.5 else { return }
        let instant = 1 / dt
        fps = fps == 0 ? instant : fps * 0.92 + instant * 0.08
    }
}

/// Runs the ARKit world-tracking session, shows it in an ARSCNView and records takes.
/// Published properties and public methods are main-thread only; ARKit callbacks run on `arQueue`.
final class ARCaptureController: NSObject, ObservableObject, ARSessionDelegate {
    static let nullPrefix = "Null_"
    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    @Published private(set) var trackingText = "准备中…"
    @Published private(set) var trackingGood = false
    @Published private(set) var isRunning = false
    @Published private(set) var isRecording = false
    @Published private(set) var isFinishing = false
    @Published private(set) var recordSeconds: Double = 0
    @Published private(set) var recordedFrames = 0
    @Published private(set) var filledFrames = 0
    @Published private(set) var measuredFPS: Double = 0
    @Published private(set) var nullCount = 0
    @Published private(set) var planeCount = 0
    @Published private(set) var formatText = ""
    /// Width / height of the sensor image of the running format (the preview is fitted to it).
    @Published private(set) var formatAspect: CGFloat = 16.0 / 9.0
    @Published private(set) var toast: String?
    @Published private(set) var thermalWarning = false
    let hasLiDAR: Bool

    private(set) lazy var sceneView: ARSCNView = self.makeSceneView()
    private let visualizer = SceneVisualizer()
    private let arQueue = DispatchQueue(label: "camtrack.ar.session", qos: .userInteractive)
    private var arSession: ARSession?

    // Main-thread state.
    private var settings = CaptureSettings()
    private var appliedSessionKey = ""
    private var nativeFPS = 30
    private var nullCounter = 0
    private var micGranted = false
    private var lockedExposure = false
    private var lockedWhiteBalance = false
    private var lockedFocus = false
    private var toastToken = 0

    // arQueue state.
    private var recorder: TakeRecorder?
    private var pendingStart: PendingStart?
    private var audioFormat: CMFormatDescription?
    private var fpsMeter = FPSMeter()
    private var lastPublish: TimeInterval = 0
    private var recordStart: TimeInterval?

    private struct PendingStart {
        let name: String
        let directory: URL
        let settings: CaptureSettings
        let fps: Int
        let nativeFPS: Int
        let lensAperture: Float?
        let audioWanted: Bool
        let fallbackRotation: DisplayRotation
        let systemVersion: String
    }

    override init() {
        hasLiDAR = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(thermalStateChanged),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }

    private func makeSceneView() -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.scene = SCNScene()
        view.delegate = visualizer
        view.automaticallyUpdatesLighting = false
        view.session.delegate = self
        view.session.delegateQueue = arQueue
        arSession = view.session
        return view
    }

    // MARK: Session

    func start(with settings: CaptureSettings) {
        self.settings = settings
        visualizer.showPlanes = settings.planeDetection
        guard Self.isSupported else {
            trackingText = "此设备不支持 ARKit"
            return
        }
        _ = sceneView
        prepareMicrophone { [weak self] in self?.runSession() }
    }

    func apply(settings newSettings: CaptureSettings) {
        let old = settings
        settings = newSettings
        visualizer.showPlanes = newSettings.planeDetection
        guard Self.isSupported, isRunning, !isRecording, !isFinishing else { return }
        if newSettings.audio && !old.audio && !micGranted {
            prepareMicrophone { [weak self] in self?.runSession() }
            return
        }
        if sessionKey(for: newSettings) != appliedSessionKey {
            runSession()
        } else if newSettings.fpsOverride != old.fpsOverride || newSettings.shutter != old.shutter {
            scheduleDeviceSetup()
        }
    }

    private func sessionKey(for s: CaptureSettings) -> String {
        "\(s.formatKey ?? "auto")|\(s.hdr)|\(s.audio && micGranted)|\(s.planeDetection)|\(s.sceneMesh && hasLiDAR)"
    }

    private func prepareMicrophone(_ completion: @escaping () -> Void) {
        guard settings.audio else {
            completion()
            return
        }
        let audioSession = AVAudioSession.sharedInstance()
        switch audioSession.recordPermission {
        case .granted:
            micGranted = true
            completion()
        case .denied:
            micGranted = false
            show("麦克风权限已关闭，将录制无声视频（可在系统设置里开启）")
            completion()
        default:
            audioSession.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    self.micGranted = granted
                    completion()
                }
            }
        }
    }

    private func runSession() {
        guard Self.isSupported, !isRecording, !isFinishing else { return }
        _ = sceneView
        guard let session = arSession else { return }
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = settings.planeDetection ? [.horizontal, .vertical] : []
        configuration.isLightEstimationEnabled = false
        configuration.environmentTexturing = .none
        configuration.isAutoFocusEnabled = true
        configuration.providesAudioData = settings.audio && micGranted
        if settings.sceneMesh && hasLiDAR {
            configuration.sceneReconstruction = .mesh
        }
        if let format = VideoFormatCatalog.format(for: settings.formatKey) {
            configuration.videoFormat = format
        }
        let format = configuration.videoFormat
        configuration.videoHDRAllowed = settings.hdr && format.isVideoHDRSupported
        nativeFPS = format.framesPerSecond
        if format.imageResolution.height > 0 {
            formatAspect = format.imageResolution.width / format.imageResolution.height
        }
        let fps = CaptureSettings.effectiveFPS(override: settings.fpsOverride, native: nativeFPS)
        formatText = "\(Int(format.imageResolution.width))×\(Int(format.imageResolution.height)) · \(fps) fps · \(settings.codec.shortName)"
            + (configuration.videoHDRAllowed ? " · HDR" : "")
        appliedSessionKey = sessionKey(for: settings)
        arQueue.async {
            self.audioFormat = nil
            self.fpsMeter = FPSMeter()
        }
        session.run(configuration, options: [])
        isRunning = true
        print("[CamTrackAE] session: \(formatText) audio=\(configuration.providesAudioData) mesh=\(settings.sceneMesh && hasLiDAR)")
        scheduleDeviceSetup()
    }

    /// Frame rate and shutter go to the capture device once ARKit has configured it.
    private func scheduleDeviceSetup() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.isRunning else { return }
            var problems: [String] = []
            let fps = CaptureSettings.effectiveFPS(override: self.settings.fpsOverride, native: self.nativeFPS)
            if let problem = CameraDeviceControl.applyFrameRate(fps) { problems.append(problem) }
            if self.settings.shutter > 0 {
                if let problem = CameraDeviceControl.applyShutter(denominator: self.settings.shutter) { problems.append(problem) }
            } else {
                CameraDeviceControl.restoreAutoExposure()
            }
            if !problems.isEmpty { self.show(problems.joined(separator: "\n")) }
        }
    }

    // MARK: Recording

    func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    func startRecording() {
        guard Self.isSupported, isRunning, !isRecording, !isFinishing else { return }
        TakeStorage.ensureRoot()
        let name = TakeStorage.newTakeName()
        let directory = TakeStorage.directory(for: name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            show("无法创建素材文件夹：\(error.localizedDescription)")
            return
        }
        let s = settings
        lockedExposure = s.lockExposure && s.shutter == 0
        lockedWhiteBalance = s.lockWhiteBalance
        lockedFocus = s.lockFocus
        CameraDeviceControl.lock(exposure: lockedExposure, whiteBalance: lockedWhiteBalance, focus: lockedFocus)
        let start = PendingStart(name: name, directory: directory, settings: s,
                                 fps: CaptureSettings.effectiveFPS(override: s.fpsOverride, native: nativeFPS),
                                 nativeFPS: nativeFPS, lensAperture: CameraDeviceControl.lensAperture,
                                 audioWanted: s.audio && micGranted, fallbackRotation: Self.interfaceRotation(),
                                 systemVersion: DeviceInfo.systemVersion)
        isRecording = true
        recordSeconds = 0
        recordedFrames = 0
        filledFrames = 0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        arQueue.async {
            self.recordStart = nil
            self.pendingStart = start
        }
        print("[CamTrackAE] recording requested: \(name)")
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        isFinishing = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        arQueue.async { self.finishRecording() }
    }

    func stopRecordingIfNeeded() {
        if isRecording { stopRecording() }
    }

    /// arQueue.
    private func finishRecording() {
        pendingStart = nil
        recordStart = nil
        guard let current = recorder else {
            DispatchQueue.main.async { self.finishUI(message: "录制时间太短，没有拍到画面") }
            return
        }
        recorder = nil
        let anchors = arSession?.currentFrame?.anchors ?? []
        let nulls = Self.nullRecords(from: anchors)
        let planes = Self.planeRecords(from: anchors)
        let meshes = current.config.includeMesh ? MeshExtractor.extract(anchors.compactMap { $0 as? ARMeshAnchor }) : []
        current.finish(nulls: nulls, planes: planes, meshes: meshes) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let info):
                    var message = "已保存 \(info.name)：\(info.frameCount) 帧"
                    if info.duplicatedFrames > 0 { message += "，补帧 \(info.duplicatedFrames)" }
                    self.finishUI(message: message)
                    TakeLibrary.shared.reload()
                case .failure(let error):
                    self.finishUI(message: "保存失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func finishUI(message: String) {
        isFinishing = false
        isRecording = false
        CameraDeviceControl.unlock(exposure: lockedExposure, whiteBalance: lockedWhiteBalance, focus: lockedFocus)
        lockedExposure = false
        lockedWhiteBalance = false
        lockedFocus = false
        show(message)
        if isRunning && sessionKey(for: settings) != appliedSessionKey { runSession() }
    }

    private func makeRecorder(_ start: PendingStart, frame: ARFrame) -> TakeRecorder {
        let cameraRotation = AEMath.rotationPart(AEMath.double4x4(frame.camera.transform))
        let rotation = AEMath.displayRotation(cameraRotation: cameraRotation, fallback: start.fallbackRotation)
        let s = start.settings
        let config = RecorderConfig(directory: start.directory,
                                    takeName: start.name,
                                    fps: start.fps,
                                    nativeFPS: start.nativeFPS,
                                    codec: s.codec,
                                    quality: s.quality,
                                    rotation: rotation,
                                    realTime: true,
                                    audioFormat: start.audioWanted ? audioFormat : nil,
                                    lensAperture: start.lensAperture,
                                    exportOptions: s.export,
                                    includeMesh: s.sceneMesh && hasLiDAR,
                                    isDemo: false,
                                    deviceModel: DeviceInfo.modelIdentifier,
                                    systemVersion: start.systemVersion,
                                    appVersion: DeviceInfo.appVersion)
        print("[CamTrackAE] recording \(start.name): rotation=\(rotation.rawValue) fps=\(start.fps) audio=\(config.audioFormat != nil)")
        return TakeRecorder(config: config)
    }

    private static func interfaceRotation() -> DisplayRotation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.interfaceOrientation {
        case .some(.portrait): return .r90
        case .some(.portraitUpsideDown): return .r270
        case .some(.landscapeLeft): return .r180
        default: return .r0
        }
    }

    // MARK: ARSessionDelegate (arQueue)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        fpsMeter.add(frame.timestamp)
        if let start = pendingStart {
            pendingStart = nil
            recordStart = frame.timestamp
            recorder = makeRecorder(start, frame: frame)
        }
        if let current = recorder {
            current.append(pixelBuffer: frame.capturedImage, meta: Self.meta(for: frame))
            if let error = current.failure {
                recorder = nil
                recordStart = nil
                current.cancel()
                let message = error.localizedDescription
                DispatchQueue.main.async { self.finishUI(message: "录制出错：\(message)") }
            }
        }
        if frame.timestamp - lastPublish >= 0.1 {
            lastPublish = frame.timestamp
            publish(frame)
        }
    }

    func session(_ session: ARSession, didOutputAudioSampleBuffer audioSampleBuffer: CMSampleBuffer) {
        if audioFormat == nil {
            audioFormat = CMSampleBufferGetFormatDescription(audioSampleBuffer)
        }
        recorder?.append(audio: audioSampleBuffer)
    }

    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async {
            if self.isRecording {
                self.stopRecording()
                self.show("相机被系统中断，已停止并保存录制")
            }
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        DispatchQueue.main.async {
            if self.isRecording { self.stopRecording() }
            self.show("AR 会话出错：\(message)")
        }
    }

    private func publish(_ frame: ARFrame) {
        let state = Self.describe(frame.camera.trackingState)
        var nulls = 0
        var planes = 0
        for anchor in frame.anchors {
            if anchor is ARPlaneAnchor {
                planes += 1
            } else if anchor.name?.hasPrefix(Self.nullPrefix) == true {
                nulls += 1
            }
        }
        let fps = fpsMeter.fps
        let written = recorder?.writtenFrames ?? 0
        let filled = recorder?.duplicatedCount ?? 0
        let seconds = recordStart.map { frame.timestamp - $0 } ?? 0
        let recording = recorder != nil
        DispatchQueue.main.async {
            self.trackingText = state.text
            self.trackingGood = state.good
            self.nullCount = nulls
            self.planeCount = planes
            self.measuredFPS = fps
            if recording {
                self.recordedFrames = written
                self.filledFrames = filled
                self.recordSeconds = seconds
            }
        }
    }

    private static func meta(for frame: ARFrame) -> FrameMeta {
        let tracking: Int
        switch frame.camera.trackingState {
        case .normal: tracking = 0
        case .limited: tracking = 1
        case .notAvailable: tracking = 2
        @unknown default: tracking = 1
        }
        var iso: Float?
        if let values = frame.exifData[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let first = values.first {
            iso = first.floatValue
        }
        return FrameMeta(timestamp: frame.timestamp, transform: frame.camera.transform, intrinsics: frame.camera.intrinsics,
                         exposure: frame.camera.exposureDuration, iso: iso, tracking: tracking)
    }

    static func describe(_ state: ARCamera.TrackingState) -> (text: String, good: Bool) {
        switch state {
        case .normal:
            return ("跟踪正常", true)
        case .notAvailable:
            return ("跟踪不可用", false)
        case .limited(let reason):
            switch reason {
            case .initializing: return ("初始化中：请缓慢移动手机", false)
            case .excessiveMotion: return ("移动过快", false)
            case .insufficientFeatures: return ("特征不足：请对准有纹理的地方", false)
            case .relocalizing: return ("重新定位中…", false)
            @unknown default: return ("跟踪受限", false)
            }
        @unknown default:
            return ("跟踪受限", false)
        }
    }

    // MARK: Markers

    /// Places a null where the screen point hits a surface (or 1 m in front of the camera).
    func placeNull(at point: CGPoint) {
        guard isRunning, let session = arSession else { return }
        if let query = sceneView.raycastQuery(from: point, allowing: .estimatedPlane, alignment: .any),
           let hit = session.raycast(query).first {
            let t = hit.worldTransform.columns.3
            addNull(at: SIMD3(t.x, t.y, t.z))
        } else {
            placeNullInFront()
        }
    }

    func placeNullAtCenter() {
        let bounds = sceneView.bounds
        placeNull(at: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func placeNullInFront() {
        guard let camera = arSession?.currentFrame?.camera else {
            show("跟踪还没准备好")
            return
        }
        let p = camera.transform * SIMD4<Float>(0, 0, -1, 1)
        addNull(at: SIMD3(p.x, p.y, p.z))
        show("没有找到表面，标记放在镜头前 1 米处")
    }

    /// The null stands upright (gravity aligned) and faces the camera, so layers parented to it face the viewer.
    private func addNull(at p: SIMD3<Float>) {
        guard let session = arSession else { return }
        var yaw: Float = 0
        if let c = session.currentFrame?.camera.transform.columns.3 {
            yaw = atan2(c.x - p.x, c.z - p.z)
        }
        var transform = matrix_identity_float4x4
        transform.columns.0 = SIMD4<Float>(cos(yaw), 0, -sin(yaw), 0)
        transform.columns.2 = SIMD4<Float>(sin(yaw), 0, cos(yaw), 0)
        transform.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
        nullCounter += 1
        let name = Self.nullPrefix + String(format: "%02d", nullCounter)
        session.add(anchor: ARAnchor(name: name, transform: transform))
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func clearNulls() {
        guard let session = arSession else { return }
        for anchor in session.currentFrame?.anchors ?? [] where anchor.name?.hasPrefix(Self.nullPrefix) == true {
            session.remove(anchor: anchor)
        }
        nullCounter = 0
    }

    static func nullRecords(from anchors: [ARAnchor]) -> [NullRecord] {
        anchors
            .filter { $0.name?.hasPrefix(nullPrefix) == true }
            .sorted { ($0.name ?? "") < ($1.name ?? "") }
            .map { NullRecord(name: $0.name ?? "Null", m: AEMath.columnMajor($0.transform)) }
    }

    static func planeRecords(from anchors: [ARAnchor]) -> [PlaneRecord] {
        let planes = anchors.compactMap { $0 as? ARPlaneAnchor }
            .sorted { $0.planeExtent.width * $0.planeExtent.height > $1.planeExtent.width * $1.planeExtent.height }
            .prefix(12)
        var horizontal = 0
        var vertical = 0
        var records: [PlaneRecord] = []
        for plane in planes {
            let isVertical = plane.alignment == .vertical
            let name: String
            if isVertical {
                vertical += 1
                name = String(format: "PlaneV_%02d", vertical)
            } else {
                horizontal += 1
                name = String(format: "PlaneH_%02d", horizontal)
            }
            records.append(PlaneRecord(name: name,
                                       alignment: isVertical ? "vertical" : "horizontal",
                                       m: AEMath.columnMajor(plane.transform),
                                       center: [plane.center.x, plane.center.y, plane.center.z],
                                       width: plane.planeExtent.width,
                                       height: plane.planeExtent.height,
                                       rotationY: plane.planeExtent.rotationOnYAxis))
        }
        return records
    }

    // MARK: Misc

    func show(_ message: String) {
        toastToken += 1
        let token = toastToken
        toast = message
        print("[CamTrackAE] \(message)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self = self, self.toastToken == token else { return }
            self.toast = nil
        }
    }

    @objc private func thermalStateChanged() {
        let state = ProcessInfo.processInfo.thermalState
        DispatchQueue.main.async {
            self.thermalWarning = state == .serious || state == .critical
        }
    }
}
