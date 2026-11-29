import SwiftUI
import UIKit

// MARK: HUD

/// Top bar: tracking state | timecode and per-frame tracking ribbon | format | codec | remaining recording time.
struct HUDView: View {
    @ObservedObject var capture: ARCaptureController
    let settings: CaptureSettings
    let landscape: Bool

    var body: some View {
        Group {
            if landscape {
                HStack(spacing: 0) {
                    trackCell
                    divider
                    timecodeCell
                    divider
                    formatCell
                    divider
                    codecCell
                    divider
                    remainCell
                }
                .frame(height: 34)
                .glass(cornerRadius: 17)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        trackCell
                        divider
                        timecodeCell
                    }
                    .frame(height: 34)
                    Rectangle().fill(Theme.hair).frame(height: 1)
                    HStack(spacing: 0) {
                        formatCell
                        divider
                        codecCell
                        divider
                        remainCell.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(height: 34)
                }
                .glass(cornerRadius: 20)
            }
        }
        .font(Theme.hud(15))
        .foregroundColor(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hud")
    }

    private var divider: some View {
        Rectangle().fill(Theme.hair).frame(width: 1)
    }

    private var cautious: Bool { capture.trackingAlert }

    private var trackCell: some View {
        HStack(spacing: 7) {
            Circle().fill(cautious ? Theme.caution : Theme.ink).frame(width: 8, height: 8)
            Text(capture.tracking.short)
                .foregroundColor(cautious ? Theme.caution : Theme.ink)
                .accessibilityIdentifier("trackingState")
        }
        .padding(.horizontal, 13)
        .fixedSize()
    }

    private var timecodeCell: some View {
        TimecodeCell(capture: capture, live: capture.live)
    }

    private var option: VideoFormatOption? { VideoFormatCatalog.option(for: settings.formatKey) }

    private var formatCell: some View {
        HStack(spacing: 7) {
            Text(option?.shortLabel ?? "4K")
            Text("\(CaptureSettings.effectiveFPS(override: settings.fpsOverride, native: option?.fps ?? 30)) fps")
                .foregroundColor(Theme.ink2)
                .fontWeight(.medium)
        }
        .padding(.horizontal, 13)
        .fixedSize()
    }

    private var codecCell: some View {
        let hdr = settings.hdr && (option?.hdrSupported ?? false)
        return Text(settings.codec.shortName + (hdr ? " HDR" : ""))
            .foregroundColor(Theme.ink2)
            .fontWeight(.medium)
            .padding(.horizontal, 13)
            .fixedSize()
    }

    private var remainCell: some View {
        HStack(spacing: 7) {
            Text("可录").foregroundColor(Theme.ink2).fontWeight(.medium)
            Text(capture.remainingText)
        }
        .padding(.horizontal, 13)
        .fixedSize()
    }

    /// HH:MM:SS:FF of a frame count.
    static func timecode(frames: Int, fps: Int) -> String {
        let rate = max(fps, 1)
        let seconds = frames / rate
        return String(format: "%02d:%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60, frames % rate)
    }
}

/// Timecode and tracking ribbon: redrawn on every recorded frame count, without redrawing the rest of the HUD.
private struct TimecodeCell: View {
    @ObservedObject var capture: ARCaptureController
    @ObservedObject var live: LiveReadout

    var body: some View {
        HStack(spacing: 7) {
            if capture.isRecording {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let on = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                    Circle().fill(Theme.tally).frame(width: 8, height: 8).opacity(on ? 1 : 0.25)
                }
                Text(HUDView.timecode(frames: live.recordedFrames, fps: capture.recordFPS))
                    .foregroundColor(Theme.tally)
                    .fixedSize()
                    .accessibilityIdentifier("timecode")
            } else {
                Circle().fill(Theme.ink3).frame(width: 8, height: 8)
                Text(capture.isFinishing ? "正在保存" : "待机").fixedSize()
                    .accessibilityIdentifier("timecode")
            }
            TrackRibbon(runs: capture.isRecording || capture.isFinishing ? live.trackRuns : [],
                        capacity: max(1, capture.recordFPS * 60))
                .frame(minWidth: 40)
        }
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity)
    }
}

// MARK: Left rail

/// The current values are the buttons: format and frame rate open the settings panel, the shutter cycles,
/// the lock toggles exposure, white balance and focus locking. Below: the 3D view button.
struct ValueRail: View {
    @ObservedObject var capture: ARCaptureController
    @Binding var settings: CaptureSettings
    let landscape: Bool
    let mode3D: Bool
    let openPanel: () -> Void
    let toggle3D: () -> Void

    var body: some View {
        let layout = landscape ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            values
            modeButton
        }
    }

    private var option: VideoFormatOption? { VideoFormatCatalog.option(for: settings.formatKey) }

    private var values: some View {
        let stack = landscape ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            valueButton(option?.shortLabel ?? "4K", caption: "画面", id: "openSettings", dimmed: capture.isRecording) {
                guardNotRecording(openPanel)
            }
            separator
            valueButton("\(CaptureSettings.effectiveFPS(override: settings.fpsOverride, native: option?.fps ?? 30))",
                        caption: "帧率", id: "fpsValue", dimmed: capture.isRecording) {
                guardNotRecording(openPanel)
            }
            separator
            valueButton(CaptureSettings.shutterLabel(settings.shutter), caption: "快门", id: "shutterValue", dimmed: false) {
                guardNotRecording {
                    settings.shutter = CaptureSettings.nextShutter(after: settings.shutter)
                    capture.show(settings.shutter > 0 ? "快门 \(CaptureSettings.shutterLabel(settings.shutter)) 秒：越快运动模糊越少" : "快门自动")
                }
            }
            separator
            Button {
                guardNotRecording {
                    let lock = !settings.locksAll
                    settings.lockExposure = lock
                    settings.lockWhiteBalance = lock
                    settings.lockFocus = lock
                    capture.show(lock ? "录制时锁定曝光、白平衡和对焦" : "录制时曝光、白平衡和对焦自动调整")
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: settings.locksAll ? "lock" : "lock.open")
                        .font(.system(size: 17, weight: .medium))
                        .frame(height: 18)
                    Text(settings.locksAll ? "锁定" : "自动")
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.ink2)
                }
                .frame(width: 64, height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("录制时锁定曝光、白平衡和对焦")
            .accessibilityIdentifier("lockValue")
        }
        .foregroundColor(Theme.ink)
        .glass(cornerRadius: landscape ? 32 : 27)
    }

    private var separator: some View {
        Rectangle().fill(Theme.hair).frame(width: landscape ? 64 : 1, height: landscape ? 1 : 54)
    }

    private func valueButton(_ value: String, caption: String, id: String, dimmed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(value).font(Theme.hud(18)).lineLimit(1).minimumScaleFactor(0.7)
                Text(caption).font(.system(size: 10.5)).foregroundColor(Theme.ink2)
            }
            .frame(width: 64, height: 54)
            .contentShape(Rectangle())
            .opacity(dimmed ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caption + " " + value)
        .accessibilityIdentifier(id)
    }

    /// The glass goes outside the button: glass inside a button's label stops it from receiving taps on iOS 26.
    private var modeButton: some View {
        Button(action: toggle3D) {
            Text("3D")
                .font(Theme.hud(17))
                .foregroundColor(mode3D ? .black : Theme.ink)
                .frame(width: 52, height: 52)
                .background(Circle().fill(mode3D ? Theme.ink : Color.clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle())
        .overlay(alignment: .topTrailing) {
            if capture.scanState != .idle {
                Circle().fill(Theme.points).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(Color.black, lineWidth: 2))
                    .offset(x: -3, y: 3)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("scanDot")
            }
        }
        .accessibilityLabel(mode3D ? "回到画面" : "3D 视图")
        .accessibilityIdentifier("mode3D")
    }

    private func guardNotRecording(_ action: () -> Void) {
        if capture.isRecording || capture.isFinishing {
            capture.show("录制中不能改拍摄设置")
        } else {
            action()
        }
    }
}

// MARK: Right rail

/// Marker group (place at the reticle, undo; long press for "clear all"), the record or scan button and the library.
struct ActionRail: View {
    @ObservedObject var capture: ARCaptureController
    let landscape: Bool
    let mode3D: Bool
    let thumbnail: UIImage?
    let openLibrary: () -> Void

    var body: some View {
        if landscape {
            VStack(spacing: 16) {
                markerGroup
                bigButton
                libraryButton
            }
        } else {
            ZStack {
                HStack {
                    libraryButton
                    Spacer()
                    markerGroup
                }
                bigButton
            }
        }
    }

    @ViewBuilder
    private var bigButton: some View {
        if mode3D && !capture.isRecording && !capture.isFinishing {
            LiveScanButton(live: capture.live, state: capture.scanState) {
                capture.toggleScan()
            }
        } else {
            RecordButton(isRecording: capture.isRecording, busy: capture.isFinishing) {
                capture.toggleRecording()
            }
            .disabled(!(capture.isRecording || capture.canRecord))
            .opacity(capture.isRecording || capture.canRecord ? 1 : 0.45)
        }
    }

    private var markerGroup: some View {
        let stack = landscape ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            if !landscape { undoButton }
            Button {
                capture.placeMarker()
            } label: {
                MarkerGlyph()
                    .stroke(Theme.ink, lineWidth: 1.7)
                    .frame(width: 24, height: 24)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let last = capture.markers.last {
                    Button {
                        capture.undoMarker()
                    } label: {
                        Label("撤销上一个标记 \(last.name)", systemImage: "arrow.uturn.backward")
                    }
                    Button(role: .destructive) {
                        capture.clearMarkers()
                    } label: {
                        Label("清除全部标记（\(capture.markers.count) 个）", systemImage: "trash")
                    }
                } else {
                    Text("还没有标记")
                }
            }
            .accessibilityLabel("在准星处放标记")
            .accessibilityIdentifier("addMarker")
            if landscape {
                Rectangle().fill(Theme.hair).frame(width: 52, height: 1)
                undoButton
            }
        }
        .glass(cornerRadius: 26)
        .overlay(alignment: .topTrailing) {
            if !capture.markers.isEmpty {
                Text("\(capture.markers.count)")
                    .font(Theme.hud(12.5))
                    .foregroundColor(.black)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Capsule().fill(Theme.ink))
                    .offset(x: 5, y: -5)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("markerCount")
            }
        }
    }

    private var undoButton: some View {
        HStack(spacing: 0) {
            Button {
                capture.undoMarker()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.ink2)
                    .frame(width: landscape ? 52 : 44, height: landscape ? 40 : 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(capture.markers.isEmpty)
            .opacity(capture.markers.isEmpty ? 0.28 : 1)
            .accessibilityLabel("撤销上一个标记")
            .accessibilityIdentifier("undoMarker")
            if !landscape {
                Rectangle().fill(Theme.hair).frame(width: 1, height: 52)
            }
        }
    }

    private var libraryButton: some View {
        Button(action: openLibrary) {
            ZStack {
                Theme.raised2
                if let image = thumbnail {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "film.stack").font(.system(size: 18)).foregroundColor(Theme.ink2)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("素材库")
        .accessibilityIdentifier("openLibrary")
    }
}

/// The marker icon: a small square with four ticks.
struct MarkerGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let s = min(rect.width, rect.height) / 24
        let o = CGPoint(x: rect.midX - 12 * s, y: rect.midY - 12 * s)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        p.addRect(CGRect(origin: pt(7.5, 7.5), size: CGSize(width: 9 * s, height: 9 * s)))
        p.move(to: pt(12, 3)); p.addLine(to: pt(12, 7))
        p.move(to: pt(12, 17)); p.addLine(to: pt(12, 21))
        p.move(to: pt(3, 12)); p.addLine(to: pt(7, 12))
        p.move(to: pt(17, 12)); p.addLine(to: pt(21, 12))
        return p
    }
}

struct RecordButton: View {
    let isRecording: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.white, lineWidth: 3.5)
                RoundedRectangle(cornerRadius: isRecording ? 7 : 32, style: .continuous)
                    .fill(Theme.tally)
                    .frame(width: isRecording ? 28 : 64, height: isRecording ? 28 : 64)
                if busy {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: 78, height: 78)
            .contentShape(Circle())
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isRecording)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRecording ? "停止录制" : "开始录制")
        .accessibilityIdentifier("recordButton")
    }
}

/// In the 3D view the big button scans the scene; its ring fills green with the coverage.
/// The scan button with the coverage of the running scan (observes only the live readout).
private struct LiveScanButton: View {
    @ObservedObject var live: LiveReadout
    let state: ScanState
    let action: () -> Void

    var body: some View {
        ScanButton(state: state, coverage: live.scanCoverage, action: action)
    }
}

struct ScanButton: View {
    let state: ScanState
    let coverage: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.white, lineWidth: 3.5)
                Circle()
                    .inset(by: 1.75)
                    .trim(from: 0, to: CGFloat(min(1, max(0, coverage))))
                    .stroke(Theme.points, style: StrokeStyle(lineWidth: 3.5, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                RoundedRectangle(cornerRadius: state == .scanning ? 7 : 32, style: .continuous)
                    .fill(Theme.ink)
                    .frame(width: state == .scanning ? 28 : 64, height: state == .scanning ? 28 : 64)
                if state != .scanning {
                    Image(systemName: "cube")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundColor(.black)
                }
            }
            .frame(width: 78, height: 78)
            .contentShape(Circle())
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: state)
            .animation(.easeOut(duration: 0.3), value: coverage)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == .scanning ? "结束扫描" : state == .done ? "继续扫描" : "开始扫描场景")
        .accessibilityIdentifier("scanButton")
    }
}

// MARK: Over the picture

/// Crosshair in the middle of the picture; its corners light up over a detected plane, the label says what it hits.
struct ReticleView: View {
    @ObservedObject var live: LiveReadout
    let compact: Bool

    private var aim: AimInfo? { live.aim }

    var body: some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.92)).frame(width: 1, height: 24)
            Rectangle().fill(Color.white.opacity(0.92)).frame(width: 24, height: 1)
            Corners()
                .stroke(Color.white, lineWidth: 1.5)
                .frame(width: 36, height: 36)
                .opacity(aim?.onPlane == true ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: aim?.onPlane == true)
        }
        .shadow(color: .black.opacity(0.5), radius: 1)
        .frame(width: 36, height: 36)
        .overlay(alignment: .top) {
            if !compact, let aim = aim {
                Text(aim.text)
                    .font(Theme.hud(12.5))
                    .foregroundColor(Theme.ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.labelBackground))
                    .fixedSize()
                    .offset(y: 40)
                    .accessibilityIdentifier("aimText")
            }
        }
        .scaleEffect(compact ? 0.6 : 1)
        .allowsHitTesting(false)
    }

    private struct Corners: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            let a: CGFloat = 9
            for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0),
                                   (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                p.move(to: CGPoint(x: x + a * dx, y: y))
                p.addLine(to: CGPoint(x: x, y: y))
                p.addLine(to: CGPoint(x: x, y: y + a * dy))
            }
            return p
        }
    }
}

/// Camera position in ARKit meters.
struct ReadoutView: View {
    @ObservedObject var live: LiveReadout

    private var position: SIMD3<Float>? { live.cameraPosition }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            axis("X", position?.x)
            axis("Y", position?.y)
            axis("Z", position?.z)
            Text("米")
        }
        .font(Theme.hud(13, .medium))
        .foregroundColor(Theme.ink2)
        .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        .allowsHitTesting(false)
        .accessibilityIdentifier("readout")
    }

    private func axis(_ name: String, _ value: Float?) -> some View {
        HStack(spacing: 4) {
            Text(name)
            Text(value.map { String(format: "%.2f", $0) } ?? "—").fontWeight(.semibold).foregroundColor(Theme.ink)
        }
    }
}

/// 3D view legend: point count and either planes and markers, or (once a scan exists) mesh area and coverage.
/// Shows the roomiest variant that fits the width it is offered (in portrait: the strip left of the small picture).
struct Legend3DView: View {
    @ObservedObject var capture: ARCaptureController
    @ObservedObject var live: LiveReadout

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(Style(font: 14, padding: 12, spacing: 6, icons: true, short: false))
            row(Style(font: 13, padding: 9, spacing: 5, icons: true, short: false))
            row(Style(font: 12, padding: 7, spacing: 4, icons: false, short: false))
            row(Style(font: 12, padding: 6, spacing: 3, icons: false, short: true))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("legend3D")
    }

    private struct Style {
        let font: CGFloat
        let padding: CGFloat
        let spacing: CGFloat
        /// Shape swatches before 平面 / 标记 / 网格 (the green point swatch always stays).
        let icons: Bool
        /// Point counts from 10 000 up as “12.3万”.
        let short: Bool
    }

    private func row(_ s: Style) -> some View {
        HStack(spacing: 0) {
            cell(s) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.points).frame(width: 7, height: 7)
                Text("跟踪点")
                Text(Self.countText(live.pointCount, short: s.short)).fontWeight(.semibold).foregroundColor(Theme.ink)
            }
            if capture.scanState == .idle {
                divider
                cell(s) {
                    if s.icons {
                        Rectangle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1.3).frame(width: 11, height: 8)
                    }
                    Text("平面")
                    Text("\(live.planeCount)").fontWeight(.semibold).foregroundColor(Theme.ink)
                }
                divider
                cell(s) {
                    if s.icons {
                        Rectangle().strokeBorder(Color.white, lineWidth: 1.4).frame(width: 9, height: 9)
                    }
                    Text("标记")
                    Text("\(capture.markers.count)").fontWeight(.semibold).foregroundColor(Theme.ink)
                }
            } else {
                if capture.hasLiDAR || capture.isSimulated {
                    divider
                    cell(s) {
                        if s.icons {
                            Triangle().fill(Color(red: 0.84, green: 0.86, blue: 0.9).opacity(0.55)).frame(width: 10, height: 9)
                        }
                        Text("网格")
                        Text(String(format: "%.1f", live.meshArea)).fontWeight(.semibold).foregroundColor(Theme.ink)
                        Text("m²")
                    }
                }
                divider
                cell(s) {
                    Text("覆盖")
                    Text("\(Int((live.scanCoverage * 100).rounded()))%").fontWeight(.semibold).foregroundColor(Theme.ink)
                }
            }
        }
        .font(Theme.hud(s.font, .medium))
        .foregroundColor(Theme.ink2)
        .frame(height: 34)
        .glass(cornerRadius: 17)
    }

    static func countText(_ n: Int, short: Bool) -> String {
        guard short, n >= 10_000 else { return n.formatted() }
        return String(format: "%.1f万", Double(n) / 10_000)
    }

    private var divider: some View { Rectangle().fill(Theme.hair).frame(width: 1) }

    private func cell<Content: View>(_ s: Style, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: s.spacing) { content() }
            .padding(.horizontal, s.padding)
            .fixedSize()
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
            return p
        }
    }
}

/// What to do next in the 3D view: start a scan, keep moving, or go back and record.
struct ScanTipView: View {
    @ObservedObject var capture: ARCaptureController
    @ObservedObject var live: LiveReadout
    let back: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            message
                .font(.system(size: 13.5))
                .foregroundColor(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("scanTip")
            if capture.scanState == .done {
                Button(action: back) {
                    Text("回到画面录制")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.ink))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("scanBack")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, capture.scanState == .done ? 8 : 16)
        .padding(.vertical, 8)
        .glass(cornerRadius: 20)
    }

    private var message: Text {
        let coverage = Int((live.scanCoverage * 100).rounded())
        switch capture.scanState {
        case .idle:
            return Text("要先建高精度场景？按右边的扫描键，然后慢慢移动手机")
        case .scanning:
            return Text(live.scanCoverage < 0.95 ? "慢慢移动手机，扫过要放东西的地面、桌面和墙" : "覆盖已经够了，再按一次扫描键结束")
        case .done:
            if capture.hasLiDAR || capture.isSimulated {
                return Text("扫描完成：网格 ") + Text(String(format: "%.1f m²", live.meshArea)).bold() + Text("，覆盖 ") + Text("\(coverage)%").bold()
            }
            return Text("扫描完成：跟踪点 ") + Text(live.pointCount.formatted()).bold() + Text("，覆盖 ") + Text("\(coverage)%").bold()
        }
    }
}

/// Amber banner while tracking is limited (or the phone is too hot).
struct AttentionView: View {
    let title: String
    let hint: String

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.caution)
            if !hint.isEmpty {
                Text(hint).font(.system(size: 12.5)).foregroundColor(Theme.ink2)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minWidth: 230)
        .glass(cornerRadius: 18)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("attention")
    }
}

/// The AR session stopped: why, what to do, the error codes (for reports) and a retry button.
struct SessionFailureView: View {
    let failure: SessionFailure
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            Text(failure.title).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.caution)
            Text(failure.hint).font(.system(size: 12.5)).foregroundColor(Theme.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Text(failure.codes).font(.system(size: 11).monospacedDigit()).foregroundColor(Theme.ink3)
                .accessibilityIdentifier("sessionFailureCodes")
            // The glass stays on the container: inside a button's label it would swallow the tap (iOS 26).
            Button(action: retry) {
                Text("重试")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.ink)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 3)
            .accessibilityIdentifier("retrySession")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: 330)
        .glass(cornerRadius: 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessionFailure")
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13.5))
            .foregroundColor(Theme.ink)
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 330)
            .glass(cornerRadius: 18)
            .fixedSize(horizontal: false, vertical: true)
            .allowsHitTesting(false)
            .accessibilityIdentifier("toast")
    }
}

/// Stand-in for the camera picture when ARKit is unavailable (simulator).
struct SimulatedFeed: View {
    var compact = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.20, green: 0.19, blue: 0.18), Color(red: 0.11, green: 0.11, blue: 0.12)],
                           startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                // A floor grid in perspective, so the picture reads as a room.
                let horizon = size.height * 0.42
                var lines = Path()
                for i in -8...8 {
                    let x = size.width / 2 + CGFloat(i) * size.width / 7
                    lines.move(to: CGPoint(x: size.width / 2 + CGFloat(i) * size.width / 60, y: horizon))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                }
                for k in 1...7 {
                    let t = CGFloat(k) / 7
                    let y = horizon + (size.height - horizon) * t * t
                    lines.move(to: CGPoint(x: 0, y: y))
                    lines.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(lines, with: .color(Color.white.opacity(0.07)), lineWidth: 1)
            }
            if !compact {
                VStack {
                    Text("模拟器没有相机：这里是演示场景，3D 视图和扫描可以试用")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.ink3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 90)
                        .padding(.top, 84)
                        .accessibilityIdentifier("arUnsupported")
                    Spacer()
                }
            }
        }
        .allowsHitTesting(false)
    }
}
