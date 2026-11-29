import SwiftUI

/// "拍摄设置": resolution tiles, frame rate and codec chips, bitrate, HDR, sound, planes and feature points.
struct CaptureSettingsPanel: View {
    @Binding var settings: CaptureSettings
    let close: () -> Void

    private var groups: [VideoFormatCatalog.ResolutionGroup] { VideoFormatCatalog.resolutionGroups() }
    private var current: VideoFormatOption? { VideoFormatCatalog.option(for: settings.formatKey) }
    private var currentGroup: VideoFormatCatalog.ResolutionGroup? {
        guard let current = current else { return groups.first }
        return groups.first { $0.id == current.resolutionKey } ?? groups.first
    }
    private var effectiveFPS: Int {
        CaptureSettings.effectiveFPS(override: settings.fpsOverride, native: current?.fps ?? 30)
    }
    private var hdrAvailable: Bool { current?.hdrSupported ?? false }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("拍摄设置").font(.system(size: 18, weight: .semibold))
                    Spacer()
                    Button(action: close) {
                        Text("完成")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Color.white.opacity(0.13)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("panelDone")
                }
                if groups.isEmpty {
                    Text("当前设备没有可用的 ARKit 视频格式").font(.footnote).foregroundColor(Theme.ink2)
                } else {
                    VStack(spacing: 8) {
                        ForEach(groups) { group in tile(group) }
                    }
                }
                heading("帧率")
                chips(CaptureSettings.fpsChoices.map { fps in
                    Chip(title: "\(fps)", id: "fps-\(fps)", selected: fps == effectiveFPS,
                         enabled: fps <= (currentGroup?.maxFPS ?? 30)) { selectFPS(fps) }
                })
                heading("编码")
                chips(VideoCodecChoice.allCases.map { codec in
                    Chip(title: codec.shortName, id: "codec-\(codec.rawValue)", selected: codec == settings.codec,
                         enabled: !(settings.hdr && hdrAvailable && codec == .h264)) { settings.codec = codec }
                })
                VStack(spacing: 0) {
                    row {
                        Text("码率")
                        Spacer()
                        RowSegments(items: QualityChoice.allCases.map { SegmentItem(value: $0, title: $0.title, id: "quality-\($0.rawValue)") },
                                    selection: settings.quality) { settings.quality = $0 }
                    }
                    separator
                    row {
                        Toggle(isOn: Binding(get: { settings.hdr && hdrAvailable }, set: { on in
                            settings.hdr = on
                            if on && settings.codec == .h264 { settings.codec = .hevc }
                        })) {
                            labeled("HDR 视频", hdrAvailable ? "10 位，只能用 HEVC" : "这个画面格式不支持 HDR")
                        }
                        .disabled(!hdrAvailable)
                        .accessibilityIdentifier("toggle-hdr")
                    }
                    separator
                    row {
                        Toggle("录制声音", isOn: $settings.audio).accessibilityIdentifier("toggle-audio")
                    }
                    separator
                    row {
                        Toggle(isOn: $settings.planeDetection) {
                            labeled("检测平面", "画面里显示地面、桌面网格，导出为 AE 参考层")
                        }
                        .accessibilityIdentifier("toggle-planes")
                    }
                    separator
                    row {
                        Toggle(isOn: $settings.showFeaturePoints) {
                            labeled("画面上显示跟踪点", "绿色小点，3D 视图里总是显示")
                        }
                        .accessibilityIdentifier("toggle-features")
                    }
                }
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
                Text("ARKit 跟踪时 4K 最高 30 fps，要 60 fps 请选 1440p 或 1080p。24、25、48、50 fps 从 30 或 60 fps 的画面里按时间取最近的一帧，动作会有轻微的不均匀；要最顺滑请用 30 或 60 fps。")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.ink3)
                    .lineSpacing(3)
                    .padding(.horizontal, 4)
            }
            .padding(18)
        }
        .foregroundColor(Theme.ink)
        .tint(Color(red: 0.204, green: 0.780, blue: 0.349))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settingsPanel")
    }

    private func tile(_ group: VideoFormatCatalog.ResolutionGroup) -> some View {
        let best = group.best
        let selected = group.id == currentGroup?.id
        return Button {
            select(group)
        } label: {
            HStack(spacing: 12) {
                Text(best.ultraWide ? "\(best.shortLabel)\n超广角" : best.shortLabel)
                    .font(Theme.hud(best.ultraWide ? 20 : 28))
                    .multilineTextAlignment(.leading)
                    .frame(width: 78, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(best.width)×\(best.height)，\(best.aspectLabel)").font(Theme.hud(15, .medium))
                    Text(Self.note(for: best)).font(.system(size: 12.5)).foregroundColor(Theme.ink2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(selected ? 0.15 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(selected ? 0.92 : 0), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tile-\(best.shortLabel)\(best.ultraWide ? "-uw" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func note(for option: VideoFormatOption) -> String {
        if option.ultraWide { return "超广角镜头，视野更大，最高 \(option.fps) fps" }
        switch (option.width, option.height) {
        case (let w, _) where w >= 3800: return "画质最好，最高 \(option.fps) fps"
        case (1920, 1440): return "视野最大、跟踪最稳，最高 \(option.fps) fps"
        case (1920, 1080): return "最高 \(option.fps) fps，文件更小"
        default: return "最高 \(option.fps) fps"
        }
    }

    private func select(_ group: VideoFormatCatalog.ResolutionGroup) {
        let fps = effectiveFPS
        if let choice = VideoFormatCatalog.choice(for: fps, in: group) {
            settings.formatKey = choice.key
            settings.fpsOverride = choice.fpsOverride
        } else {
            settings.formatKey = group.best.key
            settings.fpsOverride = 0
        }
        if settings.hdr && !(VideoFormatCatalog.option(for: settings.formatKey)?.hdrSupported ?? false) {
            settings.hdr = false
        }
    }

    private func selectFPS(_ fps: Int) {
        guard let group = currentGroup, let choice = VideoFormatCatalog.choice(for: fps, in: group) else { return }
        settings.formatKey = choice.key
        settings.fpsOverride = choice.fpsOverride
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(Theme.ink2)
            .padding(.leading, 4)
            .padding(.bottom, -4)
    }

    private struct Chip: Identifiable {
        let title: String
        let id: String
        let selected: Bool
        let enabled: Bool
        let action: () -> Void
    }

    private func chips(_ items: [Chip]) -> some View {
        HStack(spacing: 6) {
            ForEach(items) { chip in
                Button(action: chip.action) {
                    Text(chip.title)
                        .font(Theme.hud(15))
                        .foregroundColor(chip.selected ? .black : Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(chip.selected ? Theme.ink : Color.white.opacity(0.07)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!chip.enabled)
                .opacity(chip.enabled ? 1 : 0.28)
                .accessibilityIdentifier(chip.id)
                .accessibilityAddTraits(chip.selected ? .isSelected : [])
            }
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) { content() }
            .font(.system(size: 15.5))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
    }

    private var separator: some View {
        Rectangle().fill(Theme.hair).frame(height: 1)
    }

    private func labeled(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.system(size: 12)).foregroundColor(Theme.ink2)
        }
    }
}
