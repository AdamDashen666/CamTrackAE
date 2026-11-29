import SwiftUI
import UIKit

/// Where everything sits on the capture screen (points, full screen including the unsafe areas).
struct CaptureLayout {
    let size: CGSize
    let landscape: Bool
    /// The live picture at the recorded aspect ratio.
    let main: CGRect
    /// The small live picture while the 3D view is open.
    let pip: CGRect
    let leftInset: CGFloat
    let rightInset: CGFloat

    init(size: CGSize, formatAspect: CGFloat, islandOnLeft: Bool, notch: Bool) {
        self.size = size
        landscape = size.width > size.height
        let a = max(0.1, landscape ? formatAspect : 1 / formatAspect)
        let fitted: CGSize = size.width / max(size.height, 1) > a
            ? CGSize(width: size.height * a, height: size.height)
            : CGSize(width: size.width, height: size.width / a)
        if landscape {
            main = CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height)
            let w: CGFloat = 176
            let h = (w / a).rounded()
            pip = CGRect(x: 142, y: size.height - 14 - h, width: w, height: h)
        } else {
            main = CGRect(x: (size.width - fitted.width) / 2, y: max(0, (size.height - fitted.height) / 2 - 18),
                          width: fitted.width, height: fitted.height)
            let w: CGFloat = 100
            let h = (w / a).rounded()
            pip = CGRect(x: size.width - 14 - w, y: 140, width: w, height: h)
        }
        if landscape && notch {
            leftInset = islandOnLeft ? 64 : 22
            rightInset = islandOnLeft ? 22 : 64
        } else {
            leftInset = 22
            rightInset = 22
        }
    }
}

/// Owns the capture controller. The content is a separate view that observes the controller itself:
/// a GeometryReader's closure is not re-run when an object owned by the enclosing view publishes a change.
struct CaptureScreen: View {
    @StateObject private var capture = ARCaptureController()

    var body: some View {
        GeometryReader { geo in
            CaptureCanvas(capture: capture, viewer: capture.viewer3D, size: geo.size)
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}

private struct CaptureCanvas: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: TakeLibrary
    @ObservedObject var capture: ARCaptureController
    /// Not observed here: the 3D layer and the preset bar observe it themselves.
    let viewer: Scene3DController
    let size: CGSize
    @State private var mode3D = false
    @State private var showPanel = false
    @State private var showLibrary = false
    @State private var hinted3D = false
    /// Which side the Dynamic Island is on, read from the window scene outside of layout (reading UIKit
    /// layout state while SwiftUI computes the body caused an AttributeGraph cycle that froze this view).
    @State private var islandOnLeft = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let layout = makeLayout(size)
        ZStack(alignment: .topLeading) {
            Color.black
            // Always in the view tree (shown or hidden), so it never depends on an insertion transition.
            Viewer3DLayer(viewer: viewer, live: capture.live, layout: layout)
                .opacity(mode3D ? 1 : 0)
                .allowsHitTesting(mode3D)
                .accessibilityHidden(!mode3D)
            viewfinder(layout)
            controls(layout)
            if showPanel {
                Color.black.opacity(0.28)
                    .onTapGesture { closePanel() }
                    .transition(.opacity)
                panel(layout)
            }
        }
        .frame(width: size.width, height: size.height)
        .fullScreenCover(isPresented: $showLibrary) {
            TakesLibraryView()
                .environmentObject(store)
                .environmentObject(library)
        }
        .onAppear {
            capture.start(with: store.settings)
            UIApplication.shared.isIdleTimerDisabled = true
            refreshOrientation()
            layoutChanged(layout)
        }
        .onChange(of: size) { newSize in
            refreshOrientation()
            layoutChanged(makeLayout(newSize))
        }
        .onChange(of: capture.formatAspect) { _ in layoutChanged(makeLayout(size)) }
        .onChange(of: store.settings) { newValue in
            capture.apply(settings: newValue)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                capture.stopRecordingIfNeeded()
                if capture.scanState == .scanning { capture.finishScan() }
            }
        }
    }

    // MARK: Live picture

    /// No clip or shadow on the live picture itself: SwiftUI would draw the camera image offscreen once more on every
    /// frame (full screen outside the 3D view). The AR view rounds its own corners, and the small picture's shadow
    /// comes from a plain shape behind it.
    private func viewfinder(_ l: CaptureLayout) -> some View {
        let rect = mode3D ? l.pip : l.main
        let corner: CGFloat = mode3D ? 14 : 0
        return ZStack {
            if ARCaptureController.isSupported {
                ARViewContainer(controller: capture, cornerRadius: corner)
            } else {
                SimulatedFeed(compact: mode3D)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            }
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if mode3D {
                        set3D(false)
                    } else {
                        capture.show("对准后点右边的标记按钮放标记")
                    }
                }
                .accessibilityIdentifier(mode3D ? "pip" : "viewfinder")
            ReticleView(live: capture.live, compact: mode3D)
            if capture.isRecording {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Theme.tally, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            if mode3D {
                Text("画面")
                    .font(Theme.hud(12))
                    .foregroundColor(Theme.ink)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.55)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(7)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.black)
                .shadow(color: .black.opacity(0.7), radius: 14, y: 8)
                .opacity(mode3D ? 1 : 0)
        )
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(Color.white.opacity(mode3D ? 0.7 : 0), lineWidth: 1.5))
        .offset(x: rect.minX, y: rect.minY)
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: mode3D)
    }

    // MARK: Controls

    @ViewBuilder
    private func controls(_ l: CaptureLayout) -> some View {
        let cautious = capture.trackingAlert
        let full = l.size
        HUDView(capture: capture, settings: store.settings, landscape: l.landscape)
            .padding(.horizontal, l.landscape ? 70 : 14)
            .padding(.top, l.landscape ? 12 : 58)
            .frame(width: full.width, height: full.height, alignment: .top)

        ValueRail(capture: capture, settings: $store.settings, landscape: l.landscape, mode3D: mode3D,
                  openPanel: openPanel, toggle3D: { set3D(!mode3D) })
            .padding(l.landscape ? .leading : .bottom, l.landscape ? l.leftInset : 142)
            .frame(width: full.width, height: full.height, alignment: l.landscape ? .leading : .bottom)

        ActionRail(capture: capture, landscape: l.landscape, mode3D: mode3D, thumbnail: libraryThumbnail, openLibrary: openLibrary)
            .padding(.horizontal, l.landscape ? 0 : 26)
            .padding(l.landscape ? .trailing : .bottom, l.landscape ? l.rightInset : 40)
            .frame(width: full.width, height: full.height, alignment: l.landscape ? .trailing : .bottom)

        if !mode3D {
            ReadoutView(live: capture.live)
                .padding(.leading, l.landscape ? max(142, l.main.minX + 16) : 18)
                .padding(.bottom, l.landscape ? 15 : 210)
                .frame(width: full.width, height: full.height, alignment: .bottomLeading)
        } else {
            // Portrait: only the strip left of the small picture (8 pt clear of it).
            Legend3DView(capture: capture, live: capture.live)
                .frame(maxWidth: l.landscape ? .infinity : max(150, l.pip.minX - 14 - 8), alignment: .leading)
                .padding(.leading, l.landscape ? 142 : 14)
                .padding(.top, l.landscape ? 56 : 140)
                .frame(width: full.width, height: full.height, alignment: .topLeading)
            PresetBar(viewer: viewer)
                .padding(.bottom, l.landscape ? 20 : 214)
                .frame(width: full.width, height: full.height, alignment: .bottom)
            if !capture.isRecording && !cautious {
                ScanTipView(capture: capture, live: capture.live) { set3D(false) }
                    .frame(maxWidth: l.landscape ? 520 : 370)
                    .padding(.top, l.landscape ? 100 : 330)
                    .frame(width: full.width, height: full.height, alignment: .top)
            }
        }

        if let failure = capture.sessionFailure {
            SessionFailureView(failure: failure) { capture.retrySession() }
                .padding(.horizontal, 24)
                .padding(.top, mode3D ? (l.landscape ? 100 : 330) : (l.landscape ? 56 : 140))
                .frame(width: full.width, height: full.height, alignment: .top)
        } else if cautious {
            AttentionView(title: capture.tracking.title, hint: capture.tracking.hint)
                .padding(.top, mode3D ? (l.landscape ? 100 : 330) : (l.landscape ? 56 : 140))
                .frame(width: full.width, height: full.height, alignment: .top)
        } else if capture.thermalWarning {
            AttentionView(title: "设备过热", hint: "可能掉帧，休息一下再拍")
                .padding(.top, mode3D ? (l.landscape ? 100 : 330) : (l.landscape ? 56 : 140))
                .frame(width: full.width, height: full.height, alignment: .top)
        }

        if let toast = capture.toast {
            ToastView(text: toast)
                .padding(.horizontal, 24)
                .padding(.top, toastTop(l, cautious: cautious || capture.thermalWarning, failure: capture.sessionFailure != nil))
                .frame(width: full.width, height: full.height, alignment: .top)
                .transition(.opacity)
                .id(toast)
        }
    }

    private func toastTop(_ l: CaptureLayout, cautious: Bool, failure: Bool) -> CGFloat {
        // Below the failure card (title, two lines of advice, the codes and the retry button).
        if failure {
            if l.landscape { return mode3D ? 262 : 218 }
            return mode3D ? 492 : 302
        }
        if l.landscape {
            if mode3D { return cautious ? 162 : 156 }
            return cautious ? 118 : 56
        }
        if mode3D { return cautious ? 392 : 420 }
        return cautious ? 202 : 140
    }

    @ViewBuilder
    private func panel(_ l: CaptureLayout) -> some View {
        if l.landscape {
            CaptureSettingsPanel(settings: $store.settings, close: closePanel)
                .frame(width: 372, height: max(200, l.size.height - 20))
                .background(panelBackground(radius: 30))
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .padding(.trailing, 10)
                .frame(width: l.size.width, height: l.size.height, alignment: .trailing)
                .transition(.move(edge: .trailing))
        } else {
            CaptureSettingsPanel(settings: $store.settings, close: closePanel)
                .padding(.bottom, 12)
                .frame(width: l.size.width - 16, height: l.size.height * 0.76)
                .background(panelBackground(radius: 40))
                .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
                .padding(.bottom, 8)
                .frame(width: l.size.width, height: l.size.height, alignment: .bottom)
                .transition(.move(edge: .bottom))
        }
    }

    private func panelBackground(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color(red: 0.102, green: 0.106, blue: 0.122).opacity(0.86))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .environment(\.colorScheme, .dark)
    }

    // MARK: Actions

    private var libraryThumbnail: UIImage? {
        guard let take = library.takes.first else { return nil }
        return ThumbnailCache.image(for: take.name)
    }

    private func openPanel() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { showPanel = true }
    }

    private func closePanel() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { showPanel = false }
    }

    private func openLibrary() {
        if capture.isRecording || capture.isFinishing {
            capture.show("录制中不能打开素材库")
            return
        }
        if capture.scanState == .scanning { capture.finishScan() }
        showLibrary = true
    }

    private func set3D(_ on: Bool) {
        guard on != mode3D else { return }
        if !on && capture.scanState == .scanning { capture.finishScan() }
        capture.setLiveInset(on)
        if on { viewer.setMode(.follow, animated: false) }
        viewer.setActive(on)
        mode3D = on
        if on && !hinted3D {
            hinted3D = true
            capture.show("跟随视角和主画面取景一样，画面换成了跟踪点；拖动可以转到自由视角")
        }
    }

    private func layoutChanged(_ l: CaptureLayout) {
        capture.setPreviewSize(l.main.size)
        viewer.setLayout(viewSize: l.size, viewfinder: l.main)
        capture.setInterfaceRotation(Self.interfaceRotation())
    }

    private static var windowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// Pure function of the size (no UIKit layout reads while the body is computed). iPhones with a notch or
    /// Dynamic Island are the tall ones (about 19.5:9); the iPhone SE (16:9) and iPads have no sensor housing.
    private func makeLayout(_ size: CGSize) -> CaptureLayout {
        let long = max(size.width, size.height)
        let short = max(1, min(size.width, size.height))
        let notch = UIDevice.current.userInterfaceIdiom == .phone && long / short > 2.0
        return CaptureLayout(size: size, formatAspect: capture.formatAspect, islandOnLeft: islandOnLeft, notch: notch)
    }

    /// In landscape-right the Dynamic Island is on the left. Called from onAppear / onChange only.
    private func refreshOrientation() {
        let left = Self.windowScene?.interfaceOrientation == .landscapeRight
        if left != islandOnLeft { islandOnLeft = left }
    }

    private static func interfaceRotation() -> DisplayRotation {
        ARCaptureController.rotation(for: windowScene?.interfaceOrientation ?? .portrait)
    }
}

/// The 3D view behind the controls; outside the live picture's frame the follow view is dimmed.
private struct Viewer3DLayer: View {
    @ObservedObject var viewer: Scene3DController
    let live: LiveReadout
    let layout: CaptureLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            Scene3DContainer(controller: viewer)
            if viewer.mode == .follow {
                FrameMask(hole: layout.main)
                    .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                ReticleView(live: live, compact: false)
                    .position(x: layout.main.midX, y: layout.main.midY)
            }
            if AppBootstrap.isUITesting {
                // Shows in test screenshots whether SceneKit is actually drawing.
                Text("3D \(viewer.renderedFrames) 帧")
                    .font(Theme.hud(11, .medium))
                    .foregroundColor(Theme.ink3)
                    .padding(6)
                    .frame(width: layout.size.width, height: layout.size.height, alignment: .bottomTrailing)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("view3D")
    }

    private struct FrameMask: Shape {
        let hole: CGRect
        func path(in rect: CGRect) -> Path {
            var p = Path(rect)
            p.addRect(hole)
            return p
        }
    }
}

/// Decoded take thumbnails (the capture screen re-renders often; decode each JPEG once). Main thread only.
enum ThumbnailCache {
    private static var images: [String: UIImage] = [:]

    static func image(for takeName: String) -> UIImage? {
        if let hit = images[takeName] { return hit }
        let url = TakeStorage.directory(for: takeName).appendingPathComponent(TakeStorage.thumbFileName)
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        images[takeName] = image
        return image
    }
}

/// 跟随 / 俯视 / 自由.
private struct PresetBar: View {
    @ObservedObject var viewer: Scene3DController

    var body: some View {
        GlassSegments(items: Scene3DController.Mode.allCases.map { SegmentItem(value: $0, title: $0.title, id: "preset-\($0.rawValue)") },
                      selection: Binding(get: { viewer.mode }, set: { viewer.setMode($0) }))
            .glass(Capsule())
    }
}
