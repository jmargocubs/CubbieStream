import SwiftUI

struct PersonDetailView: View {
    let personID: Int
    let fallbackName: String
    let fallbackPortrait: String?
    let service: LibraryService

    @State private var record: TMDBPersonRecord?
    @State private var failed = false
    @State private var biographyExpanded = false
    @State private var attempt = 0
    @State private var filmRoute: PersonFilmRoute?
    @State private var confirmedSeries: PersonLibraryStop?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if failed && record == nil {
                    unavailable
                } else if record == nil {
                    HStack(spacing: 10) {
                        ProgressView().tint(KyroTheme.highlight)
                        Text("Loading profile…")
                            .font(.subheadline)
                            .foregroundStyle(KyroTheme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                } else if let record {
                    profile(record)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .kyroBottomClearance()
        .background(KyroTheme.background)
        .navigationTitle(record?.profile.name ?? fallbackName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: "\(personID)|\(attempt)") {
            failed = false
            guard personID > 0 else { failed = true; return }
            let loaded = await TMDBArtworkCatalog.shared.person(id: personID)
            guard !Task.isCancelled else { return }
            if let loaded {
                record = loaded
            } else if record == nil {
                failed = true
            }
        }
        .navigationDestination(item: $filmRoute) { route in
            switch route {
            case .library(let item, let scope):
                MediaDetailView(item: item, service: service, requiredSessionScope: scope)
            case .trending(let title):
                TrendingDetailView(title: title, service: service) { item in
                    guard item.kind == .series, item.tmdbID == title.tmdbID else { return }
                    confirmedSeries = PersonLibraryStop(item: item, scope: service.artworkScope)
                }
                .navigationDestination(item: $confirmedSeries) { stop in
                    MediaDetailView(item: stop.item, service: service, requiredSessionScope: stop.scope)
                }
            }
        }
    }

    private var header: some View {
        let name = record?.profile.name ?? fallbackName
        let portrait = record?.profile.profilePath ?? fallbackPortrait
        return HStack(alignment: .top, spacing: 16) {
            portraitView(path: portrait, name: name)
            VStack(alignment: .leading, spacing: 6) {
                Text(name)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .foregroundStyle(KyroTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let department = record?.profile.knownForDepartment {
                    Text(department)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KyroTheme.highlight)
                }
                if let known = record?.knownForTitles, !known.isEmpty {
                    Text("Known for \(known.joined(separator: ", "))")
                        .font(.subheadline)
                        .foregroundStyle(KyroTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func portraitView(path: String?, name: String) -> some View {
        TMDBImageView(path: path, size: .profile, targetPixelWidth: 360, cornerRadius: 18)
            .frame(width: 112, height: 148)
            .overlay {
                if path == nil {
                    Image(systemName: "person.fill")
                        .font(.title)
                        .foregroundStyle(KyroTheme.textSecondary.opacity(0.7))
                }
            }
            .accessibilityLabel("Portrait of \(name)")
    }

    @ViewBuilder private func profile(_ record: TMDBPersonRecord) -> some View {
        metadata(record.profile)
        biography(record.profile.biography)
        if let url = TMDBIMDbLink.personURL(imdbID: record.profile.imdbID) {
            Button {
                openURL(url)
            } label: {
                Label("View on IMDb", systemImage: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KyroTheme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(KyroTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(KyroTheme.highlight.opacity(0.4), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this person's IMDb page")
        }
        filmography("Movies", credits: record.movies)
        filmography("TV", credits: record.shows)
        if record.movies.isEmpty && record.shows.isEmpty {
            Text("No movie or TV credits are available.")
                .font(.subheadline)
                .foregroundStyle(KyroTheme.textSecondary)
        }
    }

    @ViewBuilder private func metadata(_ profile: TMDBPersonProfile) -> some View {
        let facts = [
            profile.birthYear.map { "Born \($0)" },
            profile.deathYear.map { "Died \($0)" },
            profile.placeOfBirth
        ].compactMap { $0 }
        if !facts.isEmpty {
            Text(facts.joined(separator: "  ·  "))
                .font(.subheadline)
                .foregroundStyle(KyroTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func biography(_ text: String?) -> some View {
        if let text, !text.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Biography").font(.title3.weight(.bold)).foregroundStyle(KyroTheme.textPrimary)
                Text(text)
                    .font(.body)
                    .foregroundStyle(KyroTheme.textSecondary)
                    .lineLimit(biographyExpanded ? nil : 5)
                    .fixedSize(horizontal: false, vertical: true)
                if text.count > 180 {
                    Button(biographyExpanded ? "Less" : "More") { biographyExpanded.toggle() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KyroTheme.highlight)
                        .accessibilityLabel(biographyExpanded ? "Show less biography" : "Show more biography")
                }
            }
        }
    }

    @ViewBuilder private func filmography(_ heading: String, credits: [TMDBFilmCredit]) -> some View {
        if !credits.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(heading).font(.title3.weight(.bold)).foregroundStyle(KyroTheme.textPrimary)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(credits) { credit in
                            Button { Task { await open(credit) } } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    TMDBImageView(path: credit.posterPath, size: .posterSmall,
                                                  targetPixelWidth: 308, cornerRadius: 12)
                                        .frame(width: 104, height: 156)
                                        .overlay {
                                            if credit.posterPath == nil {
                                                Image(systemName: "film")
                                                    .foregroundStyle(KyroTheme.textSecondary.opacity(0.7))
                                            }
                                        }
                                    Text(credit.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(KyroTheme.textPrimary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let role = credit.role {
                                        Text(role)
                                            .font(.caption2)
                                            .foregroundStyle(KyroTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(width: 104, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(credit.title)
                            .accessibilityHint("Opens title details")
                        }
                    }
                }
            }
        }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This profile couldn't be loaded.")
                .font(.subheadline)
                .foregroundStyle(KyroTheme.textSecondary)
            Button { attempt += 1 } label: {
                Label("Try again", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
        }
    }

    @MainActor private func open(_ credit: TMDBFilmCredit) async {
        let scope = service.artworkScope
        let availability = await service.trendingAvailability(for: credit.trendingTitle,
                                                              origin: AvailabilityCheckOrigin.personCredits)
        guard !Task.isCancelled, service.artworkScope == scope else { return }
        switch PersonFilmographyRouting.route(credit: credit, availability: availability, currentScope: scope) {
        case .library(let item, let confirmedScope):
            guard confirmedScope == service.artworkScope else { return }
            filmRoute = .library(item, scope: confirmedScope)
        case .browse(let title):
            filmRoute = .trending(title)
        }
    }
}

private enum PersonFilmRoute: Hashable {
    case library(MediaItem, scope: String)
    case trending(TrendingTitle)
}

private struct PersonLibraryStop: Hashable, Identifiable {
    let item: MediaItem
    let scope: String
    var id: String { "\(scope)|\(item.id)" }
}

struct TMDBPersonCreditButton: View {
    let person: TMDBCastMember
    let service: LibraryService

    var body: some View {
        NavigationLink {
            PersonDetailView(personID: person.id, fallbackName: person.name,
                             fallbackPortrait: person.profilePath, service: service)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                TMDBImageView(path: person.profilePath, size: .profile, targetPixelWidth: 246, cornerRadius: 12)
                    .frame(width: 82, height: 108)
                    .overlay {
                        if person.profilePath == nil {
                            Image(systemName: "person.fill")
                                .foregroundStyle(KyroTheme.textSecondary.opacity(0.55))
                        }
                    }
                Text(person.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KyroTheme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let role = person.role {
                    Text(role)
                        .font(.caption2)
                        .foregroundStyle(KyroTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 82, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens profile")
    }
}

struct TMDBFilmmakerCredits: View {
    let credits: TMDBTitleCredits
    let service: LibraryService

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Created by", people: credits.creators)
            row("Directed by", people: credits.directors)
            row("Written by", people: credits.writers)
        }
    }

    @ViewBuilder private func row(_ title: String, people: [TMDBCastMember]) -> some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(KyroTheme.textPrimary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(people) { person in
                            NavigationLink {
                                PersonDetailView(personID: person.id, fallbackName: person.name,
                                                 fallbackPortrait: person.profilePath, service: service)
                            } label: {
                                Text(person.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(KyroTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(KyroTheme.surface, in: Capsule())
                                    .overlay(Capsule().stroke(KyroTheme.highlight.opacity(0.35), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(title) \(person.name)")
                            .accessibilityHint("Opens profile")
                        }
                    }
                }
            }
        }
    }
}
