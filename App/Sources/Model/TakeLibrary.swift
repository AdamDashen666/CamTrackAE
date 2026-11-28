import Foundation
import Combine

/// List of recorded takes shown in the library. Use from the main thread.
final class TakeLibrary: ObservableObject {
    static let shared = TakeLibrary()

    @Published private(set) var takes: [TakeSummary] = []

    func reload() {
        let list = TakeStorage.loadSummaries()
        if Thread.isMainThread {
            takes = list
        } else {
            DispatchQueue.main.async { self.takes = list }
        }
    }

    func delete(_ take: TakeSummary) {
        do {
            try TakeStorage.delete(name: take.name)
        } catch {
            print("[CamTrackAE] delete failed: \(error)")
        }
        reload()
    }
}
