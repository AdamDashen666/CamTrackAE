import XCTest
import simd
@testable import CamTrackAE

final class SceneDataTests: XCTestCase {
    /// Settings saved by the previous version (with "sceneMesh", without the new keys) must keep the user's choices.
    func testOldSettingsStillDecode() throws {
        let json = #"{"formatKey":null,"fpsOverride":24,"codec":"hevc","quality":"maximum","hdr":false,"audio":true,"lockExposure":true,"lockWhiteBalance":false,"lockFocus":true,"shutter":100,"planeDetection":true,"sceneMesh":true,"export":{"pixelsPerMeter":1000,"rotationMode":"xyzRotation","centerOffset":false,"includePlanes":true,"markLimitedTracking":true}}"#
        let settings = try JSONDecoder().decode(CaptureSettings.self, from: Data(json.utf8))
        XCTAssertNil(settings.formatKey)
        XCTAssertEqual(settings.fpsOverride, 24)
        XCTAssertEqual(settings.codec, .hevc)
        XCTAssertEqual(settings.quality, .maximum)
        XCTAssertFalse(settings.lockWhiteBalance)
        XCTAssertFalse(settings.locksAll)
        XCTAssertEqual(settings.shutter, 100)
        XCTAssertFalse(settings.showFeaturePoints)
        XCTAssertEqual(settings.export.pixelsPerMeter, 1000)
        XCTAssertEqual(settings.export.rotationMode, .xyzRotation)
        XCTAssertFalse(settings.export.centerOffset)
        XCTAssertTrue(settings.export.includeSceneMesh)
        XCTAssertEqual(try JSONDecoder().decode(CaptureSettings.self, from: Data("{}".utf8)), CaptureSettings())
    }

    func testShutterCycleAndDurationText() {
        XCTAssertEqual(CaptureSettings.nextShutter(after: 0), 48)
        XCTAssertEqual(CaptureSettings.nextShutter(after: 1000), 0)
        XCTAssertEqual(CaptureSettings.nextShutter(after: 77), 0)
        XCTAssertEqual(CaptureSettings.shutterLabel(100), "1/100")
        XCTAssertEqual(CaptureSettings.shutterLabel(0), "自动")
        XCTAssertEqual(CaptureSettings.durationText(seconds: 7800), "2 小时 10 分")
        XCTAssertEqual(CaptureSettings.durationText(seconds: 600), "10 分")
        XCTAssertEqual(CaptureSettings.durationText(seconds: 20), "不到 1 分")
    }

    func testFormatLabelsAndFrameRateChoices() {
        XCTAssertEqual(VideoFormatOption.shortLabel(width: 3840, height: 2160), "4K")
        XCTAssertEqual(VideoFormatOption.shortLabel(width: 1920, height: 1440), "1440p")
        XCTAssertEqual(VideoFormatOption.shortLabel(width: 1920, height: 1080), "1080p")
        let options = VideoFormatCatalog.simulatedOptions
        XCTAssertEqual(options[1].aspectLabel, "4:3")
        let groups = VideoFormatCatalog.resolutionGroups(options)
        XCTAssertEqual(groups.count, 3)
        let hd = groups[1]
        XCTAssertEqual(hd.maxFPS, 60)
        XCTAssertEqual(VideoFormatCatalog.choice(for: 30, in: hd)?.key, "sim-1920x1440@30")
        XCTAssertEqual(VideoFormatCatalog.choice(for: 30, in: hd)?.fpsOverride, 0)
        // Other rates are thinned out of the fastest format (closest captures); the camera's rate is never changed.
        XCTAssertEqual(VideoFormatCatalog.choice(for: 24, in: hd)?.key, "sim-1920x1440@60")
        XCTAssertEqual(VideoFormatCatalog.choice(for: 24, in: hd)?.fpsOverride, 24)
        XCTAssertEqual(VideoFormatCatalog.choice(for: 50, in: hd)?.key, "sim-1920x1440@60")
        XCTAssertNil(VideoFormatCatalog.choice(for: 60, in: groups[0]))
    }

    func testPointCloudAndMeshFilesRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("camtrack-ply-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let points: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1.25, -0.5, 3), SIMD3(-2, 0.125, -4.5)]
        let url = dir.appendingPathComponent(TakeStorage.pointsFileName)
        try PointCloudIO.writePLY(points, to: url)
        let read = PointCloudIO.readPLY(url)
        XCTAssertEqual(read.count, points.count)
        for (a, b) in zip(read, points) {
            XCTAssertLessThan(simd_distance(a, b), 1e-3)
        }

        let quad = MeshData(vertices: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 1)],
                            faces: [SIMD3(0, 1, 2), SIMD3(1, 3, 2)])
        let objURL = dir.appendingPathComponent(TakeStorage.meshFileName)
        try OBJWriter.write([quad, quad], to: objURL)
        let back = try XCTUnwrap(PointCloudIO.readOBJ(objURL))
        XCTAssertEqual(back.vertices.count, 8)
        XCTAssertEqual(back.faces.count, 4)
        XCTAssertEqual(back.faces[2], SIMD3<UInt32>(4, 5, 6))
        XCTAssertEqual(PointCloudIO.area(of: [back]), 2, accuracy: 1e-4)
        XCTAssertEqual(MeshExtractor.area(vertices: quad.vertices, triangles: [0, 1, 2, 1, 3, 2]), 1, accuracy: 1e-5)
    }

    func testTrackingRangesAndRuns() {
        let ranges = TakeInfo.limitedRanges(states: [0, 0, 1, 1, 0, 2, 2, 2])
        XCTAssertEqual(ranges, [[2, 4], [5, 8]])
        XCTAssertEqual(TrackRun.runs(frameCount: 8, limitedRanges: ranges),
                       [TrackRun(limited: false, count: 2), TrackRun(limited: true, count: 2),
                        TrackRun(limited: false, count: 1), TrackRun(limited: true, count: 3)])
        XCTAssertEqual(TrackRun.runs(frameCount: 3, limitedRanges: []), [TrackRun(limited: false, count: 3)])

        let info = DemoTakeGenerator.makeInfo(rotation: .r0)
        let summary = TakeSummary(info: info)
        XCTAssertEqual(summary.limitedRanges, [[40, 45]])
        XCTAssertEqual(summary.limitedSegmentCount, 1)
        XCTAssertEqual(summary.trackRuns.reduce(0) { $0 + $1.count }, info.frameCount)
    }

    /// The 3D "follow" camera must draw every point exactly where the live picture (and the recorded video) shows it.
    func testFollowCameraMatchesThePicture() {
        for rotation in DisplayRotation.allCases {
            let info = DemoTakeGenerator.makeInfo(rotation: rotation)
            let frame = info.frames[17]
            let pose = TakeReplay.pose(frame, info: info)
            let full = Matrix3D.followCamera(pose, viewfinder: CGRect(x: 0, y: 0, width: 1, height: 1))
            let inset = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
            let framed = Matrix3D.followCamera(pose, viewfinder: inset)
            let size = AEMath.displaySize(width: info.sensorWidth, height: info.sensorHeight, rotation: rotation)
            let m = AEMath.matrix(columnMajor: frame.m)
            let k = CameraIntrinsics(fx: Double(frame.k[0]), fy: Double(frame.k[1]), cx: Double(frame.k[2]), cy: Double(frame.k[3]))
            var checked = 0
            for p in DemoTakeGenerator.points {
                guard let sensor = AEMath.arProject(p, cameraTransform: m, intrinsics: k) else { continue }
                let expected = AEMath.displayPoint(x: sensor.x, y: sensor.y, sensorWidth: Double(info.sensorWidth),
                                                   sensorHeight: Double(info.sensorHeight), rotation: rotation)
                let world = SIMD4<Float>(Float(p.x), Float(p.y), Float(p.z), 1)
                let clip = full.projection * full.transform.inverse * world
                let u = Double(clip.x / clip.w + 1) / 2
                let v = Double(1 - clip.y / clip.w) / 2
                XCTAssertEqual(u * Double(size.width), expected.x, accuracy: 0.05, "\(rotation)")
                XCTAssertEqual(v * Double(size.height), expected.y, accuracy: 0.05, "\(rotation)")

                let clip2 = framed.projection * framed.transform.inverse * world
                let u2 = Double(clip2.x / clip2.w + 1) / 2
                let v2 = Double(1 - clip2.y / clip2.w) / 2
                XCTAssertEqual(u2, Double(inset.minX) + u * Double(inset.width), accuracy: 1e-4, "\(rotation) inset")
                XCTAssertEqual(v2, Double(inset.minY) + v * Double(inset.height), accuracy: 1e-4, "\(rotation) inset")
                checked += 1
            }
            XCTAssertGreaterThan(checked, 5, "\(rotation)")
        }
    }

    func testReplayStateHasPathMarkersAndPlanes() {
        let info = DemoTakeGenerator.makeInfo(rotation: .r90)
        let state = TakeReplay.makeState(info: info, points: DemoTakeGenerator.featurePoints(), mesh: nil)
        XCTAssertEqual(state.path.count, info.frameCount)
        XCTAssertEqual(state.path.filter { $0.limited }.count, DemoTakeGenerator.limitedFrames.count)
        XCTAssertEqual(state.markers.map { $0.name }, info.nulls.map { $0.name })
        XCTAssertEqual(state.planes.count, info.planes.count)
        XCTAssertGreaterThan(state.points.count, 1000)
        XCTAssertEqual(state.camera?.rotation, .r90)
    }

    func testScriptImportsSceneMeshWhenAsked() throws {
        var info = DemoTakeGenerator.makeInfo(rotation: .r0)
        info.meshFile = TakeStorage.meshFileName
        var options = AEExportOptions()
        let with = try MockAE.run(AEScriptBuilder.script(info: info, options: options), videoWidth: info.videoWidth, videoHeight: info.videoHeight)
        XCTAssertEqual(with.alerts, [])
        let mesh = try XCTUnwrap(with.layers.first { $0["name"] as? String == "SceneMesh" })
        XCTAssertEqual(mesh["guide"] as? Bool, true)
        XCTAssertEqual(MockAE.numbers(MockAE.prop(mesh, "ADBE Scale")?["value"]), [10000, 10000, 10000])
        XCTAssertEqual(MockAE.numbers(MockAE.prop(mesh, "ADBE Orientation")?["value"]), [180, 0, 0])
        XCTAssertEqual(MockAE.numbers(MockAE.prop(mesh, "ADBE Position")?["value"]), [320, 240, 0])

        options.includeSceneMesh = false
        let without = try MockAE.run(AEScriptBuilder.script(info: info, options: options), videoWidth: info.videoWidth, videoHeight: info.videoHeight)
        XCTAssertNil(without.layers.first { $0["name"] as? String == "SceneMesh" })
    }

    func testLegendShortensLargePointCounts() {
        XCTAssertEqual(Legend3DView.countText(9_999, short: true), 9_999.formatted())
        XCTAssertEqual(Legend3DView.countText(123_456, short: false), 123_456.formatted())
        XCTAssertEqual(Legend3DView.countText(123_456, short: true), "12.3万")
        XCTAssertEqual(Legend3DView.countText(150_000, short: true), "15.0万")
    }
}
