import ARKit
import SceneKit
import UIKit

/// Draws detected planes and placed markers in the AR preview.
final class SceneVisualizer: NSObject, ARSCNViewDelegate {
    var showPlanes = true

    func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        if let plane = anchor as? ARPlaneAnchor {
            let node = SCNNode()
            let child = SCNNode(geometry: makePlaneGeometry(vertical: plane.alignment == .vertical))
            child.name = "plane"
            update(child, with: plane)
            node.addChildNode(child)
            node.isHidden = !showPlanes
            return node
        }
        if let name = anchor.name, name.hasPrefix(ARCaptureController.nullPrefix) {
            return makeNullNode()
        }
        return nil
    }

    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let plane = anchor as? ARPlaneAnchor,
              let child = node.childNode(withName: "plane", recursively: false) else { return }
        update(child, with: plane)
        node.isHidden = !showPlanes
    }

    private func makePlaneGeometry(vertical: Bool) -> SCNPlane {
        let geometry = SCNPlane(width: 0.1, height: 0.1)
        let material = SCNMaterial()
        material.diffuse.contents = (vertical ? UIColor.systemOrange : UIColor.systemTeal).withAlphaComponent(0.22)
        material.isDoubleSided = true
        material.lightingModel = .constant
        material.writesToDepthBuffer = false
        geometry.materials = [material]
        return geometry
    }

    private func update(_ node: SCNNode, with plane: ARPlaneAnchor) {
        guard let geometry = node.geometry as? SCNPlane else { return }
        geometry.width = CGFloat(max(plane.planeExtent.width, 0.01))
        geometry.height = CGFloat(max(plane.planeExtent.height, 0.01))
        node.simdPosition = plane.center
        node.simdOrientation = simd_quatf(angle: plane.planeExtent.rotationOnYAxis, axis: SIMD3<Float>(0, 1, 0))
            * simd_quatf(angle: -Float.pi / 2, axis: SIMD3<Float>(1, 0, 0))
    }

    private func makeNullNode() -> SCNNode {
        let root = SCNNode()
        let sphere = SCNSphere(radius: 0.012)
        sphere.firstMaterial?.diffuse.contents = UIColor.white
        sphere.firstMaterial?.lightingModel = .constant
        root.addChildNode(SCNNode(geometry: sphere))
        let colors: [UIColor] = [.systemRed, .systemGreen, .systemBlue]
        for (index, color) in colors.enumerated() {
            let cylinder = SCNCylinder(radius: 0.002, height: 0.08)
            cylinder.firstMaterial?.diffuse.contents = color
            cylinder.firstMaterial?.lightingModel = .constant
            let axis = SCNNode(geometry: cylinder)
            switch index {
            case 0:
                axis.eulerAngles = SCNVector3(0, 0, -Float.pi / 2)
                axis.position = SCNVector3(0.04, 0, 0)
            case 1:
                axis.position = SCNVector3(0, 0.04, 0)
            default:
                axis.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
                axis.position = SCNVector3(0, 0, 0.04)
            }
            root.addChildNode(axis)
        }
        return root
    }
}
