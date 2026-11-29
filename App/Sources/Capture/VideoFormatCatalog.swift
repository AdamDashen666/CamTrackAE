import ARKit
import AVFoundation

struct VideoFormatOption: Identifiable, Hashable {
    let key: String
    let width: Int
    let height: Int
    let fps: Int
    let hdrSupported: Bool
    let recommended4K: Bool
    let ultraWide: Bool

    var id: String { key }

    var shortLabel: String { Self.shortLabel(width: width, height: height) }

    /// "16:9", "4:3" …
    var aspectLabel: String {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = max(1, gcd(width, height))
        return "\(width / g):\(height / g)"
    }

    /// Same resolution and camera: formats that differ only in frame rate share a tile in the settings panel.
    var resolutionKey: String { "\(width)x\(height)|\(ultraWide)" }

    /// "4K", "1440p", "1080p", "720p", or the height with a p. Width and height are the landscape (sensor) sides.
    static func shortLabel(width: Int, height: Int) -> String {
        if width >= 3800 { return "4K" }
        if width >= 2500 { return "\(height)p" }
        switch (width, height) {
        case (1920, 1440): return "1440p"
        case (1920, 1080): return "1080p"
        case (1280, 720): return "720p"
        default: return "\(height)p"
        }
    }

    var title: String {
        var text = "\(width)×\(height) · \(fps) fps"
        if recommended4K { text += " · 4K" }
        if hdrSupported { text += " · HDR" }
        if ultraWide { text += " · 超广角" }
        return text
    }
}

/// The video formats ARKit world tracking can record on this device.
enum VideoFormatCatalog {
    static func key(for format: ARConfiguration.VideoFormat) -> String {
        "\(Int(format.imageResolution.width))x\(Int(format.imageResolution.height))@\(format.framesPerSecond)|\(format.captureDeviceType.rawValue)"
    }

    static func all() -> [(option: VideoFormatOption, format: ARConfiguration.VideoFormat)] {
        guard ARWorldTrackingConfiguration.isSupported else { return [] }
        var formats = ARWorldTrackingConfiguration.supportedVideoFormats
        let recommended = ARWorldTrackingConfiguration.recommendedVideoFormatFor4KResolution
        let recommendedKey = recommended.map { key(for: $0) }
        if let recommended = recommended, !formats.contains(where: { key(for: $0) == recommendedKey }) {
            formats.append(recommended)
        }
        var seen = Set<String>()
        var list: [(option: VideoFormatOption, format: ARConfiguration.VideoFormat)] = []
        for format in formats {
            let k = key(for: format)
            guard !seen.contains(k) else { continue }
            seen.insert(k)
            let option = VideoFormatOption(key: k,
                                           width: Int(format.imageResolution.width),
                                           height: Int(format.imageResolution.height),
                                           fps: format.framesPerSecond,
                                           hdrSupported: format.isVideoHDRSupported,
                                           recommended4K: k == recommendedKey,
                                           ultraWide: format.captureDeviceType == .builtInUltraWideCamera)
            list.append((option: option, format: format))
        }
        list.sort { a, b in
            let pixelsA = a.option.width * a.option.height
            let pixelsB = b.option.width * b.option.height
            if pixelsA != pixelsB { return pixelsA > pixelsB }
            if a.option.fps != b.option.fps { return a.option.fps > b.option.fps }
            return !a.option.ultraWide && b.option.ultraWide
        }
        return list
    }

    static func options() -> [VideoFormatOption] {
        all().map { $0.option }
    }

    /// The format for `key`, or the highest-resolution wide-angle format.
    static func entry(for key: String?) -> (option: VideoFormatOption, format: ARConfiguration.VideoFormat)? {
        let list = all()
        if let key = key, let hit = list.first(where: { $0.option.key == key }) { return hit }
        return list.first(where: { !$0.option.ultraWide }) ?? list.first
    }

    static func format(for key: String?) -> ARConfiguration.VideoFormat? { entry(for: key)?.format }

    /// The option for `key`; without ARKit (the simulator) one of the simulated options.
    static func option(for key: String?) -> VideoFormatOption? {
        guard ARWorldTrackingConfiguration.isSupported else {
            return simulatedOptions.first { $0.key == key } ?? simulatedOptions.first
        }
        let list = cachedOptions
        if let key = key, let hit = list.first(where: { $0.key == key }) { return hit }
        return list.first(where: { !$0.ultraWide }) ?? list.first
    }

    /// Options shown in the settings panel (computed once; the list does not change while the app runs).
    static let cachedOptions: [VideoFormatOption] = ARWorldTrackingConfiguration.isSupported ? options() : simulatedOptions

    /// Typical formats of a recent iPhone, used when ARKit is unavailable so the settings panel can still be tried.
    static let simulatedOptions: [VideoFormatOption] = [
        VideoFormatOption(key: "sim-3840x2160@30", width: 3840, height: 2160, fps: 30, hdrSupported: true, recommended4K: true, ultraWide: false),
        VideoFormatOption(key: "sim-1920x1440@60", width: 1920, height: 1440, fps: 60, hdrSupported: true, recommended4K: false, ultraWide: false),
        VideoFormatOption(key: "sim-1920x1440@30", width: 1920, height: 1440, fps: 30, hdrSupported: true, recommended4K: false, ultraWide: false),
        VideoFormatOption(key: "sim-1920x1080@60", width: 1920, height: 1080, fps: 60, hdrSupported: false, recommended4K: false, ultraWide: false),
        VideoFormatOption(key: "sim-1920x1080@30", width: 1920, height: 1080, fps: 30, hdrSupported: false, recommended4K: false, ultraWide: false)
    ]

    /// One tile per resolution (and camera): the formats that differ only in frame rate.
    struct ResolutionGroup: Identifiable {
        var id: String
        var options: [VideoFormatOption]
        var best: VideoFormatOption { options.max { $0.fps < $1.fps } ?? options[0] }
        var maxFPS: Int { best.fps }
    }

    static func resolutionGroups(_ options: [VideoFormatOption] = cachedOptions) -> [ResolutionGroup] {
        var groups: [ResolutionGroup] = []
        for option in options {
            if let index = groups.firstIndex(where: { $0.id == option.resolutionKey }) {
                groups[index].options.append(option)
            } else {
                groups.append(ResolutionGroup(id: option.resolutionKey, options: [option]))
            }
        }
        return groups
    }

    /// The format to use for `fps` at the resolution of `group`: a native format with that frame rate if there is
    /// one, otherwise the fastest format, whose captures the recorder thins out to `fps` (fpsOverride). The camera's
    /// own frame rate is never changed under ARKit; from 60 fps every delivered frame is within 1/120 s of its time.
    static func choice(for fps: Int, in group: ResolutionGroup) -> (key: String, fpsOverride: Int)? {
        if let exact = group.options.first(where: { $0.fps == fps }) { return (exact.key, 0) }
        guard group.best.fps > fps else { return nil }
        return (group.best.key, fps)
    }
}
