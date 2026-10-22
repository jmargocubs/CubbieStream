import Foundation

/// Identity for a third-party marker lookup. TheIntroDB is TVDB-first; TMDB and
/// IMDb are accepted server-side but resolved more slowly.
struct MarkerIdentity: Equatable, Sendable {
    var tvdbID: Int?
    var tmdbID: Int?
    var imdbID: String?
    var season: Int?
    var episode: Int?
    var isEpisode: Bool
    var durationSeconds: TimeInterval

    var hasIdentity: Bool {
        tvdbID != nil || tmdbID != nil || imdbID != nil
    }

    var cacheKey: String {
        "\(tvdbID ?? 0)|\(tmdbID ?? 0)|\(imdbID ?? "")|\(isEpisode ? season ?? 0 : -1)|\(isEpisode ? episode ?? 0 : -1)"
    }
}

/// Merges server-provided markers with one external provider's answers.
/// Server markers own their kind: an external segment is adopted only when the
/// server has no valid segment of that kind, so a server correction always wins.
enum MarkerMergePolicy {
    static func merged(server: [MediaSegment], external: [MediaSegment], duration: TimeInterval) -> [MediaSegment] {
        let validServer = server.compactMap { $0.validated(duration: duration) }
        let ownedKinds = Set(validServer.map(\.kind))
        var result = validServer
        for candidate in external {
            guard !ownedKinds.contains(candidate.kind),
                  let segment = candidate.validated(duration: duration) else { continue }
            let duplicate = result.contains {
                $0.kind == segment.kind
                    && abs($0.startSeconds - segment.startSeconds) < 1
                    && abs($0.endSeconds - segment.endSeconds) < 1
            }
            if !duplicate { result.append(segment) }
        }
        return result.sorted {
            if $0.startSeconds != $1.startSeconds { return $0.startSeconds < $1.startSeconds }
            return order($0.kind) < order($1.kind)
        }
    }

    private static func order(_ kind: MediaSegmentKind) -> Int {
        switch kind {
        case .intro: 0
        case .recap: 1
        case .credits: 2
        case .preview: 3
        }
    }
}
