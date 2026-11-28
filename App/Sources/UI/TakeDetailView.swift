import AVKit
import SwiftUI

struct TakeDetailView: View {
    let take: TakeSummary
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: TakeLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var status = "可以按下面的导出设置重新生成 AE 脚本"
    @State private var files: [TakeStorage.FileEntry] = []
    @State private var busy = false
    @State private var shareItem: ShareItem?
    @State private var player: AVPlayer?
    @State private var confirmDelete = false

    private var directory: URL { TakeStorage.directory(for: take.name) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                actionButtons
                Text(status)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .accessibilityIdentifier("exportStatus")
                if let player = player {
                    VideoPlayer(player: player)
                        .frame(height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                infoSection
                exportSection
                filesSection
                howToSection
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("删除这条素材", systemImage: "trash")
                }
                .accessibilityIdentifier("deleteTake")
            }
            .padding(16)
        }
        .navigationTitle(take.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .confirmationDialog("删除后无法恢复，确定删除这条素材吗？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                library.delete(take)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            refreshFiles()
            if player == nil {
                player = AVPlayer(url: directory.appendingPathComponent(TakeStorage.videoFileName))
            }
        }
        .onDisappear { player?.pause() }
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                exportScript()
            } label: {
                Label("生成 AE 脚本", systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("exportAE")

            Button {
                shareZip()
            } label: {
                Label("分享压缩包", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("shareZip")
        }
        .disabled(busy)
    }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("素材信息").font(.headline)
            infoRow("画面", "\(take.videoWidth)×\(take.videoHeight)（\(take.rotation.label)）")
            infoRow("帧率 / 时长", String(format: "%d fps · %.2f 秒 · %d 帧", take.fps, take.duration, take.frameCount))
            infoRow("编码", take.codec.uppercased() + (take.hdr ? " · HDR 10-bit" : "") + (take.hasAudio ? " · 有声音" : " · 无声音"))
            infoRow("跟踪正常", String(format: "%.0f%%", take.trackingNormalRatio * 100))
            infoRow("补帧", "\(take.duplicatedFrames)")
            infoRow("标记 / 平面", "\(take.nullCount) / \(take.planeCount)" + (take.hasMesh ? " · 有 LiDAR 网格" : ""))
            if take.isDemo {
                Text("这是程序生成的测试素材：在 AE 里运行脚本后，白色方块应与空对象 Null_xx 完全重合。")
                    .font(.footnote)
                    .foregroundColor(.orange)
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundColor(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("导出设置").font(.headline)
            Picker("单位比例", selection: $store.settings.export.pixelsPerMeter) {
                Text("1 米 = 100 px").tag(100.0)
                Text("1 米 = 1000 px").tag(1000.0)
                Text("1 米 = 10 px").tag(10.0)
            }
            .pickerStyle(.segmented)
            Picker("旋转写入方式", selection: $store.settings.export.rotationMode) {
                ForEach(RotationExportMode.allCases) { mode in
                    Text(mode.shortTitle).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Toggle("光心偏移校正（平移视频层对齐镜头主点）", isOn: $store.settings.export.centerOffset)
            Toggle("导出检测到的平面（参考层）", isOn: $store.settings.export.includePlanes)
            Toggle("在跟踪受限处添加合成标记", isOn: $store.settings.export.markLimitedTracking)
        }
        .font(.callout)
    }

    private var filesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("文件").font(.headline)
            ForEach(files) { file in
                HStack {
                    Text(file.name).font(.callout.monospaced())
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fileList")
    }

    private var howToSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("导入 After Effects").font(.headline)
            Text("1. 用“分享压缩包”发到电脑（微信 / QQ / 网盘 / 隔空投送），或在“文件”App、爱思助手的文件共享里拷出整个文件夹。")
            Text("2. 解压后保持文件在同一个文件夹里。")
            Text("3. AE 菜单：文件 › 脚本 › 运行脚本文件…，选择 \(TakeStorage.scriptFileName(for: take.name))。")
            Text("4. 生成的合成里有视频、逐帧摄像机、空对象和平面参考层，把 3D 元素放到空对象上即可。")
        }
        .font(.footnote)
        .foregroundColor(.secondary)
    }

    private func refreshFiles() {
        files = TakeStorage.files(of: take.name)
    }

    private func exportScript() {
        busy = true
        status = "正在生成…"
        let name = take.name
        let options = store.settings.export
        let folder = directory
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<URL, Error> = Result {
                let info = try TakeStorage.loadInfo(in: folder)
                return try ExportPackager.writeScript(info: info, options: options, directory: folder)
            }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let url):
                    status = "已生成 AE 脚本：\(url.lastPathComponent)"
                case .failure(let error):
                    status = "生成失败：\(error.localizedDescription)"
                }
                refreshFiles()
                print("[CamTrackAE] export \(name): \(status)")
            }
        }
    }

    private func shareZip() {
        busy = true
        status = "正在打包…"
        let name = take.name
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<URL, Error> = Result { try ExportPackager.makeZip(name: name) }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let url):
                    status = "已打包：\(url.lastPathComponent)"
                    shareItem = ShareItem(url: url)
                case .failure(let error):
                    status = "打包失败：\(error.localizedDescription)"
                }
            }
        }
    }
}
