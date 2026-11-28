import ARKit
import SwiftUI
import UIKit

/// Hosts the controller's ARSCNView. Markers are placed with the marker button only (tapping the picture does nothing).
struct ARViewContainer: UIViewRepresentable {
    let controller: ARCaptureController

    func makeUIView(context: Context) -> ARSCNView {
        controller.sceneView
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}
