import Foundation

enum TMDBCreditRole: String, Hashable {
    case cast
    case director
    case writer
    case creator
}

struct TMDBTitleCredits: Equatable {
    var cast: [TMDBCastMember]
    var directors: [TMDBCastMember]
    var writers: [TMDBCastMember]
    var creators: [TMDBCastMember]

    static let empty = TMDBTitleCredits(cast: [], directors: [], writers: [], creators: [])

    var hasFilmmakers: Bool { !directors.isEmpty || !writers.isEmpty || !creators.isEmpty }
}

struct TMDBPersonProfile: Equatable, Hashable {
    let id: Int
    let name: String
    let biography: String?
    let birthYear: String?
    let deathYear: String?
    let placeOfBirth: String?
    let knownForDepartment: String?
    let profilePath: String?
    let imdbID: String?
}

struct TMDBFilmCredit: Equatable, Hashable, Identifiable {
    let kind: TrendingKind
    let tmdbID: Int
    let title: String
    let year: Int?
    let posterPath: String?
    let role: String?

    var id: String { "\(kind.rawValue)-\(tmdbID)" }

    var trendingTitle: TrendingTitle {
        TrendingTitle(kind: kind, tmdbID: tmdbID, title: title, year: year, overview: nil,
                      posterPath: posterPath, backdropPath: nil)
    }
}

struct TMDBPersonRecord: Equatable {
    let profile: TMDBPersonProfile
    let movies: [TMDBFilmCredit]
    let shows: [TMDBFilmCredit]

    var knownForTitles: [String] {
        Array((movies + shows).prefix(3).map(\.title))
    }
}

enum PersonFilmographyRoute: Equatable {
    /// Exact TMDB ID confirmed on the session still in use.
    case library(MediaItem, scope: String)
    /// Detail only. Playback stays on the existing availability check.
    case browse(TrendingTitle)
}

enum TMDBPersonLimits {
    static let cast = 30
    static let featuredRole = 8
    static let filmographyPerKind = 24
}

enum TMDBIMDbLink {
    /// A person page TMDB actually identified. Anything else, including a full URL, stays closed.
    static func personURL(imdbID: String?) -> URL? {
        guard let imdbID = imdbID?.trimmingCharacters(in: .whitespacesAndNewlines),
              imdbID.range(of: #"^nm[0-9]{1,10}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://www.imdb.com/name/\(imdbID)/")
    }
}

enum PersonFilmographyRouting {
    static func route(credit: TMDBFilmCredit, availability: TrendingAvailability,
                      currentScope: String) -> PersonFilmographyRoute {
        let browse = credit.trendingTitle
        guard !currentScope.isEmpty,
              case .available(let confirmed) = availability,
              confirmed.scope == currentScope,
              !confirmed.item.id.isEmpty,
              confirmed.item.kind == credit.kind.libraryKind,
              confirmed.item.tmdbID == credit.tmdbID else { return .browse(browse) }
        return .library(confirmed.item, scope: currentScope)
    }
}

enum TMDBPersonDecoding {
    static func titleCredits(from data: Data) -> TMDBTitleCredits? {
        guard let page = try? JSONDecoder().decode(TitleCreditsPayload.self, from: data) else { return nil }
        let nested = page.credits
        let cast = people(page.cast ?? nested?.cast, role: nil, limit: TMDBPersonLimits.cast)
        let crew = (page.crew ?? nested?.crew)?.compactMap(\.value) ?? []
        return TMDBTitleCredits(
            cast: cast,
            directors: featured(crew, jobs: ["Director"]),
            writers: featured(crew, jobs: ["Writer", "Screenplay", "Story", "Teleplay"]),
            creators: merge(featured(crew, jobs: ["Creator"]), with: people(page.created_by, role: "Creator",
                                                                            limit: TMDBPersonLimits.featuredRole)))
    }

    static func person(from data: Data, expectedID: Int) -> TMDBPersonRecord? {
        guard expectedID > 0, let payload = try? JSONDecoder().decode(PersonPayload.self, from: data),
              payload.id == expectedID,
              let name = payload.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let external = validatedIMDb(payload.external_ids?.imdb_id)
        let own = validatedIMDb(payload.imdb_id)
        let profile = TMDBPersonProfile(
            id: expectedID, name: name, biography: payload.biography?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            birthYear: year(payload.birthday), deathYear: year(payload.deathday),
            placeOfBirth: payload.place_of_birth?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            knownForDepartment: payload.known_for_department?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            profilePath: posterPath(payload.profile_path), imdbID: external ?? own)
        let combined = payload.combined_credits
        let credits = filmography(cast: combined?.cast ?? [], crew: combined?.crew ?? [])
        return TMDBPersonRecord(profile: profile,
                                movies: credits.filter { $0.kind == .movie },
                                shows: credits.filter { $0.kind == .tv })
    }

    private static func people(_ entries: [Failable<CreditPerson>]?, role: String?, limit: Int) -> [TMDBCastMember] {
        var seen = Set<Int>()
        var members: [TMDBCastMember] = []
        for entry in entries?.compactMap(\.value) ?? [] {
            guard members.count < limit, let member = member(entry, role: role ?? entry.character),
                  seen.insert(member.id).inserted else { continue }
            members.append(member)
        }
        return members
    }

    private static func featured(_ crew: [CreditPerson], jobs: Set<String>) -> [TMDBCastMember] {
        var seen = Set<Int>()
        var members: [TMDBCastMember] = []
        for entry in crew {
            guard let job = entry.job, jobs.contains(job), members.count < TMDBPersonLimits.featuredRole,
                  let member = member(entry, role: job), seen.insert(member.id).inserted else { continue }
            members.append(member)
        }
        return members
    }

    private static func member(_ entry: CreditPerson, role: String?) -> TMDBCastMember? {
        guard let id = entry.id, id > 0,
              let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let trimmedRole = role?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return TMDBCastMember(id: id, name: name, role: trimmedRole, profilePath: posterPath(entry.profile_path))
    }

    private static func merge(_ first: [TMDBCastMember], with second: [TMDBCastMember]) -> [TMDBCastMember] {
        var seen = Set(first.map(\.id))
        var result = first
        for member in second where result.count < TMDBPersonLimits.featuredRole && seen.insert(member.id).inserted {
            result.append(member)
        }
        return result
    }

    private static func filmography(cast: [Failable<FilmEntry>], crew: [Failable<FilmEntry>]) -> [TMDBFilmCredit] {
        var byID: [String: TMDBFilmCredit] = [:]
        var order: [String] = []
        func store(_ entries: [Failable<FilmEntry>], preferExistingRole: Bool) {
            for entry in entries.compactMap(\.value) {
                guard entry.adult != true, let kind = kind(entry.media_type), let id = entry.id, id > 0,
                      let title = (kind == .movie ? entry.title : entry.name)?
                        .trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
                let key = "\(kind.rawValue)-\(id)"
                let credit = TMDBFilmCredit(kind: kind, tmdbID: id, title: title, year: yearNumber(entry),
                                            posterPath: posterPath(entry.poster_path),
                                            role: (entry.character ?? entry.job)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
                if byID[key] == nil {
                    byID[key] = credit
                    order.append(key)
                } else if !preferExistingRole, byID[key]?.role == nil {
                    byID[key] = credit
                }
            }
        }
        store(cast, preferExistingRole: true)
        store(crew, preferExistingRole: true)
        let credits = order.compactMap { byID[$0] }
        return limit(credits.filter { $0.kind == .movie }) + limit(credits.filter { $0.kind == .tv })
    }

    private static func limit(_ credits: [TMDBFilmCredit]) -> [TMDBFilmCredit] {
        credits.sorted { lhs, rhs in
            switch (lhs.year, rhs.year) {
            case let (left?, right?) where left != right: return left > right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }.prefix(TMDBPersonLimits.filmographyPerKind).map { $0 }
    }

    private static func kind(_ mediaType: String?) -> TrendingKind? {
        switch mediaType {
        case "movie": .movie
        case "tv": .tv
        default: nil
        }
    }

    private static func yearNumber(_ entry: FilmEntry) -> Int? {
        let raw = entry.release_date ?? entry.first_air_date
        guard let year = year(raw), let value = Int(year) else { return nil }
        return value
    }

    private static func year(_ raw: String?) -> String? {
        guard let raw, raw.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let year = String(raw.prefix(4))
        guard let value = Int(year), (1800...2100).contains(value) else { return nil }
        return year
    }

    private static func posterPath(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/") else { return nil }
        return path
    }

    private static func validatedIMDb(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              TMDBIMDbLink.personURL(imdbID: raw) != nil else { return nil }
        return raw
    }

    private struct Failable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    private struct TitleCreditsPayload: Decodable {
        let cast: [Failable<CreditPerson>]?
        let crew: [Failable<CreditPerson>]?
        let created_by: [Failable<CreditPerson>]?
        let credits: Nested?
        struct Nested: Decodable {
            let cast: [Failable<CreditPerson>]?
            let crew: [Failable<CreditPerson>]?
        }
    }

    private struct CreditPerson: Decodable {
        let id: Int?
        let name: String?
        let character: String?
        let job: String?
        let profile_path: String?
    }

    private struct PersonPayload: Decodable {
        let id: Int?
        let name: String?
        let biography: String?
        let birthday: String?
        let deathday: String?
        let place_of_birth: String?
        let known_for_department: String?
        let profile_path: String?
        let imdb_id: String?
        let external_ids: ExternalIDs?
        let combined_credits: Combined?
        struct ExternalIDs: Decodable { let imdb_id: String? }
        struct Combined: Decodable {
            let cast: [Failable<FilmEntry>]?
            let crew: [Failable<FilmEntry>]?
        }
    }

    private struct FilmEntry: Decodable {
        let id: Int?
        let media_type: String?
        let title: String?
        let name: String?
        let poster_path: String?
        let release_date: String?
        let first_air_date: String?
        let character: String?
        let job: String?
        let adult: Bool?
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
