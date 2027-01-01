import Foundation

/// A separate, session-only export. No raw log lines or server-supplied strings enter it.
final class PlaybackRouteReport: @unchecked Sendable {
    enum Route: String { case silo_native_v2, mediabrowser_silo_compat, mediabrowser_jellyfin }
    enum Stage: String { case capabilities_response, playback_start_response, playback_info_response }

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
