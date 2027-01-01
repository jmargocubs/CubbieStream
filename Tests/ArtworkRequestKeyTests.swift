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

        func server(_ route: String, scope: String = "jellyfin-a", width: Int = 480) -> ArtworkRequestKey {
            ArtworkRequestKey(scope: scope, url: URL(string: "https://fixture.invalid/Items/42/Images/\(route)")!,
                              pixelWidth: width, serverArtwork: true)
        }
        let original = server("Primary?tag=rev1&api_key=short-lived")
        let rotated = server("Primary?api_key=rotated&tag=rev1")
        precondition(original == rotated && original.sourceID == rotated.sourceID)
        precondition(original != server("Primary?tag=rev2") && original != server("Thumb?tag=rev1"))
        precondition(original != server("Primary?tag=rev1", scope: "other-user"))
        let large = server("Primary?tag=rev1", width: 720)
        precondition(original != large && original.sourceID == large.sourceID)
        precondition(original.sourceID.count == 64 && !original.sourceID.contains("rev1"))
        let resized = ArtworkRequestKey.serverURL(original.url, provider: "jellyfin", pixelWidth: 400)
        precondition(resized.query?.contains("maxWidth=480") == true && resized.query?.contains("tag=rev1") == true)
        precondition(ArtworkRequestKey.serverURL(original.url, provider: "silo", pixelWidth: 400) == original.url)
        let publicA = ArtworkRequestKey(scope: "xtream-a", url: original.url, pixelWidth: 480)
        let publicB = ArtworkRequestKey(scope: "xtream-a", url: rotated.url, pixelWidth: 480)
        precondition(publicA != publicB, "Opaque public query items are not safe to canonicalize")
        func native(_ name: String, _ query: String, scope: String = "silo-native:child") -> ArtworkRequestKey {
            ArtworkRequestKey(scope: scope,
                url: URL(string: "https://fixture.invalid/api/v2/artwork/42/poster/\(name)?\(query)")!,
                pixelWidth: 480, serverArtwork: true)
        }
        let signed = native("w480.rev1.webp", "sig=first&exp=1&variant=card")
        precondition(signed == native("w480.rev1.webp", "exp=2&variant=card&sig=second"))
        precondition(signed != native("w480.rev1.webp", "variant=detail&sig=first"))
        precondition(signed != native("w480.rev2.webp", "variant=card&sig=first"))
        precondition(signed != native("w480.rev1.webp", "variant=card&sig=first", scope: "silo-native:adult"))
        precondition(native("w480.webp", "sig=first") != native("w480.webp", "sig=second"))
        precondition(native("w480.rev1.webp", "variant=a&variant=b") != native("w480.rev1.webp", "variant=b&variant=a"))
        let opaqueCDN = URL(string: "https://fixture.invalid/poster/w480.rev1.webp?sig=one")!
        let otherCDN = URL(string: "https://fixture.invalid/poster/w480.rev1.webp?sig=two")!
        precondition(ArtworkRequestKey.siloCacheLocator(opaqueCDN) != ArtworkRequestKey.siloCacheLocator(otherCDN))
        precondition(ArtworkRequestKey.accountScope(provider: "silo", server: url, userID: "u")
                     != ArtworkRequestKey.accountScope(provider: "jellyfin", server: url, userID: "u"))
        precondition(ArtworkPresentationIdentity(media: "account-a|42", candidates: []).retains(original, for: "account-a|42"))
        precondition(ArtworkPresentationIdentity(media: "account-a|42", candidates: [rotated]).retains(original, for: "account-a|42"))
        precondition(ArtworkPresentationIdentity(media: "account-a|42", candidates: [server("Primary?tag=rev2")])
            .retains(original, for: "account-a|42"))
        precondition(!ArtworkPresentationIdentity(media: "account-a|42", candidates: [signed])
            .retains(original, for: "account-a|42"))
        precondition(!ArtworkPresentationIdentity(media: "account-b|42", candidates: []).retains(original, for: "account-a|42"))
        print("Artwork request key tests passed")
    }
}
