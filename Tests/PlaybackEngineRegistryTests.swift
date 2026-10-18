import Foundation

@main
struct PlaybackEngineRegistryTests {
    @MainActor static func main() throws {
        let registry = PlaybackEngineRegistry()
        let kinds = Set(PlaybackEngineKind.allCases)
        precondition(kinds == [.aether, .appleSystemPlayer])

        let aether = registry.capabilities(for: .aether)
        precondition(aether.supportedContainers.contains("mkv"))
        precondition(aether.httpAuthentication == .supported)
        precondition(aether.subtitles == .supported)
        precondition(aether.pictureInPicture == .supported)
        precondition(aether.airPlay == .unknown)
        precondition(aether.supportedCodecs.isEmpty,
                     "Codec support is intentionally unclaimed until the engine exposes a stable list")

        let apple = registry.capabilities(for: .appleSystemPlayer)
        precondition(apple.supportedContainers == ["mp4", "m4v", "mov", "hls"])
        precondition(apple.httpAuthentication == .unsupported)
        precondition(apple.subtitles == .unsupported)
        precondition(apple.pictureInPicture == .unsupported)
        precondition(apple.airPlay == .unknown)

        let native = try registry.makeEngine(.appleSystemPlayer)
        precondition(native.name == "AVPlayer")
        precondition(native.capabilities == apple)
        native.stop()

        let aetherEngine = try registry.makeEngine(.aether)
        precondition(aetherEngine.name.hasPrefix("AetherEngine"))
        precondition(aetherEngine.capabilities == aether)
        aetherEngine.stop()

        print("Playback engine registry tests passed")
    }
}
