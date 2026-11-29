import ARKit
import SwiftUI
import UIKit

/// Hosts the controller's ARSCNView. Markers are placed with the marker button only (tapping the picture does nothing).
struct ARViewContainer: UIViewRepresentable {
    let controller: ARCaptureController
    /// Rounded corners of the small picture, done by the view's own layer: a SwiftUI clip would draw the camera
    /// image offscreen once more on every frame.
    var cornerRadius: CGFloat = 0

    func makeUIView(context: Context) -> ARSCNView {
        let view = controller.sceneView
        Self.round(view, cornerRadius)
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        Self.round(uiView, cornerRadius)
    }

    private static func round(_ view: UIView, _ radius: CGFloat) {
        guard view.layer.cornerRadius != radius else { return }
        view.layer.cornerRadius = radius
        view.layer.cornerCurve = .continuous
        view.layer.masksToBounds = radius > 0
    }
}
