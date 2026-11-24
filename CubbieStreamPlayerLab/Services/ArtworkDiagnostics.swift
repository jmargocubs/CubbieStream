#if DEBUG || ARTWORK_DIAGNOSTICS
import Foundation
import OSLog

/// Console filter: subsystem == "com.cubbiestream.app" AND category == "Artwork".
/// Events keep short process-local asset hashes and truncated media IDs.
/// They never store credentials, tokens, or full server URLs.
enum ArtworkDiagnostics {
    static let didChangeNotification = Notification.Name("KyroArtworkDiagnosticsDidChange")
    private static let logger = Logger(subsystem: "com.cubbiestream.app", category: "Artwork")
    private static let lock = NSLock()
    private static var buffer: [String] = []
    private static var flash: [String] = []
    private static let limit = 400
    private static let flashLimit = 800

    private static let enabledKey = "KyroArtworkDiagnosticsEnabled"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    static func asset(_ url: URL) -> String {
        String(format: "%08X", UInt(bitPattern: url.hashValue) & 0xFFFF_FFFF)
    }

    /// Short process-local token. Use this for scopes and other identifiers
    /// that must not appear in the log as server URLs or account ids.
    static func token(_ value: String) -> String {
        String(format: "%08X", UInt(bitPattern: value.hashValue) & 0xFFFF_FFFF)
    }

    /// Truncated media identifier for correlation (first UUID segment when possible).
    static func media(_ id: String) -> String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "none" }
        if let dash = trimmed.firstIndex(of: "-") {
            return String(trimmed[..<dash])
        }
        return String(trimmed.prefix(8))
    }

    static func kind(_ url: URL) -> String {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "Images"), index + 1 < parts.count else { return "other" }
        let kind = parts[index + 1].lowercased()
        return ["primary", "backdrop", "thumb", "logo", "banner", "art", "disc", "box"].contains(kind) ? kind : "other"
    }

    /// Image types the item exposes, e.g. `primary,backdrop`, or `none`.
    static func availableArt(primary: Bool, thumb: Bool, backdrop: Bool) -> String {
        let types = [primary ? "primary" : nil, thumb ? "thumb" : nil, backdrop ? "backdrop" : nil].compactMap { $0 }
        return types.isEmpty ? "none" : types.joined(separator: ",")
    }

    static func milliseconds(since start: TimeInterval) -> Int {
        Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
    }

    static func record(_ event: String) {
        guard isEnabled else { return }
        append(event, flash: false)
    }

    /// Scroll-flash evidence kept apart from the HTTP ring so downloads cannot
    /// push an eviction or a placeholder paint out of the export.
    static func recordFlash(_ event: String) {
        guard isEnabled else { return }
        append(event, flash: true)
    }

    private static func append(_ event: String, flash isFlash: Bool) {
        let stamp = Int(ProcessInfo.processInfo.systemUptime * 1_000)
        let line = "t=\(stamp) \(event)"
        logger.debug("\(line, privacy: .public)")
        lock.lock()
        if isFlash {
            flash.append(line)
            if flash.count > flashLimit {
                flash.removeFirst(flash.count - flashLimit)
            }
        }
        buffer.append(line)
        if buffer.count > limit {
            buffer.removeFirst(buffer.count - limit)
        }
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    static func response(url: URL, http: HTTPURLResponse?, bytes: Int, since start: TimeInterval, fetch: String) {
        let control = http?.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
        let maxAge = control.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("max-age=") }
            .flatMap { Int($0.dropFirst("max-age=".count)) } ?? -1
        record("http asset=\(asset(url)) kind=\(kind(url)) status=\(http?.statusCode ?? 0) bytes=\(bytes) expectedBytes=\(http?.expectedContentLength ?? -1) ms=\(milliseconds(since: start)) fetch=\(fetch) noStore=\(control.contains("no-store")) noCache=\(control.contains("no-cache")) private=\(control.contains("private")) maxAge=\(maxAge) hasETag=\(http?.value(forHTTPHeaderField: "ETag") != nil)")
    }

    static func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    static func flashSnapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return flash
    }

    static func exportText() -> String {
        let flashEvents = flashSnapshot()
        let events = snapshot()
        let header = [
            "Kyro artwork diagnostics",
            "build=\(buildLabel)",
            "events=\(events.count)",
            "flash=\(flashEvents.count)",
            "note=no credentials, tokens, or full URLs",
            "--- flash"
        ]
        return (header + flashEvents + ["--- events"] + events).joined(separator: "\n")
    }

    static func clear() {
        lock.lock()
        buffer.removeAll(keepingCapacity: true)
        flash.removeAll(keepingCapacity: true)
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    private static var buildLabel: String {
#if ARTWORK_DIAGNOSTICS
        "artwork-diagnostics"
#elseif DEBUG
        "debug"
#else
        "unknown"
#endif
    }
}
#endif
