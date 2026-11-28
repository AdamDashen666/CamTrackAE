import Foundation
import simd

/// Writes an After Effects ExtendScript (ES3) that rebuilds a take: composition, plate, keyed camera,
/// nulls, guide planes and markers. The file is pure ASCII (non-ASCII text is \u-escaped), and every
/// property is addressed by match name, so it runs in any After Effects language version.
enum AEScriptBuilder {
    static func script(info: TakeInfo, options: AEExportOptions, generatedAt: Date = Date()) -> String {
        script(track: AETrack.build(from: info, options: options), info: info, options: options, generatedAt: generatedAt)
    }

    static func script(track: AETrack, info: TakeInfo, options: AEExportOptions, generatedAt: Date) -> String {
        var s = ""
        s.reserveCapacity(8192 + track.frameCount * 120)
        let stamp = ISO8601DateFormatter().string(from: generatedAt)

        s += "// ===== CamTrack -> After Effects camera import =====\n"
        s += "// Take: \(ascii(info.name))\n"
        s += "// \(track.compWidth)x\(track.compHeight) @ \(track.fps) fps, \(track.frameCount) frames, image rotated \(info.displayRotation) deg\n"
        s += "// Generated \(stamp) by CamTrack \(ascii(info.appVersion)); 1 meter = \(num(options.pixelsPerMeter, 3)) px\n"
        s += "// Usage: keep this file in the same folder as \(ascii(info.videoFile)), then in After Effects choose\n"
        s += "//        File > Scripts > Run Script File... and pick this file.\n"
        s += "(function () {\n"
        s += "var TAKE = {name: \(js(info.name)), video: \(js(info.videoFile)), width: \(track.compWidth), height: \(track.compHeight), fps: \(track.fps), frames: \(track.frameCount), duration: \(num(track.duration, 6))};\n"
        s += "var ORIENTATION_MODE = \(options.rotationMode == .orientation ? "true" : "false");\n"
        s += "var PLATE_POSITION = [\(num(track.platePosition.x, 4)), \(num(track.platePosition.y, 4))];\n"
        s += "var SHUTTER_ANGLE = \(track.shutterAngle.map { String($0) } ?? "null");\n"
        s += "var MSG = {\n"
        s += "  undo: \(js("CamTrack 导入 \(info.name)")),\n"
        s += "  locate: \(js("找不到视频文件 \(info.videoFile)（应与本脚本放在同一文件夹）。要手动选择视频文件吗？")),\n"
        s += "  pick: \(js("选择 CamTrack 录制的视频文件")),\n"
        s += "  noVideo: \(js("没有导入视频：摄像机和空对象已创建，可以稍后把视频拖进合成并放到最底层。")),\n"
        s += "  sizeMismatch: \(js("注意：视频尺寸和合成尺寸不一致，摄像机可能对不上：")),\n"
        s += "  limited: \(js("跟踪受限")),\n"
        s += "  mesh: \(js("场景网格（3D 模型图层）需要 After Effects 2024 或更新版本，这次没有导入。")),\n"
        s += "  error: \(js("CamTrack 导入出错："))\n"
        s += "};\n"

        s += "var CAM_POS = [\n"
        appendRows(&s, track.positions.map { [$0.x, $0.y, $0.z] }, digits: 4)
        s += "];\n"
        s += "var CAM_ROT = [\n"
        appendRows(&s, track.rotations.map { [$0.x, $0.y, $0.z] }, digits: 5)
        s += "];\n"
        s += "var CAM_ZOOM = ["
        s += track.zooms.map { num($0, 4) }.joined(separator: ",")
        s += "];\n"

        s += "var NULLS = [\n"
        s += track.nulls.map { n in
            "{name: \(js(n.name)), p: \(vector(n.position, 4)), r: \(vector(n.orientation, 4))}"
        }.joined(separator: ",\n")
        s += "\n];\n"

        s += "var PLANES = [\n"
        s += track.planes.map { p in
            let color = p.vertical ? "[1, 0.55, 0.15]" : "[0.15, 0.7, 1]"
            return "{name: \(js(p.name)), p: \(vector(p.position, 4)), r: \(vector(p.orientation, 4)), w: \(p.width), h: \(p.height), c: \(color)}"
        }.joined(separator: ",\n")
        s += "\n];\n"

        if options.includeSceneMesh, let mesh = info.meshFile {
            // The OBJ is in ARKit meters: flip Y/Z (Orientation 180, 0, 0), scale meters to pixels, origin at the comp center.
            let scale = (options.pixelsPerMeter > 0 ? options.pixelsPerMeter : 100) * 100
            s += "var MESH = {file: \(js(mesh)), scale: \(num(scale, 3)), position: [\(num(Double(track.compWidth) / 2, 3)), \(num(Double(track.compHeight) / 2, 3)), 0]};\n"
        } else {
            s += "var MESH = null;\n"
        }
        s += "var MARKERS = ["
        s += track.markers.map { "[\(num($0.time, 6)), \(num($0.duration, 6))]" }.joined(separator: ", ")
        s += "];\n"

        s += body
        s += "})();\n"
        return s
    }

    private static func appendRows(_ s: inout String, _ rows: [[Double]], digits: Int) {
        for (index, row) in rows.enumerated() {
            s += "["
            s += row.map { num($0, digits) }.joined(separator: ",")
            s += index == rows.count - 1 ? "]\n" : "],\n"
        }
    }

    private static func vector(_ v: SIMD3<Double>, _ digits: Int) -> String {
        "[\(num(v.x, digits)), \(num(v.y, digits)), \(num(v.z, digits))]"
    }

    /// Fixed-point number without "-0.000".
    static func num(_ value: Double, _ digits: Int) -> String {
        var v = value.isFinite ? value : 0
        if abs(v) < 0.5 * pow(10, Double(-digits)) { v = 0 }
        return String(format: "%.\(digits)f", v)
    }

    /// A double-quoted JavaScript string literal containing only ASCII.
    static func js(_ text: String) -> String {
        var out = "\""
        for unit in text.utf16 {
            switch unit {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x20...0x7E: out.unicodeScalars.append(Unicode.Scalar(UInt8(unit)))
            default: out += String(format: "\\u%04x", unit)
            }
        }
        out += "\""
        return out
    }

    /// Comment-safe ASCII text.
    static func ascii(_ text: String) -> String {
        String(text.unicodeScalars.map { $0.isASCII && $0.value >= 0x20 ? Character($0) : "?" })
    }

    private static let body = """
    function tr(layer) { return layer.property("ADBE Transform Group"); }
    function column(rows, index) {
      var out = [];
      for (var i = 0; i < rows.length; i++) { out.push(rows[i][index]); }
      return out;
    }
    function findVideo() {
      var folder = null;
      try { folder = (new File($.fileName)).parent; } catch (e0) { folder = null; }
      if (folder) {
        var f = new File(folder.fullName + "/" + TAKE.video);
        if (f.exists) { return f; }
      }
      if (confirm(MSG.locate)) {
        var picked = File.openDialog(MSG.pick);
        if (picked) { return picked; }
      }
      return null;
    }
    var CAM_TIMES = [];
    for (var ti = 0; ti < CAM_POS.length; ti++) { CAM_TIMES.push(ti / TAKE.fps); }

    app.beginUndoGroup(MSG.undo);
    try {
      var folderItem = app.project.items.addFolder(TAKE.name);
      var comp = app.project.items.addComp(TAKE.name, TAKE.width, TAKE.height, 1.0, TAKE.duration, TAKE.fps);
      comp.parentFolder = folderItem;
      if (SHUTTER_ANGLE !== null) {
        comp.shutterAngle = SHUTTER_ANGLE;
        comp.shutterPhase = -Math.round(SHUTTER_ANGLE / 2);
      }

      var plate = null;
      var videoFile = findVideo();
      if (videoFile) {
        var footage = app.project.importFile(new ImportOptions(videoFile));
        footage.parentFolder = folderItem;
        try { footage.mainSource.conformFrameRate = TAKE.fps; } catch (e1) {}
        plate = comp.layers.add(footage);
        plate.name = "Plate";
        tr(plate).property("ADBE Position").setValue(PLATE_POSITION);
        if (footage.width !== TAKE.width || footage.height !== TAKE.height) {
          alert(MSG.sizeMismatch + " " + footage.width + "x" + footage.height);
        }
      } else {
        alert(MSG.noVideo);
      }

      var cam = comp.layers.addCamera("CamTrack Camera", [TAKE.width / 2, TAKE.height / 2]);
      cam.autoOrient = AutoOrientType.NO_AUTO_ORIENT;
      tr(cam).property("ADBE Position").setValuesAtTimes(CAM_TIMES, CAM_POS);
      if (ORIENTATION_MODE) {
        tr(cam).property("ADBE Orientation").setValuesAtTimes(CAM_TIMES, CAM_ROT);
      } else {
        tr(cam).property("ADBE Rotate X").setValuesAtTimes(CAM_TIMES, column(CAM_ROT, 0));
        tr(cam).property("ADBE Rotate Y").setValuesAtTimes(CAM_TIMES, column(CAM_ROT, 1));
        tr(cam).property("ADBE Rotate Z").setValuesAtTimes(CAM_TIMES, column(CAM_ROT, 2));
      }
      cam.property("ADBE Camera Options Group").property("ADBE Camera Zoom").setValuesAtTimes(CAM_TIMES, CAM_ZOOM);
      cam.locked = true;

      for (var n = 0; n < NULLS.length; n++) {
        var nl = comp.layers.addNull(TAKE.duration);
        nl.name = NULLS[n].name;
        try { nl.source.name = TAKE.name + " " + NULLS[n].name; } catch (e2) {}
        nl.threeDLayer = true;
        tr(nl).property("ADBE Position").setValue(NULLS[n].p);
        tr(nl).property("ADBE Orientation").setValue(NULLS[n].r);
        tr(nl).property("ADBE Scale").setValue([10, 10, 10]);
      }

      for (var k = 0; k < PLANES.length; k++) {
        var pl = PLANES[k];
        var solid = comp.layers.addSolid(pl.c, pl.name, pl.w, pl.h, 1.0, TAKE.duration);
        solid.threeDLayer = true;
        solid.guideLayer = true;
        tr(solid).property("ADBE Position").setValue(pl.p);
        tr(solid).property("ADBE Orientation").setValue(pl.r);
        tr(solid).property("ADBE Opacity").setValue(35);
      }

      if (MESH) {
        var meshFile = null;
        try { meshFile = new File((new File($.fileName)).parent.fullName + "/" + MESH.file); } catch (e4) { meshFile = null; }
        if (meshFile && meshFile.exists) {
          try {
            var meshItem = app.project.importFile(new ImportOptions(meshFile));
            meshItem.parentFolder = folderItem;
            var meshLayer = comp.layers.add(meshItem);
            meshLayer.name = "SceneMesh";
            try { meshLayer.threeDLayer = true; } catch (e5) {}
            meshLayer.guideLayer = true;
            tr(meshLayer).property("ADBE Position").setValue(MESH.position);
            tr(meshLayer).property("ADBE Orientation").setValue([180, 0, 0]);
            tr(meshLayer).property("ADBE Scale").setValue([MESH.scale, MESH.scale, MESH.scale]);
          } catch (e6) {
            alert(MSG.mesh);
          }
        }
      }

      for (var m = 0; m < MARKERS.length; m++) {
        try {
          var mv = new MarkerValue(MSG.limited);
          mv.duration = MARKERS[m][1];
          comp.markerProperty.setValueAtTime(MARKERS[m][0], mv);
        } catch (e3) {}
      }

      if (plate) { plate.moveToEnd(); }
      comp.openInViewer();
    } catch (err) {
      alert(MSG.error + err.toString() + (err.line ? " (line " + err.line + ")" : ""));
    }
    app.endUndoGroup();

    """
}
