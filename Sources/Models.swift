import SceneKit
import UIKit

/// Guns and the drone come from Blender (Art/*.py); the rest is built from primitives.
enum Models {
    static let accents: [UIColor] = [
        UIColor(red: 0.1, green: 0.95, blue: 0.85, alpha: 1),
        UIColor(red: 1.0, green: 0.85, blue: 0.35, alpha: 1)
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

    /// Loads a bundled model and sizes it to `length` metres front to back, which also cancels
    /// any unit conversion done by the importer.
    private static func load(_ name: String, length: Float) -> SCNNode? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "usdz"),
              let scene = try? SCNScene(url: url) else { return nil }
        let model = SCNNode()
        scene.rootNode.childNodes.forEach { model.addChildNode($0) }
        let (low, high) = model.boundingBox
        guard high.z > low.z else { return nil }
        let scale = length / (high.z - low.z)
        model.scale = SCNVector3(scale, scale, scale)
        return model
    }

    /// Real guns are modelled at real size (Art/*.py). Shrinking one and its distance to the
    /// eye together looks identical, and keeps the barrel from poking into nearby people.
    private static let gunScale: Float = 0.6
    private static let rifleLength: Float = 0.892

    private static let rifle: SCNNode? = {
        guard let model = load("scar_l", length: rifleLength * gunScale) else { return nil }
        // The sight's dot must stay bright red whatever the room lighting is.
        model.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] where material.name?.contains("RedDot") == true {
                material.lightingModel = .constant
                material.diffuse.contents = UIColor.red
            }
        }
        return model
    }()

    private static let pistol = load("glock", length: 0.2032 * gunScale)

    /// A gun in the player's hands. Points along -z; `slide` and `magazine` move for the animations.
    final class Gun {
        let root = SCNNode()
        let muzzle = SCNNode()
        let port = SCNNode()          // where empty cases fly out
        let hip: SIMD3<Float>
        let sights: SIMD3<Float>
        let shellLength: CGFloat
        private let slide: Part?
        private let magazine: Part?

        /// A moving piece of the model and its full travel, in the coordinates of its own parent.
        private struct Part {
            let node: SCNNode
            let rest: SIMD3<Float>
            let travel: SIMD3<Float>
            func move(_ amount: Float) { node.simdPosition = rest + travel * amount }
        }

        init(_ weapon: Int) {
            let isRifle = weapon == 0
            let scale = Models.gunScale
            hip = (isRifle ? SIMD3<Float>(0.155, -0.165, -0.5) : SIMD3(0.10, -0.085, -0.42)) * scale
            sights = (isRifle ? SIMD3<Float>(0, -0.088, -0.42) : SIMD3(0, -0.0132, -0.42)) * scale
            muzzle.simdPosition = SIMD3<Float>(0, 0, isRifle ? -0.54 : -0.097) * scale
            port.simdPosition = (isRifle ? SIMD3<Float>(0.026, 0, -0.027) : SIMD3(0.012, 0.006, 0.002)) * scale
            shellLength = CGFloat((isRifle ? 0.045 : 0.019) * scale)
            root.addChildNode(muzzle)
            root.addChildNode(port)
            let base = root
            if let model = (isRifle ? Models.rifle : Models.pistol)?.clone() { base.addChildNode(model) }

            func part(_ name: String, _ travel: SIMD3<Float>) -> Part? {
                // Depth-first search meets the outer node first, which is the one holding the part's meshes.
                guard let node = base.childNode(withName: name, recursively: true), let parent = node.parent else { return nil }
                return Part(node: node, rest: node.simdPosition, travel: parent.simdConvertVector(travel * scale, from: base))
            }
            slide = part("Part_Slide", [0, 0, isRifle ? 0.070 : 0.032])
            magazine = part("Part_Magazine", isRifle ? [0, -0.26, -0.02] : [0, -0.224, 0.052])
        }

        func animate(slide slideAmount: Float, drop: Float) {
            slide?.move(slideAmount)
            magazine?.move(drop)
            magazine?.node.isHidden = drop > 0.97   // the old one is gone, the new one not yet in hand
        }
    }

    /// Brass case thrown to the right of the gun.
    static func shell(at start: SIMD3<Float>, velocity: SIMD3<Float>, length: CGFloat) -> SCNNode {
        let g = SCNCylinder(radius: length * 0.13, height: length)
        g.radialSegmentCount = 10
        g.materials = [brass]
        let n = SCNNode(geometry: g)
        n.simdPosition = start
        let fall = SCNAction.customAction(duration: 0.7) { node, time in
            let t = Float(time)
            node.simdPosition = start + velocity * t + SIMD3(0, -4.9, 0) * t * t
        }
        let spin = SCNAction.rotateBy(x: 9, y: 3, z: 14, duration: 0.7)
        n.runAction(.sequence([.group([fall, spin]), .removeFromParentNode()]))
        return n
    }

    private static let brass: SCNMaterial = {
        let m = metal(1)
        m.diffuse.contents = UIColor(red: 0.85, green: 0.62, blue: 0.25, alpha: 1)
        return m
    }()

    /// The rifle's model carries its own dot, so the HUD must not draw a second one over it.
    static func hasRedDot(_ weapon: Int) -> Bool { weapon == 0 && rifle != nil }

    private static let quadcopter: SCNNode? = {
        guard let model = load("drone", length: 0.56) else { return nil }
        // See-through blades: unlit, visible from below, and never hiding what is behind them.
        func blade(_ color: UIColor, _ alpha: CGFloat) -> SCNMaterial {
            let m = glow(color)
            m.transparency = alpha
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
            return m
        }
        let red = blade(UIColor(red: 0.95, green: 0.3, blue: 0.25, alpha: 1), 0.55)
        let blue = blade(UIColor(red: 0.7, green: 0.92, blue: 1, alpha: 1), 0.4)
        model.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            geometry.materials = geometry.materials.map {
                if $0.name?.contains("BladeRed") == true { return red }
                if $0.name?.contains("BladeBlue") == true { return blue }
                return $0
            }
        }
        return model
    }()

    /// Hovering enemy; its cameras look along -z.
    static func drone() -> SCNNode {
        let root = SCNNode()
        guard let model = quadcopter?.clone() else { return root }
        root.addChildNode(model)
        var direction: CGFloat = 1
        model.enumerateHierarchy { node, _ in
            // The importer may wrap each rotor in a parent of the same name: spin only the outer one.
            guard node.name?.hasPrefix("Rotor_") == true,
                  node.parent?.name?.hasPrefix("Rotor_") != true else { return }
            let axis = (node.parent ?? model).simdConvertVector([0, 1, 0], from: model)
            node.runAction(.repeatForever(.rotate(by: direction * .pi * 2, around: SCNVector3(axis.x, axis.y, axis.z),
                                                  duration: 0.22)))
            direction = -direction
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
