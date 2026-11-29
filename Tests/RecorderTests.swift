import XCTest
import AVFoundation
@testable import CamTrackAE

final class RecorderTests: XCTestCase {
    /// Records the demo take through the real writer (H.264) in landscape and portrait, then decodes the movie:
    /// constant frame rate, one camera sample per frame, rotated pixels where the math says they are.
    func testDemoTakeRecordsConstantFrameRateVideo() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("camtrack-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        for rotation in [DisplayRotation.r0, .r90] {
            let info = try await DemoTakeGenerator.generate(rotation: rotation, options: AEExportOptions(), baseDirectory: base)
            let directory = base.appendingPathComponent(info.name, isDirectory: true)
            let expectedFiles = [TakeStorage.videoFileName, TakeStorage.cameraFileName, TakeStorage.summaryFileName,
                                 TakeStorage.readmeFileName, TakeStorage.thumbFileName, TakeStorage.scriptFileName(for: info.name)]
            for file in expectedFiles {
                XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path), "missing \(file)")
            }
            XCTAssertEqual(info.frameCount, DemoTakeGenerator.frameCount)
            XCTAssertEqual(info.frames.map { $0.i }, Array(0..<DemoTakeGenerator.frameCount))
            XCTAssertEqual(info.duplicatedFrames, 0)
            let size = AEMath.displaySize(width: DemoTakeGenerator.sensorWidth, height: DemoTakeGenerator.sensorHeight, rotation: rotation)
            XCTAssertEqual(info.videoWidth, size.width)
            XCTAssertEqual(info.videoHeight, size.height)

            let decoded = try TakeStorage.loadInfo(in: directory)
            XCTAssertEqual(decoded.frames, info.frames)
            XCTAssertEqual(decoded.nulls, info.nulls)

            let asset = AVURLAsset(url: directory.appendingPathComponent(TakeStorage.videoFileName))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let naturalSize = try await track.load(.naturalSize)
            XCTAssertEqual(Int(naturalSize.width), size.width)
            XCTAssertEqual(Int(naturalSize.height), size.height)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, Double(DemoTakeGenerator.frameCount) / Double(DemoTakeGenerator.fps), accuracy: 0.01)

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var times: [Double] = []
            var firstFrame: CVPixelBuffer?
            while let sample = output.copyNextSampleBuffer() {
                guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
                if firstFrame == nil { firstFrame = image }
                times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            }
            XCTAssertEqual(times.count, DemoTakeGenerator.frameCount)
            for (n, t) in times.sorted().enumerated() {
                XCTAssertEqual(t, Double(n) / Double(DemoTakeGenerator.fps), accuracy: 0.001)
            }

            // Every square drawn in sensor space must be bright at its rotated position in the decoded video.
            let frame = try XCTUnwrap(firstFrame)
            let camera = DemoTakeGenerator.cameraTransform(frame: 0)
            let sensorW = Double(DemoTakeGenerator.sensorWidth)
            let sensorH = Double(DemoTakeGenerator.sensorHeight)
            var checked = 0
            for point in DemoTakeGenerator.points {
                guard let s = AEMath.arProject(point, cameraTransform: camera, intrinsics: DemoTakeGenerator.intrinsics),
                      s.x > 8, s.y > 8, s.x < sensorW - 8, s.y < sensorH - 8 else { continue }
                let center = AEMath.displayPoint(x: floor(s.x) + 0.5, y: floor(s.y) + 0.5, sensorWidth: sensorW, sensorHeight: sensorH, rotation: rotation)
                let value = planeByte(frame, plane: 0, x: Int(floor(center.x)), y: Int(floor(center.y)))
                XCTAssertGreaterThan(value, 150, "square of \(point) in rotation \(rotation)")
                checked += 1
            }
            XCTAssertGreaterThan(checked, 4)

            saveArtifact(directory)
        }
    }

    func testLateCapturesAreFilledOnTheTimeline() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("camtrack-gap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = base.appendingPathComponent("Gap", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let config = RecorderConfig(directory: directory, takeName: "Gap", fps: 30, nativeFPS: 30, codec: .h264, quality: .standard,
                                    rotation: .r0, realTime: false, audioFormat: nil, lensAperture: nil,
                                    exportOptions: AEExportOptions(), isDemo: true,
                                    deviceModel: "test", systemVersion: "test", appVersion: "test")
        let recorder = TakeRecorder(config: config)
        // Captures at frames 0, 1, 2, then 5 (3 and 4 dropped), plus one early duplicate.
        let schedule: [Double] = [0, 1, 2, 2.2, 5, 6]
        for (n, slot) in schedule.enumerated() {
            let buffer = try DemoTakeGenerator.makeBuffer()
            DemoTakeGenerator.render(frame: n, into: buffer)
            var meta = DemoTakeGenerator.frameMeta(n)
            meta.timestamp = 100 + slot / 30
            recorder.append(pixelBuffer: buffer, meta: meta)
        }
        XCTAssertNil(recorder.failure)
        XCTAssertEqual(recorder.writtenFrames, 7)
        XCTAssertEqual(recorder.duplicatedCount, 2)
        XCTAssertEqual(recorder.skippedCount, 1)
        let finished = expectation(description: "finished")
        var saved: TakeInfo?
        recorder.finish(nulls: [], planes: [], meshes: [], points: []) { result in
            saved = try? result.get()
            finished.fulfill()
        }
        wait(for: [finished], timeout: 30)
        let info = try XCTUnwrap(saved)
        XCTAssertEqual(info.frames.map { $0.i }, [0, 1, 2, 3, 4, 5, 6])
        // Frames 3 and 4 repeat capture #4 (slot 5): same pose and image as frame 5.
        XCTAssertEqual(info.frames[3].m, info.frames[5].m)
        XCTAssertEqual(info.frames[3].d, true)
        XCTAssertNil(info.frames[5].d)
    }

    /// A 60 fps camera delivered at 24 fps: every frame is a real capture (no repeats), the one nearest its time.
    func testFasterCameraIsThinnedToTheTimeline() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("camtrack-thin-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = base.appendingPathComponent("Thin", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let config = RecorderConfig(directory: directory, takeName: "Thin", fps: 24, nativeFPS: 60, codec: .h264, quality: .standard,
                                    rotation: .r0, realTime: false, audioFormat: nil, lensAperture: nil,
                                    exportOptions: AEExportOptions(), isDemo: true,
                                    deviceModel: "test", systemVersion: "test", appVersion: "test")
        let recorder = TakeRecorder(config: config)
        let jitter = 0.0004
        for k in 0..<60 {
            let buffer = try DemoTakeGenerator.makeBuffer()
            DemoTakeGenerator.render(frame: k, into: buffer)
            var meta = DemoTakeGenerator.frameMeta(k)
            meta.timestamp = 200 + Double(k) / 60 + (k == 0 ? 0 : jitter * sin(Double(k) * 12.9898))
            recorder.append(pixelBuffer: buffer, meta: meta)
        }
        XCTAssertNil(recorder.failure)
        XCTAssertEqual(recorder.writtenFrames, 24)
        XCTAssertEqual(recorder.duplicatedCount, 0)
        let finished = expectation(description: "finished")
        var saved: TakeInfo?
        recorder.finish(nulls: [], planes: [], meshes: [], points: []) { result in
            saved = try? result.get()
            finished.fulfill()
        }
        wait(for: [finished], timeout: 30)
        let info = try XCTUnwrap(saved)
        XCTAssertEqual(info.fps, 24)
        XCTAssertEqual(info.frames.map { $0.i }, Array(0..<24))
        for frame in info.frames {
            XCTAssertNil(frame.d)
            XCTAssertLessThanOrEqual(abs(frame.t - 200 - Double(frame.i) / 24), 0.5 / 60 + 2 * jitter + 1e-9, "frame \(frame.i)")
        }
        XCTAssertTrue(info.notes.contains { $0.contains("60 fps") }, "README says the video was thinned out")
    }

    /// Copies a recorded demo take next to the CI screenshots so it can be downloaded and opened in After Effects.
    private func saveArtifact(_ directory: URL) {
        guard let root = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !root.isEmpty else { return }
        let target = URL(fileURLWithPath: root).deletingLastPathComponent()
            .appendingPathComponent("demo-takes", isDirectory: true)
            .appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.copyItem(at: directory, to: target)
    }
}
