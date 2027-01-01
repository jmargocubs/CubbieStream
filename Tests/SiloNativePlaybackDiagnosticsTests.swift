import Foundation

private final class PlaybackHTTPFixture: URLProtocol {
    nonisolated(unsafe) static var terminalReason: String?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "fixture.invalid" else {
            preconditionFailure("Unexpected fixture origin")
        }
        let status: Int
        let body: String
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/v2/playback/capabilities"):
            status = 200
            body = #"{"installation_id":"fixture-install","allowed":true,"protocol_versions":[3],"features":["playback_plan_v3"]}"#
        case ("POST", "/api/v2/playback/start") where Self.terminalReason != nil:
            status = 201
            body = #"{"protocol_version":3,"server_features":[],"outcome":"adaptation_unavailable","terminal":{"reason":"\#(Self.terminalReason!)","message":"private server text","retryable":false}}"#
        case ("POST", "/api/v2/playback/start"), ("POST", "/Items/episode-fixture/PlaybackInfo"):
            status = 422
            body = #"{"errors":{"file_id":["opaqueCredential"],"opaqueCredential":["wrong"]}}"#
        default: preconditionFailure("Unexpected playback fixture route")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct SiloNativePlaybackDiagnosticsTests {
    static func main() async throws {
        precondition(PlaybackTransportDiagnosticToken.errorCode("NoCompatibleStream") == "NoCompatibleStream")
        precondition(PlaybackTransportDiagnosticToken.errorCode("opaqueCredential") == "redacted")
        precondition(PlaybackTransportDiagnosticToken.field("missing field 'MediaSources' at root") == "MediaSources")
        precondition(PlaybackTransportDiagnosticToken.field("missing field 'opaqueCredential'") == "response_body")
        precondition(PlaybackTransportDiagnosticToken.field("arbitrary body text") == "response_body")
        let validation = Data(#"{"errors":{"file_id":["opaqueCredential"],"opaqueCredential":["wrong"],"start_position":[]},"detail":"private"}"#.utf8)
        precondition(PlaybackTransportDiagnosticToken.validationFields(status: 422, data: validation) == "file_id,start_position")
        precondition(PlaybackTransportDiagnosticToken.validationFields(status: 500, data: validation) == "none")
        precondition(PlaybackTransportDiagnosticToken.validationFields(status: 422, data: Data(repeating: 0, count: 16_385)) == "none")
        precondition(PlaybackTransportDiagnosticToken.version("1.2.3-beta") == "1.2.3-beta")
        precondition(PlaybackTransportDiagnosticToken.version("https://private.invalid") == "unknown")
        precondition(SiloNativePlaybackDiagnostics.missingCapabilityInputs(
            allowed: true, protocolV3: true, feature: true).isEmpty)
        precondition(SiloNativePlaybackDiagnostics.missingCapabilityInputs(
            allowed: false, protocolV3: false, feature: false)
            == ["allowed", "protocol_version_3", "playback_plan_v3"])
        precondition(SiloNativePlaybackDiagnostics.missingCapabilityInputs(
            allowed: true, protocolV3: true, feature: false) == ["playback_plan_v3"])
        precondition(SiloNativePlaybackDiagnostics.missingPlanInputs(
            outcome: "playable", hasPlan: true, hasSession: true, validStreamURL: true).isEmpty)
        precondition(SiloNativePlaybackDiagnostics.missingPlanInputs(
            outcome: "unsupported", hasPlan: false, hasSession: false, validStreamURL: false)
            == ["outcome_playable", "playback_plan", "session_id", "stream_url"])
        precondition(SiloNativePlaybackDiagnostics.missingPlanInputs(
            outcome: "playable", hasPlan: true, hasSession: false, validStreamURL: true)
            == ["session_id"])

        let configuration = URLSessionConfiguration.ephemeral
        PlaybackRouteReport.shared.clear()
        configuration.protocolClasses = [PlaybackHTTPFixture.self]
        let session = URLSession(configuration: configuration)
        let server = URL(string: "https://fixture.invalid")!
        let native = try SiloNativeCollectionsClient(serverURL: server, session: session)
        let identity = try SiloNativeIdentity(accountID: "fixture-account", profileID: "fixture-profile")
        do {
            _ = try await native.startPlayback(fileID: "movie-fixture", profileID: "fixture-profile",
                                                bearer: "fixture-token", identity: identity, startSeconds: 10)
            preconditionFailure("Expected native HTTP 422")
        } catch SiloNativeCollectionsError.httpStatus(422) {}
        let compatibility = JellyfinAPIClient(serverURL: server, accessToken: "fixture-token", session: session)
        do {
            _ = try await compatibility.playbackInfo(itemID: "episode-fixture", userID: "fixture-account")
            preconditionFailure("Expected compatibility HTTP 422")
        } catch JellyfinAPIError.requestFailed(422) {}
        precondition(PlaybackRouteReport.shared.snapshot() == [
            "route=silo_native_v2 stage=capabilities_response status=200 validation_fields=none",
            "route=silo_native_v2 stage=playback_start_response status=422 validation_fields=file_id",
            "route=mediabrowser_silo_compat stage=playback_info_response status=422 validation_fields=file_id"
        ])
        let report = PlaybackRouteReport()
        for status in 400..<440 { report.recordHTTP(.silo_native_v2, .playback_start_response, status: status, body: validation) }
        precondition(report.snapshot().count == 32)
        precondition(report.snapshot().first?.contains("status=408") == true)
        report.clear()
        precondition(report.snapshot().isEmpty)
        do {
            _ = try await report.resolveSource(kind: .movie) {
                report.recordFailure(.silo_native_v2, .native_item_detail, error: SiloNativeCollectionsError.httpStatus(422))
                throw JellyfinAPIError.decodingFailed(endpoint: "fixture-token", details: "secret body")
            } as Int
            preconditionFailure("Expected the original lookup error")
        } catch JellyfinAPIError.decodingFailed {}
        _ = await report.resolveSource(kind: .episode) { 1 }
        report.record(.aether, .stream_load_probe, .started)
        report.recordEngineStateFailure(code: -1, ffmpegCode: -2)
        precondition(report.snapshot() == [
            "route=app stage=source_resolution result=started kind=movie",
            "route=silo_native_v2 stage=native_item_detail result=failed status=422",
            "route=app stage=source_resolution result=failed problem=invalid_response",
            "route=app stage=source_resolution result=started kind=episode",
            "route=app stage=source_resolution result=ready",
            "route=aether stage=stream_load_probe result=started",
            "route=aether stage=engine_state result=failed code=-1 ffmpeg_code=-2"
        ])
        for (sent, token) in [("transcoding_disabled", "transcoding_disabled"), ("private server text", "other")] {
            PlaybackHTTPFixture.terminalReason = sent
            PlaybackRouteReport.shared.clear()
            do {
                _ = try await native.startPlayback(fileID: "movie-fixture", profileID: "fixture-profile",
                                                    bearer: "fixture-token", identity: identity, startSeconds: nil)
                preconditionFailure("Expected a refusal")
            } catch SiloNativeCollectionsError.playbackRefused(let reason) { precondition(reason == token) }
            precondition(PlaybackRouteReport.shared.snapshot().last
                == "route=silo_native_v2 stage=playback_plan result=refused reason=\(token)")
        }
        let journal = FileManager.default.temporaryDirectory
            .appendingPathComponent("HayReelPlaybackRoutes-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: journal) }
        let persistent = PlaybackRouteReport(persistenceURL: journal)
        persistent.recordStreamLoad(.stream_load_probe, source: PlaybackSource(
            url: URL(string: "https://fixture.invalid/video?token=private-value")!,
            httpHeaders: ["Authorization": "private-token"], mode: .directPlay,
            container: "mkv", videoCodec: "private-codec", audioCodec: "aac", resolution: "1080p"))
        let relaunched = PlaybackRouteReport(persistenceURL: journal)
        precondition(relaunched.snapshot() == [
            "route=aether stage=stream_load_probe result=started container=mkv video=other audio=aac"
        ])
        for status in 400..<440 { relaunched.recordHTTP(.silo_native_v2, .native_item_detail, status: status, body: validation) }
        precondition(PlaybackRouteReport(persistenceURL: journal).snapshot().count == 32)
        relaunched.clear()
        precondition(PlaybackRouteReport(persistenceURL: journal).snapshot().isEmpty)
        print("Silo native playback diagnostic tests passed")
    }
}
