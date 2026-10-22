import Foundation

@main
struct TMDBImageTierTests {
    static func main() {
        precondition(TMDBImage.url(path: "/movie-poster.jpg", size: .posterGrid)?.absoluteString
                     == "https://image.tmdb.org/t/p/w500/movie-poster.jpg")
        precondition(TMDBImage.url(path: "/episode-still.jpg", size: .episodeStill)?.absoluteString
                     == "https://image.tmdb.org/t/p/w780/episode-still.jpg")
        precondition(TMDBImage.url(path: "/cast-profile.jpg", size: .profile)?.absoluteString
                     == "https://image.tmdb.org/t/p/w185/cast-profile.jpg")
        precondition(TMDBImage.url(path: "/feature.jpg", size: .backdropOriginal)?.absoluteString
                     == "https://image.tmdb.org/t/p/original/feature.jpg")

        let source = URL(string: "https://image.tmdb.org/t/p/original/feature.jpg")!
        let standard = TMDBImageRequestKey(url: source, maxPixel: 1_410)
        let detail = TMDBImageRequestKey(url: source, maxPixel: 1_860)
        precondition(standard != detail)
        precondition(standard == TMDBImageRequestKey(url: source, maxPixel: 1_410))
        precondition(TMDBImage.renderedPixelWidth(width: 430, height: 620, scale: 3) == 1_860)
        precondition(TMDBImage.renderedPixelWidth(width: 500, height: 1_000, scale: 3) == 2_400)

        let grid = ArtworkPrefetchPlanning.imagePlan(wide: false, targetPixelWidth: 480, hasBackdrop: true)
        precondition(grid.size == .posterGrid && grid.pixelWidth == 480)
        let continueWatching = ArtworkPrefetchPlanning.imagePlan(wide: true, targetPixelWidth: 720,
                                                                  hasBackdrop: true)
        precondition(continueWatching.size == .backdrop && continueWatching.pixelWidth == 720)
        let featured = ArtworkPrefetchPlanning.imagePlan(wide: true, targetPixelWidth: 1_410,
                                                         hasBackdrop: true)
        precondition(featured.size == .backdropOriginal && featured.pixelWidth == 1_410)
        let posterFallback = ArtworkPrefetchPlanning.imagePlan(wide: true, targetPixelWidth: 1_410,
                                                               hasBackdrop: false)
        precondition(posterFallback.size == .posterLarge && posterFallback.pixelWidth == 780)
        let episodeStill = ArtworkPrefetchPlanning.episodeStillPlan(targetPixelWidth: 440)
        precondition(episodeStill.size == .episodeStill && episodeStill.pixelWidth == 440)

        print("TMDB image tier and cache identity tests passed")
    }
}
