import SwiftUI

struct TelevisionEpisodeShelf: View {
    let feed: TelevisionFeed
    let runtime: UnifiedLibraryRuntime

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: feed.kind) {
                HStack(spacing: 8) {
                    if feed.kind == .resume {
                        Image(systemName: "play.circle.fill")
                            .accessibilityHidden(true)
                    }
                    Text(feed.kind.rawValue).font(.hayHeadline).tracking(-0.3)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(HayReelColor.secondaryText).accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 32).contentShape(Rectangle())
                .padding(.horizontal, HomeFeedMetrics.gutter)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: HomeFeedMetrics.cardSpacing) {
                    ForEach(feed.entries.prefix(16)) { entry in
                        TelevisionEpisodeLink(entry: entry, runtime: runtime)
                    }
                }.padding(.horizontal, HomeFeedMetrics.gutter)
            }
        }
    }
}

struct TelevisionEpisodeShelfPage: View {
    let kind: TelevisionFeed.Kind
    let entries: [TelevisionFeed.Entry]
    let runtime: UnifiedLibraryRuntime

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: HomeFeedMetrics.stillWidth), spacing: 14)], spacing: 18) {
                ForEach(entries) { TelevisionEpisodeLink(entry: $0, runtime: runtime) }
            }.padding(HomeFeedMetrics.gutter)
        }
        .kyroBottomClearance()
        .background(HayReelColor.background.ignoresSafeArea())
        .navigationTitle(kind.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

private struct TelevisionEpisodeLink: View {
    let entry: TelevisionFeed.Entry
    let runtime: UnifiedLibraryRuntime

    var body: some View {
        NavigationLink(value: MovieDetailRoute(movie: entry.series, episode: entry.selection)) {
            VStack(alignment: .leading, spacing: 4) {
                HayReelItemArtwork(item: entry.episode, loader: .unified(runtime, providerID: entry.source.providerID,
                                                                    expectedScope: entry.artworkScope),
                                style: .still, targetPixelWidth: 720)
                    .frame(width: HomeFeedMetrics.stillWidth, height: HomeFeedMetrics.stillHeight())
                    .clipped()
                    .overlay(alignment: .topTrailing) {
                        if entry.episode.isPlayed { HayReelWatchedCheck(size: 22).padding(8) }
                    }
                    .overlay(alignment: .bottom) {
                        if let progress = SeriesEpisodeCaption.progress(for: entry.episode) {
                            HayReelProgressBar(value: progress).padding(.horizontal, 8).padding(.bottom, 7)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: HomeFeedMetrics.stillRadius, style: .continuous))
                Text(entry.series.title).font(.haySubheadline).foregroundStyle(HayReelColor.onSurface)
                    .lineLimit(2, reservesSpace: true)
                Text(SeriesEpisodeCaption.railTitle(for: entry.episode))
                    .font(.hayCaption).foregroundStyle(HayReelColor.secondaryText).lineLimit(1)
                if let metadata = HomeFeedMeta.remaining(for: entry.episode) ?? SeriesEpisodeCaption.railMetadata(for: entry.episode) {
                    Text(metadata).font(.hayCaption).foregroundStyle(HayReelColor.secondaryText).lineLimit(1)
                }
            }.frame(width: HomeFeedMetrics.stillWidth, alignment: .leading)
        }.buttonStyle(.plain)
        .overlay(alignment: .top) {
            NavigationLink(value: MovieDetailRoute(movie: entry.series, episode: .init(
                sourceID: entry.id, season: entry.episode.seasonNumber, autoplay: true))) {
                Image(systemName: "play.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.black.opacity(0.4)))
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(entry.series.title), \(SeriesEpisodeCaption.railTitle(for: entry.episode))")
            .padding(.top, (HomeFeedMetrics.stillHeight() - 44) / 2)
        }
    }
}
