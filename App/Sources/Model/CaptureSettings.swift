import Foundation
import AVFoundation
import Combine

enum VideoCodecChoice: String, Codable, CaseIterable, Identifiable {
    case h264
    case hevc
    case proRes422

    var id: String { rawValue }

    var title: String {
        switch self {
        case .h264: return "H.264（兼容性最好）"
        case .hevc: return "HEVC / H.265（体积小）"
        case .proRes422: return "ProRes 422（Pro 机型，后期最流畅）"
        }
    }

    var shortName: String {
        switch self {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .proRes422: return "ProRes"
        }
    }

    var avCodec: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        case .proRes422: return .proRes422
        }
    }

    /// Short name for a codec string stored in a take ("h264", "hevc", "proRes422").
    static func shortName(forStored value: String) -> String {
        VideoCodecChoice(rawValue: value)?.shortName ?? value.uppercased()
    }
}

enum QualityChoice: String, Codable, CaseIterable, Identifiable {
    case standard
    case high
    case maximum

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "标准"
        case .high: return "高"
        case .maximum: return "最高"
        }
    }

    /// Average bits per pixel per frame for HEVC (H.264 uses 1.5x).
    var bitsPerPixel: Double {
        switch self {
        case .standard: return 0.12
        case .high: return 0.2
        case .maximum: return 0.35
        }
    }
}

enum RotationExportMode: String, Codable, CaseIterable, Identifiable {
    /// Camera rotation keyed on the Orientation property (After Effects interpolates it along the shortest path).
    case orientation
    /// Camera rotation keyed on X/Y/Z Rotation (continuous, unwrapped angles).
    case xyzRotation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .orientation: return "方向 Orientation（推荐）"
        case .xyzRotation: return "X/Y/Z 旋转"
        }
    }

    var shortTitle: String {
        switch self {
        case .orientation: return "方向"
        case .xyzRotation: return "X/Y/Z 旋转"
        }
    }
}

/// Settings of the After Effects script. Missing keys (older saved settings) fall back to the defaults.
struct AEExportOptions: Codable, Equatable {
    /// After Effects pixels per ARKit meter.
    var pixelsPerMeter: Double = 100
    var rotationMode: RotationExportMode = .orientation
    /// Shift the plate so the lens principal point sits on the comp center (AE cameras have no lens shift).
    var centerOffset: Bool = true
    var includePlanes: Bool = true
    var markLimitedTracking: Bool = true
    /// Import the scanned scene mesh (scene_mesh.obj) as a 3D model guide layer (After Effects 2024 or later).
    var includeSceneMesh: Bool = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case pixelsPerMeter, rotationMode, centerOffset, includePlanes, markLimitedTracking, includeSceneMesh
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AEExportOptions()
        pixelsPerMeter = (try? c.decodeIfPresent(Double.self, forKey: .pixelsPerMeter)) ?? d.pixelsPerMeter
        rotationMode = (try? c.decodeIfPresent(RotationExportMode.self, forKey: .rotationMode)) ?? d.rotationMode
        centerOffset = (try? c.decodeIfPresent(Bool.self, forKey: .centerOffset)) ?? d.centerOffset
        includePlanes = (try? c.decodeIfPresent(Bool.self, forKey: .includePlanes)) ?? d.includePlanes
        markLimitedTracking = (try? c.decodeIfPresent(Bool.self, forKey: .markLimitedTracking)) ?? d.markLimitedTracking
        includeSceneMesh = (try? c.decodeIfPresent(Bool.self, forKey: .includeSceneMesh)) ?? d.includeSceneMesh
    }
}

/// Capture settings. Missing keys (older saved settings) fall back to the defaults; unknown keys are ignored.
struct CaptureSettings: Codable, Equatable {
    /// VideoFormatCatalog key; nil = highest resolution.
    var formatKey: String?
    /// 0 = the format's native frame rate.
    var fpsOverride: Int = 0
    var codec: VideoCodecChoice = .h264
    var quality: QualityChoice = .high
    var hdr: Bool = false
    var audio: Bool = true
    var lockExposure: Bool = true
    var lockWhiteBalance: Bool = true
    var lockFocus: Bool = true
    /// Shutter denominator (1/x s); 0 = automatic.
    var shutter: Int = 0
    var planeDetection: Bool = true
    /// Draw ARKit's feature points over the live picture (the 3D view always shows them).
    var showFeaturePoints: Bool = false
    var export = AEExportOptions()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case formatKey, fpsOverride, codec, quality, hdr, audio, lockExposure, lockWhiteBalance, lockFocus, shutter
        case planeDetection, showFeaturePoints, export
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CaptureSettings()
        formatKey = (try? c.decodeIfPresent(String.self, forKey: .formatKey)) ?? nil
        fpsOverride = (try? c.decodeIfPresent(Int.self, forKey: .fpsOverride)) ?? d.fpsOverride
        codec = (try? c.decodeIfPresent(VideoCodecChoice.self, forKey: .codec)) ?? d.codec
        quality = (try? c.decodeIfPresent(QualityChoice.self, forKey: .quality)) ?? d.quality
        hdr = (try? c.decodeIfPresent(Bool.self, forKey: .hdr)) ?? d.hdr
        audio = (try? c.decodeIfPresent(Bool.self, forKey: .audio)) ?? d.audio
        lockExposure = (try? c.decodeIfPresent(Bool.self, forKey: .lockExposure)) ?? d.lockExposure
        lockWhiteBalance = (try? c.decodeIfPresent(Bool.self, forKey: .lockWhiteBalance)) ?? d.lockWhiteBalance
        lockFocus = (try? c.decodeIfPresent(Bool.self, forKey: .lockFocus)) ?? d.lockFocus
        shutter = (try? c.decodeIfPresent(Int.self, forKey: .shutter)) ?? d.shutter
        planeDetection = (try? c.decodeIfPresent(Bool.self, forKey: .planeDetection)) ?? d.planeDetection
        showFeaturePoints = (try? c.decodeIfPresent(Bool.self, forKey: .showFeaturePoints)) ?? d.showFeaturePoints
        export = (try? c.decodeIfPresent(AEExportOptions.self, forKey: .export)) ?? d.export
    }

    var exportOptions: AEExportOptions { export }

    /// Exposure, white balance and focus are locked together from the capture screen.
    var locksAll: Bool { lockExposure && lockWhiteBalance && lockFocus }

    static let fpsChoices = [24, 25, 30, 48, 50, 60]
    static let shutterChoices = [48, 50, 60, 100, 120, 250, 500, 1000]

    static func effectiveFPS(override: Int, native: Int) -> Int {
        override > 0 && override <= native ? override : native
    }

    static func shutterLabel(_ value: Int) -> String {
        value > 0 ? "1/\(value)" : "自动"
    }

    /// The next shutter value when the shutter button is tapped: auto, 1/48 … 1/1000, auto.
    static func nextShutter(after value: Int) -> Int {
        let cycle = [0] + shutterChoices
        guard let index = cycle.firstIndex(of: value) else { return 0 }
        return cycle[(index + 1) % cycle.count]
    }

    /// Rough size of the recorded video per second, for the remaining-time estimate.
    static func estimatedBytesPerSecond(width: Int, height: Int, fps: Int, codec: VideoCodecChoice, quality: QualityChoice, audio: Bool) -> Double {
        let pixels = Double(max(width, 1) * max(height, 1) * max(fps, 1))
        let bitsPerPixel: Double
        switch codec {
        case .h264: bitsPerPixel = quality.bitsPerPixel * 1.5
        case .hevc: bitsPerPixel = quality.bitsPerPixel
        case .proRes422: bitsPerPixel = 2.4
        }
        return pixels * bitsPerPixel / 8 + (audio ? 24_000 : 0)
    }

    /// "2 小时 10 分", "35 分", "不到 1 分".
    static func durationText(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "不到 1 分" }
        if minutes < 60 { return "\(minutes) 分" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分"
    }
}

/// Persisted settings. Use from the main thread.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private static let defaultsKey = "camtrack.settings.v1"

    @Published var settings: CaptureSettings {
        didSet { persist() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(CaptureSettings.self, from: data) {
            settings = saved
        } else {
            settings = CaptureSettings()
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
