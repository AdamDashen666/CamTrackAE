import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: TakeLibrary
    @ObservedObject var capture: ARCaptureController
    @Environment(\.dismiss) private var dismiss
    @State private var demoStatus = ""
    @State private var demoBusy = false
    @State private var formats: [VideoFormatOption] = []

    private var selectedFormat: VideoFormatOption? {
        if let key = store.settings.formatKey, let hit = formats.first(where: { $0.key == key }) { return hit }
        return formats.first(where: { !$0.ultraWide }) ?? formats.first
    }

    private var formatBinding: Binding<String> {
        Binding(get: { selectedFormat?.key ?? "" },
                set: { store.settings.formatKey = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                videoSection
                cameraSection
                trackingSection
                exportSection
                toolsSection
                aboutSection
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { formats = VideoFormatCatalog.options() }
        }
    }

    private var videoSection: some View {
        Section {
            if formats.isEmpty {
                Text("当前设备没有可用的 ARKit 视频格式")
                    .foregroundColor(.secondary)
            } else {
                Picker("分辨率 / 帧率", selection: formatBinding) {
                    ForEach(formats) { option in
                        Text(option.title).tag(option.key)
                    }
                }
            }
            Picker("录制帧率", selection: $store.settings.fpsOverride) {
                Text("跟随格式（\(selectedFormat?.fps ?? 30) fps）").tag(0)
                ForEach(CaptureSettings.fpsChoices.filter { $0 <= (selectedFormat?.fps ?? 60) }, id: \.self) { fps in
                    Text("\(fps) fps").tag(fps)
                }
            }
            Picker("编码", selection: $store.settings.codec) {
                ForEach(VideoCodecChoice.allCases) { codec in
                    Text(codec.title).tag(codec)
                }
            }
            Picker("画质（码率）", selection: $store.settings.quality) {
                ForEach(QualityChoice.allCases) { quality in
                    Text(quality.title).tag(quality)
                }
            }
            Toggle("HDR 10-bit（HLG）", isOn: $store.settings.hdr)
                .disabled(!(selectedFormat?.hdrSupported ?? false))
            Toggle("录制声音", isOn: $store.settings.audio)
        } header: {
            Text("视频")
        } footer: {
            Text("ARKit 跟踪时 4K 最高 30 fps；60 fps 需要选 1920×1440 或 1920×1080 等格式。24 / 25 / 48 / 50 fps 通过锁定相机帧时长实现，开拍前看一下拍摄页的“实测 fps”。")
        }
    }

    private var cameraSection: some View {
        Section {
            Toggle("录制时锁定曝光", isOn: $store.settings.lockExposure)
            Toggle("录制时锁定白平衡", isOn: $store.settings.lockWhiteBalance)
            Toggle("录制时锁定对焦", isOn: $store.settings.lockFocus)
            Picker("快门速度", selection: $store.settings.shutter) {
                Text("自动").tag(0)
                ForEach(CaptureSettings.shutterChoices, id: \.self) { value in
                    Text("1/\(value) 秒").tag(value)
                }
            }
        } header: {
            Text("相机")
        } footer: {
            Text("锁定曝光、白平衡和对焦可以避免画面闪烁和焦距漂移，做特效时推荐打开。快门越快，运动模糊越少、跟踪越稳。")
        }
    }

    private var trackingSection: some View {
        Section {
            Toggle("检测平面（导出为参考层）", isOn: $store.settings.planeDetection)
            Toggle("LiDAR 场景网格（导出 OBJ）", isOn: $store.settings.sceneMesh)
                .disabled(!capture.hasLiDAR)
        } header: {
            Text("跟踪")
        } footer: {
            Text(capture.hasLiDAR
                 ? "在拍摄画面上点一下，会在点到的表面放一个标记，导出后就是 AE 里的空对象。场景网格会增加耗电和发热。"
                 : "在拍摄画面上点一下，会在点到的表面放一个标记，导出后就是 AE 里的空对象。这台设备没有 LiDAR，不能录场景网格。")
        }
    }

    private var exportSection: some View {
        Section {
            Picker("单位比例", selection: $store.settings.export.pixelsPerMeter) {
                Text("1 米 = 100 像素").tag(100.0)
                Text("1 米 = 1000 像素").tag(1000.0)
                Text("1 米 = 10 像素").tag(10.0)
            }
            Picker("旋转写入方式", selection: $store.settings.export.rotationMode) {
                ForEach(RotationExportMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Toggle("光心偏移校正", isOn: $store.settings.export.centerOffset)
            Toggle("导出平面参考层", isOn: $store.settings.export.includePlanes)
            Toggle("跟踪受限处添加合成标记", isOn: $store.settings.export.markLimitedTracking)
        } header: {
            Text("After Effects 导出")
        } footer: {
            Text("录制结束会自动生成 AE 脚本；在素材详情页改了这些设置后可以重新生成。Orientation 写法在 AE 里按最短路径插值，适合运动模糊；X/Y/Z 旋转写法方便在图表编辑器里手动修改。")
        }
    }

    private var toolsSection: some View {
        Section {
            Button {
                makeDemo()
            } label: {
                Label(demoBusy ? "正在生成…" : "生成测试素材（横屏 + 竖屏）", systemImage: "testtube.2")
            }
            .disabled(demoBusy)
            .accessibilityIdentifier("makeDemo")
            if !demoStatus.isEmpty {
                Text(demoStatus)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .accessibilityIdentifier("demoStatus")
            }
        } header: {
            Text("工具")
        } footer: {
            Text("测试素材的画面和摄像机路径由程序生成：在 AE 里运行它的脚本后，白色方块应与空对象完全重合，用来检查整个导入流程。")
        }
    }

    private var aboutSection: some View {
        Section {
            HStack {
                Text("版本")
                Spacer()
                Text(DeviceInfo.appVersion).foregroundColor(.secondary)
            }
            Text("坐标：camera.json 使用 ARKit 世界坐标（米，+Y 向上，重力对齐，原点是本次 AR 会话开始时手机的位置）；AE 脚本把它换成 AE 坐标（像素，+Y 向下，原点在合成中心）。")
                .font(.footnote)
                .foregroundColor(.secondary)
        } header: {
            Text("关于")
        }
    }

    private func makeDemo() {
        demoBusy = true
        demoStatus = ""
        let options = store.settings.export
        Task {
            var names: [String] = []
            var failure: String?
            for rotation in [DisplayRotation.r0, .r90] {
                do {
                    names.append(try await DemoTakeGenerator.generate(rotation: rotation, options: options).name)
                } catch {
                    failure = error.localizedDescription
                }
            }
            let message = failure.map { "生成失败：\($0)" } ?? "已生成：" + names.joined(separator: "、")
            await MainActor.run {
                demoStatus = message
                demoBusy = false
                library.reload()
            }
        }
    }
}
