import SwiftUI

struct HayReelLibraryView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HayReelSectionHeader(
                    title: "Library",
                    subtitle: "Movies, TV shows, and provider catalogs land here next. This shell keeps focus navigation ready."
                )
                lazyPlaceholder(title: "Movies", systemImage: "film")
                lazyPlaceholder(title: "TV Shows", systemImage: "play.tv")
                lazyPlaceholder(title: "Collections", systemImage: "square.grid.2x2")
            }
            .padding(60)
        }
        .background(HayReelBackdrop())
        .navigationTitle("Library")
    }

    private func lazyPlaceholder(title: String, systemImage: String) -> some View {
        Button {
            // Wired when provider library browse joins this target.
        } label: {
            Label(title, systemImage: systemImage)
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                .padding(.horizontal, 28)
                .background(HayReelTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.card)
    }
}
