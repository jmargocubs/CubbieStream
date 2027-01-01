import Foundation

/// A separate, session-only export. No raw log lines or server-supplied strings enter it.
final class PlaybackRouteReport: @unchecked Sendable {
    enum Route: String { case app, silo_native_v2, mediabrowser_silo_compat, mediabrowser_jellyfin, aether }
    enum Stage: String {
        case source_resolution, native_session, native_item_detail, native_version_selection
        case capabilities_response, playback_start_response, playback_info_response
        case stream_load_hls, stream_load_probe, engine_state
        case startup_timing
    }
    enum Result: String { case started, ready, cancelled, no_playable_version }

    static let shared = PlaybackRouteReport()
    private let lock = NSLock()
    private var events: [String] = []
    private let limit = 32

    func recordHTTP(_ route: Route, _ stage: Stage, status: Int, body: Data) {
        let fields = PlaybackTransportDiagnosticToken.validationFields(status: status, data: body)
        append("route=\(route.rawValue) stage=\(stage.rawValue) status=\(status) validation_fields=\(fields)")
    }

    func recordNoResponse(_ route: Route, _ stage: Stage) {
        append("route=\(route.rawValue) stage=\(stage.rawValue) result=no_http_response")
    }

    func record(_ route: Route, _ stage: Stage, _ result: Result) {
        append("route=\(route.rawValue) stage=\(stage.rawValue) result=\(result.rawValue)")
    }

    /// One sanitized aggregate per tap attempt. Timings are monotonic elapsed milliseconds;
    /// this deliberately carries no media, account, session, or URL identifiers.
    func recordStartupTiming(sourceReadyMilliseconds: Int?, firstPlayingMilliseconds: Int) {
        let sourceReady = sourceReadyMilliseconds.map(String.init) ?? "unobserved"
        append("route=app stage=startup_timing result=ready source_ready_ms=\(sourceReady) first_playing_ms=\(firstPlayingMilliseconds)")
    }

    func recordFailure(_ route: Route, _ stage: Stage, error: Error) {
        let detail: String
        switch error {
        case is CancellationError, URLError.cancelled:
            record(route, stage, .cancelled)
            return
        case SiloNativeCollectionsError.httpStatus(let status), JellyfinAPIError.requestFailed(let status),
             IPTVError.requestFailed(let status):
            detail = "status=\(status)"
        case SiloNativeCollectionsError.unauthorized, MediaServerError.unauthorized, JellyfinAPIError.unauthorized:
            detail = "problem=unauthorized"
        case SiloNativeCollectionsError.invalidEndpoint, JellyfinAPIError.invalidServerURL:
            detail = "problem=invalid_endpoint"
        case SiloNativeCollectionsError.profileRequired:
            detail = "problem=profile_required"
        case JellyfinAPIError.forbidden:
            detail = "status=403"
        case is DecodingError, SiloNativeCollectionsError.invalidResponse, JellyfinAPIError.decodingFailed:
            detail = "problem=invalid_response"
        case MediaServerError.unsupportedOperation:
            detail = "problem=unsupported_operation"
        case let network as URLError:
            detail = "problem=network code=\(network.code.rawValue)"
        default:
            detail = "problem=unclassified"
        }
        append("route=\(route.rawValue) stage=\(stage.rawValue) result=failed \(detail)")
    }

    func recordEngineStateFailure(code: Int?, ffmpegCode: Int?) {
        let codeField = code.map { " code=\($0)" } ?? ""
        let ffmpegField = ffmpegCode.map { " ffmpeg_code=\($0)" } ?? ""
        append("route=aether stage=engine_state result=failed\(codeField)\(ffmpegField)")
    }

    @MainActor
    func resolveSource<T>(kind: MediaKind, _ resolve: @MainActor () async throws -> T) async rethrows -> T {
        let label = switch kind {
        case .movie: "movie"
        case .series: "series"
        case .episode: "episode"
        case .live: "live"
        }
        append("route=app stage=source_resolution result=started kind=\(label)")
        do {
            let value = try await resolve()
            record(.app, .source_resolution, .ready)
            return value
        } catch {
            recordFailure(.app, .source_resolution, error: error)
            throw error
        }
    }

    private func append(_ event: String) {
        lock.withLock {
            events.append(event)
            if events.count > limit { events.removeFirst(events.count - limit) }
        }
    }

    func snapshot() -> [String] { lock.withLock { events } }

    func clear() { lock.withLock { events.removeAll() } }
}

/// Keeps playback diagnostics to a small allowlist. Never pass URLs, IDs, headers, or response
/// text through this formatter.
enum PlaybackTransportDiagnosticToken {
    private static let fields: Set<String> = [
        "allowed", "protocolVersions", "protocol_versions", "features", "installationId",
        "installation_id", "outcome", "playbackPlan", "playback_plan", "sessionId", "session_id",
        "stream", "url", "container", "headers", "delivery", "file_id", "profile_id",
        "protocol_version", "start_position", "client_playback_context", "MediaSources",
        "ErrorCode", "PlaySessionId", "UserId", "DeviceProfile", "Id",
        "SupportsDirectPlay", "SupportsDirectStream", "SupportsTranscoding"
    ]

    static func errorCode(_ value: String?) -> String {
        guard let value else { return "none" }
        switch value {
        case "None", "NoCompatibleStream", "NotAllowed", "RateLimitExceeded": return value
        default: return "redacted"
        }
    }

    static func fieldName(_ value: String) -> String {
        fields.contains(value) ? value : "response_body"
    }

    static func field(_ details: String) -> String {
        let marker = "missing field '"
        guard let start = details.range(of: marker)?.upperBound,
              let end = details[start...].firstIndex(of: "'") else { return "response_body" }
        return fieldName(String(details[start..<end]))
    }

    /// Accept only exact schema keys from a bounded validation envelope, never its values.
    static func validationFields(status: Int, data: Data) -> String {
        guard status == 422, data.count <= 16_384,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return "none" }
        let errors = object["errors"] as? [String: Any]
        let fieldNames = errors?.keys.filter { fields.contains($0) }.sorted() ?? []
        return fieldNames.isEmpty ? "none" : fieldNames.joined(separator: ",")
    }

    static func version(_ value: String?) -> String {
        guard let value, !value.isEmpty, value.count <= 24,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else { return "unknown" }
        return value
    }
}

enum SiloNativePlaybackDiagnostics {
    static func missingCapabilityInputs(allowed: Bool, protocolV3: Bool, feature: Bool) -> [String] {
        var missing: [String] = []
        if !allowed { missing.append("allowed") }
        if !protocolV3 { missing.append("protocol_version_3") }
        if !feature { missing.append("playback_plan_v3") }
        return missing
    }

    static func missingPlanInputs(outcome: String?, hasPlan: Bool, hasSession: Bool,
                                  validStreamURL: Bool) -> [String] {
        var missing: [String] = []
        if outcome != "playable" { missing.append("outcome_playable") }
        if !hasPlan { missing.append("playback_plan") }
        if !hasSession { missing.append("session_id") }
        if !validStreamURL { missing.append("stream_url") }
        return missing
    }
}
