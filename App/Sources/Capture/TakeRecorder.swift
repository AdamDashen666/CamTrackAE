import AVFoundation
import CoreImage
import UIKit
import VideoToolbox
import simd

struct RecorderConfig {
    var directory: URL
    var takeName: String
    /// Timeline frame rate of the delivered video.
    var fps: Int
    /// Frame rate of the ARKit video format.
    var nativeFPS: Int
    var codec: VideoCodecChoice
    var quality: QualityChoice
    var rotation: DisplayRotation
    /// Live capture drops frames when the encoder is busy; offline generation waits instead.
    var realTime: Bool
    var audioFormat: CMFormatDescription?
    var lensAperture: Float?
    var exportOptions: AEExportOptions
    var isDemo: Bool
    var deviceModel: String
    var systemVersion: String
    var appVersion: String
}

/// Per-frame camera data handed to the recorder (same layout as ARKit).
struct FrameMeta {
    var timestamp: Double
    var transform: simd_float4x4
    var intrinsics: simd_float3x3
    var exposure: Double?
    var iso: Float?
    /// 0 normal, 1 limited, 2 not available.
    var tracking: Int
}

enum RecorderError: LocalizedError {
    case noFrames
    case setup(String)
    case writeFailed(String)
    case unsupportedPixelFormat(OSType)

    var errorDescription: String? {
        switch self {
        case .noFrames: return "没有录到任何画面"
        case .setup(let message): return "无法开始写入视频：\(message)"
        case .writeFailed(let message): return "写入视频失败：\(message)"
        case .unsupportedPixelFormat(let format): return "不支持的画面格式 \(format)"
        }
    }
}

/// Writes one take: a constant-frame-rate video (frame i at time i / fps) plus exactly one camera sample
/// per delivered video frame. A dropped capture is filled by repeating the next capture, so image and pose
/// always belong together. Not thread-safe: call every method from one serial queue.
final class TakeRecorder {
    let config: RecorderConfig
    private(set) var failure: Error?
    private(set) var duplicatedCount = 0
    private(set) var skippedCount = 0
    /// Tracking quality of the delivered frames so far, run-length encoded (for the live tracking ribbon).
    private(set) var trackingRuns: [TrackRun] = []

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var firstTimestamp: Double?
    private var lastIndex = -1
    private var frames: [FrameSample] = []
    private var sensorWidth = 0
    private var sensorHeight = 0
    private var outputWidth = 0
    private var outputHeight = 0
    private var usedCodec: VideoCodecChoice
    private var isTenBit = false
    private var audioOffset: CMTime?
    private var thumbnailWritten = false
    private var notes: [String] = []
    private var finished = false

    var writtenFrames: Int { lastIndex + 1 }
    var videoURL: URL { config.directory.appendingPathComponent(TakeStorage.videoFileName) }

    init(config: RecorderConfig) {
        self.config = config
        self.usedCodec = config.codec
        if config.fps < config.nativeFPS {
            notes.append("相机以 \(config.nativeFPS) fps 拍摄，视频每帧取时间最近的一格画面成为 \(config.fps) fps，动作会有轻微的不均匀；摄像机数据与画面逐帧对应。")
        }
    }

    /// Timeline slot of a capture taken `elapsed` seconds after the first one. Each slot gets the capture nearest to
    /// its time: when the camera runs faster than the timeline (60 fps captured, 24 delivered) the slot boundaries
    /// fall halfway between two captures, so timestamp jitter never changes which capture a slot gets.
    static func slot(elapsed: Double, fps: Int, nativeFPS: Int) -> Int {
        let step = nativeFPS > fps ? Double(fps) / Double(nativeFPS) : 1
        return Int((elapsed * Double(fps) + step / 2).rounded(.down))
    }

    static func sample(from meta: FrameMeta, index: Int, duplicate: Bool) -> FrameSample {
        let k = meta.intrinsics
        return FrameSample(i: index, t: meta.timestamp, m: AEMath.columnMajor(meta.transform),
                           k: [k.columns.0.x, k.columns.1.y, k.columns.2.x, k.columns.2.y],
                           e: meta.exposure, iso: meta.iso, s: meta.tracking, d: duplicate ? true : nil)
    }

    // MARK: Video

    func append(pixelBuffer source: CVPixelBuffer, meta: FrameMeta) {
        guard failure == nil, !finished else { return }
        if writer == nil {
            do {
                try setupWriter(with: source)
            } catch {
                failure = error
                return
            }
        }
        guard let writer = writer, let input = videoInput, let adaptor = adaptor else { return }
        if writer.status == .failed {
            failure = RecorderError.writeFailed(writer.error?.localizedDescription ?? "未知错误")
            return
        }

        let index: Int
        if let t0 = firstTimestamp {
            index = Self.slot(elapsed: meta.timestamp - t0, fps: config.fps, nativeFPS: config.nativeFPS)
        } else {
            firstTimestamp = meta.timestamp
            index = 0
        }
        // Earlier than the next slot on the timeline (capture faster than the timeline): skip it.
        guard index > lastIndex else {
            skippedCount += 1
            return
        }

        let output: CVPixelBuffer
        if config.rotation == .r0 {
            output = source
        } else {
            guard let pool = adaptor.pixelBufferPool,
                  let rotated = PixelRotator.rotate(source, rotation: config.rotation, pool: pool) else {
                skippedCount += 1
                return
            }
            output = rotated
        }
        if !thumbnailWritten {
            thumbnailWritten = true
            writeThumbnail(output)
        }

        var slot = lastIndex + 1
        while slot <= index {
            guard waitUntilReady(input) else {
                if config.realTime {
                    // Live capture: the encoder is busy, drop this capture; the next one fills the slot.
                    skippedCount += 1
                    break
                }
                failure = RecorderError.writeFailed(writer.error?.localizedDescription ?? "编码器长时间没有就绪")
                return
            }
            let time = CMTime(value: CMTimeValue(slot), timescale: CMTimeScale(config.fps))
            guard adaptor.append(output, withPresentationTime: time) else {
                failure = RecorderError.writeFailed(writer.error?.localizedDescription ?? "追加视频帧失败")
                return
            }
            let duplicate = slot != index
            frames.append(Self.sample(from: meta, index: slot, duplicate: duplicate))
            if duplicate { duplicatedCount += 1 }
            let limited = meta.tracking != 0
            if let last = trackingRuns.last, last.limited == limited {
                trackingRuns[trackingRuns.count - 1].count += 1
            } else {
                trackingRuns.append(TrackRun(limited: limited, count: 1))
            }
            lastIndex = slot
            slot += 1
        }
    }

    private func waitUntilReady(_ input: AVAssetWriterInput) -> Bool {
        if input.isReadyForMoreMediaData { return true }
        if config.realTime { return false }
        // Offline generation never drops frames; on a busy machine the encoder can take many seconds to start.
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            usleep(2000)
            if input.isReadyForMoreMediaData { return true }
            if writer?.status == .failed { return false }
        }
        return false
    }

    private func setupWriter(with buffer: CVPixelBuffer) throws {
        sensorWidth = CVPixelBufferGetWidth(buffer)
        sensorHeight = CVPixelBufferGetHeight(buffer)
        let size = AEMath.displaySize(width: sensorWidth, height: sensorHeight, rotation: config.rotation)
        outputWidth = size.width
        outputHeight = size.height
        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        if config.rotation != .r0 && !PixelRotator.isSupported(pixelFormat) {
            throw RecorderError.unsupportedPixelFormat(pixelFormat)
        }
        isTenBit = PixelRotator.isTenBit(pixelFormat)
        if isTenBit && usedCodec == .h264 {
            usedCodec = .hevc
            notes.append("10-bit HDR 画面不能用 H.264 编码，已改用 HEVC。")
        }

        try? FileManager.default.removeItem(at: videoURL)
        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
        var settings = videoSettings(codec: usedCodec, colorSource: buffer)
        if !writer.canApply(outputSettings: settings, forMediaType: .video) {
            notes.append("\(usedCodec.shortName) 编码器不可用，已改用 HEVC。")
            usedCodec = .hevc
            settings = videoSettings(codec: .hevc, colorSource: buffer)
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
                throw RecorderError.setup("编码器不支持 \(outputWidth)×\(outputHeight)")
            }
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = config.realTime
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(videoInput) else { throw RecorderError.setup("无法添加视频轨道") }
        writer.add(videoInput)

        if let format = config.audioFormat, let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            let channels = max(1, min(2, Int(description.mChannelsPerFrame)))
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: description.mSampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 96_000 * channels
            ]
            if writer.canApply(outputSettings: audioSettings, forMediaType: .audio) {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings, sourceFormatHint: format)
                input.expectsMediaDataInRealTime = config.realTime
                if writer.canAdd(input) {
                    writer.add(input)
                    audioInput = input
                }
            }
            if audioInput == nil { notes.append("音频编码器不可用，本条素材没有声音。") }
        }

        guard writer.startWriting() else {
            throw RecorderError.setup(writer.error?.localizedDescription ?? "startWriting 失败")
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.videoInput = videoInput
        self.adaptor = adaptor
        print("[CamTrackAE] writer ready \(outputWidth)x\(outputHeight) \(usedCodec.shortName) fps=\(config.fps) tenBit=\(isTenBit) audio=\(audioInput != nil)")
    }

    private func videoSettings(codec: VideoCodecChoice, colorSource: CVPixelBuffer) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: codec.avCodec,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoColorPropertiesKey: Self.colorProperties(from: colorSource, tenBit: isTenBit)
        ]
        if codec != .proRes422 {
            var bitsPerPixel = config.quality.bitsPerPixel
            if codec == .h264 { bitsPerPixel *= 1.5 }
            let bitRate = Double(outputWidth * outputHeight * config.fps) * bitsPerPixel
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: Int(bitRate),
                AVVideoExpectedSourceFrameRateKey: config.fps,
                AVVideoMaxKeyFrameIntervalKey: config.fps
            ]
            if codec == .h264 {
                compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            } else if isTenBit {
                compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            }
            settings[AVVideoCompressionPropertiesKey] = compression
        }
        return settings
    }

    static func colorProperties(from buffer: CVPixelBuffer, tenBit: Bool) -> [String: Any] {
        // The format description carries the buffer's color attachments as extensions.
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &description)
        func value(_ key: CFString) -> String? {
            guard let description = description else { return nil }
            return CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
        }
        let primaries: Set<String> = [AVVideoColorPrimaries_ITU_R_709_2, AVVideoColorPrimaries_P3_D65, AVVideoColorPrimaries_ITU_R_2020, AVVideoColorPrimaries_SMPTE_C]
        let transfers: Set<String> = [AVVideoTransferFunction_ITU_R_709_2, AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoTransferFunction_SMPTE_ST_2084_PQ]
        let matrices: Set<String> = [AVVideoYCbCrMatrix_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_601_4, AVVideoYCbCrMatrix_ITU_R_2020]
        if let p = value(kCMFormatDescriptionExtension_ColorPrimaries), let t = value(kCMFormatDescriptionExtension_TransferFunction),
           let m = value(kCMFormatDescriptionExtension_YCbCrMatrix), primaries.contains(p), transfers.contains(t), matrices.contains(m) {
            return [AVVideoColorPrimariesKey: p, AVVideoTransferFunctionKey: t, AVVideoYCbCrMatrixKey: m]
        }
        if tenBit {
            return [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        }
        return [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    }

    private func writeThumbnail(_ buffer: CVPixelBuffer) {
        let image = CIImage(cvPixelBuffer: buffer)
        let longest = Double(max(outputWidth, outputHeight))
        guard longest > 0 else { return }
        let scale = min(1, 480 / longest)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent),
              let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.8) else { return }
        try? data.write(to: config.directory.appendingPathComponent(TakeStorage.thumbFileName))
    }

    // MARK: Audio

    func append(audio sampleBuffer: CMSampleBuffer) {
        guard failure == nil, !finished, let input = audioInput, let t0 = firstTimestamp else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid else { return }
        if audioOffset == nil {
            // ARKit frames and audio share the host clock; fall back to aligning the first sample if they don't.
            if abs(CMTimeGetSeconds(pts) - t0) < 5 {
                audioOffset = CMTime(seconds: t0, preferredTimescale: 1_000_000_000)
            } else {
                audioOffset = pts
                notes.append("音频时钟与画面不同步，已按第一段声音对齐。")
            }
        }
        guard let offset = audioOffset else { return }
        guard CMTimeGetSeconds(CMTimeSubtract(pts, offset)) >= 0 else { return }
        guard input.isReadyForMoreMediaData, let retimed = Self.retime(sampleBuffer, offset: offset) else { return }
        if !input.append(retimed) {
            print("[CamTrackAE] audio append failed: \(writer?.error?.localizedDescription ?? "?")")
        }
    }

    static func retime(_ sampleBuffer: CMSampleBuffer, offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else { return nil }
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else {
            return nil
        }
        for i in 0..<timing.count {
            timing[i].presentationTimeStamp = CMTimeSubtract(timing[i].presentationTimeStamp, offset)
            if timing[i].decodeTimeStamp.isValid {
                timing[i].decodeTimeStamp = CMTimeSubtract(timing[i].decodeTimeStamp, offset)
            }
        }
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sampleBuffer,
                                                    sampleTimingEntryCount: count, sampleTimingArray: &timing,
                                                    sampleBufferOut: &output) == noErr else { return nil }
        return output
    }

    // MARK: Finish

    /// Closes the video and writes camera.json, summary.json, the AE script, README.txt and, when there are any,
    /// the feature points (points.ply) and the scanned scene mesh (scene_mesh.obj).
    /// The completion runs on an arbitrary queue.
    func finish(nulls: [NullRecord], planes: [PlaneRecord], meshes: [MeshData], points: [SIMD3<Float>],
                completion: @escaping (Result<TakeInfo, Error>) -> Void) {
        guard !finished else { return }
        finished = true
        if let error = failure {
            discard()
            completion(.failure(error))
            return
        }
        guard let writer = writer, lastIndex >= 0 else {
            discard()
            completion(.failure(RecorderError.noFrames))
            return
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(lastIndex + 1), timescale: CMTimeScale(config.fps)))
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
        let samples = frames
        let hasAudio = audioInput != nil
        writer.finishWriting { [self] in
            guard writer.status == .completed else {
                completion(.failure(RecorderError.writeFailed(writer.error?.localizedDescription ?? "视频收尾失败")))
                return
            }
            do {
                var meshFile: String?
                if !meshes.isEmpty {
                    try OBJWriter.write(meshes, to: config.directory.appendingPathComponent(TakeStorage.meshFileName))
                    meshFile = TakeStorage.meshFileName
                }
                var pointsFile: String?
                if !points.isEmpty {
                    try PointCloudIO.writePLY(points, to: config.directory.appendingPathComponent(TakeStorage.pointsFileName))
                    pointsFile = TakeStorage.pointsFileName
                }
                var info = makeInfo(frames: samples, nulls: nulls, planes: planes, meshFile: meshFile, hasAudio: hasAudio)
                info.pointsFile = pointsFile
                info.pointCount = points.isEmpty ? nil : points.count
                info.meshArea = meshes.isEmpty ? nil : PointCloudIO.area(of: meshes)
                try TakeStorage.save(info, in: config.directory)
                try ExportPackager.writeScript(info: info, options: config.exportOptions, directory: config.directory)
                try ExportPackager.writeReadme(info: info, options: config.exportOptions, directory: config.directory)
                print("[CamTrackAE] take saved \(info.name): \(info.frameCount) frames, \(info.duplicatedFrames) filled, \(skippedCount) skipped")
                completion(.success(info))
            } catch {
                completion(.failure(error))
            }
        }
    }

    /// Abandons the take and removes its folder.
    func cancel() {
        guard !finished else { return }
        finished = true
        discard()
    }

    private func discard() {
        if let writer = writer, writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: config.directory)
    }

    private func makeInfo(frames: [FrameSample], nulls: [NullRecord], planes: [PlaneRecord], meshFile: String?, hasAudio: Bool) -> TakeInfo {
        TakeInfo(name: config.takeName,
                 createdAt: Date(),
                 appVersion: config.appVersion,
                 device: config.deviceModel,
                 systemVersion: config.systemVersion,
                 isDemo: config.isDemo,
                 videoFile: TakeStorage.videoFileName,
                 sensorWidth: sensorWidth,
                 sensorHeight: sensorHeight,
                 videoWidth: outputWidth,
                 videoHeight: outputHeight,
                 displayRotation: config.rotation.rawValue,
                 fps: config.fps,
                 nativeFPS: config.nativeFPS,
                 codec: usedCodec.rawValue,
                 hdr: isTenBit,
                 hasAudio: hasAudio,
                 frameCount: frames.count,
                 duplicatedFrames: duplicatedCount,
                 skippedFrames: skippedCount,
                 lensAperture: config.lensAperture,
                 frames: frames,
                 nulls: nulls,
                 planes: planes,
                 meshFile: meshFile,
                 notes: notes)
    }
}
