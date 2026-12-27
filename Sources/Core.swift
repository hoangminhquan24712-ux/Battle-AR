import Foundation
import simd

// Pure game rules: no ARKit/UIKit here so CI can test this file on its own.

struct Weapon: Equatable {
    let id: Int
    let name: String
    let damage: Int          // per pellet
    let interval: Double     // seconds between shots
    let magazine: Int
    let reserve: Int
    let reloadTime: Double
    let pellets: Int
    let spread: Float        // radians, hip fire
    let zoom: Double
    let automatic: Bool

    static let all: [Weapon] = [
        Weapon(id: 0, name: "PULSE-7", damage: 12, interval: 0.11, magazine: 30, reserve: 90,
               reloadTime: 1.6, pellets: 1, spread: 0.018, zoom: 1.5, automatic: true),
        Weapon(id: 1, name: "NOVA", damage: 9, interval: 0.75, magazine: 6, reserve: 24,
               reloadTime: 2.2, pellets: 8, spread: 0.07, zoom: 1.2, automatic: false),
        Weapon(id: 2, name: "LANCE", damage: 70, interval: 1.1, magazine: 5, reserve: 15,
               reloadTime: 2.4, pellets: 1, spread: 0.03, zoom: 2.6, automatic: false)
    ]
}

enum NetMessage: Codable {
    case hello(id: String, name: String, arSession: UUID)
    case start(duration: Double)
    case fire(weapon: Int)
    case hit(target: String, damage: Int)
    case died(killer: String)
    case respawned
}

enum Rules {
    static let maxHealth = 100
    static let respawnDelay = 5.0
    static let spawnProtection = 2.0
    static let matchDuration = 300.0

    static func droneCount(wave: Int) -> Int { min(1 + wave, 8) }
    static func droneFireDelay(wave: Int) -> Double { max(1.4, 3.6 - Double(wave) * 0.25) }
}

enum BodyHit { case head(Float), torso(Float) }   // distance along the ray

enum Geo {
    /// Closest approach between a ray and segment p-q. `dir` must be normalized.
    static func raySegment(origin: SIMD3<Float>, dir: SIMD3<Float>,
                           p: SIMD3<Float>, q: SIMD3<Float>) -> (gap: Float, along: Float) {
        let v = q - p
        let w = origin - p
        let b = dot(dir, v)
        let c = max(dot(v, v), 1e-6)
        let e = dot(dir, w)
        let f = dot(v, w)
        let det = c - b * b
        var s: Float = det > 1e-6 ? (b * f - c * e) / det : 0
        s = max(0, s)
        let t = min(1, max(0, (f + s * b) / c))
        s = max(0, t * b - e)
        let onRay = origin + dir * s
        let onSegment = p + v * t
        return (distance(onRay, onSegment), s)
    }

    static func raySphere(origin: SIMD3<Float>, dir: SIMD3<Float>,
                          center: SIMD3<Float>, radius: Float) -> Float? {
        let along = dot(center - origin, dir)
        guard along > 0 else { return nil }
        return distance(origin + dir * along, center) <= radius ? along : nil
    }

    /// Estimates the body of someone holding a phone: they stand behind it, and it is
    /// roughly at chest-to-chin height.
    static func rayPlayer(origin: SIMD3<Float>, dir: SIMD3<Float>,
                          phone: SIMD3<Float>, phoneForward: SIMD3<Float>) -> BodyHit? {
        var back = SIMD3<Float>(-phoneForward.x, 0, -phoneForward.z)
        let len = length(back)
        back = len > 0.01 ? back / len : .zero
        let body = phone + back * 0.35
        if let d = raySphere(origin: origin, dir: dir, center: body + SIMD3(0, 0.12, 0), radius: 0.17) {
            return .head(d)
        }
        let r = raySegment(origin: origin, dir: dir,
                           p: body + SIMD3(0, -0.1, 0), q: body + SIMD3(0, -1.3, 0))
        return r.along > 0.2 && r.gap <= 0.32 ? .torso(r.along) : nil
    }

    static func angle(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(min(1, max(-1, dot(normalize(a), normalize(b)))))
    }
}
