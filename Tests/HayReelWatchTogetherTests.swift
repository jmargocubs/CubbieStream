import Foundation

@main
struct HayReelWatchTogetherTests {
    @MainActor static func main() async {
        testJoinCodeRules()
        testTitleRefAndEligibility()
        testSyncApplyPolicy()
        testEnvelopeRoundTrip()
        await testHostGuestMemoryTransport()
        print("HayReelWatchTogetherTests passed")
    }

    private static func testJoinCodeRules() {
        var rng = SeededGenerator(seed: 42)
        let code = HayReelWatchTogetherPresentation.makeJoinCode(length: 6, rng: &rng)
        precondition(code.count == 6)
        precondition(HayReelWatchTogetherPresentation.isValidJoinCode(code))
        precondition(HayReelWatchTogetherPresentation.normalizeJoinCode(" ab-23o ") == "AB23")
        precondition(!HayReelWatchTogetherPresentation.isValidJoinCode("AB"))
        precondition(HayReelWatchTogetherPresentation.isValidJoinCode("ABCD"))
    }

    private static func testTitleRefAndEligibility() {
        precondition(HayReelWatchTogetherPresentation.canStart(kind: .movie))
        precondition(HayReelWatchTogetherPresentation.canStart(kind: .episode))
        precondition(!HayReelWatchTogetherPresentation.canStart(kind: .series))
        precondition(!HayReelWatchTogetherPresentation.canStart(kind: .live))

        let episode = MediaItem(
            id: "ep-1", title: "Pilot", subtitle: "S01E01", kind: .episode,
            imageURL: nil, accent: "#fff", seriesName: "Show", seasonNumber: 1, episodeNumber: 1)
        let ref = HayReelWatchTogetherPresentation.titleRef(from: episode, providerScope: "lib")
        precondition(ref.mediaID == "ep-1")
        precondition(ref.detailLine == "Show · S01E01")
        precondition(HayReelWatchTogetherPresentation.shareText(code: "ABCDEF", title: "Pilot")
            .contains("ABCDEF"))
    }

    private static func testSyncApplyPolicy() {
        let remote = HayReelWatchTogetherSyncSnapshot(
            mediaID: "m1", position: 120, isPlaying: true, rate: 1, hostSentAt: .now)
        precondition(HayReelWatchTogetherPresentation.shouldApply(
            remote: remote, localPosition: 100, localPlaying: true, localMediaID: "m1"))
        precondition(!HayReelWatchTogetherPresentation.shouldApply(
            remote: remote, localPosition: 120.2, localPlaying: true, localMediaID: "m1"))
        precondition(HayReelWatchTogetherPresentation.shouldApply(
            remote: remote, localPosition: 120.2, localPlaying: false, localMediaID: "m1"))
        precondition(!HayReelWatchTogetherPresentation.shouldApply(
            remote: remote, localPosition: 10, localPlaying: true, localMediaID: "other"))
    }

    private static func testEnvelopeRoundTrip() {
        let participant = HayReelWatchTogetherPresentation.makeLocalParticipant(
            displayName: "Ada", role: .host)
        let title = HayReelWatchTogetherTitleRef(
            mediaID: "m1", title: "Film", subtitle: "2024", kindRaw: MediaKind.movie.rawValue,
            providerScope: "lib", seriesName: nil, seasonNumber: nil, episodeNumber: nil)
        let sync = HayReelWatchTogetherSyncSnapshot(
            mediaID: "m1", position: 12.5, isPlaying: false, rate: 1.25, hostSentAt: Date(timeIntervalSince1970: 100))
        let envelopes: [HayReelWatchTogetherEnvelope] = [
            .hello(participant),
            .roster([participant]),
            .title(title, sessionID: "s1", hostID: participant.id),
            .sync(sync),
            .leave(participantID: participant.id),
            .end(sessionID: "s1"),
        ]
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for envelope in envelopes {
            let data = try! encoder.encode(envelope)
            let decoded = try! decoder.decode(HayReelWatchTogetherEnvelope.self, from: data)
            precondition(decoded == envelope)
        }
    }

    @MainActor
    private static func testHostGuestMemoryTransport() async {
        let hostTransport = HayReelWatchTogetherMemoryTransport()
        let guestTransport = HayReelWatchTogetherMemoryTransport()
        hostTransport.peer = guestTransport
        guestTransport.peer = hostTransport

        let hostStore = HayReelWatchTogetherStore(transport: hostTransport)
        let guestStore = HayReelWatchTogetherStore(transport: guestTransport)

        let movie = MediaItem(id: "movie-1", title: "Together Film", subtitle: "2026",
                              kind: .movie, imageURL: nil, accent: "#fff")
        let hosted = hostStore.host(item: movie, providerScope: "lib-a", displayName: "Host")
        precondition(hostStore.phase == .hosting)
        precondition(hosted.joinCode.count == 6)
        precondition(hostTransport.isHosting)

        precondition(guestStore.join(code: hosted.joinCode, displayName: "Guest"))
        precondition(guestStore.phase == .joining)
        precondition(guestTransport.isBrowsing)

        // Simulate Multipeer connect + guest hello + host handshake.
        hostTransport.simulatePeerConnected("GuestPhone")
        guestTransport.simulatePeerConnected("HostPhone")
        if let local = guestStore.localParticipant {
            hostTransport.deliver(.hello(local))
        }

        precondition(guestStore.phase == .joined)
        precondition(guestStore.session?.title.mediaID == "movie-1")
        precondition(guestStore.consumePendingOpenTitle()?.title == "Together Film")

        hostStore.publishSync(mediaID: "movie-1", position: 42, isPlaying: true, rate: 1)
        precondition(guestStore.pendingGuestSync?.position == 42)
        precondition(guestStore.pendingGuestSync?.isPlaying == true)

        guestStore.leave()
        precondition(guestStore.phase == .ended)
        hostStore.leave()
        precondition(hostStore.phase == .ended)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0xDEADBEEF : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
