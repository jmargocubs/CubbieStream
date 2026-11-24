import SwiftUI

// Build 111's watch-screen Guide: the same timeline below a pinned player, with List as
// its embedded default. Thin wiring to the existing X catalog/pager/guide and tune action.
struct Build111LiveTVWatchGuide: View {
    let service: IPTVService
    let activeChannel: IPTVChannel
    let onTune: (IPTVChannel) -> Void
    @State private var model = IPTVGuideModel()
    @State private var tracker = IPTVGuideScrollTracker()
    @State private var position = ScrollPosition()
    @AppStorage("kyrox.liveTV.watchGuide.style.v1") private var style = LiveTVGuideMode.list.rawValue
    @State private var showCategories = false
    @State private var listAnchor = 0
    @State private var gridAnchor = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { showCategories = true } label: {
                    Label(model.category ?? "All Categories", systemImage: "line.3.horizontal.decrease")
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Picker("Guide layout", selection: $style) {
                    ForEach(LiveTVGuideMode.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }.pickerStyle(.segmented).frame(maxWidth: 140)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            if style == LiveTVGuideMode.grid.rawValue {
                IPTVGuideView(service: service, model: model, tracker: tracker,
                              playingChannelID: activeChannel.id, isGuideLoading: service.isLoading,
                              initialRow: gridAnchor, metrics: .compact, onTune: onTune)
            } else {
                IPTVGuideListView(service: service, model: model, tracker: tracker, position: $position,
                                  playingChannelID: activeChannel.id, onTune: onTune)
            }
        }
        .sheet(isPresented: $showCategories) {
            IPTVGuideCategoryPicker(categories: model.catalog.categories, frequent: [], selected: model.category,
                                    initialPosition: model.category.map(IPTVGuideCategoryPickerID.category) ?? .allCategories) {
                model.category = $0
            }
        }
        .task(id: IPTVGuideModel.catalogKey(for: service)) {
            await model.rebuildCatalog(service: service, restoresSearch: false)
        }
        .task(id: model.rowsKey) { await model.updateRows(service: service) }
        .onChange(of: style) { previous, next in
            if next == LiveTVGuideMode.grid.rawValue {
                gridAnchor = LiveTVGuideRowAnchor.index(at: tracker.listOffset,
                                                       rowHeight: LiveTVGuideRowAnchor.listHeight, count: model.rows.count)
            } else if previous == LiveTVGuideMode.grid.rawValue {
                listAnchor = LiveTVGuideRowAnchor.index(at: max(0, tracker.offset.y - IPTVGuideMetrics.compact.headerHeight),
                                                       rowHeight: IPTVGuideMetrics.compact.rowHeight, count: model.rows.count)
                position.scrollTo(y: CGFloat(listAnchor) * LiveTVGuideRowAnchor.listHeight)
            }
        }
    }
}

// Direct Build 111 tab indicator layout from LiveTVWatchView.swift. Only the underline
// animates; opaque Details/Guide panes never cross-fade through each other.
struct Build111LiveTVWatchTabBar: View {
    @Binding var tab: Build111LiveTVWatchTab
    @Namespace private var tabIndicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Build111LiveTVWatchTab.allCases) { item in
                Button { tab = item } label: {
                    VStack(spacing: 8) {
                        Text(item.title).font(.subheadline.weight(.semibold))
                            .foregroundStyle(tab == item ? Build111LiveTVAccent.primaryText : IPTVPalette.textSecondary)
                        ZStack {
                            Capsule().fill(Color.clear).frame(height: 3)
                            if tab == item {
                                Capsule().fill(Build111LiveTVAccent.primaryText).frame(height: 3)
                                    .matchedGeometryEffect(id: "indicator", in: tabIndicator)
                            }
                        }
                    }
                    .padding(.top, 12).frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
                .accessibilityIdentifier("liveTVWatchTab.\(item.rawValue)")
            }
        }
        .background(Build111LiveTVSurface.canvas)
        .overlay(alignment: .bottom) { Divider() }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: tab)
    }
}
