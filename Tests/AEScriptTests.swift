import XCTest
import JavaScriptCore
import simd
@testable import CamTrackAE

/// Runs the generated ExtendScript in JavaScriptCore against a small mock of the After Effects object model,
/// then checks that the keyed camera reproduces the ARKit projection of every marker on every frame.
final class AEScriptTests: XCTestCase {
    func testScriptReproducesProjectionForEveryRotationAndMode() throws {
        for rotation in DisplayRotation.allCases {
            for mode in RotationExportMode.allCases {
                var options = AEExportOptions()
                options.rotationMode = mode
                let info = DemoTakeGenerator.makeInfo(rotation: rotation)
                let script = AEScriptBuilder.script(info: info, options: options, generatedAt: Date(timeIntervalSince1970: 0))
                XCTAssertTrue(script.unicodeScalars.allSatisfy { $0.isASCII }, "script must be ASCII")
                let result = try MockAE.run(script, videoWidth: info.videoWidth, videoHeight: info.videoHeight)
                try check(result, info: info, options: options, label: "\(rotation) \(mode)")
            }
        }
    }

    func testOptionalLayersFollowOptions() throws {
        var options = AEExportOptions()
        options.includePlanes = false
        options.markLimitedTracking = false
        options.centerOffset = false
        let info = DemoTakeGenerator.makeInfo(rotation: .r0)
        let result = try MockAE.run(AEScriptBuilder.script(info: info, options: options), videoWidth: info.videoWidth, videoHeight: info.videoHeight)
        XCTAssertTrue(result.layers(kind: "solid").isEmpty)
        XCTAssertTrue(result.markers.isEmpty)
        let plate = try XCTUnwrap(result.layers(kind: "footage").first)
        let position = MockAE.numbers(MockAE.prop(plate, "ADBE Position")?["value"])
        XCTAssertEqual(position, [320, 240])
    }

    func testWarnsWhenVideoSizeDiffers() throws {
        let info = DemoTakeGenerator.makeInfo(rotation: .r90)
        let result = try MockAE.run(AEScriptBuilder.script(info: info, options: AEExportOptions()), videoWidth: 640, videoHeight: 480)
        XCTAssertEqual(result.alerts.count, 1)
    }

    private func check(_ result: MockAE.Result, info: TakeInfo, options: AEExportOptions, label: String) throws {
        XCTAssertEqual(result.alerts, [], label)
        XCTAssertEqual(result.undoBalance, 0, label)
        let compWidth = MockAE.number(result.comp["width"])
        let compHeight = MockAE.number(result.comp["height"])
        XCTAssertEqual(compWidth, Double(info.videoWidth), label)
        XCTAssertEqual(compHeight, Double(info.videoHeight), label)
        XCTAssertEqual(MockAE.number(result.comp["frameRate"]), Double(info.fps), label)
        XCTAssertEqual(MockAE.number(result.comp["duration"]), info.duration, accuracy: 1e-6, label)
        XCTAssertEqual(MockAE.number(result.comp["shutterAngle"]), 180, label)
        XCTAssertEqual(MockAE.number(result.comp["shutterPhase"]), -90, label)
        XCTAssertEqual(result.markers.count, 1, label)

        let camera = try XCTUnwrap(result.layers(kind: "camera").first, label)
        XCTAssertEqual(camera["autoOrient"] as? String, "none", label)
        XCTAssertEqual(camera["locked"] as? Bool, true, label)
        let times = MockAE.numbers(MockAE.prop(camera, "ADBE Position")?["times"])
        let positions = MockAE.rows(MockAE.prop(camera, "ADBE Position")?["values"])
        let zooms = MockAE.numbers(MockAE.prop(camera, "ADBE Camera Zoom")?["values"])
        let rotations: [[Double]]
        if options.rotationMode == .orientation {
            rotations = MockAE.rows(MockAE.prop(camera, "ADBE Orientation")?["values"])
        } else {
            let xs = MockAE.numbers(MockAE.prop(camera, "ADBE Rotate X")?["values"])
            let ys = MockAE.numbers(MockAE.prop(camera, "ADBE Rotate Y")?["values"])
            let zs = MockAE.numbers(MockAE.prop(camera, "ADBE Rotate Z")?["values"])
            rotations = (0..<xs.count).map { [xs[$0], ys[$0], zs[$0]] }
        }
        XCTAssertEqual(times.count, info.frameCount, label)
        XCTAssertEqual(positions.count, info.frameCount, label)
        XCTAssertEqual(rotations.count, info.frameCount, label)
        XCTAssertEqual(zooms.count, info.frameCount, label)
        for (i, t) in times.enumerated() {
            XCTAssertEqual(t, Double(i) / Double(info.fps), accuracy: 1e-9, label)
        }

        let plate = try XCTUnwrap(result.layers(kind: "footage").first, label)
        XCTAssertEqual(plate["movedToEnd"] as? Bool, true, label)
        let platePosition = MockAE.numbers(MockAE.prop(plate, "ADBE Position")?["value"])
        XCTAssertEqual(platePosition.count, 2, label)

        let nulls = result.layers(kind: "null")
        XCTAssertEqual(nulls.count, info.nulls.count, label)
        XCTAssertEqual(result.layers(kind: "solid").count, info.planes.count, label)

        let sensorW = Double(info.sensorWidth)
        let sensorH = Double(info.sensorHeight)
        var checked = 0
        for frame in info.frames {
            let m = AEMath.matrix(columnMajor: frame.m)
            let k = CameraIntrinsics(fx: Double(frame.k[0]), fy: Double(frame.k[1]), cx: Double(frame.k[2]), cy: Double(frame.k[3]))
            let r = rotations[frame.i]
            let cameraRotation = AEMath.matrix(aeEulerDegrees: SIMD3(r[0], r[1], r[2]))
            let p = positions[frame.i]
            let cameraPosition = SIMD3(p[0], p[1], p[2])
            for record in info.nulls {
                let world = AEMath.translationPart(AEMath.matrix(columnMajor: record.m))
                guard let sensorPoint = AEMath.arProject(world, cameraTransform: m, intrinsics: k) else { continue }
                let display = AEMath.displayPoint(x: sensorPoint.x, y: sensorPoint.y, sensorWidth: sensorW, sensorHeight: sensorH, rotation: info.rotation)
                let expected = SIMD2(display.x + platePosition[0] - compWidth / 2, display.y + platePosition[1] - compHeight / 2)
                let layer = try XCTUnwrap(nulls.first { $0["name"] as? String == record.name }, label)
                let n = MockAE.numbers(MockAE.prop(layer, "ADBE Position")?["value"])
                guard let projected = AEMath.aeProject(SIMD3(n[0], n[1], n[2]), cameraPosition: cameraPosition,
                                                       cameraRotation: cameraRotation, zoom: zooms[frame.i],
                                                       compWidth: compWidth, compHeight: compHeight) else {
                    XCTFail("null behind the AE camera \(label)")
                    continue
                }
                XCTAssertEqual(projected.x, expected.x, accuracy: 0.02, "\(label) frame \(frame.i) \(record.name)")
                XCTAssertEqual(projected.y, expected.y, accuracy: 0.02, "\(label) frame \(frame.i) \(record.name)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, info.frameCount * 5, label)
    }
}

/// Minimal After Effects object model for JavaScriptCore.
enum MockAE {
    struct Result {
        let json: [String: Any]
        var alerts: [String] { json["alerts"] as? [String] ?? [] }
        var undoBalance: Int { (json["undoOpen"] as? NSNumber)?.intValue ?? -1 }
        var comp: [String: Any] { json["comp"] as? [String: Any] ?? [:] }
        var markers: [Any] { comp["markers"] as? [Any] ?? [] }
        var layers: [[String: Any]] { json["layers"] as? [[String: Any]] ?? [] }
        func layers(kind: String) -> [[String: Any]] { layers.filter { $0["kind"] as? String == kind } }
    }

    static func run(_ script: String, videoWidth: Int, videoHeight: Int) throws -> Result {
        guard let context = JSContext() else { throw NSError(domain: "MockAE", code: 1) }
        var exception: String?
        context.exceptionHandler = { _, value in
            exception = value?.toString()
        }
        context.evaluateScript(prelude)
        context.evaluateScript("__videoSize = [\(videoWidth), \(videoHeight)];")
        context.evaluateScript(script)
        if let exception = exception {
            throw NSError(domain: "MockAE", code: 2, userInfo: [NSLocalizedDescriptionKey: "JavaScript exception: \(exception)"])
        }
        guard let dumped = context.evaluateScript("__dump()")?.toString(),
              let data = dumped.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "MockAE", code: 3, userInfo: [NSLocalizedDescriptionKey: "dump failed"])
        }
        return Result(json: object)
    }

    static func prop(_ layer: [String: Any], _ matchName: String) -> [String: Any]? {
        (layer["props"] as? [String: Any])?[matchName] as? [String: Any]
    }

    static func number(_ value: Any?) -> Double {
        (value as? NSNumber)?.doubleValue ?? .nan
    }

    static func numbers(_ value: Any?) -> [Double] {
        (value as? [Any])?.map { number($0) } ?? []
    }

    static func rows(_ value: Any?) -> [[Double]] {
        (value as? [Any])?.map { numbers($0) } ?? []
    }

    static let prelude = """
    var __layers = [];
    var __alerts = [];
    var __comp = null;
    var __videoSize = [0, 0];
    function __Prop(name) { this.name = name; this.value = null; this.times = null; this.values = null; this.keys = []; this.children = {}; }
    __Prop.prototype.property = function (n) { if (!this.children[n]) { this.children[n] = new __Prop(n); } return this.children[n]; };
    __Prop.prototype.setValue = function (v) { this.value = v; };
    __Prop.prototype.setValuesAtTimes = function (t, v) {
      if (!(t instanceof Array) || !(v instanceof Array)) { throw new Error("setValuesAtTimes needs arrays: " + this.name); }
      if (t.length !== v.length) { throw new Error("length mismatch on " + this.name); }
      this.times = t; this.values = v;
    };
    __Prop.prototype.setValueAtTime = function (t, v) { this.keys.push([t, v.duration]); };
    function __makeLayer(kind, name) {
      var l = new __Prop(name);
      l.kind = kind; l.threeDLayer = false; l.guideLayer = false; l.locked = false; l.autoOrient = "poi"; l.movedToEnd = false;
      l.source = { name: name };
      l.moveToEnd = function () { this.movedToEnd = true; };
      __layers.push(l);
      return l;
    }
    function __Comp(name, w, h, pa, dur, fps) {
      this.name = name; this.width = w; this.height = h; this.pixelAspect = pa; this.duration = dur; this.frameRate = fps;
      this.shutterAngle = 180; this.shutterPhase = -90; this.opened = false; this.parentFolder = null;
      this.markerProperty = new __Prop("Marker");
      this.layers = {
        add: function (item) { var l = __makeLayer("footage", item.name); l.item = item; return l; },
        addCamera: function (n, c) { return __makeLayer("camera", n); },
        addNull: function (d) { return __makeLayer("null", "Null"); },
        addSolid: function (color, n, w2, h2, pa2, d2) {
          if (Math.round(w2) !== w2 || Math.round(h2) !== h2 || w2 < 1 || h2 < 1) { throw new Error("bad solid size"); }
          var l = __makeLayer("solid", n); l.solidSize = [w2, h2]; return l;
        }
      };
      this.openInViewer = function () { this.opened = true; };
    }
    var AutoOrientType = { NO_AUTO_ORIENT: "none", CAMERA_OR_POINT_OF_INTEREST: "poi" };
    function File(path) { this.fullName = path; this.fsName = path; this.exists = true; this.parent = { fullName: "/mock/take" }; }
    File.openDialog = function () { return null; };
    var $ = { fileName: "/mock/take/script.jsx" };
    function ImportOptions(file) { this.file = file; }
    function MarkerValue(comment) { this.comment = comment; this.duration = 0; }
    function alert(message) { __alerts.push(String(message)); }
    function confirm() { return false; }
    var app = {
      undoOpen: 0,
      beginUndoGroup: function () { this.undoOpen += 1; },
      endUndoGroup: function () { this.undoOpen -= 1; },
      project: {
        items: {
          addFolder: function (name) { return { name: name }; },
          addComp: function (name, w, h, pa, dur, fps) { __comp = new __Comp(name, w, h, pa, dur, fps); return __comp; }
        },
        importFile: function (options) { return { name: "video", width: __videoSize[0], height: __videoSize[1], mainSource: {}, file: options.file }; }
      }
    };
    function __dump() {
      var out = { alerts: __alerts, undoOpen: app.undoOpen, comp: null, layers: [] };
      if (__comp) {
        out.comp = { name: __comp.name, width: __comp.width, height: __comp.height, duration: __comp.duration, frameRate: __comp.frameRate,
                     shutterAngle: __comp.shutterAngle, shutterPhase: __comp.shutterPhase, opened: __comp.opened, markers: __comp.markerProperty.keys };
      }
      for (var i = 0; i < __layers.length; i++) {
        var l = __layers[i];
        var props = {};
        var groups = ["ADBE Transform Group", "ADBE Camera Options Group"];
        for (var g = 0; g < groups.length; g++) {
          var group = l.children[groups[g]];
          if (!group) { continue; }
          for (var key in group.children) {
            var p = group.children[key];
            props[key] = { value: p.value, times: p.times, values: p.values };
          }
        }
        out.layers.push({ kind: l.kind, name: l.name, threeD: l.threeDLayer, guide: l.guideLayer, locked: l.locked,
                          autoOrient: l.autoOrient, movedToEnd: l.movedToEnd, props: props });
      }
      return JSON.stringify(out);
    }
    """
}
