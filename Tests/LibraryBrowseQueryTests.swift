import Foundation

// Provider-neutral Movies / TV Shows browse query: the genre sentinel, reload identity, the
// default-query check, and which kinds offer a genre menu.
@main
struct LibraryBrowseQueryTests {
    static func main() {
        let movies = LibraryBrowseQuery(kind: .movie)

        // The default query is title-sorted, unfiltered, and keeps the key the screen always used.
        precondition(movies.isDefault)
        precondition(movies.genre == nil)
        precondition(movies.genreSelection == LibraryBrowseQuery.allGenres)
        precondition(movies.key == "Title|All genres|All")

        // The "All genres" sentinel is never sent to a provider; a real genre is.
        var drama = movies
        drama.genreSelection = "Drama"
        precondition(drama.genre == "Drama")
        precondition(!drama.isDefault)

        // Every field that changes the request changes the key, so the screen reloads page one.
        var keys: Set<String> = [movies.key]
        for sort in LibrarySort.allCases where sort != .title {
            var query = movies; query.sort = sort
            precondition(!query.isDefault)
            precondition(keys.insert(query.key).inserted, "sort \(sort) reused a key")
        }
        for watch in LibraryWatchFilter.allCases where watch != .all {
            var query = movies; query.watchFilter = watch
            precondition(!query.isDefault)
            precondition(keys.insert(query.key).inserted, "watch \(watch) reused a key")
        }
        precondition(keys.insert(drama.key).inserted)

        // The same query is equal and keeps one key; a genre sentinel typed by hand is not a genre
        // unless it matches exactly.
        precondition(drama == drama && drama.key == drama.key)
        var lowercase = movies
        lowercase.genreSelection = "all genres"
        precondition(lowercase.genre == "all genres")

        // Only movies offer a genre menu.
        precondition(movies.offersGenreFilter)
        precondition(!LibraryBrowseQuery(kind: .series).offersGenreFilter)

        print("LibraryBrowseQueryTests passed")
    }
}
