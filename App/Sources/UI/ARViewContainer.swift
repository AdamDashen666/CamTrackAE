import ARKit
import SwiftUI
import UIKit

/// Hosts the controller's ARSCNView; a tap places a marker (null) on the surface under the finger.
struct ARViewContainer: UIViewRepresentable {
    let controller: ARCaptureController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> ARSCNView {
        let view = controller.sceneView
        let alreadyInstalled = (view.gestureRecognizers ?? []).contains { $0 is MarkerTapRecognizer }
        if !alreadyInstalled {
            let tap = MarkerTapRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
            view.addGestureRecognizer(tap)
        }
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    final class Coordinator: NSObject {
        let controller: ARCaptureController

        init(controller: ARCaptureController) {
            self.controller = controller
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            controller.placeNull(at: recognizer.location(in: view))
        }
    }
}

final class MarkerTapRecognizer: UITapGestureRecognizer {}
