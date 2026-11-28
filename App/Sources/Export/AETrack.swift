import Foundation
import simd

struct AENull {
    var name: String
    var position: SIMD3<Double>
    var orientation: SIMD3<Double>
}

struct AEPlane {
    var name: String
    var position: SIMD3<Double>
    var orientation: SIMD3<Double>
    var width: Int
    var height: Int
    var vertical: Bool
}

struct AEMarker {
    var time: Double
    var duration: Double
}

/// After Effects values for one take: a one-node camera keyed on every frame, a plate layer,
/// 3D nulls for the user's markers and guide solids for detected planes.
struct AETrack {
    var compWidth: Int
    var compHeight: Int
    var fps: Int
    var frameCount: Int
    var positions: [SIMD3<Double>] = []
    /// Degrees. Orientation mode: wrapped to [0, 360). X/Y/Z mode: continuous, unwrapped.
    var rotations: [SIMD3<Double>] = []
    var zooms: [Double] = []
    var platePosition = SIMD2<Double>(0, 0)
    var nulls: [AENull] = []
    var planes: [AEPlane] = []
    var markers: [AEMarker] = []
    var shutterAngle: Int?

    var duration: Double { Double(frameCount) / Double(max(fps, 1)) }

    static func build(from info: TakeInfo, options: AEExportOptions) -> AETrack {
        let rotation = info.rotation
        let size = AEMath.displaySize(width: info.sensorWidth, height: info.sensorHeight, rotation: rotation)
        let fps = max(info.fps, 1)
        let frames = info.frames.sorted { $0.i < $1.i }
        var track = AETrack(compWidth: size.width, compHeight: size.height, fps: fps, frameCount: frames.count)
        let sensorW = Double(info.sensorWidth)
        let sensorH = Double(info.sensorHeight)
        let compW = Double(size.width)
        let compH = Double(size.height)
        let origin = SIMD3<Double>(compW / 2, compH / 2, 0)
        let scale = options.pixelsPerMeter > 0 ? options.pixelsPerMeter : 100

        var previous: SIMD3<Double>?
        var lastPosition = origin
        var lastZoom = max(compW, compH)
        var sumCx = 0.0
        var sumCy = 0.0
        for frame in frames {
            let m = AEMath.matrix(columnMajor: frame.m)
            let r = AEMath.aeCameraRotation(arRotation: AEMath.rotationPart(m), rotation: rotation)
            var euler = AEMath.aeEuler(r, previous: previous)
            if !(euler.x.isFinite && euler.y.isFinite && euler.z.isFinite) {
                euler = previous ?? SIMD3(0, 0, 0)
            }
            previous = euler

            var position = AEMath.aePosition(AEMath.translationPart(m), pixelsPerMeter: scale, origin: origin)
            if !(position.x.isFinite && position.y.isFinite && position.z.isFinite) {
                position = lastPosition
            }
            lastPosition = position

            let k: CameraIntrinsics
            if frame.k.count == 4 {
                k = CameraIntrinsics(fx: Double(frame.k[0]), fy: Double(frame.k[1]), cx: Double(frame.k[2]), cy: Double(frame.k[3]))
            } else {
                k = CameraIntrinsics(fx: lastZoom, fy: lastZoom, cx: sensorW / 2, cy: sensorH / 2)
            }
            let kd = AEMath.displayIntrinsics(k, sensorWidth: sensorW, sensorHeight: sensorH, rotation: rotation)
            var zoom = (kd.fx + kd.fy) / 2
            if !(zoom.isFinite && zoom > 0) { zoom = lastZoom }
            lastZoom = zoom
            sumCx += kd.cx
            sumCy += kd.cy

            track.positions.append(position)
            track.rotations.append(options.rotationMode == .orientation ? AEMath.wrap360(euler) : euler)
            track.zooms.append(zoom)
        }

        if options.centerOffset && !frames.isEmpty {
            let cx = sumCx / Double(frames.count)
            let cy = sumCy / Double(frames.count)
            track.platePosition = SIMD2(compW - cx, compH - cy)
        } else {
            track.platePosition = SIMD2(compW / 2, compH / 2)
        }

        for record in info.nulls {
            let m = AEMath.matrix(columnMajor: record.m)
            let position = AEMath.aePosition(AEMath.translationPart(m), pixelsPerMeter: scale, origin: origin)
            let r = AEMath.aeObjectRotation(arRotation: AEMath.rotationPart(m))
            track.nulls.append(AENull(name: layerName(record.name), position: position,
                                      orientation: AEMath.wrap360(AEMath.aeEuler(r, previous: nil))))
        }

        if options.includePlanes {
            for record in info.planes {
                let m = AEMath.matrix(columnMajor: record.m)
                let planeAxes = AEMath.rotationPart(m) * AEMath.ry(Double(record.rotationY))
                let local = record.center.count == 3
                    ? SIMD4<Double>(Double(record.center[0]), Double(record.center[1]), Double(record.center[2]), 1)
                    : SIMD4<Double>(0, 0, 0, 1)
                let world = m * local
                let position = AEMath.aePosition(SIMD3(world.x, world.y, world.z), pixelsPerMeter: scale, origin: origin)
                // Solid axes in ARKit space: width along plane X, height along plane Z, layer +Z against the normal
                // so the front of the solid faces the side the normal points to.
                let solidAxes = simd_double3x3(columns: (planeAxes.columns.0, planeAxes.columns.2, -planeAxes.columns.1))
                let orientation = AEMath.wrap360(AEMath.aeEuler(AEMath.axisFlip * solidAxes, previous: nil))
                let width = Int(min(30000, max(4, (Double(record.width) * scale).rounded())))
                let height = Int(min(30000, max(4, (Double(record.height) * scale).rounded())))
                track.planes.append(AEPlane(name: layerName(record.name), position: position, orientation: orientation,
                                            width: width, height: height, vertical: record.isVertical))
            }
        }

        if options.markLimitedTracking {
            var start: Int?
            for (n, frame) in frames.enumerated() {
                if frame.s != 0 {
                    if start == nil { start = n }
                } else if let s = start {
                    track.markers.append(AEMarker(time: Double(frames[s].i) / Double(fps), duration: Double(n - s) / Double(fps)))
                    start = nil
                }
            }
            if let s = start {
                track.markers.append(AEMarker(time: Double(frames[s].i) / Double(fps), duration: Double(frames.count - s) / Double(fps)))
            }
        }

        let exposures = frames.compactMap { $0.e }.filter { $0.isFinite && $0 > 0 }.sorted()
        if !exposures.isEmpty {
            let median = exposures[exposures.count / 2]
            let angle = Int((median * Double(fps) * 360).rounded())
            track.shutterAngle = min(720, max(1, angle))
        }
        return track
    }

    /// Layer names stay ASCII so the script works in every After Effects language.
    static func layerName(_ name: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_- ")
        let cleaned = String(name.map { allowed.contains($0) ? $0 : "_" })
        return cleaned.isEmpty ? "Null" : cleaned
    }
}
