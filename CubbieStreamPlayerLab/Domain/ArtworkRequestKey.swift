import Foundation

/// A decoded derivative belongs to one authenticated library session and one
/// display size. The item ID is intentionally separate from the artwork URL:
/// two cards may share one image without sharing their view state.
struct ArtworkRequestKey: Hashable {
    let scope: String
    let url: URL
    let pixelWidth: Int
}
