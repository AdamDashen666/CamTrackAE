import Foundation

/// One delivered video frame of a take.
/// Pose and intrinsics are stored exactly as ARKit reports them: ARKit world space (meters, +Y up)
/// and the sensor image orientation (before the delivered rotation is applied).
struct FrameSample: Codable, Equatable {
    /// Video frame index on the constant-frame-rate timeline (time = i / fps).
    var i: Int
    /// Capture timestamp on the ARKit clock, seconds.
    var t: Double
    /// Camera-to-world transform, 16 floats, column-major.
    var m: [Float]
    /// Intrinsics in sensor pixels: fx, fy, cx, cy.
    var k: [Float]
    /// Exposure duration, seconds.
    var e: Double?
    /// ISO, when the system reported it.
    var iso: Float?
    /// Tracking state: 0 normal, 1 limited, 2 not available.
    var s: Int
    /// True when the capture was repeated to fill a dropped frame (pose and image still match).
    var d: Bool?
}

/// A marker placed by the user; becomes a 3D null in After Effects.
struct NullRecord: Codable, Equatable {
    var name: String
    /// Anchor transform, 16 floats, column-major, ARKit world space.
    var m: [Float]
}

/// A plane detected by ARKit; becomes a guide solid in After Effects.
struct PlaneRecord: Codable, Equatable {
    var name: String
    /// "horizontal" or "vertical".
    var alignment: String
    /// Anchor transform, 16 floats, column-major. The plane lies in the anchor's local XZ plane, normal = +Y.
    var m: [Float]
    /// Plane center in anchor space.
    var center: [Float]
    /// Extent along the (rotated) local X axis, meters.
    var width: Float
    /// Extent along the (rotated) local Z axis, meters.
    var height: Float
    /// Rotation of the extent about the anchor's Y axis, radians.
    var rotationY: Float

    var isVertical: Bool { alignment == "vertical" }
}

/// Everything recorded for one take (camera.json).
struct TakeInfo: Codable {
    var format: String = "camtrack.take"
    var version: Int = 1
    var name: String
    var createdAt: Date
    var appVersion: String
    var device: String
    var systemVersion: String
    var isDemo: Bool
    var videoFile: String
    /// ARKit captured image size (sensor orientation).
    var sensorWidth: Int
    var sensorHeight: Int
    /// Delivered video size (after rotation).
    var videoWidth: Int
    var videoHeight: Int
    /// Clockwise rotation applied to the sensor image to make it upright: 0, 90, 180 or 270.
    var displayRotation: Int
    var fps: Int
    var nativeFPS: Int
    var codec: String
    var hdr: Bool
    var hasAudio: Bool
    var frameCount: Int
    var duplicatedFrames: Int
    var skippedFrames: Int
    var lensAperture: Float?
    var frames: [FrameSample]
    var nulls: [NullRecord]
    var planes: [PlaneRecord]
    var meshFile: String?
    var notes: [String]
    /// ARKit feature points collected during the session (points.ply), same space as the camera.
    var pointsFile: String?
    var pointCount: Int?
    /// Surface area of the scanned scene mesh, square meters.
    var meshArea: Double?

    var rotation: DisplayRotation { DisplayRotation(rawValue: displayRotation) ?? .r0 }
    var duration: Double { fps > 0 ? Double(frameCount) / Double(fps) : 0 }
    var trackingNormalRatio: Double {
        guard !frames.isEmpty else { return 0 }
        return Double(frames.filter { $0.s == 0 }.count) / Double(frames.count)
    }

    /// Runs of frames whose tracking was not normal, as [first, end) frame positions.
    var limitedRanges: [[Int]] { Self.limitedRanges(states: frames.map { $0.s }) }

    static func limitedRanges(states: [Int]) -> [[Int]] {
        var ranges: [[Int]] = []
        var start: Int?
        for (n, s) in states.enumerated() {
            if s != 0 {
                if start == nil { start = n }
            } else if let first = start {
                ranges.append([first, n])
                start = nil
            }
        }
        if let first = start { ranges.append([first, states.count]) }
        return ranges
    }
}

/// A run of consecutive frames with the same tracking quality (for the tracking ribbons).
struct TrackRun: Equatable {
    var limited: Bool
    var count: Int

    static func runs(frameCount: Int, limitedRanges: [[Int]]) -> [TrackRun] {
        var runs: [TrackRun] = []
        var position = 0
        for range in limitedRanges where range.count == 2 {
            let first = max(position, min(range[0], frameCount))
            let end = max(first, min(range[1], frameCount))
            if first > position { runs.append(TrackRun(limited: false, count: first - position)) }
            if end > first { runs.append(TrackRun(limited: true, count: end - first)) }
            position = end
        }
        if frameCount > position { runs.append(TrackRun(limited: false, count: frameCount - position)) }
        return runs
    }
}

/// Small per-take file (summary.json) used by the library list.
struct TakeSummary: Codable, Identifiable, Hashable {
    var name: String
    var createdAt: Date
    var isDemo: Bool
    var videoWidth: Int
    var videoHeight: Int
    var fps: Int
    var frameCount: Int
    var codec: String
    var hdr: Bool
    var displayRotation: Int
    var trackingNormalRatio: Double
    var duplicatedFrames: Int
    var nullCount: Int
    var planeCount: Int
    var hasMesh: Bool
    var hasAudio: Bool
    /// Frames with limited tracking as [first, end) positions; nil for takes saved by older versions.
    var limitedRanges: [[Int]]?
    var pointCount: Int?
    var meshArea: Double?

    var id: String { name }
    var duration: Double { fps > 0 ? Double(frameCount) / Double(fps) : 0 }
    var rotation: DisplayRotation { DisplayRotation(rawValue: displayRotation) ?? .r0 }
    var trackRuns: [TrackRun] { TrackRun.runs(frameCount: frameCount, limitedRanges: limitedRanges ?? []) }
    var limitedSegmentCount: Int { limitedRanges?.count ?? 0 }
    /// "4K", "1440p", "1080p" … from the delivered size (portrait takes have swapped sides).
    var formatLabel: String { VideoFormatOption.shortLabel(width: max(videoWidth, videoHeight), height: min(videoWidth, videoHeight)) }

    init(info: TakeInfo) {
        name = info.name
        createdAt = info.createdAt
        isDemo = info.isDemo
        videoWidth = info.videoWidth
        videoHeight = info.videoHeight
        fps = info.fps
        frameCount = info.frameCount
        codec = info.codec
        hdr = info.hdr
        displayRotation = info.displayRotation
        trackingNormalRatio = info.trackingNormalRatio
        duplicatedFrames = info.duplicatedFrames
        nullCount = info.nulls.count
        planeCount = info.planes.count
        hasMesh = info.meshFile != nil
        hasAudio = info.hasAudio
        limitedRanges = info.limitedRanges
        pointCount = info.pointCount
        meshArea = info.meshArea
    }
}
