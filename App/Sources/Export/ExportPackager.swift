import Foundation

enum ExportPackager {
    /// Writes <take>_AE.jsx into the take folder.
    @discardableResult
    static func writeScript(info: TakeInfo, options: AEExportOptions, directory: URL) throws -> URL {
        let text = AEScriptBuilder.script(info: info, options: options)
        let url = directory.appendingPathComponent(TakeStorage.scriptFileName(for: info.name))
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    static func writeReadme(info: TakeInfo, options: AEExportOptions, directory: URL) throws {
        // UTF-8 with BOM so Windows Notepad shows the Chinese text correctly.
        let text = "\u{FEFF}" + readme(for: info, options: options)
        try Data(text.utf8).write(to: directory.appendingPathComponent(TakeStorage.readmeFileName), options: .atomic)
    }

    static func readme(for info: TakeInfo, options: AEExportOptions) -> String {
        let script = TakeStorage.scriptFileName(for: info.name)
        let percent = Int((info.trackingNormalRatio * 100).rounded())
        var lines: [String] = []
        lines.append("CamTrack 拍摄素材：\(info.name)\(info.isDemo ? "（测试素材）" : "")")
        lines.append(String(repeating: "=", count: 48))
        lines.append("视频：\(info.videoFile)  \(info.videoWidth)×\(info.videoHeight)  \(info.fps) fps  \(info.frameCount) 帧（\(String(format: "%.2f", info.duration)) 秒）  \(info.codec.uppercased())\(info.hdr ? " HDR" : "")")
        lines.append("方向：\(info.rotation.label)    跟踪正常的帧：\(percent)%    补帧：\(info.duplicatedFrames)")
        lines.append("设备：\(info.device)  \(info.systemVersion)    App：\(info.appVersion)")
        lines.append("")
        lines.append("文件说明")
        lines.append("- \(info.videoFile)：录制的视频，恒定帧率，每一帧都对应 camera.json 里的一组摄像机数据。")
        lines.append("- \(script)：After Effects 导入脚本。")
        lines.append("- camera.json：逐帧摄像机数据。ARKit 世界坐标（米，+Y 向上）；m = 4×4 列主序“相机到世界”矩阵，")
        lines.append("  k = 内参 fx fy cx cy（像素，对应传感器原始方向 \(info.sensorWidth)×\(info.sensorHeight) 的画面），")
        lines.append("  displayRotation = 视频相对传感器画面顺时针旋转的角度。")
        if let mesh = info.meshFile {
            lines.append("- \(mesh)：扫描的场景网格（OBJ），坐标与 camera.json 相同，可在 Blender / C4D 里用作遮挡或投影几何；")
            lines.append("  AE 2024 及以后版本运行脚本时会把它作为参考层 SceneMesh 放进合成（可在 App 的导出设置里关掉）。")
        }
        if let points = info.pointsFile {
            lines.append("- \(points)：ARKit 跟踪点（PLY 点云，\(info.pointCount ?? 0) 个点），坐标与 camera.json 相同。")
        }
        lines.append("- thumb.jpg：缩略图；summary.json：素材概要。")
        lines.append("")
        lines.append("导入 After Effects")
        lines.append("1. 把整个文件夹复制到电脑上，保持这些文件在同一个文件夹里。")
        lines.append("2. 在 After Effects 里选择 文件 › 脚本 › 运行脚本文件…（File › Scripts › Run Script File…），选中 \(script)。")
        lines.append("3. 脚本会新建同名合成：最底层是视频 Plate，上面是逐帧打了关键帧的“CamTrack Camera”，")
        lines.append("   还有拍摄时放置的空对象 Null_xx 和检测到的平面（参考层，不参与渲染）。")
        lines.append("4. 把 3D 图层、文字、粒子或 Element 3D 等放到空对象的位置（或设为它的子级），就会贴在实拍画面上。")
        lines.append("")
        lines.append("提示")
        lines.append("- 单位比例：1 米 = \(String(format: "%g", options.pixelsPerMeter)) 像素。")
        lines.append("- 合成的快门角度已按拍摄时的曝光时间设置；给 3D 图层打开运动模糊即可和实拍一致。")
        lines.append("- 找不到视频时脚本会请你手动选择 \(info.videoFile)。")
        lines.append("- 在 App 的素材详情页可以改导出设置（比例、旋转写法、光心校正等）后重新生成脚本。")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Zips the take folder (NSFileCoordinator .forUploading) into the temporary directory.
    static func makeZip(name: String) throws -> URL {
        let directory = TakeStorage.directory(for: name)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).zip")
        try? FileManager.default.removeItem(at: destination)
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: [.forUploading], error: &coordinatorError) { zipURL in
            do {
                try FileManager.default.copyItem(at: zipURL, to: destination)
            } catch {
                copyError = error
            }
        }
        if let error = coordinatorError { throw error }
        if let error = copyError { throw error }
        return destination
    }
}
