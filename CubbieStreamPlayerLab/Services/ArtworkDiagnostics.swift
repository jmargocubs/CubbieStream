#if DEBUG
import Foundation
import OSLog

/// Console filter: subsystem == "com.cubbiestream.app" AND category == "Artwork".
/// Asset IDs are short process-local hashes, never URLs, item IDs, or credentials.
enum ArtworkDiagnostics {
    private static let logger = Logger(subsystem: "com.cubbiestream.app", category: "Artwork")

    static func asset(_ url: URL) -> String {
        String(format: "%08X", UInt(bitPattern: url.hashValue) & 0xFFFF_FFFF)
    }

    static func kind(_ url: URL) -> String {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "Images"), index + 1 < parts.count else { return "other" }
        return parts[index + 1].lowercased()
    }

    static func milliseconds(since start: TimeInterval) -> Int {
        Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
    }

    static func record(_ event: String) {
        logger.debug("\(event, privacy: .public)")
    }

    static func response(url: URL, http: HTTPURLResponse?, bytes: Int, since start: TimeInterval) {
        let control = http?.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
        let maxAge = control.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("max-age=") }
            .flatMap { Int($0.dropFirst("max-age=".count)) } ?? -1
        record("http asset=\(asset(url)) kind=\(kind(url)) status=\(http?.statusCode ?? 0) bytes=\(bytes) expectedBytes=\(http?.expectedContentLength ?? -1) ms=\(milliseconds(since: start)) noStore=\(control.contains("no-store")) noCache=\(control.contains("no-cache")) private=\(control.contains("private")) maxAge=\(maxAge) hasETag=\(http?.value(forHTTPHeaderField: "ETag") != nil)")
    }
}
#endif
