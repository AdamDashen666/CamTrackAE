import SwiftUI
import UIKit

struct CaptureScreen: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var library: TakeLibrary
    @StateObject private var capture = ARCaptureController()
    @State private var showLibrary = false
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if ARCaptureController.isSupported {
                // Fit (not fill) the preview to the recorded frame, so what you see is exactly what is recorded.
                GeometryReader { geometry in
                    let landscape = geometry.size.width >= geometry.size.height
                    let aspect = landscape ? capture.formatAspect : 1 / capture.formatAspect
                    ARViewContainer(controller: capture)
                        .aspectRatio(aspect, contentMode: .fit)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
                .ignoresSafeArea()
                Image(systemName: "plus")
                    .font(.system(size: 28, weight: .ultraLight))
                    .foregroundColor(.white.opacity(0.85))
                    .allowsHitTesting(false)
            } else {
                unsupportedView
            }
            VStack(spacing: 12) {
                topBar
                Spacer(minLength: 0)
                if let toast = capture.toast {
                    Text(toast)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("toast")
                }
                bottomBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showLibrary) {
            TakesLibraryView()
                .environmentObject(store)
                .environmentObject(library)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(capture: capture)
                .environmentObject(store)
                .environmentObject(library)
        }
        .onAppear {
            capture.start(with: store.settings)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: store.settings) { newValue in
            capture.apply(settings: newValue)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background { capture.stopRecordingIfNeeded() }
        }
    }

    private var unsupportedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("此设备不支持 ARKit 世界跟踪")
                .font(.headline)
                .accessibilityIdentifier("arUnsupported")
            Text("请在支持 ARKit 的 iPhone / iPad 真机上拍摄。\n素材库和设置仍可使用，设置里可以生成测试素材。")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
        }
        .padding(32)
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(capture.trackingGood ? Color.green : Color.yellow)
                        .frame(width: 8, height: 8)
                    Text(capture.trackingText)
                        .accessibilityIdentifier("trackingState")
                }
                Text(capture.formatText.isEmpty ? "—" : capture.formatText)
                    .foregroundColor(.white.opacity(0.85))
                if ARCaptureController.isSupported {
                    Text(String(format: "实测 %.1f fps · 标记 %d · 平面 %d", capture.measuredFPS, capture.nullCount, capture.planeCount))
                        .foregroundColor(.white.opacity(0.7))
                }
                if capture.thermalWarning {
                    Text("设备过热，可能掉帧")
                        .foregroundColor(.orange)
                }
            }
            .font(.caption.monospacedDigit())
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

            Spacer(minLength: 0)

            if capture.isRecording || capture.isFinishing {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.red).frame(width: 10, height: 10)
                        Text(Self.timeString(capture.recordSeconds))
                            .font(.headline.monospacedDigit())
                    }
                    Text("\(capture.recordedFrames) 帧" + (capture.filledFrames > 0 ? " · 补帧 \(capture.filledFrames)" : ""))
                        .font(.caption.monospacedDigit())
                    if capture.isFinishing {
                        Text("正在保存…").font(.caption)
                    }
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("recordingBadge")
            }
        }
    }

    private var bottomBar: some View {
        HStack(alignment: .bottom) {
            roundButton("photo.on.rectangle.angled", label: "素材库", id: "openLibrary") { showLibrary = true }
                .disabled(capture.isRecording || capture.isFinishing)
            Spacer()
            VStack(spacing: 14) {
                HStack(spacing: 22) {
                    smallButton("scope", label: "在画面中心放置标记", id: "addNull") { capture.placeNullAtCenter() }
                    smallButton("trash", label: "清除标记", id: "clearNulls") { capture.clearNulls() }
                }
                .opacity(ARCaptureController.isSupported ? 1 : 0.4)
                .disabled(!ARCaptureController.isSupported)
                RecordButton(isRecording: capture.isRecording, busy: capture.isFinishing) {
                    capture.toggleRecording()
                }
                .disabled(!ARCaptureController.isSupported || capture.isFinishing)
            }
            Spacer()
            roundButton("gearshape", label: "设置", id: "openSettings") { showSettings = true }
                .disabled(capture.isRecording || capture.isFinishing)
        }
    }

    private func roundButton(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .frame(width: 54, height: 54)
                .background(.ultraThinMaterial, in: Circle())
        }
        .foregroundColor(.white)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func smallButton(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
        }
        .foregroundColor(.white)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    static func timeString(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct RecordButton: View {
    let isRecording: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: isRecording ? 8 : 31)
                    .fill(Color.red)
                    .frame(width: isRecording ? 30 : 62, height: isRecording ? 30 : 62)
                if busy {
                    ProgressView().tint(.white)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: isRecording)
        }
        .accessibilityLabel(isRecording ? "停止录制" : "开始录制")
        .accessibilityIdentifier("recordButton")
    }
}
