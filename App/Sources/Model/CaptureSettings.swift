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
        case .maximum: return "极高"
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
        case .orientation: return "Orientation"
        case .xyzRotation: return "X/Y/Z 旋转"
        }
    }
}

struct AEExportOptions: Codable, Equatable {
    /// After Effects pixels per ARKit meter.
    var pixelsPerMeter: Double = 100
    var rotationMode: RotationExportMode = .orientation
    /// Shift the plate so the lens principal point sits on the comp center (AE cameras have no lens shift).
    var centerOffset: Bool = true
    var includePlanes: Bool = true
    var markLimitedTracking: Bool = true
}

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
    var sceneMesh: Bool = false
    var export = AEExportOptions()

    var exportOptions: AEExportOptions { export }

    static let fpsChoices = [24, 25, 30, 48, 50, 60]
    static let shutterChoices = [48, 50, 60, 100, 120, 250, 500, 1000]

    static func effectiveFPS(override: Int, native: Int) -> Int {
        override > 0 && override <= native ? override : native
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
