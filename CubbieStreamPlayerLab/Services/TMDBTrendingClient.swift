import Foundation

/// The TMDB read-access token baked into this private IPA through Config/Secrets.xcconfig. It is
/// extractable from the app bundle and must be treated as such: it is used only as a Bearer
/// credential for api.themoviedb.org, and never logged, shown, or sent anywhere else.
enum TMDBCredential {
    static let infoKey = "TMDBReadAccessToken"

    static func token(from bundle: Bundle = .main) -> String? {
        validated(bundle.object(forInfoDictionaryKey: infoKey) as? String)
    }

    /// Empty, unsubstituted (`$(...)`), and template-placeholder values all mean "not configured".
    static func validated(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              !value.hasPrefix("$("), !value.hasPrefix("PASTE_TMDB") else { return nil }
        return value
    }
}

/// A fixed set of failures. Nothing here carries a URL, a header, or a system error message, so
/// no description of a failed request can contain the credential.
enum TMDBError: Error, Equatable {
    case notConfigured
    case unauthorized
    case rateLimited
    case network
    case badResponse
}

struct TMDBTrendingClient {
    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    static let host = "api.themoviedb.org"
    static let listSize = 15

    private let token: String?
    private let transport: Transport

    init(token: String? = TMDBCredential.token(), transport: @escaping Transport = TMDBTransport.live) {
        self.token = token
        self.transport = transport
    }

    var isConfigured: Bool { token != nil }

    /// This week's trending titles for one kind, at most `limit`, in TMDB's order. With no
    /// credential nothing is requested at all.
    func weeklyTrending(_ kind: TrendingKind, limit: Int = TMDBTrendingClient.listSize) async throws -> [TrendingTitle] {
        guard let token else { throw TMDBError.notConfigured }
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.host
        components.path = "/3/trending/\(kind.rawValue)/week"
        components.queryItems = [URLQueryItem(name: "language", value: "en-US")]
        guard let url = components.url else { throw TMDBError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do { (data, response) = try await transport(request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw TMDBError.network }
        guard let http = response as? HTTPURLResponse else { throw TMDBError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw TMDBError.unauthorized
        case 429: throw TMDBError.rateLimited
        default: throw TMDBError.badResponse
        }
        return try Self.parse(data, kind: kind, limit: limit)
    }

    /// Entries without an ID, a title, or a poster are dropped (a numbered poster row needs a
    /// poster), duplicates keep their first position, and the list is cut to `limit`.
    static func parse(_ data: Data, kind: TrendingKind, limit: Int) throws -> [TrendingTitle] {
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw TMDBError.badResponse }
        var seen = Set<Int>()
        var titles: [TrendingTitle] = []
        for entry in page.results.compactMap(\.value) {
            guard titles.count < limit, let id = entry.id, id > 0,
                  let name = (kind == .movie ? entry.title : entry.name)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let poster = entry.poster_path, poster.hasPrefix("/"),
                  seen.insert(id).inserted else { continue }
            let date = kind == .movie ? entry.release_date : entry.first_air_date
            titles.append(TrendingTitle(
                kind: kind, tmdbID: id, title: name, year: date.flatMap { Int($0.prefix(4)) },
                overview: entry.overview?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                posterPath: poster,
                backdropPath: entry.backdrop_path.flatMap { $0.hasPrefix("/") ? $0 : nil }))
        }
        return titles
    }

    private struct Page: Decodable { let results: [Failable<Entry>] }

    private struct Entry: Decodable {
        let id: Int?
        let title: String?
        let name: String?
        let release_date: String?
        let first_air_date: String?
        let overview: String?
        let poster_path: String?
        let backdrop_path: String?
    }

    /// One malformed entry must not discard the whole list.
    private struct Failable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

enum TMDBTransport {
    /// A dedicated ephemeral session: no cookies, no shared cache, and none of the Silo
    /// session's headers. A redirect is refused outright, so the Bearer token can never be
    /// forwarded to another host.
    static let live: TMDBTrendingClient.Transport = { request in
        try await session.data(for: request, delegate: RefuseRedirects())
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
