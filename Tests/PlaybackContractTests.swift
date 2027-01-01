import Foundation

@main
struct PlaybackContractTests {
    static func main() throws {
        precondition(SiloPlaybackDelivery.mode(for: "original_http") == .directPlay)
        precondition(SiloPlaybackDelivery.mode(for: "server_remux_hls") == .directStream)
        precondition(SiloPlaybackDelivery.mode(for: "server_remux_progressive") == .directStream)
        precondition(SiloPlaybackDelivery.mode(for: "server_transcode_hls") == .transcoding)
        precondition(SiloPlaybackDelivery.mode(for: "unknown") == .directPlay)
        let server = URL(string: "https://jellyfin.example.test")!
        let client = JellyfinAPIClient(serverURL: server, accessToken: "private-test-token")
        let directJSON = """
        {"MediaSources":[{"Id":"source-1","Container":"mkv","SupportsDirectPlay":true,
        "SupportsDirectStream":true,"SupportsTranscoding":true,
        "DirectStreamUrl":"/Videos/movie-1/stream?static=true&mediaSourceId=source-1&api_key=private-test-token&PlaySessionId=session-1",
        "TranscodingUrl":"/Videos/movie-1/master.m3u8?PlaySessionId=session-1",
        "MediaStreams":[{"Type":"Video","Codec":"hevc","Width":1920,"Height":1080},
        {"Type":"Audio","Codec":"dts"}]}]}
        """
        let decoder = JSONDecoder()
        let direct = try SiloPlaybackSourceSelector.select(from: decoder.decode(JellyfinPlaybackInfo.self, from: Data(directJSON.utf8)), client: client)
        precondition(direct.mode == .directPlay)
        precondition(direct.container == "mkv" && direct.videoCodec == "hevc" && direct.audioCodec == "dts")
        precondition(direct.resolution == "1920×1080")
        precondition(direct.url.absoluteString.contains("PlaySessionId=session-1"))
        precondition(!direct.url.absoluteString.contains("private-test-token"))
        precondition(direct.httpHeaders["X-Emby-Authorization"] == "MediaBrowser Token=private-test-token")

        let transcodeJSON = """
        {"MediaSources":[{"Id":"source-2","SupportsDirectPlay":false,
        "SupportsDirectStream":false,"SupportsTranscoding":true,
        "TranscodingUrl":"/Videos/movie-2/master.m3u8?PlaySessionId=session-2"}]}
        """
        let transcode = try SiloPlaybackSourceSelector.select(from: decoder.decode(JellyfinPlaybackInfo.self, from: Data(transcodeJSON.utf8)), client: client)
        precondition(transcode.mode == .transcoding && transcode.container == "HLS")

        let remuxJSON = """
        {"MediaSources":[{"Id":"source-3","Container":"mkv","SupportsDirectPlay":false,
        "SupportsDirectStream":true,"SupportsTranscoding":false,
        "DirectStreamUrl":"/Videos/episode-1/stream?static=false&PlaySessionId=session-3"}]}
        """
        let remux = try SiloPlaybackSourceSelector.select(from: decoder.decode(JellyfinPlaybackInfo.self, from: Data(remuxJSON.utf8)), client: client)
        precondition(remux.mode == .directStream && remux.container == "MP4 remux")

        let unsupportedJSON = """
        {"MediaSources":[{"Id":"source-4","Container":"unknown","SupportsDirectPlay":true,
        "SupportsDirectStream":false,"SupportsTranscoding":false,
        "DirectStreamUrl":"/Videos/movie-4/stream?static=true"}]}
        """
        do { _ = try SiloPlaybackSourceSelector.select(from: decoder.decode(JellyfinPlaybackInfo.self, from: Data(unsupportedJSON.utf8)), client: client); fatalError("Expected unsupported format") }
        catch is JellyfinAPIError { }

        let unavailable = try decoder.decode(JellyfinPlaybackInfo.self, from: Data("{\"MediaSources\":[],\"ErrorCode\":\"NoCompatibleStream\"}".utf8))
        do { _ = try SiloPlaybackSourceSelector.select(from: unavailable, client: client); fatalError("Expected a compatibility error") }
        catch let error as JellyfinAPIError { precondition(error.localizedDescription.contains("NoCompatibleStream")) }

        do { _ = try client.resolvedPlaybackURL("https://other.example.test/Videos/1/stream"); fatalError("Expected a cross-server URL error") }
        catch is JellyfinAPIError { }

        print("Playback contract tests passed")
    }
}
