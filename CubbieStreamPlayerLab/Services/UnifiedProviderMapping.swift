import Foundation

/// Stable provider keys and item mapping shared by saved media-server sessions and Xtream VOD.
/// Provider item IDs are opaque playback references: this layer never canonicalizes them.
enum UnifiedProviderMapping {
    static func mediaServerID(connectionID: String) -> UnifiedProviderID {
        UnifiedProviderID("media-server:\(connectionID)")
    }

    static func iptvID(providerID: UUID) -> UnifiedProviderID {
        UnifiedProviderID("xtream:\(providerID.uuidString.lowercased())")
    }

    static func item(_ item: MediaItem, providerID: UnifiedProviderID) -> UnifiedLibraryItem? {
        let kind: UnifiedMediaKind
        switch item.kind {
        case .movie: kind = .movie
        case .series: kind = .series
        case .episode: kind = .episode
        default: return nil
        }
        let providerItemID = item.id
        let parentID = item.seriesID
        let episode = kind == .episode
            ? UnifiedEpisodeIdentity(parentSeriesID: parentID, seasonNumber: item.seasonNumber,
                                     episodeNumber: item.episodeNumber)
            : nil
        if kind == .episode && episode == nil { return nil }
        let externalIDs = UnifiedExternalIDs(tmdb: item.tmdbID.map(String.init),
                                             tvdb: item.tvdbID.map(String.init), imdb: item.imdbID)
        let progress = UnifiedPlaybackProgress(positionSeconds: item.resumePositionTicks > 0
                                               ? Double(item.resumePositionTicks) / 10_000_000 : nil,
                                               isPlayed: item.isPlayed)
        let availability = UnifiedAvailability(providerID: providerID, providerItemID: item.id,
                                               isPlayable: kind != .series, progress: progress,
                                               quality: nil, compatibility: nil, dataCost: nil)
        let stable = UnifiedLibraryIdentity.stableID(kind: kind, externalIDs: externalIDs,
                                                      title: item.title, year: item.year,
                                                      episode: episode,
                                                      fallback: "\(providerID.rawValue):\(providerItemID)")
        return UnifiedLibraryItem(id: stable, title: item.title, year: item.year, kind: kind,
                                  externalIDs: externalIDs, episode: episode,
                                  availability: [availability], overview: item.overview,
                                  genres: item.genres, runtimeMinutes: item.runtimeMinutes,
                                  rating: item.rating, dateAdded: kind == .movie ? item.dateCreated : nil,
                                  criticRating: item.movieMetadata?.criticRating, studios: item.movieMetadata?.studios)
    }
}
