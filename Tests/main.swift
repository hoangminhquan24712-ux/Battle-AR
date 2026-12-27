import Foundation
import simd

// Compiled in CI together with Sources/Core.swift and run on the Mac host.
func check(_ ok: Bool, _ name: String) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { exit(1) }
}

let o = SIMD3<Float>(0, 0, 0)
let fwd = SIMD3<Float>(0, 0, -1)

check(Geo.raySphere(origin: o, dir: fwd, center: [0.1, 0, -3], radius: 0.2) != nil, "sphere ahead is hit")
check(Geo.raySphere(origin: o, dir: fwd, center: [0.5, 0, -3], radius: 0.2) == nil, "sphere to the side is missed")
check(Geo.raySphere(origin: o, dir: fwd, center: [0, 0, 3], radius: 0.2) == nil, "sphere behind is missed")

let seg = Geo.raySegment(origin: o, dir: fwd, p: [0.2, 1, -4], q: [0.2, -1, -4])
check(abs(seg.gap - 0.2) < 0.001 && abs(seg.along - 4) < 0.001, "ray to vertical segment")

// Opponent 4 m away, facing us, phone slightly above our aim line: chest shot.
let facing = SIMD3<Float>(0, 0, 1)
if case .torso? = Geo.rayPlayer(origin: o, dir: fwd, phone: [0, 0.4, -4], phoneForward: facing) {
    check(true, "torso hit")
} else { check(false, "torso hit") }
if case .head? = Geo.rayPlayer(origin: o, dir: fwd, phone: [0, -0.12, -4], phoneForward: facing) {
    check(true, "head hit")
} else { check(false, "head hit") }
check(Geo.rayPlayer(origin: o, dir: fwd, phone: [1, 0.4, -4], phoneForward: facing) == nil, "player to the side is missed")
check(Geo.rayPlayer(origin: o, dir: fwd, phone: [0, 0.4, 4], phoneForward: fwd) == nil, "player behind is missed")

let rest = Motion.Reload(tilt: 0, drop: 0, slide: 0)
check(Motion.reload(0) == rest && Motion.reload(1) == rest, "reload starts and ends at rest")
check(Motion.reload(0.41).drop > 0.99 && Motion.reload(0.70).drop == 0, "magazine leaves and returns")
check(Motion.reload(0.81).slide > 0.99, "slide is racked after the magazine is in")
check((0..<1000).allSatisfy { abs(Motion.reload(Float($0) / 1000).drop - Motion.reload(Float($0 + 1) / 1000).drop) < 0.02 },
      "magazine never jumps")
check(Motion.lowered(0) == 0 && Motion.lowered(0.5) == 1 && Motion.lowered(1) == 0, "gun is out of view at the swap point")
check(Weapon.all.enumerated().allSatisfy { $0.offset == $0.element.id }, "weapon ids match their positions")

let id = UUID()
let data = try! JSONEncoder().encode(NetMessage.hello(id: "a", name: "Tim", arSession: id))
if case .hello(let a, let n, let s) = try! JSONDecoder().decode(NetMessage.self, from: data) {
    check(a == "a" && n == "Tim" && s == id, "message round trip")
} else { check(false, "message round trip") }
