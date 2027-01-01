import Foundation
import KyroFeatureData
import XCTest

private struct FixtureTransport: FeatureDataTransport {
    let payload: Data
    let status: Int
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        return (payload, response)
    }
}

final class FeatureDataTests: XCTestCase {
    func testRadioBrowserSearch() async throws {
        let payload = Data("""
        [{"stationuuid":"station-1","name":"Example FM","url_resolved":"https://radio.example.test/live.mp3","homepage":"https://radio.example.test","favicon":"","countrycode":"US","language":"english","tags":"jazz,news","codec":"MP3","bitrate":128}]
        """.utf8)
        let client = try RadioBrowserClient(transport: FixtureTransport(payload: payload, status: 200))
        let stations = try await client.search(name: "Example", countryCode: "US", limit: 5)
        precondition(stations.count == 1)
        precondition(stations[0].id == "station-1")
        precondition(stations[0].streamURL?.host == "radio.example.test")
        precondition(stations[0].bitrate == 128)

        do {
            _ = try await client.search(name: " ")
            XCTFail("Empty radio search should fail")
        } catch FeatureDataError.invalidInput { }

        let failed = try RadioBrowserClient(transport: FixtureTransport(payload: Data(), status: 503))
        do {
            _ = try await failed.search(name: "Example")
            XCTFail("HTTP errors should not decode as empty results")
        } catch FeatureDataError.httpStatus(503) { }
    }

    func testLetterboxdRSS() throws {
        let feed = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:letterboxd="https://letterboxd.com">
          <channel><item><title>Example Film, 2024 - ★★★★</title>
            <guid isPermaLink="false">letterboxd-watch-123</guid>
            <link>https://letterboxd.com/member/film/example-film/</link>
            <pubDate>Wed, 01 Jan 2025 12:00:00 +0000</pubDate>
            <letterboxd:filmTitle>Example Film</letterboxd:filmTitle>
            <letterboxd:filmYear>2024</letterboxd:filmYear>
            <letterboxd:memberRating>4</letterboxd:memberRating>
            <letterboxd:watchedDate>2025-01-01</letterboxd:watchedDate>
          </item></channel>
        </rss>
        """.utf8)
        let items = try LetterboxdRSS.parse(feed)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].kind, .diary)
        XCTAssertEqual(items[0].filmTitle, "Example Film")
        XCTAssertEqual(items[0].filmYear, 2024)
        XCTAssertEqual(items[0].memberRating, 4)
        XCTAssertEqual(try LetterboxdRSS.feedURL(username: "valid_member").absoluteString,
                       "https://letterboxd.com/valid_member/rss/")
        do {
            _ = try LetterboxdRSS.feedURL(username: "../../private")
            XCTFail("Unsafe usernames should fail")
        } catch FeatureDataError.invalidInput { }
    }

    func testLetterboxdIgnoresNestedItemsAndUnexpectedLinks() throws {
        let feed = Data("""
        <rss><channel>
          <wrapper><item><title>Nested</title></item></wrapper>
          <item><title>Valid entry</title><guid>letterboxd-review-1</guid>
            <link>https://unrelated.example.test/</link></item>
          <item><title>Duplicate</title><guid>letterboxd-review-1</guid></item>
        </channel></rss>
        """.utf8)
        let items = try LetterboxdRSS.parse(feed)
        XCTAssertEqual(items.map(\.title), ["Valid entry"])
        XCTAssertNil(items.first?.link)
        XCTAssertThrowsError(try LetterboxdRSS.parse(Data("<other/>".utf8)))
    }
}
