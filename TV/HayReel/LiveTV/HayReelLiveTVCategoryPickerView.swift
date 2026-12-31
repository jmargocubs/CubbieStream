import SwiftUI

/// Focus-first Categories browser for Apple TV Live TV.
/// Frequent + searchable All Categories over shared `IPTVGuideCategoryPickerModel`
/// via `HayReelLiveTVPresentation` — fresh shell, no Silo/fork UI.
struct HayReelLiveTVCategoryPickerView: View {
    let categories: [IPTVCategory]
    let channels: [IPTVChannel]
    let favoriteIDs: Set<String>
    let selected: String?
    var onSelect: (String?) -> Void
    var onClose: () -> Void

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var frequent: [String] {
        HayReelLiveTVPresentation.frequentCategoryNames(
            categories: categories,
            channels: channels,
            favoriteIDs: favoriteIDs
        )
    }

    private var groups: (frequent: [String], remaining: [String]) {
        HayReelLiveTVPresentation.categoryPickerGroups(
            categoryNames: categories.map(\.name),
            query: query,
            frequent: frequent
        )
    }

    private var counts: [String: Int] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.name, $0.channelCount) })
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            searchRow
            categoryList
            doneRow
        }
        .padding(36)
        .frame(maxWidth: 720, maxHeight: 780, alignment: .topLeading)
        .background(
            HayReelTheme.surface.opacity(0.97),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(HayReelTheme.border, lineWidth: 1)
        )
        .accessibilityIdentifier("hayreel.live.categories")
        .onAppear { searchFocused = false }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(HayReelLiveTVPresentation.categoriesPickerTitle)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(HayReelTheme.textPrimary)
            Text(
                selected.map { "Filtering to \($0)" }
                    ?? "Pick a group, or show the full lineup."
            )
            .font(.title3)
            .foregroundStyle(HayReelTheme.textSecondary)
        }
        .focusSection()
    }

    private var searchRow: some View {
        HStack(spacing: 16) {
            TextField(HayReelLiveTVPresentation.categoriesSearchPrompt, text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(
                    HayReelTheme.surfaceElevated,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .accessibilityIdentifier("hayreel.live.categories.search")
            if isSearching {
                Button("Clear") { query = "" }
                    .buttonStyle(.bordered)
            }
        }
        .focusSection()
    }

    private var categoryList: some View {
        let groups = self.groups
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !isSearching {
                    row(
                        title: HayReelLiveTVPresentation.allCategoriesRowTitle,
                        count: nil,
                        isSelected: selected == nil
                    ) {
                        onSelect(nil)
                        onClose()
                    }
                    .accessibilityIdentifier("hayreel.live.categories.all")
                }

                if !groups.frequent.isEmpty {
                    sectionLabel(HayReelLiveTVPresentation.frequentCategoriesSectionTitle)
                    ForEach(groups.frequent, id: \.self) { name in
                        row(
                            title: name,
                            count: counts[name],
                            isSelected: selected == name
                        ) {
                            onSelect(name)
                            onClose()
                        }
                        .accessibilityIdentifier("hayreel.live.categories.frequent.\(name)")
                    }
                }

                if !groups.remaining.isEmpty {
                    if !isSearching {
                        sectionLabel(HayReelLiveTVPresentation.allCategoriesSectionTitle)
                    }
                    ForEach(groups.remaining, id: \.self) { name in
                        row(
                            title: name,
                            count: counts[name],
                            isSelected: selected == name
                        ) {
                            onSelect(name)
                            onClose()
                        }
                        .accessibilityIdentifier("hayreel.live.categories.row.\(name)")
                    }
                }

                if groups.frequent.isEmpty, groups.remaining.isEmpty {
                    Text(
                        isSearching
                            ? HayReelLiveTVPresentation.categoriesEmptySearchMessage
                            : "No categories in this catalog."
                    )
                    .font(.title3)
                    .foregroundStyle(HayReelTheme.textSecondary)
                    .padding(.vertical, 24)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: 480)
        .focusSection()
    }

    private var doneRow: some View {
        HStack {
            Spacer(minLength: 0)
            Button(HayReelLiveTVPresentation.categoriesDoneButtonTitle, action: onClose)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("hayreel.live.categories.done")
        }
        .focusSection()
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .tracking(0.6)
            .foregroundStyle(HayReelTheme.accent)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    private func row(
        title: String,
        count: Int?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(HayReelTheme.textPrimary)
                        .lineLimit(1)
                    if let count, count > 0 {
                        Text(count == 1 ? "1 channel" : "\(count) channels")
                            .font(.caption)
                            .foregroundStyle(HayReelTheme.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(HayReelTheme.accent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(
                isSelected ? HayReelTheme.surfaceElevated : HayReelTheme.surface.opacity(0.7),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.card)
        .accessibilityLabel(
            HayReelLiveTVPresentation.categoryRowAccessibilityLabel(
                name: title,
                channelCount: count,
                isSelected: isSelected
            )
        )
    }
}

/// Dimmed full-screen host for the Categories picker.
struct HayReelLiveTVCategoryPickerOverlay: View {
    let categories: [IPTVCategory]
    let channels: [IPTVChannel]
    let favoriteIDs: Set<String>
    let selected: String?
    var onSelect: (String?) -> Void
    var onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
            HayReelLiveTVCategoryPickerView(
                categories: categories,
                channels: channels,
                favoriteIDs: favoriteIDs,
                selected: selected,
                onSelect: onSelect,
                onClose: onClose
            )
        }
    }
}
