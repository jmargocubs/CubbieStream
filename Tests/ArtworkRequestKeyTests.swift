import Foundation

@main
struct ArtworkRequestKeyTests {
    static func main() {
        let url = URL(string: "https://fixture.invalid/poster")!
        let current = ArtworkRequestKey(scope: "account-a|session-1", url: url, pixelWidth: 480)
        let cache = [current: "decoded poster"]
        precondition(cache[current] == "decoded poster")
        precondition(cache[ArtworkRequestKey(
            scope: "account-b|session-2", url: url, pixelWidth: 480)] == nil,
            "Account changes cannot reuse a decoded image")
        precondition(cache[ArtworkRequestKey(
            scope: current.scope, url: url, pixelWidth: 720)] == nil,
            "A small derivative cannot satisfy a larger surface")
        precondition(cache[ArtworkRequestKey(
            scope: current.scope, url: URL(string: "https://fixture.invalid/other")!, pixelWidth: 480)] == nil,
            "A reused card cannot display another item's artwork")
        print("Artwork request key tests passed")
    }
}
