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

let id = UUID()
let data = try! JSONEncoder().encode(NetMessage.hello(id: "a", name: "Tim", arSession: id))
if case .hello(let a, let n, let s) = try! JSONDecoder().decode(NetMessage.self, from: data) {
    check(a == "a" && n == "Tim" && s == id, "message round trip")
} else { check(false, "message round trip") }
