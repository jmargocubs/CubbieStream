import CoreFoundation
import Foundation

/// Only allowlisted field paths, value types, and presence flags leave the inspector.
/// Titles are the only free-form response values in the report and are separately scrubbed.
enum XtreamVODMetadataProbe {
    static let listBytes = 2 * 1024 * 1024
    static let movieBytes = 2 * 1024 * 1024
    static let seriesBytes = 8 * 1024 * 1024

    struct Evidence: Sendable {
        var fields: [String] = []
        var title: String?
        var year: Int?
        var artwork = false
        var tmdb = false
        var imdb = false
        var parser: String

        var lines: [String] {
            ["TMDB: \(tmdb ? "present" : "not found"); IMDb: \(imdb ? "present" : "not found"); artwork: \(artwork ? "reference present" : "not found")",
             "Title: \(title ?? "not supplied"); year: \(year.map(String.init) ?? "not supplied")",
             "Current parser: \(parser)", "Fields: \(fields.isEmpty ? "none observed" : fields.joined(separator: "; "))"]
        }
    }

    struct Redactor: Sendable {
        let secrets: [String]

        func title(_ value: String) -> String {
            // Process the bounded response value before truncation, so a cut cannot expose
            // a partial URL or token. Control/format characters cannot create report lines.
            var text = value
            let sentinel = "\u{FFFC}"
            for pattern in [#"(?i)\b[a-z][a-z0-9+.-]*://\S+"#,
                            #"//\S+"#,
                            #"(?i)(?<!\w)(?:[\w-]+\.)+[a-z]{2,}(?::\d+)?(?:[/?:#]\S*)?"#,
                            #"(?i)/(?:movie|series|live)/\S+|(?:\./)?/?(?:player_api|get|xmltv)\.php\S*"#,
                            #"(?i)\b(?:username|user|password|passwd|pass|(?:access[_ -]?)?token|(?:api[_ -]?)?key|authorization|signature|sig)\s*[:=]\s*(?:"[^"]*"|'[^']*'|[^\s&,;]+)|\bbearer\s+\S+"#] {
                text = text.replacingOccurrences(of: pattern, with: sentinel, options: .regularExpression)
            }
            // Use a sentinel until all replacements are done (short credentials can occur
            // inside the display marker itself).
            for secret in Set(secrets.flatMap { secret in
                [secret, secret.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? secret]
            }).sorted(by: { $0.count > $1.count }) where !secret.isEmpty {
                text = text.replacingOccurrences(of: secret, with: sentinel, options: .caseInsensitive)
            }
            text = text.replacingOccurrences(of: sentinel, with: "[redacted]")
            let clean = String(text.unicodeScalars.map { scalar in
                CharacterSet.controlCharacters.contains(scalar) || scalar.properties.generalCategory == .format
                    ? " " : Character(scalar)
            })
            return String(clean.prefix(180))
        }
    }

    static func list(_ data: Data, kind: IPTVVODKind, ids: Set<Int>, redactor: Redactor) throws -> [Int: Evidence] {
        guard let objects = try JSONSerialization.jsonObject(with: data) as? [Any] else { throw IPTVError.unsupportedResponse }
        var result: [Int: Evidence] = [:]
        let key = kind == .movie ? "stream_id" : "series_id"
        for case let row as [String: Any] in objects {
            if result.count == ids.count { break }
            guard let id = IPTVVODRecordParser.int(row[key]), ids.contains(id), result[id] == nil else { continue }
            let parsed = (try? JSONSerialization.data(withJSONObject: row)).flatMap { IPTVVODRecordParser.record(from: $0, kind: kind) }
            result[id] = inspect(row, redactor: redactor, parsedYear: parsed?.year,
                                 parser: parsed.map { recognized(tmdb: $0.tmdbID, imdb: $0.imdbID) } ?? "row rejected")
        }
        return result
    }

    static func detail(_ data: Data, kind: IPTVVODKind, redactor: Redactor) throws -> Evidence {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["info"] is [String: Any] || (kind == .movie && root["movie_data"] is [String: Any]) ||
                (kind == .series && (root["episodes"] is [String: Any] || root["episodes"] is [Any])) else {
            throw IPTVError.unsupportedResponse
        }
        return inspect(root, redactor: redactor, parsedYear: nil,
                       parser: kind == .movie ? "not consumed by current movie importer" : "episodes only; external IDs not imported")
    }

    static func recognized(tmdb: Int?, imdb: String?) -> String {
        "TMDB \(tmdb == nil ? "no" : "yes"), IMDb \(imdb == nil ? "no" : "yes")"
    }

    private static func inspect(_ root: [String: Any], redactor: Redactor, parsedYear: Int?, parser: String) -> Evidence {
        var result = Evidence(parser: parser)
        let metadata = [root["info"] as? [String: Any], root["movie_data"] as? [String: Any], root].compactMap { $0 }
        let titles = ["name", "title", "original_name", "original_title", "o_name"]
        let years = ["year", "releaseDate", "releasedate", "release_date", "release_year", "first_air_date"]
        for row in metadata {
            if result.title == nil {
                result.title = titles.lazy.compactMap { row[$0] as? String }.first { !$0.isEmpty }.map(redactor.title)
            }
            if result.year == nil {
                result.year = years.lazy.compactMap { IPTVVODRecordParser.string(row[$0]) }.compactMap {
                    Int($0.prefix(4)).flatMap { (1888...2200).contains($0) ? $0 : nil }
                }.first
            }
        }
        result.year = result.year ?? parsedYear

        let parents: Set<String> = ["info", "movie_data", "series_data", "metadata", "external_ids", "externalIds", "provider_ids", "providerIds", "ids", "episodes"]
        let art: Set<String> = ["streamicon", "cover", "coverbig", "movieimage", "backdroppath", "poster", "posterpath", "image", "thumb"]
        var fields = Set<String>()
        var budget = 240
        func walk(_ node: Any, path: String, depth: Int) {
            guard depth <= 6, budget > 0 else { return }
            budget -= 1
            if let rows = node as? [Any] {
                for value in rows.prefix(2) { walk(value, path: path + "[]", depth: depth + 1) }
            } else if let row = node as? [String: Any] {
                for key in row.keys.sorted() where budget > 0 {
                    guard let value = row[key] else { continue }
                    let normalized = key.lowercased().filter { $0.isASCII && $0.isLetter }
                    let name = path.isEmpty ? key : "\(path).\(key)"
                    let tmdb = ["tmdb", "tmdbid", "themoviedb", "themoviedbid"].contains(normalized)
                    let imdb = ["imdb", "imdbid"].contains(normalized)
                    if (tmdb || imdb || art.contains(normalized) || titles.contains(key) || years.contains(key)),
                       key.utf8.count <= 40, key.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || $0 == 95 }) {
                        let available: Bool
                        if tmdb {
                            if let s = value as? String { available = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 > 0 } ?? false }
                            else if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                                available = n.doubleValue > 0 && n.doubleValue.rounded() == n.doubleValue
                            } else { available = false }
                            if !path.hasPrefix("episodes") { result.tmdb = result.tmdb || available }
                        } else if imdb {
                            available = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                                .range(of: "^tt[0-9]+$", options: [.regularExpression, .caseInsensitive]) != nil
                            if !path.hasPrefix("episodes") { result.imdb = result.imdb || available }
                        } else if art.contains(normalized) {
                            available = ([value] + ((value as? [Any]).map { Array($0.prefix(4)) } ?? [])).contains {
                                guard let s = $0 as? String else { return false }
                                return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            }
                            if !path.hasPrefix("episodes") { result.artwork = result.artwork || available }
                        } else { available = !(value is NSNull) }
                        fields.insert("\(name) (\(type(value)), \(available ? "present" : "no usable value"))")
                    } else if parents.contains(key) {
                        walk(value, path: name, depth: depth + 1)
                    } else if path == "episodes", Int(key) != nil {
                        walk(value, path: "episodes.<season>", depth: depth + 1)
                    }
                }
            }
        }
        walk(root, path: "", depth: 0)
        result.fields = Array(fields.sorted().prefix(32))
        return result
    }

    private static func type(_ value: Any) -> String {
        switch value {
        case is NSNull: "null"
        case is String: "string"
        case let n as NSNumber: CFGetTypeID(n) == CFBooleanGetTypeID() ? "boolean" : "number"
        case is [Any]: "array"
        case is [String: Any]: "object"
        default: "other"
        }
    }
}
