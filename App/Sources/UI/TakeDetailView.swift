import AVKit
import SwiftUI
import UIKit

struct TakeDetailView: View {
    let take: TakeSummary
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: TakeLibrary
    @Environment(\.dismiss) private var dismiss
    @StateObject private var replay = TakeReplay()
    @State private var hero3D = false
    @State private var frameIndex = 0
    @State private var scrubbing = false
    @State private var status = "压缩包里有视频、AE 脚本、摄像机数据和跟踪点。在 AE 里选“文件 › 脚本 › 运行脚本文件”，打开其中的 .jsx。"
    @State private var statusOK = false
    @State private var files: [TakeStorage.FileEntry] = []
    @State private var busy = false
    @State private var shareItem: ShareItem?
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var timeObserver: Any?
    @State private var confirmDelete = false
    @State private var regenerateGeneration = 0

    private var directory: URL { TakeStorage.directory(for: take.name) }
    private var frameCount: Int { max(1, take.frameCount) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                title
                hero
                    .padding(.horizontal, 16)
                scrubber
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                sendButton
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                Text(status)
                    .font(.system(size: 13))
                    .foregroundColor(statusOK ? Theme.ink : Theme.ink2)
                    .lineSpacing(3)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .accessibilityIdentifier("exportStatus")
                facts
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                exportGroup
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                filesGroup
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Text("删除这条素材")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(Theme.danger)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.raised))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 24)
                .padding(.bottom, 34)
                .accessibilityIdentifier("deleteTake")
            }
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundColor(Theme.ink)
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
            replay.load(take)
            if player == nil {
                let p = AVPlayer(url: directory.appendingPathComponent(TakeStorage.videoFileName))
                player = p
                observe(p)
            }
            replay.viewer.setActive(hero3D)
        }
        .onDisappear {
            player?.pause()
            replay.viewer.setActive(false)
        }
        .onChange(of: store.settings.export) { _ in regenerate() }
        .onChange(of: frameIndex) { index in
            replay.show(frame: index)
            if scrubbing { seek(to: index) }
        }
    }

    // MARK: Sections

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(TakesLibraryView.dayTitle(take.createdAt) + " " + TakeRow.time(take.createdAt))
                .font(.system(size: 28, weight: .bold))
            Text(take.name)
                .font(Theme.hud(14, .medium))
                .foregroundColor(Theme.ink2)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var heroAspect: CGFloat {
        let a = CGFloat(take.videoWidth) / CGFloat(max(take.videoHeight, 1))
        return min(16.0 / 9.0, max(3.0 / 4.0, a))
    }

    private var hero: some View {
        ZStack(alignment: .topLeading) {
            Theme.raised
            if hero3D {
                Scene3DContainer(controller: replay.viewer)
                    .background(GeometryReader { g in
                        // The 3D view needs its height to keep marker labels at their size on screen.
                        Color.clear
                            .onAppear { replay.viewer.setLayout(viewSize: g.size, viewfinder: CGRect(origin: .zero, size: g.size)) }
                            .onChange(of: g.size) { s in replay.viewer.setLayout(viewSize: s, viewfinder: CGRect(origin: .zero, size: s)) }
                    })
                    .accessibilityIdentifier("hero3DView")
            } else if let player = player {
                // A plain player surface: the system VideoPlayer swallows taps meant for the controls drawn over it.
                PlayerSurface(player: player)
                Button {
                    togglePlay()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white)
                        .offset(x: isPlaying ? 0 : 2)
                        .frame(width: 54, height: 54)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                        .contentShape(Circle())
                        .opacity(isPlaying ? 0.55 : 1)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(isPlaying ? "暂停" : "播放")
                .accessibilityIdentifier("playVideo")
            }
            // Inside a ScrollView, controls under a glass effect do not get taps on iOS 26: plain backgrounds here.
            GlassSegments(items: [SegmentItem(value: false, title: "视频", id: "hero-video"),
                                  SegmentItem(value: true, title: "3D", id: "hero-3d")],
                          selection: Binding(get: { hero3D }, set: { setHero3D($0) }),
                          font: .system(size: 13.5, weight: .medium))
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                .padding(10)
                .zIndex(2)
            if hero3D {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.points).frame(width: 7, height: 7)
                    Text("跟踪点")
                    Text(replay.pointCount.formatted()).fontWeight(.semibold).foregroundColor(Theme.ink)
                }
                .font(Theme.hud(13, .medium))
                .foregroundColor(Theme.ink2)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.labelBackground))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("heroLegend")
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .allowsHitTesting(false)
            }
        }
        .aspectRatio(heroAspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: 560)
    }

    private var limitedHere: Bool {
        guard let ranges = take.limitedRanges else { return false }
        return ranges.contains { $0.count == 2 && frameIndex >= $0[0] && frameIndex < $0[1] }
    }

    private var scrubber: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let x = geo.size.width * CGFloat(frameIndex) / CGFloat(max(1, frameCount - 1))
                ZStack(alignment: .leading) {
                    TrackRibbon(runs: take.trackRuns, height: 12)
                        .frame(maxHeight: .infinity)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white)
                        .frame(width: 3, height: 24)
                        .shadow(color: .black.opacity(0.5), radius: 0.5)
                        .offset(x: x - 1.5)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    scrubbing = true
                    let t = min(1, max(0, value.location.x / max(1, geo.size.width)))
                    frameIndex = Int((t * CGFloat(frameCount - 1)).rounded())
                }.onEnded { _ in scrubbing = false })
            }
            .frame(height: 24)
            .accessibilityElement()
            .accessibilityLabel("跟踪条")
            .accessibilityValue("帧 \(frameIndex + 1) / \(take.frameCount)")
            .accessibilityIdentifier("scrubber")
            HStack {
                Text("帧 \(frameIndex + 1) / \(take.frameCount)" + (limitedHere ? "，跟踪受限" : ""))
                    .foregroundColor(limitedHere ? Theme.caution : Theme.ink2)
                Spacer()
                if take.limitedSegmentCount > 0 {
                    Text("\(take.limitedSegmentCount) 段跟踪受限").foregroundColor(Theme.caution)
                } else if take.limitedRanges != nil {
                    Text("跟踪全程稳定").foregroundColor(Theme.ink2)
                }
            }
            .font(Theme.hud(13, .medium))
        }
    }

    private var sendButton: some View {
        Button {
            shareZip()
        } label: {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .semibold))
                }
                Text(busy ? "正在打包…" : "发送到电脑").font(.system(size: 17, weight: .semibold))
            }
            .foregroundColor(.black)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Capsule().fill(Theme.ink))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityIdentifier("sendToComputer")
    }

    private var facts: some View {
        let items: [(String, String)] = [
            ("画面", "\(take.videoWidth)×\(take.videoHeight)"),
            ("帧率", "\(take.fps) fps"),
            ("时长", String(format: "%.1f 秒", take.duration)),
            ("编码", VideoCodecChoice.shortName(forStored: take.codec) + (take.hdr ? " HDR" : "")),
            ("跟踪正常", String(format: "%.0f%%", take.trackingNormalRatio * 100)),
            ("补帧", "\(take.duplicatedFrames)"),
            ("跟踪点", (take.pointCount ?? replay.pointCount).formatted()),
            ("标记", "\(take.nullCount)"),
            ("场景网格", take.hasMesh ? String(format: "%.1f m²", take.meshArea ?? 0) : "无")
        ]
        return VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                if row > 0 { Rectangle().fill(Theme.hair).frame(height: 1) }
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { column in
                        let item = items[row * 3 + column]
                        if column > 0 { Rectangle().fill(Theme.hair).frame(width: 1) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.0).font(.system(size: 12)).foregroundColor(Theme.ink2)
                            Text(item.1).font(Theme.hud(17)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.raised))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("facts")
    }

    private var exportGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AE 导出设置")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.ink2)
                .padding(.leading, 6)
            VStack(spacing: 0) {
                settingRow {
                    Text("1 米等于")
                    Spacer()
                    RowSegments(items: [SegmentItem(value: 10.0, title: "10 px", id: "ppm-10"),
                                        SegmentItem(value: 100.0, title: "100 px", id: "ppm-100"),
                                        SegmentItem(value: 1000.0, title: "1000 px", id: "ppm-1000")],
                                selection: store.settings.export.pixelsPerMeter) { store.settings.export.pixelsPerMeter = $0 }
                }
                hairline
                settingRow {
                    Text("摄像机旋转")
                    Spacer()
                    RowSegments(items: RotationExportMode.allCases.map { SegmentItem(value: $0, title: $0.shortTitle, id: "rot-\($0.rawValue)") },
                                selection: store.settings.export.rotationMode) { store.settings.export.rotationMode = $0 }
                }
                hairline
                settingRow {
                    Toggle("光心偏移校正", isOn: $store.settings.export.centerOffset).accessibilityIdentifier("toggle-centerOffset")
                }
                hairline
                settingRow {
                    Toggle("平面参考层", isOn: $store.settings.export.includePlanes).accessibilityIdentifier("toggle-planeLayers")
                }
                hairline
                settingRow {
                    Toggle("跟踪受限处加合成标记", isOn: $store.settings.export.markLimitedTracking).accessibilityIdentifier("toggle-limited")
                }
                hairline
                settingRow {
                    Toggle(isOn: $store.settings.export.includeSceneMesh) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("场景网格放进合成")
                            Text(take.hasMesh ? "作为参考层，需要 AE 2024 或更新版本" : "这条素材没有扫描场景网格")
                                .font(.system(size: 12))
                                .foregroundColor(Theme.ink2)
                        }
                    }
                    .accessibilityIdentifier("toggle-sceneMesh")
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.raised))
            .tint(Color(red: 0.204, green: 0.780, blue: 0.349))
            Text("改动后马上重新生成这条素材的 AE 脚本，以后录的素材也按这个设置。")
                .font(.system(size: 12.5))
                .foregroundColor(Theme.ink3)
                .padding(.horizontal, 6)
        }
    }

    private var filesGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("文件")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.ink2)
                .padding(.leading, 6)
            VStack(spacing: 0) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    if index > 0 { hairline }
                    HStack {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)).foregroundColor(Theme.ink2)
                    }
                    .font(Theme.hud(15, .medium))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.raised))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("fileList")
        }
    }

    private var hairline: some View {
        Rectangle().fill(Theme.hair).frame(height: 1)
    }

    private func settingRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) { content() }
            .font(.system(size: 15.5))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
    }

    // MARK: Actions

    private func setHero3D(_ on: Bool) {
        hero3D = on
        replay.viewer.setActive(on)
        if on {
            player?.pause()
            isPlaying = false
            replay.show(frame: frameIndex)
        }
    }

    private func observe(_ player: AVPlayer) {
        let fps = max(1, take.fps)
        let interval = CMTime(value: 1, timescale: CMTimeScale(min(30, fps)))
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let playing = player.rate != 0
            if playing != isPlaying { isPlaying = playing }
            guard !scrubbing, time.isNumeric else { return }
            let index = Int((time.seconds * Double(fps)).rounded(.down))
            let clamped = min(max(0, index), frameCount - 1)
            if clamped != frameIndex { frameIndex = clamped }
        }
    }

    private func togglePlay() {
        guard let player = player else { return }
        if player.rate != 0 {
            player.pause()
            isPlaying = false
            return
        }
        if let item = player.currentItem, item.duration.isNumeric,
           player.currentTime().seconds >= item.duration.seconds - 0.05 {
            player.seek(to: .zero)
        }
        player.play()
        isPlaying = true
    }

    private func seek(to index: Int) {
        guard let player = player else { return }
        player.pause()
        isPlaying = false
        let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(max(1, take.fps)))
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func refreshFiles() {
        files = TakeStorage.files(of: take.name)
    }

    /// Rewrites the AE script with the current export settings (the latest change wins).
    private func regenerate() {
        regenerateGeneration += 1
        let generation = regenerateGeneration
        let name = take.name
        let options = store.settings.export
        let folder = directory
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) {
            let result: Result<URL, Error> = Result {
                let info = try TakeStorage.loadInfo(in: folder)
                return try ExportPackager.writeScript(info: info, options: options, directory: folder)
            }
            DispatchQueue.main.async {
                guard generation == regenerateGeneration else { return }
                switch result {
                case .success(let url):
                    status = "已按新设置重新生成 \(url.lastPathComponent)。"
                    statusOK = true
                case .failure(let error):
                    status = "重新生成失败：\(error.localizedDescription)"
                    statusOK = false
                }
                refreshFiles()
                print("[CamTrackAE] export \(name): \(status)")
            }
        }
    }

    private func shareZip() {
        busy = true
        let name = take.name
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<URL, Error> = Result { try ExportPackager.makeZip(name: name) }
            let size = (try? result.get()).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let url):
                    status = "已打包 \(url.lastPathComponent)（\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))）。在分享面板里选 AirDrop、微信或“存储到文件”。"
                    statusOK = true
                    shareItem = ShareItem(url: url)
                case .failure(let error):
                    status = "打包失败：\(error.localizedDescription)"
                    statusOK = false
                }
            }
        }
    }
}

/// Shows an AVPlayer's picture without any system controls.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class SurfaceView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: SurfaceView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}
