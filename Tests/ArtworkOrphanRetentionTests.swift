import Foundation

@main
struct ArtworkOrphanRetentionTests {
    static func main() {
        var retention = ArtworkOrphanRetention<String>(limit: 2)
        precondition(retention.detach(key: "queued", started: false) == ["queued"],
                     "A download that has not started must be cancelled with its cell")
        precondition(retention.retained.isEmpty)

        precondition(retention.detach(key: "a", started: true).isEmpty)
        precondition(retention.detach(key: "b", started: true).isEmpty)
        precondition(retention.detach(key: "c", started: true) == ["c"],
                     "The newest off-screen download is the one discarded")
        precondition(retention.retained == ["a", "b"])

        retention.join("b")
        precondition(retention.retained == ["a"])
        precondition(retention.detach(key: "b", started: true).isEmpty)
        precondition(retention.retained == ["a", "b"])

        retention.finish("a")
        precondition(retention.retained == ["b"])
        print("Artwork orphan retention tests passed")
    }
}
