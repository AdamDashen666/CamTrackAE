import SwiftUI
import UIKit

struct TakesLibraryView: View {
    @EnvironmentObject private var library: TakeLibrary
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.dismiss) private var dismiss
    @State private var demoBusy = false
    @State private var showAbout = false
    @State private var note: String?

    private struct DaySection: Identifiable {
        let title: String
        var takes: [TakeSummary]
        var id: String { title }
    }

    private var sections: [DaySection] {
        var list: [DaySection] = []
        for take in library.takes {
            let title = Self.dayTitle(take.createdAt)
            if let index = list.firstIndex(where: { $0.title == title }) {
                list[index].takes.append(take)
            } else {
                list.append(DaySection(title: title, takes: [take]))
            }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            List {
                storageHeader
                    .listRowBackground(Color.black)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
                if let note = note {
                    Text(note)
                        .font(.footnote)
                        .foregroundColor(Theme.ink2)
                        .listRowBackground(Color.black)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("demoStatus")
                }
                if library.takes.isEmpty {
                    emptyState
                        .listRowBackground(Color.black)
                        .listRowSeparator(.hidden)
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.takes) { take in
                            NavigationLink(value: take) {
                                TakeRow(take: take)
                            }
                            .listRowBackground(Color.black)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 12))
                            .accessibilityIdentifier("takeRow-\(take.name)")
                        }
                        .onDelete { offsets in
                            let doomed = offsets.map { section.takes[$0] }
                            doomed.forEach { library.delete($0) }
                        }
                    } header: {
                        Text(section.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(Theme.ink2)
                            .textCase(nil)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("素材")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: TakeSummary.self) { take in
                TakeDetailView(take: take)
                    .environmentObject(store)
                    .environmentObject(library)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.backward").font(.system(size: 17, weight: .semibold))
                            Text("拍摄")
                        }
                    }
                    .accessibilityIdentifier("closeLibrary")
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            makeDemo()
                        } label: {
                            Label(demoBusy ? "正在生成…" : "生成测试素材", systemImage: "testtube.2")
                        }
                        .disabled(demoBusy)
                        .accessibilityIdentifier("makeDemo")
                        Button {
                            showAbout = true
                        } label: {
                            Label("关于 CamTrack \(DeviceInfo.appVersion)", systemImage: "info.circle")
                        }
                        .accessibilityIdentifier("about")
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel("更多")
                    .accessibilityIdentifier("libraryMore")
                }
            }
            .sheet(isPresented: $showAbout) {
                AboutView()
            }
            .onAppear { library.reload() }
        }
        .preferredColorScheme(.dark)
    }

    private var storageHeader: some View {
        let free = TakeStorage.availableBytes()
        let total = TakeStorage.totalBytes()
        let option = VideoFormatCatalog.option(for: store.settings.formatKey)
        let fps = CaptureSettings.effectiveFPS(override: store.settings.fpsOverride, native: option?.fps ?? 30)
        let rate = CaptureSettings.estimatedBytesPerSecond(width: option?.width ?? 3840, height: option?.height ?? 2160, fps: fps,
                                                           codec: store.settings.codec, quality: store.settings.quality,
                                                           audio: store.settings.audio)
        let text: String
        if let free = free {
            text = "可用 \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))，按现在的设置约可录 \(CaptureSettings.durationText(seconds: Double(free) / rate))"
        } else {
            text = "素材也在“文件”App →“我的 iPhone”→ CamTrack 里"
        }
        let used: Double = {
            guard let free = free, let total = total, total > 0 else { return 0 }
            return min(1, max(0, 1 - Double(free) / Double(total)))
        }()
        return VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: 13.5)).foregroundColor(Theme.ink2)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.raised2)
                    Capsule().fill(Theme.ink2).frame(width: geo.size.width * used)
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("storage")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundColor(Theme.ink3)
            Text("还没有拍摄素材").font(.headline)
            Text("在拍摄页按红色按钮开始录制。素材也会出现在“文件”App →“我的 iPhone”→ CamTrack 里。")
                .font(.footnote)
                .foregroundColor(Theme.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("emptyLibrary")
    }

    static func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? "M月d日" : "yyyy年M月d日"
        return formatter.string(from: date)
    }

    private func makeDemo() {
        demoBusy = true
        note = "正在生成测试素材…"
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
                note = message
                demoBusy = false
                library.reload()
            }
        }
    }
}

struct TakeRow: View {
    let take: TakeSummary

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(url: TakeStorage.directory(for: take.name).appendingPathComponent(TakeStorage.thumbFileName))
                .overlay(alignment: .bottomTrailing) {
                    Text(Self.duration(take.duration))
                        .font(Theme.hud(12))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.6)))
                        .padding(5)
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.time(take.createdAt)).font(.system(size: 16, weight: .semibold))
                    if take.isDemo {
                        Text("测试素材，用于检查 AE 导入").font(.system(size: 12, weight: .medium)).foregroundColor(Theme.ink2).lineLimit(1)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(Array(specs.enumerated()), id: \.offset) { index, spec in
                        if index > 0 { Rectangle().fill(Theme.hair).frame(width: 1, height: 12) }
                        Text(spec)
                    }
                }
                .font(Theme.hud(14, .medium))
                .foregroundColor(Theme.ink2)
                .lineLimit(1)
                HStack(spacing: 8) {
                    TrackRibbon(runs: take.trackRuns, height: 5)
                    Text(String(format: "%.0f%%", take.trackingNormalRatio * 100))
                        .font(Theme.hud(13, .medium))
                        .foregroundColor(take.trackingNormalRatio < 0.95 ? Theme.caution : Theme.ink2)
                }
            }
        }
        .foregroundColor(Theme.ink)
    }

    private var specs: [String] {
        var list: [String] = []
        if take.rotation.swapsAxes { list.append("竖屏") }
        list.append(take.formatLabel)
        list.append("\(take.fps) fps")
        list.append(VideoCodecChoice.shortName(forStored: take.codec) + (take.hdr ? " HDR" : ""))
        return Array(list.prefix(3))
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct ThumbnailView: View {
    let url: URL
    var width: CGFloat = 124
    var height: CGFloat = 70

    var body: some View {
        Group {
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Theme.raised
                    Image(systemName: "video").foregroundColor(Theme.ink3)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Version, coordinate conventions and how to bring a take into After Effects.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(DeviceInfo.appVersion).foregroundColor(.secondary)
                    }
                }
                Section("导入 After Effects") {
                    Text("1. 在素材详情页点“发送到电脑”（AirDrop、微信、网盘都可以），或在“文件”App、爱思助手的文件共享里拷出整个文件夹。")
                    Text("2. 解压后保持文件在同一个文件夹里。")
                    Text("3. AE 菜单：文件 › 脚本 › 运行脚本文件…，选择 Take_xxx_AE.jsx。")
                    Text("4. 生成的合成里有视频、逐帧摄像机、空对象 Null_xx 和平面参考层；把 3D 元素放到空对象上即可。")
                }
                .font(.footnote)
                Section("坐标") {
                    Text("camera.json、points.ply 和 scene_mesh.obj 使用 ARKit 世界坐标：米，+Y 向上，重力对齐，原点是这次打开相机时手机的位置。AE 脚本把它换成 AE 坐标（像素，+Y 向下，原点在合成中心）。")
                        .font(.footnote)
                }
                Section("跟踪") {
                    Text("录制时锁定曝光、白平衡和对焦可以避免闪烁和焦距漂移；快门越快，运动模糊越少、跟踪越稳。先在 3D 视图里扫描场景，之后录的素材都带着场景网格。")
                        .font(.footnote)
                }
            }
            .navigationTitle("关于 CamTrack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
