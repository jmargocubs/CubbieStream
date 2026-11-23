import Foundation

@main
struct MediaSegmentTests {
    static func main() throws {
        let payload = #"{"Items":[{"Id":"intro-1","ItemId":"episode-1","Type":"Intro","StartTicks":100000000,"EndTicks":500000000},{"Id":"recap-1","ItemId":"episode-1","Type":"Recap","StartTicks":20000000,"EndTicks":30000000},{"Id":"credits-1","ItemId":"episode-1","Type":"Outro","StartTicks":900000000,"EndTicks":1000000000},{"Id":"preview-1","ItemId":"episode-1","Type":"Preview","StartTicks":0,"EndTicks":10000000},{"Id":"other-1","ItemId":"another-item","Type":"Intro","StartTicks":0,"EndTicks":10000000}]}"#
        let response = try JSONDecoder().decode(JellyfinMediaSegmentsResponse.self, from: Data(payload.utf8))
        precondition(response.items.count == 5)
        precondition(response.items[0].mediaSegment == MediaSegment(kind: .intro, startSeconds: 10, endSeconds: 50))
        precondition(response.items[1].mediaSegment?.kind == .recap)
        precondition(response.items[2].mediaSegment?.kind == .credits)
        precondition(response.items[3].mediaSegment?.kind == .preview)
        precondition(response.items[4].itemID != "episode-1")
        let empty = try JSONDecoder().decode(JellyfinMediaSegmentsResponse.self, from: Data("{}".utf8))
        precondition(empty.items.isEmpty)

        let intro = response.items[0].mediaSegment!
        precondition(intro.validated(duration: 47) == nil)
        precondition(intro.validated(duration: 48) != nil, "Two-second end-time tolerance is accepted")
        precondition(intro.validated(duration: 49.5) != nil, "Small end-time tolerance is accepted")
        precondition(MediaSegment(kind: .intro, startSeconds: -.infinity, endSeconds: 20).validated(duration: 100) == nil)
        precondition(MediaSegment(kind: .intro, startSeconds: 20, endSeconds: .nan).validated(duration: 100) == nil)
        precondition(MediaSegment(kind: .intro, startSeconds: 20, endSeconds: 10).validated(duration: 100) == nil)

        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: true, dismissedIDs: []) == intro)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: false, isScrubbing: false, isActive: true, dismissedIDs: []) == nil)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: true, isActive: true, dismissedIDs: []) == nil)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: false, dismissedIDs: []) == nil)
        precondition(MediaSegmentPlaybackPolicy.visibleSkipSegment(segments: [intro], position: 10,
            duration: 100, isPlaying: true, isScrubbing: false, isActive: true, dismissedIDs: [intro.id]) == nil)
        precondition(MediaSegmentPlaybackPolicy.acceptsResponse(requestedScope: "server-a|profile-a",
            activeScope: "server-a|profile-a", requestedItemID: "episode-1", activeItemID: "episode-1"))
        precondition(!MediaSegmentPlaybackPolicy.acceptsResponse(requestedScope: "server-a|profile-a",
            activeScope: "server-b|profile-a", requestedItemID: "episode-1", activeItemID: "episode-1"),
            "A late marker response from another server/profile is rejected")
        precondition(!MediaSegmentPlaybackPolicy.acceptsResponse(requestedScope: "server-a|profile-a",
            activeScope: "server-a|profile-a", requestedItemID: "episode-1", activeItemID: "episode-2"),
            "A marker response for another item is rejected")
        precondition(!MediaSegmentPlaybackPolicy.acceptsResponse(requestedScope: "server-a|profile-a",
            activeScope: "server-a|profile-a", requestedItemID: "episode-1", activeItemID: "episode-1",
            isCancelled: true), "A cancelled playback-transition request is rejected")
        precondition(MediaSegmentPlaybackPolicy.skipTarget(for: intro, duration: 100) == 50.25)
        precondition(MediaSegmentPlaybackPolicy.skipTarget(for: MediaSegment(kind: .recap, startSeconds: 90, endSeconds: 102), duration: 100) == 100)
        precondition(MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(attempt: 0, hasSegments: false, isCancelled: false))
        precondition(MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(attempt: 1, hasSegments: false, isCancelled: false))
        precondition(!MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(attempt: 2, hasSegments: false, isCancelled: false))
        precondition(!MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(attempt: 0, hasSegments: true, isCancelled: false))
        precondition(!MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(attempt: 0, hasSegments: false, isCancelled: true))
        var delayedMarkers: [MediaSegment] = []
        let delayedResponses: [[MediaSegment]] = [[], [intro]]
        for attempt in MediaSegmentPlaybackPolicy.emptyResponseRetryDelays.indices {
            guard MediaSegmentPlaybackPolicy.shouldRetryEmptyResponse(attempt: attempt,
                  hasSegments: !delayedMarkers.isEmpty, isCancelled: false) else { break }
            delayedMarkers = delayedResponses[attempt + 1]
        }
        precondition(delayedMarkers == [intro], "A marker arriving on a bounded retry is adopted")

        // Lenient decoding: one malformed marker keeps the rest; ticks may arrive as doubles;
        // Id/ItemId may be absent; GUID formatting differences are the same identity.
        let mixed = #"{"Items":[{"Type":"Intro","StartTicks":"bad","EndTicks":1},{"ItemId":"A1B2-C3D4","Type":"Intro","StartTicks":1.0e8,"EndTicks":5.0e8},{"Type":"Recap","StartTicks":0,"EndTicks":20000000}]}"#
        let lenient = try JSONDecoder().decode(JellyfinMediaSegmentsResponse.self, from: Data(mixed.utf8))
        precondition(lenient.items.count == 2, "A malformed marker does not discard the others")
        precondition(lenient.items[0].mediaSegment == MediaSegment(kind: .intro, startSeconds: 10, endSeconds: 50))
        precondition(lenient.items[0].belongs(to: "a1b2c3d4"), "Dashed/upper-case GUIDs match the same item")
        precondition(!lenient.items[0].belongs(to: "a1b2c3d5"))
        precondition(lenient.items[1].belongs(to: "anything"), "Markers fetched by item path without ItemId are kept")
        precondition(response.items[4].belongs(to: "episode-1") == false, "Another item's marker is still rejected")

        // Diagnostics separate server data from Kyro failures.
        precondition(MediaSegmentPlaybackPolicy.summary(load: nil, duration: 100) == "Loading")
        precondition(MediaSegmentPlaybackPolicy.summary(load: MediaSegmentLoad(), duration: 100) == "None provided by server")
        precondition(MediaSegmentPlaybackPolicy.summary(load: MediaSegmentLoad(failure: "The server returned HTTP 404."),
                                                        duration: 100).hasPrefix("Request failed"))
        let credits = MediaSegment(kind: .credits, startSeconds: 2_400, endSeconds: 2_500)
        precondition(MediaSegmentPlaybackPolicy.summary(load: MediaSegmentLoad(segments: [credits, intro]), duration: 2_600)
                     == "Intro 0:10–0:50, Credits 40:00–41:40")
        precondition(MediaSegmentPlaybackPolicy.summary(load: MediaSegmentLoad(segments: [credits]), duration: 1_000)
                     == "1 outside duration", "Markers that do not fit the file are reported, not used")
        print("Media segment tests passed")
    }
}
