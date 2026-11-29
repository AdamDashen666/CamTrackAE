import Foundation
import simd

/// What changes many times a second: the reticle, the phone's position, the counts of the 3D view, the scan and the
/// recording progress. Kept apart from ARCaptureController, because every change of an observed object redraws every
/// view observing it, and the whole capture screen observes the controller: a change here redraws only the few
/// small views that show it. A value is only set when what the screen shows changes. Main thread only.
final class LiveReadout: ObservableObject {
    @Published private(set) var aim: AimInfo?
    @Published private(set) var cameraPosition: SIMD3<Float>?
    @Published private(set) var pointCount = 0
    @Published private(set) var planeCount = 0
    @Published private(set) var scanCoverage: Double = 0
    @Published private(set) var meshArea: Double = 0
    @Published private(set) var recordedFrames = 0
    @Published private(set) var trackRuns: [TrackRun] = []

    func setAim(_ value: AimInfo?) {
        if !Self.sameOnScreen(aim, value) { aim = value }
    }

    func setCameraPosition(_ value: SIMD3<Float>?) {
        if Self.centimetres(cameraPosition) != Self.centimetres(value) { cameraPosition = value }
    }

    func setCounts(points: Int, planes: Int) {
        if pointCount != points { pointCount = points }
        if planeCount != planes { planeCount = planes }
    }

    func setScan(coverage: Double, meshArea area: Double) {
        if scanCoverage != coverage { scanCoverage = coverage }
        if (meshArea * 10).rounded() != (area * 10).rounded() { meshArea = area }
    }

    func setRecording(frames: Int, runs: [TrackRun]) {
        if recordedFrames != frames { recordedFrames = frames }
        if trackRuns != runs { trackRuns = runs }
    }

    func resetRecording() {
        setRecording(frames: 0, runs: [])
    }

    /// The reticle shows the surface, the distance in centimetres and whether it sits on a plane.
    static func sameOnScreen(_ a: AimInfo?, _ b: AimInfo?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return x.text == y.text && x.onPlane == y.onPlane
        default: return false
        }
    }

    /// The readout shows centimetres (NaN never compares equal, so it is shown as it comes).
    static func centimetres(_ p: SIMD3<Float>?) -> SIMD3<Float>? {
        p.map { ($0 * 100).rounded(.toNearestOrAwayFromZero) }
    }
}
