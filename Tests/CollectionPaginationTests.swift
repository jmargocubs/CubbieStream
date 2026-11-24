import Foundation

@main struct CollectionPaginationTests {
    struct Row { let id: String; let kind: String }

    static func main() async throws {
        let rows = (0..<205).map { Row(id: "silo-\($0)", kind: $0.isMultiple(of: 2) ? "Movie" : "Series") }
        var offsets: [Int] = []
        let populated = try await CollectionPagination.all(pageSize: 100, id: { $0.id }) { offset, size in
            offsets.append(offset)
            return .init(items: Array(rows.dropFirst(offset).prefix(size)), total: rows.count)
        }
        precondition(populated.count == 205 && offsets == [0, 100, 200])
        precondition(populated.filter { $0.kind == "Movie" }.count == 103)
        precondition(populated.filter { $0.kind == "Series" }.count == 102)

        for kind in ["manual", "smart"] {
            let records = try await CollectionPagination.all(pageSize: 100, id: { $0.id }) { offset, size in
                .init(items: Array(rows.dropFirst(offset).prefix(size)), total: nil)
            }
            precondition(records.count == rows.count, "\(kind) collections must page until complete")
        }
        let empty = try await CollectionPagination.all(id: { $0.id }) { _, _ in
            CollectionPagination.Page<Row>(items: [], total: 0)
        }
        precondition(empty.isEmpty)
        do {
            _ = try await CollectionPagination.all(pageSize: 100, id: { $0.id }) { offset, _ in
                .init(items: offset == 0 ? Array(rows.prefix(100)) : [], total: rows.count)
            }
            preconditionFailure("an interrupted read is not a genuinely empty collection")
        } catch CollectionPageError.incomplete { }
        do {
            _ = try await CollectionPagination.all(pageSize: 100, id: { $0.id }) { _, _ in
                .init(items: Array(rows.prefix(100)), total: rows.count)
            }
            preconditionFailure("a repeating page must not spin forever")
        } catch CollectionPageError.incomplete { }
        print("Collection pagination and mixed-media completion passed")
    }
}
