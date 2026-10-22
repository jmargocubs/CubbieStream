import SwiftUI

/// A full vertical ranking: numbered rows in the list's own order, each with a small TMDB poster,
/// title, and genre. It only shows titles it is given and reports taps; the owner decides where a
/// title opens, so availability and session checks stay in one place.
struct RankedTitleListView: View {
    let heading: String
    let titles: [TrendingTitle]
    var isLoading = false
    var isConfigured = true
    let onSelect: (TrendingTitle) -> Void

    @ScaledMetric(relativeTo: .body) private var posterWidth: CGFloat = 58
    @ScaledMetric(relativeTo: .title2) private var rankWidth: CGFloat = 34

    var body: some View {
        Group {
            switch RankedListPresentation.state(titleCount: titles.count, isLoading: isLoading,
                                                isConfigured: isConfigured) {
            case .list:
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let rows = RankedListPresentation.rows(titles)
                        ForEach(rows) { row in
                            RankedTitleRow(row: row, posterWidth: posterWidth, rankWidth: rankWidth) {
                                onSelect(row.title)
                            }
                            if row.rank < rows.count {
                                Divider()
                                    .overlay(KyroTheme.surfaceBorder)
                                    .padding(.leading, 20 + rankWidth + 14 + posterWidth + 14)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
            case .loading:
                ProgressView("Loading trending titles…")
                    .tint(KyroTheme.textPrimary)
                    .foregroundStyle(KyroTheme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable(let message):
                EmptyState(title: "Nothing to show", message: message, icon: "chart.line.uptrend.xyaxis")
                    .foregroundStyle(KyroTheme.textSecondary)
                    .padding(.horizontal, 32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(KyroTheme.background.ignoresSafeArea())
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(KyroTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

private struct RankedTitleRow: View {
    let row: RankedListPresentation.Row
    let posterWidth: CGFloat
    let rankWidth: CGFloat
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: 14) {
                Text("\(row.rank)")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(KyroTheme.textSecondary)
                    .frame(width: rankWidth, alignment: .center)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                // Same size and request key as the Home ranking row, so these posters are
                // normally already decoded in the shared cache.
                TMDBImageView(path: row.title.posterPath, size: .poster, cornerRadius: 8)
                    .frame(width: posterWidth, height: posterWidth * 1.5)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(KyroTheme.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let genres = RankedListPresentation.genreLine(for: row.title) {
                        Text(genres)
                            .font(.subheadline)
                            .foregroundStyle(KyroTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Text(RankedListPresentation.detailLine(for: row.title))
                        .font(.caption)
                        .foregroundStyle(KyroTheme.textSecondary.opacity(0.8))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens title details")
    }

    private var accessibilityLabel: String {
        [ "Number \(row.rank)", row.title.title, RankedListPresentation.genreLine(for: row.title),
          RankedListPresentation.detailLine(for: row.title) ].compactMap { $0 }.joined(separator: ", ")
    }
}
