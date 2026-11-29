import XCTest
import ARKit
import AVFoundation
@testable import CamTrackAE

final class SessionRecoveryTests: XCTestCase {
    private func arError(_ code: ARError.Code, underlying: NSError? = nil) -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: "Required sensor failed."]
        if let underlying = underlying { info[NSUnderlyingErrorKey] = underlying }
        return NSError(domain: ARError.errorDomain, code: code.rawValue, userInfo: info)
    }

    /// "Required sensor failed" names the failing part through the wrapped error; the codes go on screen.
    func testSensorFailureNamesTheFailingPart() {
        let osStatus = NSError(domain: NSOSStatusErrorDomain, code: -12780)
        let camera = SessionFailure(error: arError(.sensorFailed, underlying: NSError(domain: AVError.errorDomain, code: -11800,
                                                                                         userInfo: [NSUnderlyingErrorKey: osStatus])))
        XCTAssertEqual(camera.source, .camera)
        XCTAssertEqual(camera.title, "相机出错")
        XCTAssertEqual(camera.codes, "ARKit 102 · AVFoundation -11800 · OSStatus -12780")
        XCTAssertTrue(camera.retryable)

        let motion = SessionFailure(error: arError(.sensorFailed, underlying: NSError(domain: "CMErrorDomain", code: 102)))
        XCTAssertEqual(motion.source, .motion)
        XCTAssertEqual(motion.codes, "ARKit 102 · CoreMotion 102")

        let bare = SessionFailure(error: arError(.sensorFailed))
        XCTAssertEqual(bare.source, .other)
        XCTAssertEqual(bare.codes, "ARKit 102")
        XCTAssertTrue(bare.retryable)
    }

    func testPermissionAndUnsupportedFormatAreNotRestarted() {
        let camera = SessionFailure(error: arError(.cameraUnauthorized))
        XCTAssertEqual(camera.source, .cameraPermission)
        XCTAssertFalse(camera.retryable)
        XCTAssertFalse(SessionFailure(error: arError(.unsupportedConfiguration)).retryable)
        XCTAssertEqual(SessionFailure(error: arError(.microphoneUnauthorized)).source, .microphone)

        var policy = SessionRecoveryPolicy()
        XCTAssertEqual(policy.decide(after: camera, audioActive: true, shutterActive: true), .stop)
    }

    /// First restart as before (manual shutter off), second without sound, then stop until the user retries.
    func testRestartLadder() {
        let failure = SessionFailure(error: arError(.sensorFailed, underlying: NSError(domain: AVError.errorDomain, code: -11819)))
        var policy = SessionRecoveryPolicy()
        XCTAssertEqual(policy.decide(after: failure, audioActive: true, shutterActive: true), .restart(turnedOff: ["手动快门"]))
        XCTAssertTrue(policy.shutterOff)
        XCTAssertFalse(policy.audioOff)
        XCTAssertEqual(policy.decide(after: failure, audioActive: true, shutterActive: true), .restart(turnedOff: ["录音"]))
        XCTAssertTrue(policy.audioOff)
        XCTAssertEqual(policy.decide(after: failure, audioActive: false, shutterActive: true), .stop)

        // A session that ran fine for a while gets the restarts again; what was turned off stays off.
        policy.markStable()
        XCTAssertEqual(policy.decide(after: failure, audioActive: false, shutterActive: false), .restart(turnedOff: []))
        XCTAssertTrue(policy.audioOff)

        policy.reset()
        XCTAssertEqual(policy, SessionRecoveryPolicy())

        // Without sound or a manual shutter the restarts change nothing but are still tried.
        XCTAssertEqual(policy.decide(after: failure, audioActive: false, shutterActive: false), .restart(turnedOff: []))
        XCTAssertEqual(policy.decide(after: failure, audioActive: false, shutterActive: false), .restart(turnedOff: []))
        XCTAssertEqual(policy.decide(after: failure, audioActive: false, shutterActive: false), .stop)

        // A microphone problem turns sound off at once.
        var mic = SessionRecoveryPolicy()
        let micFailure = SessionFailure(error: arError(.microphoneUnauthorized))
        XCTAssertEqual(mic.decide(after: micFailure, audioActive: true, shutterActive: false), .restart(turnedOff: ["录音"]))
    }

    /// Which capture each timeline slot gets, with the recorder's rule (the first capture of a new slot wins).
    private func picks(nativeFPS: Int, fps: Int, seconds: Double, jitter: Double) -> [(slot: Int, time: Double)] {
        var result: [(slot: Int, time: Double)] = []
        var last = -1
        for k in 0..<Int(seconds * Double(nativeFPS)) {
            let time = Double(k) / Double(nativeFPS) + (k == 0 ? 0 : jitter * sin(Double(k) * 12.9898))
            let slot = TakeRecorder.slot(elapsed: time, fps: fps, nativeFPS: nativeFPS)
            guard slot > last else { continue }
            result.append((slot, time))
            last = slot
        }
        return result
    }

    func testEverySlotGetsTheNearestCapture() {
        // Same rate: capture k is frame k, whatever the jitter.
        let same = picks(nativeFPS: 30, fps: 30, seconds: 4, jitter: 0.004)
        XCTAssertEqual(same.map { $0.slot }, Array(0..<120))

        // Exactly half: every second capture, never switching between odd and even ones on jitter.
        let half = picks(nativeFPS: 60, fps: 30, seconds: 4, jitter: 0.004)
        XCTAssertEqual(half.map { $0.slot }, Array(0..<120))
        for (slot, time) in half {
            XCTAssertEqual(time, Double(slot) / 30, accuracy: 0.0045, "slot \(slot) takes capture \(slot * 2)")
        }

        for (native, fps) in [(60, 24), (60, 25), (60, 48), (60, 50), (30, 24), (30, 25)] {
            let jitter = 0.0005
            let list = picks(nativeFPS: native, fps: fps, seconds: 4, jitter: jitter)
            XCTAssertEqual(list.map { $0.slot }, Array(0..<list.count), "\(native)→\(fps): no slot skipped")
            XCTAssertGreaterThanOrEqual(list.count, 4 * fps - 1)
            // Within half a capture interval of the slot's time, plus the timing noise of two captures.
            for (slot, time) in list {
                XCTAssertLessThanOrEqual(abs(time - Double(slot) / Double(fps)), 0.5 / Double(native) + 2 * jitter + 1e-9,
                                         "\(native)→\(fps) slot \(slot)")
            }
        }
    }
}
