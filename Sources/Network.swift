import Foundation
import MultipeerConnectivity

/// Nearby play over Wi-Fi/Bluetooth, no server. Everyone in the same room links to everyone else.
final class Network: NSObject {
    let myID = UUID().uuidString
    var onMessage: ((NetMessage, MCPeerID) -> Void)?
    var onCollaboration: ((Data) -> Void)?
    var onConnect: ((MCPeerID) -> Void)?
    var onDisconnect: ((MCPeerID) -> Void)?

    private let service = "battlear"
    private var peer: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var room = ""
    private var inviteTargets = Set<MCPeerID>()   // main thread only

    var hasPeers: Bool { !(session?.connectedPeers.isEmpty ?? true) }

    func start(name: String, room: String) {
        stop()
        self.room = room
        // MCPeerID allows at most 63 UTF-8 bytes and must not be empty.
        let peer = MCPeerID(displayName: name.isEmpty ? "Player" : String(name.prefix(12)))
        let session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        let advertiser = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: ["id": myID, "room": room],
                                                   serviceType: service)
        advertiser.delegate = self
        let browser = MCNearbyServiceBrowser(peer: peer, serviceType: service)
        browser.delegate = self
        self.peer = peer
        self.session = session
        self.advertiser = advertiser
        self.browser = browser
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.delegate = nil
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        inviteTargets.removeAll()
    }

    func send(_ message: NetMessage, to peers: [MCPeerID]? = nil) {
        guard let body = try? JSONEncoder().encode(message) else { return }
        send(tag: 0, body: body, reliable: true, to: peers)
    }

    func sendCollaboration(_ body: Data, critical: Bool) {
        send(tag: 1, body: body, reliable: critical, to: nil)
    }

    private func send(tag: UInt8, body: Data, reliable: Bool, to peers: [MCPeerID]?) {
        guard let session else { return }
        let targets = peers ?? session.connectedPeers
        guard !targets.isEmpty else { return }
        try? session.send(Data([tag]) + body, toPeers: targets, with: reliable ? .reliable : .unreliable)
    }

    private func invite(_ target: MCPeerID) {
        guard let browser, let session, inviteTargets.contains(target),
              !session.connectedPeers.contains(target) else { return }
        browser.invitePeer(target, to: session, withContext: Data(room.utf8), timeout: 15)
    }
}

extension Network: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, session === self.session else { return }
            switch state {
            case .connected:
                self.onConnect?(peerID)
            case .notConnected:
                self.onDisconnect?(peerID)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.invite(peerID) }
            default:
                break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let tag = data.first else { return }
        let body = Data(data.dropFirst())
        DispatchQueue.main.async { [weak self] in
            guard let self, session === self.session else { return }
            if tag == 1 {
                self.onCollaboration?(body)
            } else if let message = try? JSONDecoder().decode(NetMessage.self, from: body) {
                self.onMessage?(message, peerID)
            }
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String,
                 fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension Network: MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            let sameRoom = context == self.map { Data($0.room.utf8) }
            invitationHandler(sameRoom, sameRoom ? self?.session : nil)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                 withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async { [weak self] in
            // Only one side of each pair invites, otherwise the two invitations collide.
            guard let self, info?["room"] == self.room, let other = info?["id"], self.myID < other else { return }
            self.inviteTargets.insert(peerID)
            self.invite(peerID)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { [weak self] in _ = self?.inviteTargets.remove(peerID) }
    }
}
