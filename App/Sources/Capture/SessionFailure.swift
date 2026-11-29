import ARKit
import AVFoundation

/// Why the AR session stopped: words for the capture screen, plus the error chain (domain and code of every
/// wrapped error) for bug reports. ARKit puts the real cause in NSUnderlyingErrorKey: "CMErrorDomain" is the
/// motion sensors, AVFoundation the camera (or the microphone when sound is captured).
struct SessionFailure: Equatable {
    enum Source: Equatable {
        case camera
        case motion
        case microphone
        case cameraPermission
        case unsupported
        case other
    }

    var source: Source
    /// Banner title ("相机出错").
    var title: String
    /// What to do once the automatic restarts have given up.
    var hint: String
    /// "ARKit 102 · AVFoundation -11819".
    var codes: String
    /// Running the session again can help (not for a missing permission or an unsupported format).
    var retryable: Bool

    init(error: Error) {
        let chain = Self.chain(error)
        codes = chain.map(Self.label).joined(separator: " · ")
        let top = chain[0]
        let causes = Set(chain.dropFirst().map { $0.domain })
        func isAR(_ code: ARError.Code) -> Bool { top.domain == ARError.errorDomain && top.code == code.rawValue }

        if isAR(.cameraUnauthorized) {
            source = .cameraPermission
            title = "没有相机权限"
            hint = "请在 设置 > 隐私与安全性 > 相机 里允许 CamTrack"
            retryable = false
        } else if isAR(.microphoneUnauthorized) {
            source = .microphone
            title = "没有麦克风权限"
            hint = "可以关掉“录制声音”再试，或在 设置 > 隐私与安全性 > 麦克风 里允许 CamTrack"
            retryable = true
        } else if isAR(.unsupportedConfiguration) {
            source = .unsupported
            title = "不支持当前设置"
            hint = "这台设备不支持所选的画面格式，请换一个格式"
            retryable = false
        } else if isAR(.sensorFailed) || isAR(.sensorUnavailable) {
            if causes.contains("CMErrorDomain") {
                source = .motion
                title = "运动传感器出错"
                hint = "陀螺仪或加速度计没有送来数据，请重启手机后再试"
            } else if causes.contains(AVError.errorDomain) {
                source = .camera
                title = "相机出错"
                hint = "相机没有送来画面。可以关掉“录制声音”、换一个画面格式，或重启手机后再试"
            } else {
                source = .other
                title = "传感器出错"
                hint = "请重启手机后再试"
            }
            retryable = true
        } else if isAR(.worldTrackingFailed) {
            source = .other
            title = "跟踪失败"
            hint = "对准有纹理的地方，慢慢移动手机后再试"
            retryable = true
        } else {
            source = .other
            title = "AR 会话出错"
            hint = top.localizedDescription
            retryable = true
        }
    }

    /// The error and the errors it wraps, outermost first.
    static func chain(_ error: Error) -> [NSError] {
        var list = [error as NSError]
        while list.count < 8, let next = list[list.count - 1].userInfo[NSUnderlyingErrorKey] as? NSError {
            list.append(next)
        }
        return list
    }

    static func label(_ error: NSError) -> String {
        let name: String
        switch error.domain {
        case ARError.errorDomain: name = "ARKit"
        case AVError.errorDomain: name = "AVFoundation"
        case "CMErrorDomain": name = "CoreMotion"
        case NSOSStatusErrorDomain: name = "OSStatus"
        default: name = error.domain
        }
        return "\(name) \(error.code)"
    }
}

/// What happens after the AR session failed: run it again (manual shutter off from the first failure, sound off
/// from the second), and after two restarts in a row stop and wait for the retry button. The count starts over
/// once a restarted session has run for a while; a settings change or the retry button tries everything again.
struct SessionRecoveryPolicy: Equatable {
    static let maxRestarts = 2

    enum Decision: Equatable {
        /// Run the session again; `turnedOff` lists what is off from now on ("手动快门", "录音"; empty = as before).
        case restart(turnedOff: [String])
        /// Stop and show the failure with a retry button.
        case stop
    }

    private(set) var failuresInARow = 0
    private(set) var audioOff = false
    private(set) var shutterOff = false

    mutating func decide(after failure: SessionFailure, audioActive: Bool, shutterActive: Bool) -> Decision {
        failuresInARow += 1
        guard failure.retryable, failuresInARow <= Self.maxRestarts else { return .stop }
        var off: [String] = []
        if shutterActive && !shutterOff {
            shutterOff = true
            off.append("手动快门")
        }
        if audioActive && !audioOff && (failure.source == .microphone || failuresInARow >= 2) {
            audioOff = true
            off.append("录音")
        }
        return .restart(turnedOff: off)
    }

    /// A restarted session ran fine for a while: a later failure gets the restarts again (what is off stays off).
    mutating func markStable() {
        failuresInARow = 0
    }

    /// The retry button or a settings change: everything is tried again.
    mutating func reset() {
        self = SessionRecoveryPolicy()
    }
}
