import SwiftUI
import UIKit

/// Large outlined ranking numbers, drawn once per rank with a stroke-only
/// attributed string so the poster can sit over them.
@MainActor
private enum OutlinedRank {
    private static var cache: [Int: UIImage] = [:]

    static func image(_ rank: Int) -> UIImage {
        if let cached = cache[rank] { return cached }
        let text = NSAttributedString(string: String(rank), attributes: [
            .font: UIFont.systemFont(ofSize: 200, weight: .black),
            .strokeColor: UIColor.white.withAlphaComponent(0.72),
            .strokeWidth: 5,
        ])
        let inset: CGFloat = 8
        let size = text.size()
        let image = UIGraphicsImageRenderer(size: CGSize(width: size.width + inset * 2, height: size.height + inset * 2))
            .image { _ in text.draw(at: CGPoint(x: inset, y: inset)) }
        cache[rank] = image
        return image
    }
}

struct TopTenRow: View {
    let kind: SimklKind
    let entries: [TopTenModel.Entry]
    let service: LibraryService

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.heading)
                        .font(.title2.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text("This week")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(KyroTheme.textSecondary)
                }
                .padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: 10) {
                        ForEach(entries) { entry in
                            TopTenCard(entry: entry, service: service)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }
}

private struct TopTenCard: View {
    let entry: TopTenModel.Entry
    let service: LibraryService

    private let posterWidth: CGFloat = 118
    private let numberHeight: CGFloat = 150

    var body: some View {
        let number = OutlinedRank.image(entry.ranked.rank)
        let numberWidth = numberHeight * number.size.width / number.size.height
        HStack(alignment: .bottom, spacing: 0) {
            Image(uiImage: number)
                .resizable()
                .scaledToFit()
                .frame(width: numberWidth, height: numberHeight)
                .padding(.trailing, -numberWidth * 0.42)
                .accessibilityHidden(true)
            posterLink
                .frame(width: posterWidth, height: posterWidth * 1.5)
                .zIndex(1)
        }
    }

    @ViewBuilder private var posterLink: some View {
        if let item = entry.libraryItem {
            NavigationLink(destination: MediaDetailView(item: item, service: service)) {
                ArtworkView(item: item, service: service)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Number \(entry.ranked.rank), \(entry.ranked.title)")
        } else {
            simklPoster
                .overlay(alignment: .bottom) {
                    if !entry.matchPending {
                        Text("Not in library")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.black.opacity(0.7), in: Capsule())
                            .padding(.bottom, 8)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Number \(entry.ranked.rank), \(entry.ranked.title)\(entry.matchPending ? "" : ", not in your library")")
        }
    }

    /// Simkl's public poster. It deliberately bypasses `ArtworkView`, whose
    /// pipeline attaches the Silo token to every request it makes.
    private var simklPoster: some View {
        AsyncImage(url: SimklImage.posterURL(path: entry.ranked.posterPath)) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            default:
                LinearGradient(colors: [KyroTheme.surface.opacity(0.92), KyroTheme.background],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
