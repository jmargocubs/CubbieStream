import SwiftUI

/// Embedded Live TV guide for the watch panel. Switching list and grid keeps the row and does not tune.
struct HayReelLiveTVWatchGuide: View {
    let service: IPTVService
    let activeChannel: IPTVChannel
    let onTune: (IPTVChannel) -> Void

    @AppStorage("kyrox.liveTV.watchGuide.style.v1") private var style = LiveTVGuideMode.list.rawValue
    @State private var model = IPTVGuideModel()
    @State private var tracker = IPTVGuideScrollTracker()
    @State private var position = ScrollPosition()
    @State private var gridAnchor = 0
    @State private var showsCategories = false

    var body: some View {
        VStack(spacing: 0) {
            guideToolbar
            Group {
                if style == LiveTVGuideMode.grid.rawValue {
                    IPTVGuideView(
                        service: service,
                        model: model,
                        tracker: tracker,
                        playingChannelID: activeChannel.id,
                        isGuideLoading: service.isLoading,
                        initialRow: gridAnchor,
                        metrics: .compact,
                        onTune: onTune)
                } else {
                    IPTVGuideListView(
                        service: service,
                        model: model,
                        tracker: tracker,
                        position: $position,
                        playingChannelID: activeChannel.id,
                        onTune: onTune)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(HayReelColor.background.ignoresSafeArea())
        .sheet(isPresented: $showsCategories) {
            IPTVGuideCategoryPicker(
                categories: model.catalog.categories,
                frequent: [],
                selected: model.category,
                initialPosition: categoryPosition
            ) { choice in
                model.category = choice
            }
            .haySheetChrome()
        }
        .task(id: IPTVGuideModel.catalogKey(for: service)) {
            await model.rebuildCatalog(service: service, restoresSearch: false)
        }
        .task(id: model.rowsKey) {
            await model.updateRows(service: service)
        }
    }

    private var categoryTitle: String {
        model.category ?? "All Categories"
    }

    private var categoryPosition: IPTVGuideCategoryPickerID {
        if let category = model.category {
            return .category(category)
        }
        return .allCategories
    }

    private var guideStyle: Binding<String> {
        Binding(get: { style }, set: applyGuideStyle)
    }

    private var guideToolbar: some View {
        HStack(spacing: HayReelMetrics.smallPadding) {
            Button {
                showsCategories = true
            } label: {
                Label(categoryTitle, systemImage: "line.3.horizontal.decrease")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(HayReelColor.onSurface)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .hayGlassCapsule()
            .accessibilityHint("Change guide category")

            Picker("Guide layout", selection: guideStyle) {
                ForEach(LiveTVGuideMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 140)
        }
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.vertical, HayReelMetrics.smallPadding)
        .background(HayReelColor.surface)
    }

    /// Keeps the viewer on the same channel row. Layout is presentation only.
    private func applyGuideStyle(_ next: String) {
        guard next != style else { return }
        if next == LiveTVGuideMode.grid.rawValue {
            gridAnchor = LiveTVGuideRowAnchor.index(
                at: tracker.listOffset,
                rowHeight: LiveTVGuideRowAnchor.listHeight,
                count: model.rows.count)
        } else if style == LiveTVGuideMode.grid.rawValue {
            let index = LiveTVGuideRowAnchor.index(
                at: max(0, tracker.offset.y - IPTVGuideMetrics.compact.headerHeight),
                rowHeight: IPTVGuideMetrics.compact.rowHeight,
                count: model.rows.count)
            position.scrollTo(y: CGFloat(index) * LiveTVGuideRowAnchor.listHeight)
        }
        style = next
    }
}

/// Details / Guide switch for the Live TV watch panel.
struct HayReelLiveTVWatchTabBar: View {
    @Binding var tab: HayReelLiveTVWatchTab

    var body: some View {
        Picker("Live TV watch panel", selection: $tab) {
            ForEach(HayReelLiveTVWatchTab.allCases) { item in
                Text(item.title)
                    .tag(item)
                    .accessibilityIdentifier("liveTVWatchTab.\(item.rawValue)")
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, HayReelMetrics.padding)
        .padding(.vertical, HayReelMetrics.smallPadding)
        .frame(maxWidth: .infinity)
        .background(HayReelColor.surface)
        .animation(HayReelMetrics.Motion.selection, value: tab)
    }
}
