import Foundation
import MultipeerConnectivity
import Observation

/// Delivers Watch Together envelopes between nearby peers. Tests inject an in-memory transport.
@MainActor
protocol HayReelWatchTogetherTransport: AnyObject {
    var onEnvelope: ((HayReelWatchTogetherEnvelope, String) -> Void)? { get set }
    var onPeerConnected: ((String) -> Void)? { get set }
    var onPeerDisconnected: ((String) -> Void)? { get set }
    func startHosting(sessionID: String, joinCode: String, displayName: String)
    func startBrowsing(joinCode: String, displayName: String)
    func send(_ envelope: HayReelWatchTogetherEnvelope)
    func stop()
}

/// Nearby Multipeer transport. Discovery info carries the join code so guests find the right host.
@MainActor
final class HayReelWatchTogetherMultipeerTransport: NSObject, HayReelWatchTogetherTransport {
    var onEnvelope: ((HayReelWatchTogetherEnvelope, String) -> Void)?
    var onPeerConnected: ((String) -> Void)?
    var onPeerDisconnected: ((String) -> Void)?

    private var peer: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var expectedJoinCode: String = ""
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func startHosting(sessionID: String, joinCode: String, displayName: String) {
        stop()
        expectedJoinCode = joinCode
        let peer = MCPeerID(displayName: String(displayName.prefix(63)))
        self.peer = peer
        let session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session
        let info = ["code": joinCode, "sid": sessionID]
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peer, discoveryInfo: info, serviceType: HayReelWatchTogetherPresentation.peerServiceType)
        advertiser.delegate = self
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()
    }

    func startBrowsing(joinCode: String, displayName: String) {
        stop()
        expectedJoinCode = joinCode
        let peer = MCPeerID(displayName: String(displayName.prefix(63)))
        self.peer = peer
        let session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session
        let browser = MCNearbyServiceBrowser(
            peer: peer, serviceType: HayReelWatchTogetherPresentation.peerServiceType)
        browser.delegate = self
        self.browser = browser
        browser.startBrowsingForPeers()
    }

    func send(_ envelope: HayReelWatchTogetherEnvelope) {
        guard let session, !session.connectedPeers.isEmpty,
              let data = try? encoder.encode(envelope) else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        peer = nil
        expectedJoinCode = ""
    }
}

extension HayReelWatchTogetherMultipeerTransport: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID,
                             didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected:
                self.onPeerConnected?(peerID.displayName)
            case .notConnected:
                self.onPeerDisconnected?(peerID.displayName)
            default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data,
                             fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            guard let envelope = try? self.decoder.decode(HayReelWatchTogetherEnvelope.self, from: data)
            else { return }
            self.onEnvelope?(envelope, peerID.displayName)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream,
                             withName streamName: String, fromPeer peerID: MCPeerID) {}

    nonisolated func session(_ session: MCSession,
                             didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {}

    nonisolated func session(_ session: MCSession,
                             didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension HayReelWatchTogetherMultipeerTransport: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                                didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?,
                                invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in
            invitationHandler(true, self.session)
        }
    }
}

extension HayReelWatchTogetherMultipeerTransport: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard let code = info?["code"],
                  code == self.expectedJoinCode,
                  let session = self.session else { return }
            browser.invitePeer(peerID, to: session, withContext: nil, timeout: 20)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

/// In-memory transport for host tests and same-process dry runs.
@MainActor
final class HayReelWatchTogetherMemoryTransport: HayReelWatchTogetherTransport {
    var onEnvelope: ((HayReelWatchTogetherEnvelope, String) -> Void)?
    var onPeerConnected: ((String) -> Void)?
    var onPeerDisconnected: ((String) -> Void)?

    private(set) var sent: [HayReelWatchTogetherEnvelope] = []
    private(set) var isHosting = false
    private(set) var isBrowsing = false
    private(set) var joinCode: String = ""

    weak var peer: HayReelWatchTogetherMemoryTransport?

    func startHosting(sessionID: String, joinCode: String, displayName: String) {
        isHosting = true
        isBrowsing = false
        self.joinCode = joinCode
        _ = sessionID
        _ = displayName
    }

    func startBrowsing(joinCode: String, displayName: String) {
        isBrowsing = true
        isHosting = false
        self.joinCode = joinCode
        _ = displayName
    }

    func send(_ envelope: HayReelWatchTogetherEnvelope) {
        sent.append(envelope)
        peer?.onEnvelope?(envelope, "peer")
    }

    func stop() {
        isHosting = false
        isBrowsing = false
        joinCode = ""
        sent.removeAll()
    }

    func simulatePeerConnected(_ name: String = "peer") {
        onPeerConnected?(name)
    }

    func deliver(_ envelope: HayReelWatchTogetherEnvelope, from name: String = "peer") {
        onEnvelope?(envelope, name)
    }
}

/// Coordinates a Watch Together session: host/join, roster, sync publish/apply.
@MainActor
@Observable
final class HayReelWatchTogetherStore {
    private(set) var phase: HayReelWatchTogetherPhase = .idle
    private(set) var role: HayReelWatchTogetherRole?
    private(set) var session: HayReelWatchTogetherSession?
    private(set) var localParticipant: HayReelWatchTogetherParticipant?
    private(set) var statusMessage: String?

    func setStatusMessage(_ message: String?) {
        statusMessage = message
    }
    /// Last remote sync the guest should apply (UI/player consumes and clears).
    private(set) var pendingGuestSync: HayReelWatchTogetherSyncSnapshot?
    /// Set when a guest successfully joins and should open the shared title.
    private(set) var pendingOpenTitle: HayReelWatchTogetherTitleRef?

    @ObservationIgnored private var transport: any HayReelWatchTogetherTransport
    @ObservationIgnored private var lastPublished: HayReelWatchTogetherSyncSnapshot?

    var isActive: Bool { phase.isActive }

    var settingsLabel: String {
        if let session, phase.isActive {
            return "Watch Together (\(session.joinCode))"
        }
        return "Watch Together"
    }

    var chromeLine: String {
        HayReelWatchTogetherPresentation.statusLine(phase: phase, session: session, role: role)
    }

    init(transport: (any HayReelWatchTogetherTransport)? = nil) {
        self.transport = transport ?? HayReelWatchTogetherMultipeerTransport()
        wireTransport()
    }

    /// Replace transport (tests). Stops any active session first.
    func replaceTransport(_ next: any HayReelWatchTogetherTransport) {
        tearDown(broadcastEnd: false)
        transport = next
        wireTransport()
    }

    private func wireTransport() {
        transport.onEnvelope = { [weak self] envelope, _ in
            self?.handle(envelope)
        }
        transport.onPeerConnected = { [weak self] _ in
            guard let self else { return }
            if self.role == .host {
                self.sendHostHandshake()
            } else if self.role == .guest, let local = self.localParticipant {
                self.transport.send(.hello(local))
            }
        }
        transport.onPeerDisconnected = { [weak self] _ in
            self?.statusMessage = "A participant disconnected"
        }
    }

    private func sendHostHandshake() {
        guard role == .host, let local = localParticipant, let session else { return }
        transport.send(.hello(local))
        transport.send(.title(session.title, sessionID: session.id, hostID: session.hostID))
        transport.send(.roster(session.participants))
        if let sync = lastPublished ?? session.latestSync {
            transport.send(.sync(sync))
        }
    }

    @discardableResult
    func host(item: MediaItem, providerScope: String, displayName: String) -> HayReelWatchTogetherSession {
        tearDown(broadcastEnd: false)
        let host = HayReelWatchTogetherPresentation.makeLocalParticipant(
            displayName: displayName, role: .host)
        let code = HayReelWatchTogetherPresentation.makeJoinCode()
        let title = HayReelWatchTogetherPresentation.titleRef(from: item, providerScope: providerScope)
        let created = HayReelWatchTogetherSession(
            id: UUID().uuidString,
            joinCode: code,
            title: title,
            hostID: host.id,
            createdAt: .now,
            participants: [host],
            latestSync: nil
        )
        localParticipant = host
        role = .host
        session = created
        phase = .hosting
        statusMessage = nil
        pendingGuestSync = nil
        pendingOpenTitle = nil
        lastPublished = nil
        transport.startHosting(sessionID: created.id, joinCode: code, displayName: host.displayName)
        return created
    }

    @discardableResult
    func join(code raw: String, displayName: String) -> Bool {
        let code = HayReelWatchTogetherPresentation.normalizeJoinCode(raw)
        guard HayReelWatchTogetherPresentation.isValidJoinCode(code) else {
            statusMessage = "Enter a valid Watch Together code."
            return false
        }
        tearDown(broadcastEnd: false)
        let guest = HayReelWatchTogetherPresentation.makeLocalParticipant(
            displayName: displayName, role: .guest)
        localParticipant = guest
        role = .guest
        phase = .joining
        statusMessage = nil
        pendingGuestSync = nil
        pendingOpenTitle = nil
        session = HayReelWatchTogetherSession(
            id: "pending-\(code)",
            joinCode: code,
            title: HayReelWatchTogetherTitleRef(
                mediaID: "", title: "Joining…", subtitle: "", kindRaw: MediaKind.movie.rawValue,
                providerScope: "", seriesName: nil, seasonNumber: nil, episodeNumber: nil),
            hostID: "",
            createdAt: .now,
            participants: [guest],
            latestSync: nil
        )
        transport.startBrowsing(joinCode: code, displayName: guest.displayName)
        return true
    }

    func leave() {
        if let local = localParticipant {
            transport.send(.leave(participantID: local.id))
        }
        if role == .host, let session {
            transport.send(.end(sessionID: session.id))
        }
        tearDown(broadcastEnd: false)
        phase = .ended
        statusMessage = "Left Watch Together"
    }

    func clearEnded() {
        guard phase == .ended || phase == .idle else { return }
        phase = .idle
        statusMessage = nil
        session = nil
        role = nil
        localParticipant = nil
    }

    func consumePendingGuestSync() -> HayReelWatchTogetherSyncSnapshot? {
        let value = pendingGuestSync
        pendingGuestSync = nil
        return value
    }

    func consumePendingOpenTitle() -> HayReelWatchTogetherTitleRef? {
        let value = pendingOpenTitle
        pendingOpenTitle = nil
        return value
    }

    /// Host publishes the current playback timeline to guests.
    func publishSync(mediaID: String, position: Double, isPlaying: Bool, rate: Float = 1) {
        guard role == .host, phase.isActive, var session else { return }
        let snapshot = HayReelWatchTogetherSyncSnapshot(
            mediaID: mediaID,
            position: max(0, position),
            isPlaying: isPlaying,
            rate: rate,
            hostSentAt: .now
        )
        if let last = lastPublished,
           last.mediaID == snapshot.mediaID,
           last.isPlaying == snapshot.isPlaying,
           abs(last.position - snapshot.position) < 0.35,
           abs(last.rate - snapshot.rate) < 0.01 {
            return
        }
        lastPublished = snapshot
        session.latestSync = snapshot
        self.session = session
        transport.send(.sync(snapshot))
    }

    private func handle(_ envelope: HayReelWatchTogetherEnvelope) {
        switch envelope {
        case .hello(let participant):
            guard role == .host, var session else { return }
            if session.participants.contains(where: { $0.id == participant.id }) { return }
            var guest = participant
            guest.role = .guest
            session.participants.append(guest)
            self.session = session
            sendHostHandshake()

        case .roster(let participants):
            guard var session else { return }
            session.participants = participants
            if let host = participants.first(where: { $0.role == .host }) {
                session.hostID = host.id
            }
            self.session = session
            if role == .guest { phase = .joined }

        case .title(let title, let sessionID, let hostID):
            guard role == .guest, var session else { return }
            session.id = sessionID
            session.title = title
            session.hostID = hostID
            self.session = session
            pendingOpenTitle = title
            phase = .joined

        case .sync(let snapshot):
            guard var session else { return }
            session.latestSync = snapshot
            self.session = session
            if role == .guest {
                if phase == .joining { phase = .joined }
                pendingGuestSync = snapshot
            }

        case .leave(let participantID):
            guard var session else { return }
            session.participants.removeAll { $0.id == participantID }
            self.session = session

        case .end:
            tearDown(broadcastEnd: false)
            phase = .ended
            statusMessage = "Host ended Watch Together"
        }
    }

    /// Test helper: finish a guest join against a known host session without Multipeer.
    func completeGuestJoinForTesting(hostSession: HayReelWatchTogetherSession) {
        guard role == .guest, var session, let local = localParticipant else { return }
        session.id = hostSession.id
        session.title = hostSession.title
        session.hostID = hostSession.hostID
        session.joinCode = hostSession.joinCode
        session.participants = hostSession.participants
        if !session.participants.contains(where: { $0.id == local.id }) {
            session.participants.append(local)
        }
        self.session = session
        pendingOpenTitle = hostSession.title
        phase = .joined
    }

    private func tearDown(broadcastEnd: Bool) {
        if broadcastEnd, role == .host, let session {
            transport.send(.end(sessionID: session.id))
        }
        transport.stop()
        session = nil
        role = nil
        localParticipant = nil
        pendingGuestSync = nil
        pendingOpenTitle = nil
        lastPublished = nil
        if phase.isActive { phase = .idle }
    }
}
