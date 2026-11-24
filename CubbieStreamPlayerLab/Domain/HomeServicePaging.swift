import Foundation

struct HomeServicePageQuery: Hashable, Sendable {
    let region: String
    let service: Int
    let kind: TrendingKind
    let years: ClosedRange<Int>?
    let page: Int

    var cacheName: String {
        "\(region)-\(service)-\(kind.rawValue)-\(years.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "all")-\(page).json"
    }
}

struct HomeServicePage: Codable, Sendable {
    let ids: [Int]
    let totalPages: Int
}

struct HomeServicePaging {
    private static let pageLimit = 500
    private(set) var next: [HomeServicePageQuery]
    private(set) var limited = false

    init(region: String, service: Int) {
        next = [TrendingKind.movie, .tv].map { .init(region: region, service: service, kind: $0, years: nil, page: 1) }
    }

    mutating func accept(_ page: HomeServicePage, for query: HomeServicePageQuery) {
        guard next.first == query else { return }
        next.removeFirst()
        if page.totalPages > Self.pageLimit, query.page == 1 {
            if query.years == nil {
                // Include the unfiltered pages for items with no release date, and
                // partition dated results to recover titles beyond the remote page cap.
                let year = Calendar(identifier: .gregorian).component(.year, from: .now)
                next.append(query.at(1, years: 1870...max(2100, year + 20)))
                limited = true
            } else if let years = query.years, years.lowerBound < years.upperBound {
                let pivot = (years.lowerBound + years.upperBound) / 2
                next.append(query.at(1, years: (pivot + 1)...years.upperBound))
                next.append(query.at(1, years: years.lowerBound...pivot))
                return
            } else { limited = true }
        }
        if query.page < min(Self.pageLimit, page.totalPages) {
            next.append(query.at(query.page + 1, years: query.years))
        }
    }
}

private extension HomeServicePageQuery {
    func at(_ page: Int, years: ClosedRange<Int>?) -> Self {
        .init(region: region, service: service, kind: kind, years: years, page: page)
    }
}
