import Foundation
import SceneKit

// Confirms SceneKit reads the bundled models the way Sources/Models.swift expects:
// front along -z, up +y, with the material and part names the game looks up.
func check(_ ok: Bool, _ name: String, _ detail: Any = "") {
    print(ok ? "PASS" : "FAIL", name, detail)
    if !ok { exit(1) }
}

func load(_ name: String, length: Float) throws -> (node: SCNNode, low: SIMD3<Float>, high: SIMD3<Float>, materials: Set<String>) {
    let scene = try SCNScene(url: URL(fileURLWithPath: "Resources/\(name).usdz"))
    let model = SCNNode()
    scene.rootNode.childNodes.forEach { model.addChildNode($0) }
    let (a, b) = model.boundingBox
    let unit = length / Float(b.z - a.z)
    var materials = Set<String>()
    model.enumerateHierarchy { node, _ in node.geometry?.materials.forEach { materials.insert($0.name ?? "?") } }
    let low = SIMD3(Float(a.x), Float(a.y), Float(a.z)) * unit
    let high = SIMD3(Float(b.x), Float(b.y), Float(b.z)) * unit
    print(name, "bounds", low, high, "unit factor", unit, materials.sorted())
    return (model, low, high, materials)
}
func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.01 }

let rifle = try load("scar_l", length: 0.892)
check(near(rifle.low.z, -0.535), "rifle muzzle points to -z", rifle.low.z)
check(near(rifle.high.z, 0.357), "rifle stock points to +z", rifle.high.z)
check(near(rifle.high.y, 0.1095), "rifle optic is on top", rifle.high.y)
check(rifle.materials.contains { $0.contains("RedDot") }, "rifle has the red dot")

let pistol = try load("glock", length: 0.2032)
check(near(pistol.low.z, -0.0953), "pistol muzzle points to -z", pistol.low.z)
check(near(pistol.high.y, 0.0130), "pistol sights are on top", pistol.high.y)
check(pistol.low.y < -0.11, "pistol grip points down", pistol.low.y)

for (name, gun) in [("rifle", rifle), ("pistol", pistol)] {
    for part in ["Part_Slide", "Part_Magazine"] {
        let node = gun.node.childNode(withName: part, recursively: true)
        var meshes = 0
        node?.enumerateHierarchy { n, _ in if n.geometry != nil { meshes += 1 } }
        check(meshes > 0, "\(name) has a movable \(part)")
    }
}

let drone = try load("drone", length: 0.56)
check(drone.low.y < -0.08 && drone.high.y < 0.08, "drone legs point down", (drone.low.y, drone.high.y))
check(drone.materials.contains { $0.contains("BladeRed") } && drone.materials.contains { $0.contains("BladeBlue") },
      "drone has both blade materials")
var rotors: [SCNNode] = []
drone.node.enumerateHierarchy { node, _ in
    if node.name?.hasPrefix("Rotor_") == true, node.parent?.name?.hasPrefix("Rotor_") != true { rotors.append(node) }
}
check(rotors.count == 4, "drone has four rotors", rotors.map { $0.name ?? "?" })
for rotor in rotors {
    // The pivot must be at the motor, otherwise the blades would orbit the body.
    let p = rotor.simdConvertPosition(.zero, to: drone.node)
    let size = drone.node.boundingBox.max.z - drone.node.boundingBox.min.z
    check(simd_length(SIMD2(p.x, p.z)) / Float(size) > 0.3, "rotor pivot is at its motor", p)
}
