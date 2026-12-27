import ARKit
import AVFoundation
import MultipeerConnectivity
import SceneKit
import UIKit
import Vision

struct Player: Identifiable {
    let id: String
    var name: String
    var arSession: UUID
    var kills = 0
    var deaths = 0
    var alive = true
    var synced = false
}

/// Owns the AR session and all game state. Everything runs on the main thread except person detection.
final class Game: NSObject, ObservableObject {
    enum Phase { case menu, lobby, playing, ended }

    private final class Drone {
        let node = Models.drone()
        var health = 60
        var goal = SIMD3<Float>.zero
        var nextMove = 0.0
        var nextShot = 0.0
    }
    private struct Bolt { let node: SCNNode; let velocity: SIMD3<Float>; let expires: Double }
    private final class Crate { let node = Models.crate(); var shownMeters = -1 }

    // UI state. Assigned only when a value changes, to avoid redrawing SwiftUI every frame.
    @Published private(set) var phase = Phase.menu
    @Published private(set) var solo = true
    @Published private(set) var paused = false
    @Published private(set) var health = Rules.maxHealth
    @Published private(set) var weapon = Weapon.all[0]
    @Published private(set) var selected = 0     // changes at once on a tap; `weapon` follows mid-animation
    @Published private(set) var magazine = Weapon.all[0].magazine
    @Published private(set) var reserve = Weapon.all[0].reserve
    @Published private(set) var reloading = false
    @Published private(set) var aiming = false
    @Published private(set) var torch = false
    @Published private(set) var secondsShown = 0
    @Published private(set) var score = 0
    @Published private(set) var wave = 0
    @Published private(set) var kills = 0
    @Published private(set) var deaths = 0
    @Published private(set) var players: [Player] = []
    @Published private(set) var respawnIn = 0
    @Published private(set) var onTarget = false
    @Published private(set) var hitMarks = 0
    @Published private(set) var hurtMarks = 0
    @Published private(set) var notice = ""
    @Published private(set) var trackingHint = ""

    let view = ARSCNView()
    private let network = Network()
    private let sound = Sound()
    private let haptic = UIImpactFeedbackGenerator(style: .medium)
    private let visionQueue = DispatchQueue(label: "person-detection", qos: .userInitiated)

    private var link: CADisplayLink?
    private var clock = 0.0            // game time; stops while a solo game is paused
    private var lastTimestamp = 0.0
    private var endsAt = 0.0
    private var peerIDs: [MCPeerID: String] = [:]
    private var bodies: [UUID: simd_float4x4] = [:]   // AR session id -> phone transform
    private var ammo: [Int: (Int, Int)] = [:]
    private var gun = Models.Gun(0)
    private var recoil: Float = 0
    private var slideKick: Float = 0
    private var swapping = false
    private var swapStart = 0.0
    private var reloadClicks = 0
    private var aimBlend: Float = 0
    private var triggerHeld = false
    private var triggerSpent = false
    private var nextShot = 0.0
    private var reloadDone = 0.0
    private var respawnAt = 0.0
    private var protectedUntil = 0.0
    private var drones: [Drone] = []
    private var bolts: [Bolt] = []
    private var crates: [Crate] = []
    private var nextWaveAt = 0.0
    private var nextCrateAt = 0.0
    private var nextVision = 0.0
    private var visionBusy = false
    private var personInSight = false
    private var noticeUntil = 0.0

    var alive: Bool { health > 0 }

    override init() {
        super.init()
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = true
        view.autoenablesDefaultLighting = true
        view.session.delegate = self
        network.onConnect = { [weak self] peer in
            guard let self else { return }
            self.network.send(.hello(id: self.network.myID, name: self.myName,
                                     arSession: self.view.session.identifier), to: [peer])
        }
        network.onDisconnect = { [weak self] peer in
            guard let self, let id = self.peerIDs.removeValue(forKey: peer) else { return }
            if let p = self.players.first(where: { $0.id == id }) { self.say("\(p.name) đã rời phòng") }
            self.players.removeAll { $0.id == id }
        }
        network.onMessage = { [weak self] in self?.receive($0, from: $1) }
        network.onCollaboration = { [weak self] body in
            guard let data = try? NSKeyedUnarchiver.unarchivedObject(
                ofClass: ARSession.CollaborationData.self, from: body) else { return }
            self?.view.session.update(with: data)
        }
    }

    private(set) var myName = "Player"

    // MARK: Flow

    func startSolo() {
        solo = true
        runSession()
        beginMatch(duration: 0)
    }

    func openLobby(name: String, room: String) {
        solo = false
        myName = name.isEmpty ? "Player" : name
        players = []
        peerIDs = [:]
        bodies = [:]
        runSession()
        network.start(name: myName, room: room)
        phase = .lobby
    }

    func startMultiplayer() {
        network.send(.start(duration: Rules.matchDuration))
        beginMatch(duration: Rules.matchDuration)
    }

    func playAgain() {
        if solo { beginMatch(duration: 0) } else { clearWorld(); phase = .lobby }
    }

    func leave() {
        network.stop()
        clearWorld()
        setTorch(false)
        link?.invalidate()
        link = nil
        view.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
        paused = false
        phase = .menu
    }

    func togglePause() { paused.toggle(); triggerHeld = false }

    private func runSession() {
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        config.isCollaborationEnabled = !solo
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            config.frameSemantics.insert(.personSegmentationWithDepth)
        }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        UIApplication.shared.isIdleTimerDisabled = true
        sound.activate()
        lastTimestamp = 0
        link?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func beginMatch(duration: Double) {
        clearWorld()
        ammo = [:]
        score = 0
        kills = 0
        deaths = 0
        wave = 0
        health = Rules.maxHealth
        respawnIn = 0
        paused = false
        aiming = false
        for i in players.indices {
            players[i].kills = 0
            players[i].deaths = 0
            players[i].alive = true
        }
        endsAt = duration > 0 ? clock + duration : 0
        secondsShown = Int(duration)
        nextWaveAt = clock + 3
        nextCrateAt = clock + 6
        protectedUntil = clock + 3
        nextShot = 0
        equip(Weapon.all[0], fresh: true)
        phase = .playing
        say(solo ? "Drone sắp tới. Di chuyển để né đạn!" : "Trận đấu bắt đầu!")
    }

    private func clearWorld() {
        drones.forEach { $0.node.removeFromParentNode() }
        bolts.forEach { $0.node.removeFromParentNode() }
        crates.forEach { $0.node.removeFromParentNode() }
        drones = []
        bolts = []
        crates = []
        gun.root.removeFromParentNode()
        swapping = false
        triggerHeld = false
        reloading = false
        onTarget = false
        personInSight = false
    }

    private func finish() {
        clearWorld()
        aiming = false
        phase = .ended
    }

    // MARK: Controls

    func trigger(_ down: Bool) {
        triggerHeld = down
        if down { triggerSpent = false }
    }

    func toggleAim() { if alive { aiming.toggle() } }

    func select(_ id: Int) {
        guard phase == .playing, alive, !swapping, id != weapon.id, Weapon.all.indices.contains(id) else { return }
        selected = id
        swapping = true
        swapStart = clock
        reloading = false
        aiming = false
        sound.play(.reload)
    }

    /// Puts a gun in hand at once. `select` calls this halfway through its animation.
    private func equip(_ new: Weapon, fresh: Bool = false) {
        if !fresh { ammo[weapon.id] = (magazine, reserve) }
        weapon = new
        selected = new.id
        (magazine, reserve) = ammo[new.id] ?? (new.magazine, new.reserve)
        reloading = false
        nextShot = max(nextShot, clock + 0.3)
        gun.root.removeFromParentNode()
        gun = Models.Gun(new.id)
        recoil = 0
        slideKick = 0
        view.pointOfView?.addChildNode(gun.root)
    }

    func reload() {
        guard phase == .playing, alive, !reloading, !swapping, magazine < weapon.magazine else { return }
        guard reserve > 0 else { say("Hết đạn: hãy đi tới thùng tiếp tế"); return }
        reloading = true
        reloadClicks = 0
        aiming = false
        reloadDone = clock + weapon.reloadTime
        sound.play(.reload)
    }

    func toggleTorch() { setTorch(!torch) }

    private func setTorch(_ on: Bool) {
        guard torch != on, let device = AVCaptureDevice.default(for: .video), device.hasTorch,
              (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
        torch = on
    }

    // MARK: Loop

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTimestamp == 0 ? 0 : min(link.timestamp - lastTimestamp, 0.1)
        lastTimestamp = link.timestamp
        if !notice.isEmpty, link.timestamp > noticeUntil { notice = "" }
        guard let frame = view.session.currentFrame else { return }
        if solo && paused { return }
        clock += dt
        guard phase == .playing else { return }

        let camera = frame.camera.transform
        let eye = camera.position
        if gun.root.parent == nil { view.pointOfView?.addChildNode(gun.root) }

        if !solo {
            detectPeople(frame)
            let remaining = max(0, Int((endsAt - clock).rounded(.up)))
            if secondsShown != remaining { secondsShown = remaining }
            if clock >= endsAt { finish(); return }
        }

        updateLife()
        updateWeapon(camera, dt: Float(dt))
        updateCrates(eye)
        if solo {
            updateDrones(eye, dt: Float(dt))
            updateBolts(eye, dt: Float(dt))
            if !alive { finish(); return }
        }
        let locked = alive && findTarget(origin: eye, dir: camera.forward) != nil
        if locked != onTarget { onTarget = locked }
    }

    private func updateLife() {
        guard !solo, !alive else { return }
        let left = max(0, Int((respawnAt - clock).rounded(.up)))
        if respawnIn != left { respawnIn = left }
        if clock >= respawnAt {
            health = Rules.maxHealth
            protectedUntil = clock + Rules.spawnProtection
            ammo = [:]
            swapping = false
            equip(weapon, fresh: true)
            network.send(.respawned)
        }
    }

    private func updateWeapon(_ camera: simd_float4x4, dt: Float) {
        recoil = max(0, recoil - dt * 7)
        slideKick = max(0, slideKick - dt * 14)
        aimBlend += ((aiming ? 1 : 0) - aimBlend) * min(1, dt * 14)

        // Switching: lower the old gun, exchange the models out of view, raise the new one.
        var lowered: Float = 0
        if swapping {
            let progress = Float((clock - swapStart) / Motion.swapDuration)
            if progress >= 0.5, weapon.id != selected { equip(Weapon.all[selected]) }
            if progress >= 1 { swapping = false }
            lowered = Motion.lowered(min(1, progress))
        }

        var motion = Motion.Reload(tilt: 0, drop: 0, slide: 0)
        if reloading {
            let progress = Float(1 - (reloadDone - clock) / weapon.reloadTime)
            motion = Motion.reload(progress)
            if progress >= 0.66, reloadClicks == 0 { reloadClicks = 1; sound.play(.reload) }
            if progress >= 0.82, reloadClicks == 1 { reloadClicks = 2; sound.play(.reload) }
            if clock >= reloadDone {
                let moved = min(weapon.magazine - magazine, reserve)
                magazine += moved
                reserve -= moved
                reloading = false
            }
        }
        // The pistol's slide stays open on an empty magazine until it is released near the end of a reload.
        let released = reloading && clock > reloadDone - weapon.reloadTime * 0.18
        let lockedOpen = weapon.id == 1 && magazine == 0 && !released
        gun.animate(slide: max(slideKick, motion.slide, lockedOpen ? 1 : 0), drop: motion.drop)

        let hold = 1 - aimBlend
        var position = gun.hip + (gun.sights - gun.hip) * aimBlend
        position.y += Float(sin(clock * 1.7)) * 0.0012 * hold          // breathing
        position.z += recoil * 0.022
        position += SIMD3<Float>(-0.035, 0.035, -0.02) * motion.tilt    // bring the magazine well into view
        position.y -= 0.17 * lowered
        gun.root.simdPosition = position
        let pitch = recoil * 0.06 * hold + 0.22 * motion.tilt - 0.9 * lowered
        let yaw = 0.05 * hold + 0.25 * motion.tilt
        gun.root.simdEulerAngles = SIMD3<Float>(pitch, yaw, -0.45 * motion.tilt + 0.3 * lowered)
        gun.root.isHidden = !alive

        guard triggerHeld, alive, !reloading, !swapping, !paused, clock >= nextShot,
              weapon.automatic || !triggerSpent else { return }
        if magazine == 0 {
            if !triggerSpent { sound.play(.empty) }
            triggerSpent = true
            reload()
            return
        }
        triggerSpent = true
        nextShot = clock + weapon.interval
        shoot(camera)
    }

    private func shoot(_ camera: simd_float4x4) {
        magazine -= 1
        recoil = 1
        slideKick = 1
        haptic.impactOccurred()
        sound.play(weapon.id == 0 ? .rifle : .pistol)
        if !solo { network.send(.fire(weapon: weapon.id)) }

        let origin = camera.position
        let color = Models.accents[weapon.id]
        let muzzle = gun.muzzle.simdWorldPosition
        add(Models.burst(at: muzzle, color: color, count: 3, size: 0.005, reach: 0.03))

        let toss = camera.right * Float.random(in: 0.7...1.0) + camera.up * Float.random(in: 0.6...0.9)
        add(Models.shell(at: gun.port.simdWorldPosition, velocity: toss, length: gun.shellLength))

        let spread = weapon.spread * (aiming ? 0.15 : 1)
        let dx = Float.random(in: -spread...spread)
        let dy = Float.random(in: -spread...spread)
        let dir = normalize(camera.forward + camera.right * dx + camera.up * dy)
        let target = findTarget(origin: origin, dir: dir)
        let end = origin + dir * (target?.distance ?? wallDistance(origin, dir) ?? 12)
        add(Models.tracer(from: muzzle, to: end, color: color))
        guard let target else { return }
        add(Models.burst(at: end, color: .white, count: 5, size: 0.008, reach: 0.12))
        let amount = target.head ? weapon.damage * 3 / 2 : weapon.damage
        if let drone = target.drone { damageDrone(drone, amount) }
        if let id = target.player {
            network.send(.hit(target: id, damage: amount))
            hitMarks += 1
            sound.play(.hit)
        }
    }

    // MARK: Targeting

    private struct Target { var player: String?; var drone: Drone?; var distance: Float; var head = false }

    private func wallDistance(_ origin: SIMD3<Float>, _ dir: SIMD3<Float>) -> Float? {
        let query = ARRaycastQuery(origin: origin, direction: dir, allowing: .existingPlaneGeometry, alignment: .any)
        guard let hit = view.session.raycast(query).first else { return nil }
        return distance(origin, hit.worldTransform.position)
    }

    private func findTarget(origin: SIMD3<Float>, dir: SIMD3<Float>) -> Target? {
        if solo {
            var best: Target?
            for drone in drones {
                if let d = Geo.raySphere(origin: origin, dir: dir, center: drone.node.simdPosition, radius: 0.23),
                   d < best?.distance ?? .infinity {
                    best = Target(drone: drone, distance: d)
                }
            }
            return best
        }

        // 1. Shared AR map: we know where each opponent's phone is.
        var best: Target?
        let living = players.filter { $0.alive }
        for player in living {
            guard let phone = bodies[player.arSession] else { continue }
            let hit = Geo.rayPlayer(origin: origin, dir: dir, phone: phone.position, phoneForward: phone.forward)
            let found: (Float, Bool)
            switch hit {
            case .head(let d)?: found = (d, true)
            case .torso(let d)?: found = (d, false)
            case nil: continue
            }
            if found.0 < best?.distance ?? .infinity {
                best = Target(player: player.id, distance: found.0, head: found.1)
            }
        }
        if let hit = best {
            if personInSight { return hit }
            if let wall = wallDistance(origin, dir), wall < hit.distance - 0.4 { return nil }
            return hit
        }

        // 2. The camera sees a person under the crosshair: decide who it is.
        guard personInSight else { return nil }
        let nearest = living.compactMap { p -> (Player, Float, Float)? in
            guard let phone = bodies[p.arSession] else { return nil }
            let offset = phone.position - origin
            return (p, Geo.angle(offset, dir), length(offset))
        }.min { $0.1 < $1.1 }
        if let nearest, nearest.1 < 0.22 { return Target(player: nearest.0.id, distance: nearest.2) }
        if players.count == 1, let only = living.first, bodies[only.arSession] == nil {
            return Target(player: only.id, distance: 3)
        }
        return nil
    }

    private func detectPeople(_ frame: ARFrame) {
        guard !visionBusy, clock >= nextVision else { return }
        nextVision = clock + 0.1
        visionBusy = true
        let image = frame.capturedImage
        visionQueue.async { [weak self] in
            let request = VNDetectHumanRectanglesRequest()
            request.upperBodyOnly = false
            // The UI is locked to landscapeRight, which matches the camera's native orientation.
            try? VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
            let center = CGPoint(x: 0.5, y: 0.5)
            let seen = (request.results ?? []).contains { person in
                let box = person.boundingBox
                return person.confidence > 0.5 && box.insetBy(dx: box.width * 0.12, dy: 0).contains(center)
            }
            DispatchQueue.main.async {
                self?.visionBusy = false
                self?.personInSight = seen
            }
        }
    }

    // MARK: Solo enemies

    private func randomPoint(around eye: SIMD3<Float>, _ range: ClosedRange<Float>, y: ClosedRange<Float>) -> SIMD3<Float> {
        let angle = Float.random(in: 0..<(2 * .pi))
        let dir = SIMD3<Float>(cos(angle), 0, sin(angle))
        var reach = Float.random(in: range)
        if let wall = wallDistance(eye, dir) { reach = max(0.8, min(reach, wall - 0.4)) }
        return eye + dir * reach + SIMD3(0, Float.random(in: y), 0)
    }

    private func updateDrones(_ eye: SIMD3<Float>, dt: Float) {
        if drones.isEmpty, nextWaveAt == 0 {
            nextWaveAt = clock + 4
            health = min(Rules.maxHealth, health + 25)
            say("Xong đợt \(wave)! +25 máu")
        }
        if nextWaveAt > 0, clock >= nextWaveAt {
            nextWaveAt = 0
            wave += 1
            say("ĐỢT \(wave)")
            for _ in 0..<Rules.droneCount(wave: wave) {
                let drone = Drone()
                drone.goal = randomPoint(around: eye, 1.8...3.5, y: -0.3...0.6)
                drone.node.simdPosition = drone.goal + SIMD3(0, 1.5, 0)
                drone.nextMove = clock + Double.random(in: 2...4)
                drone.nextShot = clock + Double.random(in: 1.5...4)
                drones.append(drone)
                add(drone.node)
            }
        }
        for drone in drones {
            if clock >= drone.nextMove {
                drone.goal = randomPoint(around: eye, 1.8...3.5, y: -0.3...0.6)
                drone.nextMove = clock + Double.random(in: 2.5...5)
            }
            let here = drone.node.simdPosition
            drone.node.simdPosition = here + (drone.goal - here) * min(1, dt * 1.3)
            drone.node.simdLook(at: eye)
            if clock >= drone.nextShot {
                drone.nextShot = clock + Rules.droneFireDelay(wave: wave) * Double.random(in: 0.8...1.3)
                let bolt = Models.bolt()
                bolt.simdPosition = here
                add(bolt)
                bolts.append(Bolt(node: bolt, velocity: normalize(eye - here) * 2.6, expires: clock + 4))
                sound.play(.enemy)
            }
        }
    }

    private func updateBolts(_ eye: SIMD3<Float>, dt: Float) {
        bolts = bolts.filter { bolt in
            bolt.node.simdPosition += bolt.velocity * dt
            if distance(bolt.node.simdPosition, eye) < 0.22 {
                bolt.node.removeFromParentNode()
                hurt(10)
                return false
            }
            if clock > bolt.expires {
                bolt.node.removeFromParentNode()
                return false
            }
            return true
        }
    }

    private func damageDrone(_ drone: Drone, _ amount: Int) {
        guard drone.health > 0 else { return }
        drone.health -= amount
        hitMarks += 1
        sound.play(.hit)
        guard drone.health <= 0 else { return }
        let orange = UIColor(red: 1, green: 0.5, blue: 0.15, alpha: 1)
        add(Models.burst(at: drone.node.simdPosition, color: orange, count: 24, size: 0.018, reach: 0.5))
        drone.node.removeFromParentNode()
        drones.removeAll { $0 === drone }
        kills += 1
        score += 100 * max(1, wave)
        sound.play(.boom)
    }

    // MARK: Supplies

    private func updateCrates(_ eye: SIMD3<Float>) {
        if crates.count < 2, clock >= nextCrateAt {
            nextCrateAt = clock + 12
            let crate = Crate()
            crate.node.simdPosition = randomPoint(around: eye, 1.5...3, y: -0.7 ... -0.5)
            crates.append(crate)
            add(crate.node)
        }
        for crate in crates {
            let offset = crate.node.simdPosition - eye
            let meters = length(SIMD2(offset.x, offset.z))
            if meters < 0.6, alive {
                crate.node.removeFromParentNode()
                crates.removeAll { $0 === crate }
                nextCrateAt = max(nextCrateAt, clock + 8)
                reserve = weapon.reserve
                health = min(Rules.maxHealth, health + 25)
                sound.play(.pickup)
                say("Đầy đạn, +25 máu")
            } else if Int(meters.rounded()) != crate.shownMeters {
                crate.shownMeters = Int(meters.rounded())
                let label = crate.node.childNode(withName: "label", recursively: true)
                (label?.geometry as? SCNText)?.string = "\(crate.shownMeters) m"
            }
        }
    }

    // MARK: Damage and messages

    private func hurt(_ amount: Int) {
        guard phase == .playing, alive, clock >= protectedUntil else { return }
        health = max(0, health - amount)
        hurtMarks += 1
        haptic.impactOccurred(intensity: 1)
        sound.play(.hurt)
    }

    private func receive(_ message: NetMessage, from peer: MCPeerID) {
        if case .hello(let id, let name, let arSession) = message {
            peerIDs[peer] = id
            players.removeAll { $0.id == id }
            players.append(Player(id: id, name: name, arSession: arSession, synced: bodies[arSession] != nil))
            return
        }
        guard let id = peerIDs[peer], let index = players.firstIndex(where: { $0.id == id }) else { return }
        switch message {
        case .hello:
            break
        case .start(let duration):
            if phase == .lobby || phase == .ended { beginMatch(duration: duration) }
        case .fire(let weaponID):
            guard phase == .playing, Weapon.all.indices.contains(weaponID) else { return }
            sound.play(.enemy)
            // Each phone has its own world origin, so draw the shot from the shooter's pose in OUR world.
            if let pose = bodies[players[index].arSession] {
                let start = pose.position + pose.forward * 0.3
                add(Models.tracer(from: start, to: start + pose.forward * 8, color: Models.accents[weaponID]))
            }
        case .hit(let target, let damage):
            guard target == network.myID, alive else { return }
            hurt(min(max(damage, 0), 120))
            if !alive {
                deaths += 1
                players[index].kills += 1
                respawnAt = clock + Rules.respawnDelay
                respawnIn = Int(Rules.respawnDelay)
                aiming = false
                reloading = false
                swapping = false
                say("Bị \(players[index].name) hạ gục")
                network.send(.died(killer: id))
            }
        case .died(let killer):
            players[index].alive = false
            players[index].deaths += 1
            if killer == network.myID {
                kills += 1
                say("Đã hạ \(players[index].name)!")
                sound.play(.boom)
            } else if let k = players.firstIndex(where: { $0.id == killer }) {
                players[k].kills += 1
            }
        case .respawned:
            players[index].alive = true
        }
    }

    private func add(_ node: SCNNode) { view.scene.rootNode.addChildNode(node) }

    private func say(_ text: String) {
        notice = text
        noticeUntil = CACurrentMediaTime() + 2.5
    }
}

// MARK: ARKit

extension Game: ARSessionDelegate {
    func session(_ session: ARSession, didOutputCollaborationData data: ARSession.CollaborationData) {
        guard !solo, network.hasPeers,
              let body = try? NSKeyedArchiver.archivedData(withRootObject: data, requiringSecureCoding: true)
        else { return }
        network.sendCollaboration(body, critical: data.priority == .critical)
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { track(anchors) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { track(anchors) }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        for case let anchor as ARParticipantAnchor in anchors {
            guard let id = anchor.sessionIdentifier else { continue }
            bodies[id] = nil
            setSynced(id, false)
        }
    }

    private func track(_ anchors: [ARAnchor]) {
        for case let anchor as ARParticipantAnchor in anchors {
            guard let id = anchor.sessionIdentifier else { continue }
            bodies[id] = anchor.transform
            setSynced(id, true)
        }
    }

    private func setSynced(_ arSession: UUID, _ value: Bool) {
        if let i = players.firstIndex(where: { $0.arSession == arSession }), players[i].synced != value {
            players[i].synced = value
        }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        switch camera.trackingState {
        case .normal: trackingHint = ""
        case .notAvailable: trackingHint = "Đang khởi động AR…"
        case .limited(.excessiveMotion): trackingHint = "Di chuyển chậm lại một chút"
        case .limited(.insufficientFeatures): trackingHint = "Cần thêm ánh sáng hoặc bề mặt có chi tiết"
        case .limited: trackingHint = "Lia máy chậm quanh phòng để quét"
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        let denied = (error as? ARError)?.code == .cameraUnauthorized
        trackingHint = denied ? "Hãy cấp quyền Camera trong Cài đặt" : "Lỗi AR: \(error.localizedDescription)"
    }
}

extension simd_float4x4 {
    var position: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }
    var right: SIMD3<Float> { SIMD3(columns.0.x, columns.0.y, columns.0.z) }
    var up: SIMD3<Float> { SIMD3(columns.1.x, columns.1.y, columns.1.z) }
    var forward: SIMD3<Float> { -SIMD3(columns.2.x, columns.2.y, columns.2.z) }
}

extension SCNNode {
    func simdLook(at point: SIMD3<Float>) { look(at: SCNVector3(point.x, point.y, point.z)) }
}
