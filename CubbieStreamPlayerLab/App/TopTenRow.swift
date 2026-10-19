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

/// One numbered trending row. A poster is a TMDB title, so every poster opens its details on the
/// first tap whether or not the title is on the server. The row only reports which title was
/// tapped; Home owns the single navigation destination.
struct TopTenRow: View {
    let kind: TrendingKind
    let titles: [TrendingTitle]
    let onSelect: (HomeSelection) -> Void

    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.heading)
                        .font(.title2.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text("This week · Trending on TMDB")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(KyroTheme.textSecondary)
                }
                .padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: 10) {
                        ForEach(Array(titles.enumerated()), id: \.element.id) { index, title in
                            TopTenCard(rank: index + 1, title: title) { onSelect(.trending(title)) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }
}

private struct TopTenCard: View {
    let rank: Int
    let title: TrendingTitle
    let open: () -> Void

    private let posterWidth: CGFloat = 118
    private let numberHeight: CGFloat = 150

    var body: some View {
        let number = OutlinedRank.image(rank)
        let numberWidth = numberHeight * number.size.width / number.size.height
        HStack(alignment: .bottom, spacing: 0) {
            Image(uiImage: number)
                .resizable()
                .scaledToFit()
                .frame(width: numberWidth, height: numberHeight)
                .padding(.trailing, -numberWidth * 0.42)
                .accessibilityHidden(true)
            Button(action: open) {
                TMDBImageView(path: title.posterPath, size: .poster)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: posterWidth, height: posterWidth * 1.5)
            .zIndex(1)
            .accessibilityLabel("Number \(rank), \(title.title)")
            .accessibilityAddTraits(.isButton)
        }
    }
}
