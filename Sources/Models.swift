import SceneKit
import UIKit

/// Every 3D object is built from primitives in code.
enum Models {
    static let accents: [UIColor] = [
        UIColor(red: 0.1, green: 0.95, blue: 0.85, alpha: 1),
        UIColor(red: 1.0, green: 0.55, blue: 0.1, alpha: 1),
        UIColor(red: 0.7, green: 0.35, blue: 1.0, alpha: 1)
    ]

    static func metal(_ white: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(white: white, alpha: 1)
        m.metalness.contents = 0.6
        m.roughness.contents = 0.45
        return m
    }

    static func glow(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        return m
    }

    private static func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial,
                            _ x: Float, _ y: Float, _ z: Float) -> SCNNode {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: min(w, h) * 0.18)
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(x, y, z)
        return n
    }

    /// Cylinder lying along the barrel axis (z).
    private static func rod(_ r: CGFloat, _ l: CGFloat, _ m: SCNMaterial,
                            _ x: Float, _ y: Float, _ z: Float) -> SCNNode {
        let g = SCNCylinder(radius: r, height: l)
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.eulerAngles.x = .pi / 2
        n.position = SCNVector3(x, y, z)
        return n
    }

    /// Height of the sight line above the gun's origin.
    static let sightHeight: Float = 0.052

    /// Gun pointing along -z. Has a child named "muzzle".
    static func gun(_ weapon: Int) -> SCNNode {
        let root = SCNNode()
        let dark = metal(0.12)
        let mid = metal(0.38)
        let light = glow(accents[weapon])
        func add(_ n: SCNNode) { root.addChildNode(n) }

        add(box(0.036, 0.048, 0.17, mid, 0, 0, 0))
        let grip = box(0.026, 0.075, 0.034, dark, 0, -0.055, 0.05)
        grip.eulerAngles.x = 0.3
        add(grip)

        var tip: Float = -0.3
        switch weapon {
        case 0:
            add(box(0.03, 0.034, 0.13, dark, 0, 0.002, -0.14))
            add(rod(0.007, 0.1, mid, 0, 0.004, -0.24))
            add(box(0.022, 0.07, 0.036, dark, 0, -0.05, -0.04))
            add(box(0.038, 0.005, 0.11, light, 0, 0.008, -0.02))
            tip = -0.29
        case 1:
            add(rod(0.013, 0.2, dark, -0.014, 0.006, -0.17))
            add(rod(0.013, 0.2, dark, 0.014, 0.006, -0.17))
            add(box(0.046, 0.03, 0.075, mid, 0, -0.02, -0.16))
            for i in 0..<3 { add(box(0.04, 0.03, 0.006, light, 0, 0.004, 0.03 - Float(i) * 0.02)) }
            tip = -0.27
        default:
            add(rod(0.009, 0.32, dark, 0, 0.006, -0.24))
            for i in 0..<4 {
                let coil = SCNTorus(ringRadius: 0.017, pipeRadius: 0.0035)
                coil.materials = [light]
                let n = SCNNode(geometry: coil)
                n.eulerAngles.x = .pi / 2
                n.position = SCNVector3(0, 0.006, -0.16 - Float(i) * 0.055)
                add(n)
            }
            tip = -0.41
        }

        // Open ring sight; the HUD draws the dot in its centre.
        add(box(0.012, 0.018, 0.02, dark, 0, 0.03, -0.02))
        let ring = SCNTorus(ringRadius: 0.0165, pipeRadius: 0.0022)
        ring.materials = [dark]
        let ringNode = SCNNode(geometry: ring)
        ringNode.eulerAngles.x = .pi / 2
        ringNode.position = SCNVector3(0, sightHeight, -0.02)
        add(ringNode)

        let muzzle = SCNNode()
        muzzle.name = "muzzle"
        muzzle.position = SCNVector3(0, 0.005, tip)
        add(muzzle)
        return root
    }

    /// Hovering enemy; its eye looks along -z.
    static func drone() -> SCNNode {
        let root = SCNNode()
        let core = SCNSphere(radius: 0.1)
        core.materials = [metal(0.18)]
        root.addChildNode(SCNNode(geometry: core))

        let ring = SCNTorus(ringRadius: 0.17, pipeRadius: 0.014)
        ring.materials = [metal(0.5)]
        let ringNode = SCNNode(geometry: ring)
        ringNode.eulerAngles.z = 0.25
        ringNode.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 3)))
        root.addChildNode(ringNode)

        let eye = SCNSphere(radius: 0.04)
        eye.materials = [glow(UIColor(red: 1, green: 0.15, blue: 0.25, alpha: 1))]
        let eyeNode = SCNNode(geometry: eye)
        eyeNode.position.z = -0.08
        root.addChildNode(eyeNode)

        for x: Float in [-0.13, 0.13] {
            root.addChildNode(box(0.03, 0.12, 0.05, metal(0.3), x, 0, 0.02))
        }
        return root
    }

    static func crate() -> SCNNode {
        let root = SCNNode()
        let color = UIColor(red: 0.25, green: 0.65, blue: 1, alpha: 1)
        let body = box(0.24, 0.16, 0.18, metal(0.25), 0, 0, 0)
        body.addChildNode(box(0.246, 0.025, 0.186, glow(color), 0, 0.02, 0))
        body.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 6)))
        root.addChildNode(body)

        let text = SCNText(string: "+", extrusionDepth: 0)
        text.font = .systemFont(ofSize: 10, weight: .bold)
        text.flatness = 0.3
        let material = glow(.white)
        material.readsFromDepthBuffer = false   // label stays visible through furniture
        text.materials = [material]
        let label = SCNNode(geometry: text)
        label.name = "label"
        label.scale = SCNVector3(0.01, 0.01, 0.01)
        label.position = SCNVector3(-0.1, 0.12, 0)
        label.renderingOrder = 50
        let holder = SCNNode()
        holder.constraints = [SCNBillboardConstraint()]
        holder.addChildNode(label)
        root.addChildNode(holder)
        return root
    }

    static func bolt() -> SCNNode {
        let g = SCNSphere(radius: 0.035)
        g.segmentCount = 12
        g.materials = [glow(UIColor(red: 1, green: 0.25, blue: 0.3, alpha: 1))]
        return SCNNode(geometry: g)
    }

    static func tracer(from a: SIMD3<Float>, to b: SIMD3<Float>, color: UIColor) -> SCNNode {
        let len = simd_distance(a, b)
        let g = SCNCylinder(radius: 0.004, height: CGFloat(len))
        g.radialSegmentCount = 6
        g.materials = [glow(color)]
        let n = SCNNode(geometry: g)
        n.simdPosition = (a + b) / 2
        if len > 0.001 {
            let dir = (b - a) / len
            // The from/to initializer is undefined for exactly opposite vectors.
            n.simdOrientation = dir.y < -0.999
                ? simd_quatf(angle: .pi, axis: [1, 0, 0])
                : simd_quatf(from: [0, 1, 0], to: dir)
        }
        n.runAction(.sequence([.fadeOut(duration: 0.12), .removeFromParentNode()]))
        return n
    }

    static func burst(at p: SIMD3<Float>, color: UIColor, count: Int, size: CGFloat, reach: Float) -> SCNNode {
        let root = SCNNode()
        root.simdPosition = p
        let g = SCNSphere(radius: size)
        g.segmentCount = 6
        g.materials = [glow(color)]
        for _ in 0..<count {
            let n = SCNNode(geometry: g)
            let d = SCNVector3(Float.random(in: -reach...reach), Float.random(in: -reach...reach),
                               Float.random(in: -reach...reach))
            n.runAction(.group([.move(by: d, duration: 0.35), .fadeOut(duration: 0.35)]))
            root.addChildNode(n)
        }
        root.runAction(.sequence([.wait(duration: 0.4), .removeFromParentNode()]))
        return root
    }
}
