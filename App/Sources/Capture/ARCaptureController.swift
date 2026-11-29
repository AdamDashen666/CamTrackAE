import ARKit
import AVFoundation
import Combine
import ImageIO
import SceneKit
import UIKit

/// What the reticle in the middle of the picture points at.
struct AimInfo: Equatable {
    /// "桌面", "地面", "表面" …
    var surface: String
    /// Meters from the phone.
    var distance: Float
    /// True when the ray hits a detected plane (the reticle's corners light up).
    var onPlane: Bool
    var point: SIMD3<Float>

    var text: String { "\(surface) \(String(format: "%.2f", distance)) 米" }
}

/// A marker placed with the marker button; becomes a 3D null (same name) in After Effects.
struct MarkerInfo: Identifiable, Equatable {
    var name: String
    var anchorID: UUID
    var position: SIMD3<Float>
    var distance: Float
    var surface: String

    var id: String { name }
    var detail: String { String(format: "%.2f 米", distance) }
}

struct TrackingSummary: Equatable {
    var good: Bool
    /// Text in the HUD.
    var short: String
    /// Banner shown while tracking is limited.
    var title: String
    var hint: String
}

enum ScanState: Equatable {
    case idle
    case scanning
    case done
}

/// Runs the ARKit world-tracking session, shows it in an ARSCNView, records takes, places markers,
/// scans the scene and feeds the 3D view. Without ARKit (the simulator) it shows a fixed demo scene.
/// Published properties and public methods are main-thread only; ARKit callbacks run on `arQueue`.
final class ARCaptureController: NSObject, ObservableObject, ARSessionDelegate {
    static let nullPrefix = "Null_"
    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    @Published private(set) var tracking = TrackingSummary(good: false, short: "准备中", title: "正在启动相机", hint: "")
    @Published private(set) var isRunning = false
    @Published private(set) var isRecording = false
    @Published private(set) var isFinishing = false
    /// Frame rate of the video timeline (for the timecode).
    @Published private(set) var recordFPS = 30
    @Published private(set) var formatText = ""
    /// Width / height of the sensor image of the running format (the preview is fitted to it).
    @Published private(set) var formatAspect: CGFloat = 16.0 / 9.0
    @Published private(set) var remainingText = "—"
    @Published private(set) var markers: [MarkerInfo] = []
    @Published private(set) var scanState: ScanState = .idle
    @Published private(set) var toast: String?
    @Published private(set) var thermalWarning = false
    /// The AR session stopped and the automatic restarts gave up: the capture screen says why and offers a retry.
    @Published private(set) var sessionFailure: SessionFailure?
    /// The AR session failed and is being started again.
    @Published private(set) var isRestarting = false
    /// The session was stopped to change the camera setup and starts again in a moment.
    @Published private(set) var isSwitching = false
    /// Reticle, position, counts, scan and recording progress (they change many times a second).
    let live = LiveReadout()
    /// No ARKit (simulator): the capture screen shows a demo scene and recording is disabled.
    @Published private(set) var isSimulated = false
    let hasLiDAR: Bool
    /// What the 3D view draws (live).
    let scene3D = Scene3DModel()
    /// The live 3D view (created on first use).
    private(set) lazy var viewer3D = Scene3DController(model: scene3D, allowsFollow: true, initialMode: .follow)

    var canRecord: Bool { Self.isSupported && isRunning && !isFinishing && scanState != .scanning }

    /// The tracking state deserves the amber warning: limited tracking, a restart, or a stopped session.
    var trackingAlert: Bool {
        (isRunning || isSimulated || isRestarting || isSwitching || sessionFailure != nil) && !tracking.good
    }

    private(set) lazy var sceneView: ARSCNView = self.makeSceneView()
    private let visualizer = SceneVisualizer()
    private let arQueue = DispatchQueue(label: "camtrack.ar.session", qos: .userInteractive)
    private var arSession: ARSession?

    // Main-thread state.
    private var didStart = false
    private var settings = CaptureSettings()
    private var appliedSessionKey = ""
    private var nativeFPS = 30
    private var formatWidth = 3840
    private var formatHeight = 2160
    private var micGranted = false
    private var lockedExposure = false
    private var lockedWhiteBalance = false
    private var lockedFocus = false
    private var toastToken = 0
    /// LiDAR scene reconstruction is on (only while scanning).
    private var reconstructing = false
    private var remainingTimer: Timer?
    private var simulationTimer: Timer?
    private var simulatedMeshQueue: [(UUID, MeshPiece)] = []
    /// Mesh area the simulated scan has built so far (the live readout keeps only what it shows).
    private var simulatedMeshArea = 0.0
    private var toldNoLiDAR = false
    private var recovery = SessionRecoveryPolicy()
    /// A restart is due (waits while a take is being saved).
    private var restartPending = false
    /// What the last restart turned off, for the message once the camera is back.
    private var restartNote: [String] = []
    /// Counts session runs (a stability check only applies to the run it was scheduled for).
    private var runGeneration = 0
    /// The running session captures sound.
    private var audioActive = false
    /// Counts pause-and-run switches (a later switch cancels the pending start of an earlier one).
    private var switchToken = 0

    // arQueue state.
    /// The first frame of a restarted session tells the main thread the camera is back.
    private var reportFirstFrame = false
    private var recorder: TakeRecorder?
    private var pendingStart: PendingStart?
    private var audioFormat: CMFormatDescription?
    private var lastPublish: TimeInterval = 0
    private var lastPointsPublish: TimeInterval = 0
    private var recordStart: TimeInterval?
    private var interfaceRotationQ: DisplayRotation = .r0
    /// Feature points by ARKit identifier (latest position), collected while tracking is normal.
    private var cloud: [UInt64: SIMD3<Float>] = [:]
    private var cloudChanged = false
    /// The 3D view is open: only then is the point cloud copied for it (up to 150 000 points).
    private var pointsShownQ = false
    private var scanningQ = false
    private var coverageDwell = [Double](repeating: 0, count: 24)
    private var meshAreas: [UUID: Float] = [:]
    private var lastPieceUpdate: [UUID: TimeInterval] = [:]
    private var pieceVersion = 0
    private var scannedMeshes: [UUID: MeshData] = [:]
    private var lastPathPoint: PathPoint?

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
        // Draws when ARKit delivers a frame (at the format's rate, set in startSession) instead of 60 times a second
        // whatever the camera rate: a 4K frame arrives only 30 times a second.
        view.rendersContinuously = false
        // SceneKit lists every node as an accessibility element; one element for the whole picture is enough
        // (the node list also makes UI-test snapshots slow).
        view.isAccessibilityElement = true
        view.accessibilityLabel = "实时画面"
        view.session.delegate = self
        view.session.delegateQueue = arQueue
        arSession = view.session
        visualizer.session = view.session
        return view
    }

    // MARK: Session

    func start(with settings: CaptureSettings) {
        guard !didStart else { return }
        didStart = true
        self.settings = settings
        applyOverlays(settings)
        startRemainingTimer()
        guard Self.isSupported else {
            startSimulation()
            if ProcessInfo.processInfo.environment["SIMULATE_SESSION_FAILURE"] == "1" { simulateSessionFailure() }
            return
        }
        _ = sceneView
        prepareMicrophone { [weak self] in self?.runSession() }
    }

    func apply(settings newSettings: CaptureSettings) {
        let old = settings
        settings = newSettings
        applyOverlays(newSettings)
        if isSimulated {
            simulateFormat()
            return
        }
        guard Self.isSupported, !isRecording, !isFinishing else {
            updateRemaining()
            return
        }
        let sessionChanged = newSettings.formatKey != old.formatKey || newSettings.hdr != old.hdr
            || newSettings.audio != old.audio || newSettings.planeDetection != old.planeDetection
        let shutterChanged = newSettings.shutter != old.shutter
        // A new choice gets a fresh start: what a failed session turned off is tried again.
        if sessionChanged || shutterChanged { recovery.reset() }
        if sessionFailure != nil || isRestarting {
            if sessionChanged || shutterChanged {
                retrySession()
            } else {
                updateFormatText()
                updateRemaining()
            }
            return
        }
        if isSwitching {
            // The pending start reads the settings when it runs.
            updateRemaining()
            return
        }
        guard isRunning else {
            updateRemaining()
            return
        }
        if newSettings.audio && !old.audio && !micGranted {
            prepareMicrophone { [weak self] in self?.runSession() }
            return
        }
        if sessionKey(for: newSettings) != appliedSessionKey {
            runSession()
        } else {
            if shutterChanged { scheduleDeviceSetup() }
            updateFormatText()
            updateRemaining()
        }
    }

    private func applyOverlays(_ s: CaptureSettings) {
        visualizer.showPlanes = s.planeDetection
        visualizer.showFeaturePoints = s.showFeaturePoints
        scene3D.update { $0.showPlanes = s.planeDetection }
    }

    /// The AR view's size changed (keeps markers at a constant size on screen).
    func setPreviewSize(_ size: CGSize) {
        visualizer.viewHeight = Float(size.height)
    }

    /// How the interface is rotated (the 3D follow view frames the picture the same way).
    func setInterfaceRotation(_ rotation: DisplayRotation) {
        arQueue.async { self.interfaceRotationQ = rotation }
        if isSimulated { simulateCamera(rotation: rotation) }
    }

    /// In the 3D view the live picture is a small inset; markers there would only clutter it.
    func setLiveInset(_ inset: Bool) {
        visualizer.showMarkers = !inset
        arQueue.async {
            self.pointsShownQ = inset
            if inset {
                // The 3D view gets the whole cloud on the next frame.
                self.cloudChanged = true
                self.lastPointsPublish = 0
            }
        }
    }

    private func sessionKey(for s: CaptureSettings) -> String {
        "\(s.formatKey ?? "auto")|\(s.hdr)|\(audioWanted(s))|\(s.planeDetection)|\(reconstructing && hasLiDAR)"
    }

    /// Sound is captured unless it is off, not allowed, or turned off after a failed session.
    private func audioWanted(_ s: CaptureSettings) -> Bool {
        s.audio && micGranted && !recovery.audioOff
    }

    /// The manual shutter is used unless it is automatic or turned off after a failed session.
    private var shutterActive: Bool { settings.shutter > 0 && !recovery.shutterOff }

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

    /// Runs the session with the current settings, without resetting tracking, so scans, markers and takes share one
    /// world. A running session is stopped first and started again a moment later: changing a running session
    /// (another video format, HDR, sound, scene reconstruction) failed on the user's iPhone with "Required sensor
    /// failed" every time, while starting a stopped session works. Quick changes in a row start it once.
    private func runSession() {
        guard Self.isSupported, !isRecording, !isFinishing else { return }
        _ = sceneView
        guard let session = arSession else { return }
        guard isRunning || isSwitching else {
            startSession(session)
            return
        }
        if isRunning {
            session.pause()
            isRunning = false
            live.setAim(nil)
        }
        isSwitching = true
        tracking = TrackingSummary(good: false, short: "切换中", title: "正在切换相机设置", hint: "")
        switchToken += 1
        let token = switchToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self, self.switchToken == token, self.isSwitching else { return }
            self.startSession(session)
        }
    }

    private func startSession(_ session: ARSession) {
        isSwitching = false
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = settings.planeDetection ? [.horizontal, .vertical] : []
        configuration.isLightEstimationEnabled = false
        configuration.environmentTexturing = .none
        configuration.isAutoFocusEnabled = true
        configuration.providesAudioData = audioWanted(settings)
        if reconstructing && hasLiDAR {
            configuration.sceneReconstruction = .mesh
        }
        if let format = VideoFormatCatalog.format(for: settings.formatKey) {
            configuration.videoFormat = format
        }
        let format = configuration.videoFormat
        configuration.videoHDRAllowed = settings.hdr && format.isVideoHDRSupported
        nativeFPS = format.framesPerSecond
        sceneView.preferredFramesPerSecond = max(1, format.framesPerSecond)
        formatWidth = Int(format.imageResolution.width)
        formatHeight = Int(format.imageResolution.height)
        if format.imageResolution.height > 0 {
            formatAspect = format.imageResolution.width / format.imageResolution.height
        }
        updateFormatText()
        appliedSessionKey = sessionKey(for: settings)
        audioActive = configuration.providesAudioData
        runGeneration += 1
        let restarting = isRestarting
        arQueue.async {
            self.audioFormat = nil
            self.reportFirstFrame = restarting
        }
        session.run(configuration, options: [])
        isRunning = true
        sessionFailure = nil
        updateRemaining()
        print("[CamTrackAE] session: \(formatText) audio=\(configuration.providesAudioData) mesh=\(reconstructing && hasLiDAR)")
        scheduleDeviceSetup()
    }

    // MARK: Failed sessions

    /// arQueue → main. Restarts the session (see SessionRecoveryPolicy) or shows why it stopped.
    private func handleSessionFailure(_ failure: SessionFailure) {
        isRunning = false
        isSwitching = false
        live.setAim(nil)
        restartPending = false
        if isRecording { stopRecording() }
        switch recovery.decide(after: failure, audioActive: audioActive, shutterActive: shutterActive) {
        case .restart(let turnedOff):
            isRestarting = true
            sessionFailure = nil
            restartNote = turnedOff
            tracking = TrackingSummary(good: false, short: "正在重启", title: failure.title, hint: "正在重新启动相机…")
            restartPending = true
            let delay = Double(recovery.failuresInARow)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.attemptRestart() }
        case .stop:
            isRestarting = false
            sessionFailure = failure
            tracking = TrackingSummary(good: false, short: "相机停止", title: failure.title, hint: failure.hint)
        }
    }

    /// Runs the session again once no take is being saved (finishUI calls it after saving).
    private func attemptRestart() {
        guard restartPending, !isFinishing else { return }
        restartPending = false
        runSession()
    }

    /// The first frame of a restarted session arrived.
    private func sessionRecovered() {
        guard isRestarting else { return }
        isRestarting = false
        show(restartNote.isEmpty ? "相机已恢复" : "相机已恢复，\(restartNote.joined(separator: "、"))已暂时关闭")
        restartNote = []
        let generation = runGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self = self, self.runGeneration == generation, self.isRunning else { return }
            self.recovery.markStable()
        }
    }

    /// The retry button: runs the session again with everything the user chose.
    func retrySession() {
        if isSimulated {
            sessionFailure = nil
            tracking = TrackingSummary(good: true, short: "跟踪稳定", title: "", hint: "")
            return
        }
        guard Self.isSupported, sessionFailure != nil || isRestarting else { return }
        recovery.reset()
        sessionFailure = nil
        isRestarting = true
        restartNote = []
        tracking = TrackingSummary(good: false, short: "正在重启", title: "正在重新启动相机", hint: "")
        restartPending = true
        attemptRestart()
    }

    /// UI tests (no ARKit): the stopped state a real device shows after the automatic restarts gave up.
    private func simulateSessionFailure() {
        let camera = NSError(domain: AVError.errorDomain, code: -11819,
                             userInfo: [NSLocalizedDescriptionKey: "Cannot Complete Action"])
        let error = NSError(domain: ARError.errorDomain, code: ARError.Code.sensorFailed.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Required sensor failed.", NSUnderlyingErrorKey: camera])
        let failure = SessionFailure(error: error)
        sessionFailure = failure
        tracking = TrackingSummary(good: false, short: "相机停止", title: failure.title, hint: failure.hint)
    }

    private func updateFormatText() {
        let fps = CaptureSettings.effectiveFPS(override: settings.fpsOverride, native: nativeFPS)
        recordFPS = fps
        let hdr = settings.hdr && (VideoFormatCatalog.option(for: settings.formatKey)?.hdrSupported ?? false)
        formatText = "\(formatWidth)×\(formatHeight) · \(fps) fps · \(settings.codec.shortName)" + (hdr ? " · HDR" : "")
    }

    /// The manual shutter goes to the capture device once ARKit has configured it. The camera's frame rate is left
    /// alone (see CameraDeviceControl); frame rates below the format's are thinned out by the recorder.
    private func scheduleDeviceSetup() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.isRunning else { return }
            if self.shutterActive {
                if let problem = CameraDeviceControl.applyShutter(denominator: self.settings.shutter) { self.show(problem) }
            } else {
                CameraDeviceControl.restoreAutoExposure()
            }
        }
    }

    // MARK: Remaining recording time

    private func startRemainingTimer() {
        updateRemaining()
        remainingTimer?.invalidate()
        remainingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.updateRemaining()
        }
    }

    /// The free-space query can take a good part of a second, so it runs off the main thread.
    private func updateRemaining() {
        let fps = CaptureSettings.effectiveFPS(override: settings.fpsOverride, native: nativeFPS)
        let rate = CaptureSettings.estimatedBytesPerSecond(width: formatWidth, height: formatHeight, fps: fps,
                                                           codec: settings.codec, quality: settings.quality, audio: settings.audio)
        DispatchQueue.global(qos: .utility).async {
            let free = TakeStorage.availableBytes()
            DispatchQueue.main.async {
                let text = free.map { rate > 0 ? CaptureSettings.durationText(seconds: Double($0) / rate) : "—" } ?? "—"
                if self.remainingText != text { self.remainingText = text }
            }
        }
    }

    // MARK: Recording

    func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    func startRecording() {
        guard canRecord, !isRecording else {
            if isSimulated { show("模拟器没有相机，不能录制；请在 iPhone 上拍摄") }
            return
        }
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
        lockedExposure = s.lockExposure && !shutterActive
        lockedWhiteBalance = s.lockWhiteBalance
        lockedFocus = s.lockFocus
        CameraDeviceControl.lock(exposure: lockedExposure, whiteBalance: lockedWhiteBalance, focus: lockedFocus)
        let fps = CaptureSettings.effectiveFPS(override: s.fpsOverride, native: nativeFPS)
        let start = PendingStart(name: name, directory: directory, settings: s, fps: fps,
                                 nativeFPS: nativeFPS, lensAperture: CameraDeviceControl.lensAperture,
                                 audioWanted: audioActive, fallbackRotation: Self.interfaceRotation(),
                                 systemVersion: DeviceInfo.systemVersion)
        isRecording = true
        recordFPS = fps
        live.resetRecording()
        scene3D.update { s in
            s.recording = true
            s.path = []
            s.pathDimmed = false
            s.pathVersion += 1
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        arQueue.async {
            self.recordStart = nil
            self.lastPathPoint = nil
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
        let points = Array(cloud.values)
        let meshes = Array(scannedMeshes.values)
        current.finish(nulls: nulls, planes: planes, meshes: meshes, points: points) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let info):
                    let limited = info.frames.filter { $0.s != 0 }.count
                    var message = String(format: "已保存 %.1f 秒，%d 帧", info.duration, info.frameCount)
                    message += limited > 0 ? "，其中 \(limited) 帧跟踪受限" : "，跟踪全程稳定"
                    if info.duplicatedFrames > 0 { message += "，补帧 \(info.duplicatedFrames)" }
                    if info.meshFile != nil { message += "，带场景网格" }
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
        scene3D.update { s in
            s.recording = false
            s.pathDimmed = true
            s.pathVersion += 1
        }
        CameraDeviceControl.unlock(exposure: lockedExposure, whiteBalance: lockedWhiteBalance, focus: lockedFocus)
        lockedExposure = false
        lockedWhiteBalance = false
        lockedFocus = false
        show(message)
        updateRemaining()
        if restartPending {
            attemptRestart()
        } else if isRunning && sessionKey(for: settings) != appliedSessionKey {
            runSession()
        }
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
                                    isDemo: false,
                                    deviceModel: DeviceInfo.modelIdentifier,
                                    systemVersion: start.systemVersion,
                                    appVersion: DeviceInfo.appVersion)
        print("[CamTrackAE] recording \(start.name): rotation=\(rotation.rawValue) fps=\(start.fps) audio=\(config.audioFormat != nil)")
        return TakeRecorder(config: config)
    }

    private static func interfaceRotation() -> DisplayRotation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return rotation(for: scene?.interfaceOrientation ?? .landscapeRight)
    }

    static func rotation(for orientation: UIInterfaceOrientation) -> DisplayRotation {
        switch orientation {
        case .portrait: return .r90
        case .portraitUpsideDown: return .r270
        case .landscapeLeft: return .r180
        default: return .r0
        }
    }

    // MARK: ARSessionDelegate (arQueue)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if reportFirstFrame {
            reportFirstFrame = false
            DispatchQueue.main.async { self.sessionRecovered() }
        }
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

        var normal = false
        if case .normal = frame.camera.trackingState { normal = true }
        let k = frame.camera.intrinsics
        let pose = CameraPose3D(transform: frame.camera.transform,
                                intrinsics: SIMD4(k.columns.0.x, k.columns.1.y, k.columns.2.x, k.columns.2.y),
                                sensorSize: SIMD2(Float(frame.camera.imageResolution.width), Float(frame.camera.imageResolution.height)),
                                rotation: interfaceRotationQ,
                                limited: !normal)
        scene3D.update { $0.camera = pose }

        if normal, let raw = frame.rawFeaturePoints {
            let ids = raw.identifiers
            let pts = raw.points
            let count = min(ids.count, pts.count)
            let room = cloud.count < 150_000
            for i in 0..<count where room || cloud[ids[i]] != nil {
                cloud[ids[i]] = pts[i]
            }
            if count > 0 { cloudChanged = true }
        }
        // Copying the cloud (up to 150 000 points) is only worth it while the 3D view shows it.
        if pointsShownQ && cloudChanged && frame.timestamp - lastPointsPublish >= 0.5 {
            lastPointsPublish = frame.timestamp
            cloudChanged = false
            let points = Array(cloud.values)
            scene3D.update { s in
                s.points = points
                s.pointsVersion += 1
            }
        }

        if frame.timestamp - lastPublish >= 0.1 {
            lastPublish = frame.timestamp
            publish(frame, session: session, pose: pose, normal: normal)
        }
    }

    func session(_ session: ARSession, didOutputAudioSampleBuffer audioSampleBuffer: CMSampleBuffer) {
        if audioFormat == nil {
            audioFormat = CMSampleBufferGetFormatDescription(audioSampleBuffer)
        }
        recorder?.append(audio: audioSampleBuffer)
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        handle(anchors, force: true)
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        handle(anchors, force: false)
    }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        let planes = anchors.compactMap { $0 as? ARPlaneAnchor }.map { $0.identifier }
        guard !planes.isEmpty else { return }
        scene3D.update { s in
            for id in planes { s.planes[id] = nil }
            s.planesVersion += 1
        }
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
        let failure = SessionFailure(error: error)
        print("[CamTrackAE] session failed: \(failure.codes) \(error)")
        DispatchQueue.main.async { self.handleSessionFailure(failure) }
    }

    /// Plane and mesh anchors for the 3D view (rate-limited per anchor).
    private func handle(_ anchors: [ARAnchor], force: Bool) {
        let now = CACurrentMediaTime()
        var planePieces: [(UUID, PlanePiece)] = []
        var meshPieces: [(UUID, MeshPiece)] = []
        for anchor in anchors {
            let id = anchor.identifier
            if let plane = anchor as? ARPlaneAnchor {
                guard force || now - (lastPieceUpdate[id] ?? 0) > 0.3 else { continue }
                lastPieceUpdate[id] = now
                pieceVersion += 1
                planePieces.append((id, Self.planePiece(plane, version: pieceVersion)))
            } else if let mesh = anchor as? ARMeshAnchor {
                guard force || now - (lastPieceUpdate[id] ?? 0) > 0.5 else { continue }
                lastPieceUpdate[id] = now
                pieceVersion += 1
                if let piece = MeshExtractor.piece(mesh, version: pieceVersion) {
                    meshPieces.append((id, piece))
                    meshAreas[id] = MeshExtractor.area(vertices: piece.vertices, triangles: piece.triangles)
                }
            }
        }
        if !planePieces.isEmpty {
            scene3D.update { s in
                for (id, piece) in planePieces { s.planes[id] = piece }
                s.planesVersion += 1
            }
        }
        if !meshPieces.isEmpty {
            scene3D.update { s in
                for (id, piece) in meshPieces { s.meshes[id] = piece }
                s.meshVersion += 1
            }
        }
    }

    static func planePiece(_ plane: ARPlaneAnchor, version: Int) -> PlanePiece {
        let g = plane.geometry
        return PlanePiece(transform: plane.transform, vertices: g.vertices,
                          triangles: g.triangleIndices.map { UInt32(max(0, Int($0))) },
                          boundary: g.boundaryVertices, version: version)
    }

    private func publish(_ frame: ARFrame, session: ARSession, pose: CameraPose3D, normal: Bool) {
        let state = Self.describe(frame.camera.trackingState)
        var planes = 0
        for anchor in frame.anchors where anchor is ARPlaneAnchor { planes += 1 }
        let written = recorder?.writtenFrames ?? 0
        let runs = recorder?.trackingRuns ?? []
        let recording = recorder != nil
        let aim = Self.aim(frame: frame, session: session)
        let position = pose.position

        if recording {
            let point = PathPoint(position: position, limited: !normal)
            if lastPathPoint == nil || simd_distance(lastPathPoint!.position, position) > 0.005 || lastPathPoint!.limited != point.limited {
                lastPathPoint = point
                scene3D.update { s in
                    s.path.append(point)
                    s.pathVersion += 1
                }
            }
        }

        var coverage: Double?
        if scanningQ {
            if normal {
                let f = pose.forward
                let yaw = atan2(f.x, -f.z)
                let pitch = asin(max(-1, min(1, f.y)))
                let yawBin = min(11, max(0, Int((yaw + .pi) / (2 * .pi) * 12)))
                let band = pitch < -0.26 ? 0 : 1
                coverageDwell[band * 12 + yawBin] += 0.1
            }
            let visited = coverageDwell.filter { $0 >= 0.4 }.count
            coverage = min(1, Double(visited) / 8)
        }
        let area = Double(meshAreas.values.reduce(0, +))
        let points = cloud.count

        // Only what changed on screen is set: the controller's changes redraw the whole capture screen, the live
        // readout's only the small views showing it.
        DispatchQueue.main.async {
            // A frame from before a pause must not cover the "switching" or "restarting" state.
            guard self.isRunning else { return }
            if self.tracking != state { self.tracking = state }
            let live = self.live
            live.setCounts(points: points, planes: planes)
            live.setAim(aim)
            live.setCameraPosition(position)
            if let coverage = coverage, self.scanState == .scanning {
                live.setScan(coverage: coverage, meshArea: area)
            }
            if recording {
                live.setRecording(frames: written, runs: runs)
            }
        }
    }

    /// What the center of the picture points at: a detected plane, else ARKit's estimated surface.
    static func aim(frame: ARFrame, session: ARSession) -> AimInfo? {
        let center = CGPoint(x: 0.5, y: 0.5)
        let c = frame.camera.transform.columns.3
        let eye = SIMD3<Float>(c.x, c.y, c.z)
        var hit = session.raycast(frame.raycastQuery(from: center, allowing: .existingPlaneGeometry, alignment: .any)).first
        var onPlane = hit != nil
        if hit == nil {
            hit = session.raycast(frame.raycastQuery(from: center, allowing: .estimatedPlane, alignment: .any)).first
            onPlane = false
        }
        guard let result = hit else { return nil }
        let t = result.worldTransform.columns.3
        let point = SIMD3<Float>(t.x, t.y, t.z)
        var surface = "表面"
        if let plane = result.anchor as? ARPlaneAnchor { surface = surfaceName(plane) }
        return AimInfo(surface: surface, distance: simd_distance(point, eye), onPlane: onPlane, point: point)
    }

    static func surfaceName(_ plane: ARPlaneAnchor) -> String {
        if ARPlaneAnchor.isClassificationSupported {
            switch plane.classification {
            case .wall: return "墙面"
            case .floor: return "地面"
            case .ceiling: return "天花板"
            case .table: return "桌面"
            case .seat: return "座椅"
            case .window: return "窗户"
            case .door: return "门"
            default: break
            }
        }
        return plane.alignment == .vertical ? "竖直面" : "平面"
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

    static func describe(_ state: ARCamera.TrackingState) -> TrackingSummary {
        switch state {
        case .normal:
            return TrackingSummary(good: true, short: "跟踪稳定", title: "", hint: "")
        case .notAvailable:
            return TrackingSummary(good: false, short: "跟踪不可用", title: "跟踪暂不可用", hint: "请稍等，慢慢移动手机")
        case .limited(let reason):
            switch reason {
            case .initializing:
                return TrackingSummary(good: false, short: "初始化", title: "正在初始化跟踪", hint: "慢慢移动手机，对准有纹理的地方")
            case .excessiveMotion:
                return TrackingSummary(good: false, short: "跟踪受限", title: "移动太快，跟踪受限", hint: "慢一点移动")
            case .insufficientFeatures:
                return TrackingSummary(good: false, short: "跟踪受限", title: "特征不足，跟踪受限", hint: "对准有纹理的地方，慢一点移动")
            case .relocalizing:
                return TrackingSummary(good: false, short: "重新定位", title: "正在重新定位", hint: "回到之前拍过的地方")
            @unknown default:
                return TrackingSummary(good: false, short: "跟踪受限", title: "跟踪受限", hint: "慢一点移动")
            }
        @unknown default:
            return TrackingSummary(good: false, short: "跟踪受限", title: "跟踪受限", hint: "慢一点移动")
        }
    }

    // MARK: Markers

    /// Places a marker where the reticle points (or 1 m in front of the phone when no surface is found).
    func placeMarker() {
        if isSimulated {
            simulatePlaceMarker()
            return
        }
        guard isRunning, let session = arSession, let frame = session.currentFrame else {
            show("跟踪还没准备好")
            return
        }
        let c = frame.camera.transform.columns.3
        let eye = SIMD3<Float>(c.x, c.y, c.z)
        if let hit = Self.aim(frame: frame, session: session) {
            addMarker(at: hit.point, eye: eye, surface: hit.surface, distance: hit.distance, session: session)
        } else {
            let p = frame.camera.transform * SIMD4<Float>(0, 0, -1, 1)
            addMarker(at: SIMD3(p.x, p.y, p.z), eye: eye, surface: "前方", distance: 1, session: session)
        }
    }

    private func nextMarkerName() -> String {
        let used = markers.compactMap { Int($0.name.dropFirst(Self.nullPrefix.count)) }
        return Self.nullPrefix + String(format: "%02d", (used.max() ?? 0) + 1)
    }

    /// The null stands upright (gravity aligned) and faces the camera, so layers parented to it face the viewer.
    private func addMarker(at p: SIMD3<Float>, eye: SIMD3<Float>, surface: String, distance: Float, session: ARSession) {
        let yaw = atan2(eye.x - p.x, eye.z - p.z)
        var transform = matrix_identity_float4x4
        transform.columns.0 = SIMD4<Float>(cos(yaw), 0, -sin(yaw), 0)
        transform.columns.2 = SIMD4<Float>(sin(yaw), 0, cos(yaw), 0)
        transform.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
        let name = nextMarkerName()
        let anchor = ARAnchor(name: name, transform: transform)
        let marker = MarkerInfo(name: name, anchorID: anchor.identifier, position: p, distance: distance, surface: surface)
        visualizer.setDetail(marker.detail, forMarker: name)
        session.add(anchor: anchor)
        markers.append(marker)
        syncMarkers3D()
        show("已放置 \(name)，\(surface) \(String(format: "%.2f", distance)) 米")
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func undoMarker() {
        guard let last = markers.last else {
            show("还没有标记")
            return
        }
        if let session = arSession, let anchor = session.currentFrame?.anchors.first(where: { $0.identifier == last.anchorID }) {
            session.remove(anchor: anchor)
        }
        markers.removeLast()
        syncMarkers3D()
        show("已撤销 \(last.name)，还剩 \(markers.count) 个标记")
    }

    func clearMarkers() {
        guard !markers.isEmpty else {
            show("还没有标记")
            return
        }
        if let session = arSession {
            for anchor in session.currentFrame?.anchors ?? [] where anchor.name?.hasPrefix(Self.nullPrefix) == true {
                session.remove(anchor: anchor)
            }
        }
        markers.removeAll()
        syncMarkers3D()
        show("已清除全部标记")
    }

    private func syncMarkers3D() {
        let list = markers.map { Marker3D(name: $0.name, position: $0.position, detail: $0.detail) }
        scene3D.update { s in
            s.markers = list
            s.markersVersion += 1
        }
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

    // MARK: Scanning

    func toggleScan() {
        if scanState == .scanning { finishScan() } else { startScan() }
    }

    /// Starts building the scene: LiDAR phones reconstruct a mesh, others only collect feature points.
    /// Tracking is not reset, so the scan and the takes recorded after it share one coordinate system.
    func startScan() {
        guard !isRecording, !isFinishing, scanState != .scanning else { return }
        if isSimulated {
            simulateScanStart()
            return
        }
        guard isRunning else {
            show("跟踪还没准备好")
            return
        }
        scanState = .scanning
        if live.scanCoverage >= 1 { live.setScan(coverage: 0.99, meshArea: live.meshArea) }
        scene3D.update { $0.scanning = true }
        arQueue.async { self.scanningQ = true }
        if hasLiDAR {
            if !reconstructing {
                reconstructing = true
                runSession()
            }
        } else if !toldNoLiDAR {
            toldNoLiDAR = true
            show("这台设备没有 LiDAR，扫描只能得到跟踪点，没有网格")
        }
    }

    /// Keeps a copy of the mesh (for the takes recorded afterwards) and turns reconstruction off again.
    func finishScan() {
        guard scanState == .scanning else { return }
        scanState = .done
        scene3D.update { $0.scanning = false }
        if isSimulated {
            simulationTimer?.invalidate()
            show("场景已保存，之后录的素材都带着这份网格")
            return
        }
        let lidar = hasLiDAR
        arQueue.async {
            self.scanningQ = false
            for anchor in self.arSession?.currentFrame?.anchors ?? [] {
                guard let mesh = anchor as? ARMeshAnchor, let data = MeshExtractor.extract(mesh) else { continue }
                self.scannedMeshes[mesh.identifier] = data
            }
            let area = PointCloudIO.area(of: Array(self.scannedMeshes.values))
            DispatchQueue.main.async {
                if lidar { self.live.setScan(coverage: self.live.scanCoverage, meshArea: area) }
                if self.reconstructing {
                    self.reconstructing = false
                    self.runSession()
                }
            }
        }
        show(lidar ? "场景已保存，之后录的素材都带着这份网格" : "跟踪点已保存，之后录的素材都带着它们")
    }

    // MARK: Simulator (no ARKit)

    private func startSimulation() {
        isSimulated = true
        isRunning = false
        tracking = TrackingSummary(good: true, short: "跟踪稳定", title: "", hint: "")
        formatWidth = 3840
        formatHeight = 2160
        formatAspect = 16.0 / 9.0
        nativeFPS = 30
        simulateFormat()
        let room = SimulatedRoom.shared
        live.setAim(AimInfo(surface: "桌面", distance: room.aimDistance, onPlane: true, point: room.aimPoint))
        markers = room.markers.enumerated().map { index, p in
            MarkerInfo(name: Self.nullPrefix + String(format: "%02d", index + 1), anchorID: UUID(), position: p,
                       distance: simd_distance(p, room.camera.position), surface: index == 0 ? "桌面" : "地面")
        }
        live.setCounts(points: room.points.count, planes: room.planes.count)
        live.setCameraPosition(room.camera.position)
        scene3D.update { s in
            s.points = room.points
            s.pointsVersion += 1
            for (id, piece) in room.planes { s.planes[id] = piece }
            s.planesVersion += 1
            s.camera = room.camera
            s.path = room.path
            s.pathDimmed = true
            s.pathVersion += 1
        }
        syncMarkers3D()
        print("[CamTrackAE] no ARKit: showing the simulated scene")
    }

    private func simulateFormat() {
        let option = VideoFormatCatalog.option(for: settings.formatKey)
        formatWidth = option?.width ?? 3840
        formatHeight = option?.height ?? 2160
        nativeFPS = option?.fps ?? 30
        formatAspect = CGFloat(formatWidth) / CGFloat(max(formatHeight, 1))
        updateFormatText()
        updateRemaining()
    }

    private func simulateCamera(rotation: DisplayRotation) {
        var camera = SimulatedRoom.shared.camera
        camera.rotation = rotation
        if rotation.swapsAxes {
            // Portrait: the same phone held upright looks a little further down at the table.
            camera.transform = SimulatedRoom.shared.portraitTransform
        }
        let pose = camera
        scene3D.update { $0.camera = pose }
        live.setCameraPosition(pose.position)
    }

    private func simulatePlaceMarker() {
        guard let aim = live.aim else { return }
        let jitter = SIMD3<Float>(Float(markers.count % 3) * 0.12 - 0.12, 0, Float(markers.count % 2) * 0.1)
        let name = nextMarkerName()
        markers.append(MarkerInfo(name: name, anchorID: UUID(), position: aim.point + jitter, distance: aim.distance, surface: aim.surface))
        syncMarkers3D()
        show("已放置 \(name)，\(aim.text)")
    }

    private func simulateScanStart() {
        scanState = .scanning
        scene3D.update { $0.scanning = true }
        if simulatedMeshQueue.isEmpty && simulatedMeshArea == 0 {
            simulatedMeshQueue = SimulatedRoom.shared.meshPieces
        }
        simulationTimer?.invalidate()
        simulationTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.simulateScanStep()
        }
    }

    private func simulateScanStep() {
        guard scanState == .scanning else {
            simulationTimer?.invalidate()
            return
        }
        live.setScan(coverage: min(1, live.scanCoverage + 0.035), meshArea: simulatedMeshArea)
        guard !simulatedMeshQueue.isEmpty else { return }
        let batch = Array(simulatedMeshQueue.prefix(2))
        simulatedMeshQueue.removeFirst(batch.count)
        for (_, piece) in batch {
            simulatedMeshArea += Double(MeshExtractor.area(vertices: piece.vertices, triangles: piece.triangles))
        }
        live.setScan(coverage: live.scanCoverage, meshArea: simulatedMeshArea)
        scene3D.update { s in
            for (id, piece) in batch { s.meshes[id] = piece }
            s.meshVersion += 1
        }
    }

    // MARK: Misc

    func show(_ message: String) {
        toastToken += 1
        let token = toastToken
        toast = message
        print("[CamTrackAE] \(message)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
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
