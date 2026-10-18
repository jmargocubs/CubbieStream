import Foundation

@main
struct ArtworkPrefetchTests {
    static func main() {
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 0, around: 0).isEmpty)
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 5, around: -1).isEmpty)
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 5, around: 5).isEmpty)

        // Middle card: one behind, three ahead.
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 10, around: 4) == [3, 5, 6, 7])
        // Leading edge: only ahead.
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 10, around: 0) == [1, 2, 3])
        // Trailing edge: only behind, truncated ahead.
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 5, around: 4) == [3])
        // Custom windows stay bounded.
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 8, around: 2, ahead: 2, behind: 0) == [3, 4])
        precondition(ArtworkPrefetchPlanning.neighborIndices(count: 8, around: 2, ahead: 0, behind: 2) == [0, 1])

        print("Artwork prefetch tests passed")
    }
}
