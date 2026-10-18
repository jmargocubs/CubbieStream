import Foundation

@main
struct ArtworkPriorityTests {
    static func main() {
        let backdrop = URL(string: "https://example.test/bd")!
        let thumb = URL(string: "https://example.test/thumb")!
        let poster = URL(string: "https://example.test/poster")!

        let withBackdrop = MediaItem(id: "m1", title: "Title", subtitle: "sub", kind: .movie,
                                     imageURL: poster, backdropURL: backdrop, thumbURL: thumb,
                                     accent: "purple")
        let noBackdrop = MediaItem(id: "m2", title: "Title", subtitle: "sub", kind: .episode,
                                   imageURL: poster, backdropURL: nil, thumbURL: thumb,
                                   accent: "orange", seriesName: "Series", seriesID: "s")
        let nothingWide = MediaItem(id: "m3", title: "Title", subtitle: "sub", kind: .movie,
                                    imageURL: poster, accent: "purple")
        let stillOnly = MediaItem(id: "m5", title: "Title", subtitle: "sub", kind: .episode,
                                  imageURL: poster, accent: "orange", seriesName: "Series", seriesID: "s")
        let duplicate = MediaItem(id: "m6", title: "Title", subtitle: "sub", kind: .episode,
                                  imageURL: poster, backdropURL: poster, thumbURL: poster, accent: "orange")
        let bare = MediaItem(id: "m4", title: "Title", subtitle: "sub", kind: .series, imageURL: nil, accent: "orange")

        // Wide surfaces prefer the genuinely wide sources in priority order.
        precondition(ArtworkPriority.wideURLs(withBackdrop) == [backdrop, thumb, poster])
        precondition(ArtworkPriority.wideURLs(noBackdrop) == [thumb, poster])
        precondition(ArtworkPriority.wideURLs(nothingWide) == [poster])
        precondition(ArtworkPriority.wideURLs(stillOnly) == [poster])
        precondition(ArtworkPriority.wideURLs(duplicate) == [poster])
        precondition(ArtworkPriority.wideURLs(bare).isEmpty)

        // Portrait cards lead with the poster, never a poster-less gap.
        precondition(ArtworkPriority.portraitURLs(withBackdrop) == [poster, thumb, backdrop])
        precondition(ArtworkPriority.portraitURLs(bare).isEmpty)

        // Preferred picks exactly the first available of the chosen shape.
        precondition(ArtworkPriority.preferred(wide: true, for: withBackdrop) == backdrop)
        precondition(ArtworkPriority.preferred(wide: true, for: noBackdrop) == thumb)
        precondition(ArtworkPriority.preferred(wide: true, for: nothingWide) == poster)
        precondition(ArtworkPriority.preferred(wide: false, for: withBackdrop) == poster)
        precondition(ArtworkPriority.preferred(wide: false, for: bare) == nil)

        // A poster on a wide card reuses the portrait key; an episode still stays wide.
        precondition(ArtworkPriority.sourcePixelWidth(for: poster, in: nothingWide, wide: true, target: 720) == 480)
        precondition(ArtworkPriority.sourcePixelWidth(for: poster, in: nothingWide, wide: false, target: 480) == 480)
        precondition(ArtworkPriority.sourcePixelWidth(for: poster, in: stillOnly, wide: true, target: 720) == 720)
        precondition(ArtworkPriority.sourcePixelWidth(for: backdrop, in: withBackdrop, wide: true, target: 720) == 720)
        precondition(ArtworkPriority.sourcePixelWidth(for: poster, in: duplicate, wide: true, target: 720) == 720)
        precondition(ArtworkPriority.sourcePixelWidth(for: poster, in: nothingWide, wide: true, target: 240) == 240)

        // The full-screen loader only takes genuinely wide art; a poster is never stretched.
        precondition(ArtworkPriority.fullscreenBackdropURL(withBackdrop) == backdrop)
        precondition(ArtworkPriority.fullscreenBackdropURL(noBackdrop) == thumb, "Thumb when no backdrop")
        precondition(ArtworkPriority.fullscreenBackdropURL(nothingWide) == nil, "A movie poster is not used")
        precondition(ArtworkPriority.fullscreenBackdropURL(stillOnly) == poster, "An episode still is wide art")
        precondition(ArtworkPriority.fullscreenBackdropURL(bare) == nil)

        // Decode target is bounded to display pixels, never below screen scale.
        precondition(ArtworkPriority.pixelWidth(for: 200, screenScale: 3) == 600)
        precondition(ArtworkPriority.pixelWidth(for: 200, screenScale: 0) == 200)

        // Existing carousel primary actions keep their contract.
        let resumable = MediaItem(id: "s1", title: "Series", subtitle: "sub", kind: .series,
                                  imageURL: nil, accent: "orange", resumePositionTicks: 400_000_000)
        if case .play(let label) = FeaturedTitleSelector.primaryAction(for: resumable, hasNextUp: true) {
            precondition(label == "Resume")
        } else {
            precondition(false, "A resolvable series keeps its play action")
        }
        if case .details = FeaturedTitleSelector.primaryAction(for: resumable, hasNextUp: false) {
        } else {
            precondition(false, "An unresolved series shows Details until resolution lands")
        }
        if case .play = FeaturedTitleSelector.primaryAction(for: noBackdrop, hasNextUp: false) {
        } else {
            precondition(false, "Directly playable kinds always keep Play")
        }

        print("Artwork priority tests passed")
    }
}
