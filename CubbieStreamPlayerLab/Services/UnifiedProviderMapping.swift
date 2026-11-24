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
        let imdb = item.imdbID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let externalIDs = UnifiedExternalIDs(tmdb: item.tmdbID.flatMap { $0 > 0 ? String($0) : nil },
                                             tvdb: item.tvdbID.flatMap { $0 > 0 ? String($0) : nil },
                                             imdb: imdb.flatMap { $0.isEmpty ? nil : $0 })
        let progress = UnifiedPlaybackProgress(positionSeconds: item.resumePositionTicks > 0
                                               ? Double(item.resumePositionTicks) / 10_000_000 : nil,
                                               isPlayed: item.isPlayed)
        var availability = UnifiedAvailability(providerID: providerID, providerItemID: item.id,
                                               isPlayable: kind != .series, progress: progress,
                                               quality: nil, compatibility: nil, dataCost: nil)
        if providerID.rawValue.hasPrefix("silo-native:") {
            let art = UnifiedArtworkReferences(poster: ArtworkRequestKey.siloCacheLocator(item.imageURL),
                backdrop: ArtworkRequestKey.siloCacheLocator(item.backdropURL),
                thumb: ArtworkRequestKey.siloCacheLocator(item.thumbURL))
            if art.poster != nil || art.backdrop != nil || art.thumb != nil { availability.artwork = art }
        }
        let stable = UnifiedLibraryIdentity.stableID(kind: kind, externalIDs: externalIDs,
                                                      title: item.title, year: item.year,
                                                      episode: episode,
                                                      fallback: "\(providerID.rawValue):\(providerItemID)")
        return UnifiedLibraryItem(id: stable, title: item.title, year: item.year, kind: kind,
                                  externalIDs: externalIDs, episode: episode,
                                  availability: [availability], overview: item.overview,
                                  genres: item.genres, runtimeMinutes: item.runtimeMinutes,
                                  rating: item.rating, dateAdded: item.dateCreated,
                                  criticRating: item.movieMetadata?.criticRating, studios: item.movieMetadata?.studios)
    }
}
