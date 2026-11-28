import ARKit
import AVFoundation

/// Camera settings through the capture device ARKit exposes for configuration (iOS 16+).
enum CameraDeviceControl {
    static var device: AVCaptureDevice? {
        ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
    }

    static var lensAperture: Float? { device?.lensAperture }

    /// Pins the capture frame duration (fixed frame rate). Returns an error message, nil on success.
    static func applyFrameRate(_ fps: Int) -> String? {
        guard fps > 0, let d = device else { return nil }
        let target = Double(fps)
        let supported = d.activeFormat.videoSupportedFrameRateRanges.contains { range in
            range.minFrameRate - 0.01 <= target && target <= range.maxFrameRate + 0.01
        }
        guard supported else { return "当前视频格式不支持 \(fps) fps，已使用默认帧率" }
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        do {
            try d.lockForConfiguration()
            // Keep min <= max while changing: lengthen max first when slowing down, shorten min first when speeding up.
            if CMTimeCompare(duration, d.activeVideoMaxFrameDuration) > 0 {
                d.activeVideoMaxFrameDuration = duration
                d.activeVideoMinFrameDuration = duration
            } else {
                d.activeVideoMinFrameDuration = duration
                d.activeVideoMaxFrameDuration = duration
            }
            d.unlockForConfiguration()
            return nil
        } catch {
            return "无法设置帧率：\(error.localizedDescription)"
        }
    }

    /// Fixed shutter 1/denominator s; ISO is chosen to keep the current brightness.
    static func applyShutter(denominator: Int) -> String? {
        guard denominator > 0, let d = device else { return nil }
        guard d.isExposureModeSupported(.custom) else { return "此相机不支持手动快门" }
        let format = d.activeFormat
        var duration = CMTime(value: 1, timescale: CMTimeScale(denominator))
        if CMTimeCompare(duration, format.minExposureDuration) < 0 { duration = format.minExposureDuration }
        if CMTimeCompare(duration, format.maxExposureDuration) > 0 { duration = format.maxExposureDuration }
        let frameDuration = d.activeVideoMaxFrameDuration
        if frameDuration.isValid && CMTimeGetSeconds(frameDuration) > 0 && CMTimeCompare(duration, frameDuration) > 0 {
            duration = frameDuration
        }
        let currentSeconds = CMTimeGetSeconds(d.exposureDuration)
        let newSeconds = CMTimeGetSeconds(duration)
        var iso = d.iso
        if currentSeconds > 0 && newSeconds > 0 {
            iso = Float(Double(d.iso) * currentSeconds / newSeconds)
        }
        iso = min(max(iso, format.minISO), format.maxISO)
        do {
            try d.lockForConfiguration()
            d.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
            d.unlockForConfiguration()
            return nil
        } catch {
            return "无法设置快门：\(error.localizedDescription)"
        }
    }

    static func restoreAutoExposure() {
        guard let d = device, d.exposureMode == .custom, d.isExposureModeSupported(.continuousAutoExposure) else { return }
        do {
            try d.lockForConfiguration()
            d.exposureMode = .continuousAutoExposure
            d.unlockForConfiguration()
        } catch {
            print("[CamTrackAE] restore exposure failed: \(error)")
        }
    }

    /// Locks exposure / white balance / focus at their current values (used while recording).
    static func lock(exposure: Bool, whiteBalance: Bool, focus: Bool) {
        guard exposure || whiteBalance || focus, let d = device else { return }
        do {
            try d.lockForConfiguration()
            if exposure && d.exposureMode != .custom && d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
            if whiteBalance && d.isWhiteBalanceModeSupported(.locked) { d.whiteBalanceMode = .locked }
            if focus && d.isFocusModeSupported(.locked) { d.focusMode = .locked }
            d.unlockForConfiguration()
        } catch {
            print("[CamTrackAE] lock failed: \(error)")
        }
    }

    static func unlock(exposure: Bool, whiteBalance: Bool, focus: Bool) {
        guard exposure || whiteBalance || focus, let d = device else { return }
        do {
            try d.lockForConfiguration()
            if exposure && d.exposureMode == .locked && d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposureMode = .continuousAutoExposure
            }
            if whiteBalance && d.whiteBalanceMode == .locked && d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                d.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            if focus && d.focusMode == .locked && d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusMode = .continuousAutoFocus
            }
            d.unlockForConfiguration()
        } catch {
            print("[CamTrackAE] unlock failed: \(error)")
        }
    }
}
