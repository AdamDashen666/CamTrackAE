import Foundation
import CoreVideo
import simd

/// Builds a synthetic take: a known camera path over known 3D points, rendered as white squares.
/// After the generated script runs in After Effects, every null must sit exactly on its square,
/// which checks the whole pipeline (recording, rotation, conversion, script) without a phone.
enum DemoTakeGenerator {
    static let sensorWidth = 640
    static let sensorHeight = 480
    static let fps = 30
    static let frameCount = 60
    static let intrinsics = CameraIntrinsics(fx: 520, fy: 520, cx: 323.5, cy: 236.0)
    static let limitedFrames = 40...44

    /// Marker points in ARKit world space (meters): a 3x3 grid on a tabletop, four on a wall, one on a post.
    static let points: [SIMD3<Double>] = {
        var list: [SIMD3<Double>] = []
        for z in [-1.6, -2.3, -3.0] {
            for x in [-0.5, 0.0, 0.5] {
                list.append(SIMD3<Double>(x, -0.6, z))
            }
        }
        list.append(SIMD3<Double>(-0.7, -0.2, -3.4))
        list.append(SIMD3<Double>(0.7, -0.2, -3.4))
        list.append(SIMD3<Double>(-0.7, 0.35, -3.4))
        list.append(SIMD3<Double>(0.7, 0.35, -3.4))
        list.append(SIMD3<Double>(0.9, -0.1, -2.2))
        return list
    }()

    /// Camera path with pan, tilt, roll and translation so every rotation axis is exercised.
    static func cameraTransform(frame i: Int) -> simd_double4x4 {
        let t = Double(i) / Double(frameCount - 1)
        let yaw = AEMath.radians(-18 + 36 * t)
        let pitch = AEMath.radians(-14 + 8 * sin(t * .pi))
        let roll = AEMath.radians(9 * sin(t * 2 * .pi))
        let position = SIMD3<Double>(-0.35 + 0.7 * t, 0.06 * sin(t * 2 * .pi), 0.35 * t)
        let rotation = AEMath.ry(yaw) * AEMath.rx(pitch) * AEMath.rz(roll)
        return AEMath.transform(rotation: rotation, translation: position)
    }

    static func frameMeta(_ i: Int) -> FrameMeta {
        let k = intrinsics
        let matrix = simd_float3x3(columns: (SIMD3<Float>(Float(k.fx), 0, 0),
                                             SIMD3<Float>(0, Float(k.fy), 0),
                                             SIMD3<Float>(Float(k.cx), Float(k.cy), 1)))
        return FrameMeta(timestamp: 500 + Double(i) / Double(fps),
                         transform: AEMath.float4x4(cameraTransform(frame: i)),
                         intrinsics: matrix,
                         exposure: 1.0 / 60.0,
                         iso: 200,
                         tracking: limitedFrames.contains(i) ? 1 : 0)
    }

    /// Feature points of the demo scene: the tabletop, the wall and the post that the markers sit on.
    static func featurePoints() -> [SIMD3<Float>] {
        var rng = SplitMix64(seed: 42)
        var out: [SIMD3<Float>] = []
        for _ in 0..<900 { out.append(SIMD3(rng.float(-0.8...0.8), -0.6, rng.float(-3.3...(-1.4)))) }
        for _ in 0..<600 { out.append(SIMD3(rng.float(-1.2...1.2), rng.float(-0.6...0.8), -3.4)) }
        for _ in 0..<80 { out.append(SIMD3(0.9 + rng.float(-0.02...0.02), rng.float(-0.6...(-0.1)), -2.2 + rng.float(-0.02...0.02))) }
        for p in points {
            for _ in 0..<12 {
                out.append(SIMD3(Float(p.x) + rng.float(-0.04...0.04), Float(p.y) + rng.float(-0.01...0.01), Float(p.z) + rng.float(-0.04...0.04)))
            }
        }
        return out
    }

    static func nullRecords() -> [NullRecord] {
        points.enumerated().map { index, p in
            let m = AEMath.transform(rotation: matrix_identity_double3x3, translation: p)
            return NullRecord(name: String(format: "Null_%02d", index + 1), m: AEMath.columnMajor(m))
        }
    }

    static func planeRecords() -> [PlaneRecord] {
        let floor = AEMath.transform(rotation: matrix_identity_double3x3, translation: SIMD3<Double>(0, -0.6, -2.3))
        // Vertical plane facing the camera: normal (+Y local) = world +Z, local Z = world down.
        let wallAxes = simd_double3x3(columns: (SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 0, 1), SIMD3<Double>(0, -1, 0)))
        let wall = AEMath.transform(rotation: wallAxes, translation: SIMD3<Double>(0, 0.075, -3.4))
        return [
            PlaneRecord(name: "PlaneH_01", alignment: "horizontal", m: AEMath.columnMajor(floor), center: [0, 0, 0],
                        width: 1.6, height: 2.0, rotationY: 0),
            PlaneRecord(name: "PlaneV_01", alignment: "vertical", m: AEMath.columnMajor(wall), center: [0, 0, 0],
                        width: 2.0, height: 1.2, rotationY: 0)
        ]
    }

    /// The take as the recorder would describe it, without writing any file (used by tests).
    static func makeInfo(rotation: DisplayRotation, name: String = "Demo_Test") -> TakeInfo {
        let frames = (0..<frameCount).map { TakeRecorder.sample(from: frameMeta($0), index: $0, duplicate: false) }
        let size = AEMath.displaySize(width: sensorWidth, height: sensorHeight, rotation: rotation)
        return TakeInfo(name: name,
                        createdAt: Date(timeIntervalSince1970: 0),
                        appVersion: "test",
                        device: "CamTrack Demo",
                        systemVersion: "test",
                        isDemo: true,
                        videoFile: TakeStorage.videoFileName,
                        sensorWidth: sensorWidth,
                        sensorHeight: sensorHeight,
                        videoWidth: size.width,
                        videoHeight: size.height,
                        displayRotation: rotation.rawValue,
                        fps: fps,
                        nativeFPS: fps,
                        codec: VideoCodecChoice.h264.rawValue,
                        hdr: false,
                        hasAudio: false,
                        frameCount: frameCount,
                        duplicatedFrames: 0,
                        skippedFrames: 0,
                        lensAperture: 1.78,
                        frames: frames,
                        nulls: nullRecords(),
                        planes: planeRecords(),
                        meshFile: nil,
                        notes: [])
    }

    /// Renders frame `i` in sensor orientation: a checkerboard, a bar along the top edge and one square per point.
    static func render(frame i: Int, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let yRaw = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let cRaw = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return }
        let luma = yRaw.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        // Checkerboard of 40 px cells, filled run by run (per-pixel loops are very slow in Debug builds).
        for y in 0..<height {
            let row = yRaw + y * lumaStride
            var x = 0
            while x < width {
                let run = min(40, width - x)
                memset(row + x, ((x / 40 + y / 40) % 2 == 0) ? 58 : 84, run)
                x += run
            }
        }
        // Marks the sensor's top edge, so the delivered orientation is visible in the video.
        for y in 6..<12 {
            memset(yRaw + y * lumaStride + 40, 200, 120)
        }
        let camera = cameraTransform(frame: i)
        for p in points {
            guard let uv = AEMath.arProject(p, cameraTransform: camera, intrinsics: intrinsics) else { continue }
            let cx = Int(floor(uv.x))
            let cy = Int(floor(uv.y))
            for dy in -5...5 {
                for dx in -5...5 {
                    let x = cx + dx
                    let y = cy + dy
                    guard x >= 0, x < width, y >= 0, y < height else { continue }
                    luma[y * lumaStride + x] = (abs(dx) == 5 || abs(dy) == 5) ? 16 : 235
                }
            }
        }
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        for y in 0..<chromaHeight {
            memset(cRaw + y * chromaStride, 128, width)
        }
    }

    static func makeBuffer() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, sensorWidth, sensorHeight,
                                         kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, attributes as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let result = buffer else {
            throw RecorderError.setup("无法创建测试画面（\(status)）")
        }
        CVBufferSetAttachment(result, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(result, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(result, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        return result
    }

    static func generate(rotation: DisplayRotation, options: AEExportOptions, baseDirectory: URL = TakeStorage.rootURL) async throws -> TakeInfo {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let info = try generateSync(rotation: rotation, options: options, baseDirectory: baseDirectory)
                    continuation.resume(returning: info)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func generateSync(rotation: DisplayRotation, options: AEExportOptions, baseDirectory: URL) throws -> TakeInfo {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let name = TakeStorage.newTakeName(prefix: rotation.swapsAxes ? "Demo_Portrait" : "Demo_Landscape", base: baseDirectory)
        let directory = TakeStorage.directory(for: name, base: baseDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let config = RecorderConfig(directory: directory,
                                    takeName: name,
                                    fps: fps,
                                    nativeFPS: fps,
                                    codec: .h264,
                                    quality: .high,
                                    rotation: rotation,
                                    realTime: false,
                                    audioFormat: nil,
                                    lensAperture: 1.78,
                                    exportOptions: options,
                                    isDemo: true,
                                    deviceModel: "CamTrack Demo",
                                    systemVersion: DeviceInfo.systemVersion,
                                    appVersion: DeviceInfo.appVersion)
        let recorder = TakeRecorder(config: config)
        for i in 0..<frameCount {
            let buffer = try makeBuffer()
            render(frame: i, into: buffer)
            recorder.append(pixelBuffer: buffer, meta: frameMeta(i))
            if let error = recorder.failure {
                recorder.cancel()
                throw error
            }
        }
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<TakeInfo, Error> = .failure(RecorderError.noFrames)
        recorder.finish(nulls: nullRecords(), planes: planeRecords(), meshes: [], points: featurePoints()) { result in
            outcome = result
            semaphore.signal()
        }
        semaphore.wait()
        return try outcome.get()
    }
}
