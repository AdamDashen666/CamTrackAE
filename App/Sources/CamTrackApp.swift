import SwiftUI

@main
struct CamTrackApp: App {
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var library = TakeLibrary.shared

    var body: some Scene {
        WindowGroup {
            CaptureScreen()
                .environmentObject(settings)
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .task { await AppBootstrap.run() }
        }
    }
}

enum AppBootstrap {
    static var isUITesting: Bool { ProcessInfo.processInfo.environment["UI_TESTING"] == "1" }
    private static var didRun = false

    static func run() async {
        guard !didRun else { return }
        didRun = true
        TakeStorage.ensureRoot()
        print("[CamTrackAE] launched; takes folder: \(TakeStorage.rootURL.path)")
        TakeLibrary.shared.reload()
        if isUITesting && TakeStorage.loadSummaries().isEmpty {
            print("[CamTrackAE] UI testing: generating demo takes")
            let options = SettingsStore.shared.settings.export
            for rotation in [DisplayRotation.r0, .r90] {
                do {
                    let info = try await DemoTakeGenerator.generate(rotation: rotation, options: options)
                    print("[CamTrackAE] demo take ready: \(info.name) \(info.videoWidth)x\(info.videoHeight)")
                } catch {
                    print("[CamTrackAE] demo generation failed: \(error)")
                }
            }
            TakeLibrary.shared.reload()
        }
        print("[CamTrackAE] takes in library: \(TakeStorage.loadSummaries().count)")
    }
}
