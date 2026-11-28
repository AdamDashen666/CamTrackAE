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
    static func option(for key: String?) -> VideoFormatOption? { entry(for: key)?.option }
}
