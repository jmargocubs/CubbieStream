import Foundation

/// HayReel Understory: contextual AI-style story captions during playback.
/// On-device cue generation from title metadata for now; a remote AI provider can
/// plug into `HayReelUnderstoryStore.replaceCues` later. Behavior/API only — no Silo code.

enum HayReelUnderstoryDensity: String, Codable, CaseIterable, Identifiable, Sendable {
    case sparse
    case standard
    case rich

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sparse: "Sparse"
        case .standard: "Standard"
        case .rich: "Rich"
        }
    }

    var detail: String {
        switch self {
        case .sparse: "A few key beats"
        case .standard: "Steady context"
        case .rich: "Frequent story cards"
        }
    }

    /// Target cue count for a typical feature-length title.
    var targetCueCount: Int {
        switch self {
        case .sparse: 4
        case .standard: 8
        case .rich: 14
        }
    }
}

enum HayReelUnderstoryStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case captionStrip
    case storyCard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captionStrip: "Caption strip"
        case .storyCard: "Story card"
        }
    }

    var systemImage: String {
        switch self {
        case .captionStrip: "captions.bubble"
        case .storyCard: "rectangle.and.text.magnifyingglass"
        }
    }
}

enum HayReelUnderstoryLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case japanese = "ja"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .english: "English"
        case .spanish: "Español"
        case .french: "Français"
        case .german: "Deutsch"
        case .japanese: "日本語"
        }
    }
}

enum HayReelUnderstoryCueKind: String, Codable, CaseIterable, Sendable {
    case context
    case character
    case place
    case theme
    case spoiler

    var title: String {
        switch self {
        case .context: "Context"
        case .character: "Character"
        case .place: "Setting"
        case .theme: "Theme"
        case .spoiler: "Spoiler"
        }
    }

    var systemImage: String {
        switch self {
        case .context: "text.book.closed"
        case .character: "person.fill"
        case .place: "mappin.and.ellipse"
        case .theme: "sparkles"
        case .spoiler: "eye.trianglebadge.exclamationmark"
        }
    }
}

struct HayReelUnderstoryPreferences: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var density: HayReelUnderstoryDensity
    var style: HayReelUnderstoryStyle
    var language: HayReelUnderstoryLanguage
    var spoilerSafe: Bool
    var showDuringControlsHidden: Bool

    static let `default` = HayReelUnderstoryPreferences(
        isEnabled: false,
        density: .standard,
        style: .storyCard,
        language: .english,
        spoilerSafe: true,
        showDuringControlsHidden: true
    )
}

struct HayReelUnderstoryCue: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var kind: HayReelUnderstoryCueKind
    var startSeconds: TimeInterval
    var endSeconds: TimeInterval
    var headline: String
    var body: String
    var isSpoiler: Bool

    func contains(time seconds: TimeInterval) -> Bool {
        seconds >= startSeconds && seconds < endSeconds
    }
}

struct HayReelUnderstorySession: Equatable, Sendable {
    var mediaID: String
    var title: String
    var durationSeconds: TimeInterval
    var cues: [HayReelUnderstoryCue]
    var generatedAt: Date
    var isPreview: Bool
}

enum HayReelUnderstoryPresentation {
    static let preferencesKey = "hayreel.ios.understory.preferences"
    static let lastSessionKey = "hayreel.ios.understory.lastSessionMediaID"

    static func settingsLabel(prefs: HayReelUnderstoryPreferences) -> String {
        guard prefs.isEnabled else { return "Understory" }
        let density = prefs.density.title.lowercased()
        if prefs.spoilerSafe {
            return "Understory (on · \(density) · spoiler-safe)"
        }
        return "Understory (on · \(density))"
    }

    static func loadPreferences(from defaults: UserDefaults) -> HayReelUnderstoryPreferences {
        guard let data = defaults.data(forKey: preferencesKey),
              let decoded = try? JSONDecoder().decode(HayReelUnderstoryPreferences.self, from: data)
        else { return .default }
        return decoded
    }

    static func savePreferences(_ prefs: HayReelUnderstoryPreferences, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        defaults.set(data, forKey: preferencesKey)
    }

    static func visibleCues(
        in session: HayReelUnderstorySession,
        preferences: HayReelUnderstoryPreferences
    ) -> [HayReelUnderstoryCue] {
        session.cues.filter { cue in
            if preferences.spoilerSafe && cue.isSpoiler { return false }
            return true
        }
    }

    static func activeCue(
        at seconds: TimeInterval,
        in session: HayReelUnderstorySession,
        preferences: HayReelUnderstoryPreferences
    ) -> HayReelUnderstoryCue? {
        visibleCues(in: session, preferences: preferences)
            .first { $0.contains(time: seconds) }
    }

    static func localizedPrefix(language: HayReelUnderstoryLanguage) -> String {
        switch language {
        case .english: ""
        case .spanish: "[ES] "
        case .french: "[FR] "
        case .german: "[DE] "
        case .japanese: "[JA] "
        }
    }

    /// Builds on-device contextual cues from catalog metadata. No network AI call.
    static func generateCues(
        for item: MediaItem,
        durationSeconds: TimeInterval,
        preferences: HayReelUnderstoryPreferences
    ) -> HayReelUnderstorySession {
        let duration = max(durationSeconds, TimeInterval((item.runtimeMinutes ?? 90) * 60))
        let target = preferences.density.targetCueCount
        var drafts: [(HayReelUnderstoryCueKind, String, String, Bool)] = []

        let yearBit = item.year.map { " (\($0))" } ?? ""
        let kindLabel: String = {
            switch item.kind {
            case .movie:
                return "film"
            case .series:
                return "series"
            case .episode:
                if let s = item.seasonNumber, let e = item.episodeNumber {
                    return "S\(s)E\(e)"
                }
                return "episode"
            case .live:
                return "live"
            }
        }()

        drafts.append((
            .context,
            "Now playing",
            "\(item.title)\(yearBit) · \(kindLabel)",
            false
        ))

        if let series = item.seriesName, !series.isEmpty {
            drafts.append((
                .context,
                "From the series",
                series,
                false
            ))
        }

        if !item.genres.isEmpty {
            drafts.append((
                .theme,
                "Tone & genre",
                item.genres.prefix(3).joined(separator: " · "),
                false
            ))
        }

        if let overview = item.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overview.isEmpty {
            let spoilerFree = spoilerSafeOverview(overview)
            drafts.append((
                .context,
                "Story setup",
                spoilerFree,
                false
            ))
            if spoilerFree != overview {
                drafts.append((
                    .spoiler,
                    "Full synopsis",
                    truncate(overview, limit: 180),
                    true
                ))
            }
        }

        for member in item.cast.prefix(4) {
            let role = member.role?.trimmingCharacters(in: .whitespacesAndNewlines)
            let body: String
            if let role, !role.isEmpty {
                body = "\(member.name) as \(role)"
            } else {
                body = member.name
            }
            drafts.append((
                .character,
                "Cast",
                body,
                false
            ))
        }

        if let rating = item.rating, rating > 0 {
            drafts.append((
                .theme,
                "Audience score",
                String(format: "%.1f / 10", rating),
                false
            ))
        }

        drafts.append((
            .place,
            "Watch tip",
            preferences.spoilerSafe
                ? "Spoiler-safe Understory is on. Reveal richer cards anytime in Settings."
                : "Spoiler-safe mode is off. Cards may include plot details.",
            false
        ))

        // Pad with beat markers when density wants more cues than metadata supplies.
        while drafts.count < target {
            let index = drafts.count + 1
            drafts.append((
                .context,
                "Beat \(index)",
                "Keep watching — Understory will deepen when an AI provider is connected.",
                false
            ))
        }

        let selected = Array(drafts.prefix(target))
        let window = max(12.0, duration / Double(max(selected.count * 2, 1)))
        let gap = max(8.0, (duration - window * Double(selected.count)) / Double(max(selected.count + 1, 1)))
        let prefix = localizedPrefix(language: preferences.language)

        var cues: [HayReelUnderstoryCue] = []
        var cursor = gap
        for (offset, draft) in selected.enumerated() {
            let start = min(cursor, max(0, duration - window - 1))
            let end = min(duration, start + window)
            cues.append(
                HayReelUnderstoryCue(
                    id: "\(item.id)|cue|\(offset)",
                    kind: draft.0,
                    startSeconds: start,
                    endSeconds: end,
                    headline: prefix + draft.1,
                    body: draft.2,
                    isSpoiler: draft.3
                )
            )
            cursor = end + gap
        }

        return HayReelUnderstorySession(
            mediaID: item.id,
            title: item.title,
            durationSeconds: duration,
            cues: cues,
            generatedAt: Date(),
            isPreview: true
        )
    }

    static func previewSampleItem() -> MediaItem {
        MediaItem(
            id: "preview|understory|sample",
            title: "Harbor Lights",
            subtitle: "2024",
            kind: .movie,
            imageURL: nil,
            accent: "teal",
            overview: "A coastal radio host rediscovers a forgotten signal that ties her hometown to a vanished expedition. Along the way she confronts a family secret about who left on that voyage.",
            year: 2024,
            genres: ["Drama", "Mystery"],
            runtimeMinutes: 108,
            rating: 7.6,
            cast: [
                MediaCastMember(id: "1", name: "Ava Chen", role: "Mara Quinn", imageURL: nil),
                MediaCastMember(id: "2", name: "Jonah Reed", role: "Eli Soto", imageURL: nil),
                MediaCastMember(id: "3", name: "Priya Nair", role: "Dr. Lang", imageURL: nil),
            ]
        )
    }

    private static func spoilerSafeOverview(_ overview: String) -> String {
        let truncated = truncate(overview, limit: 140)
        if let period = truncated.firstIndex(of: ".") {
            let sentence = String(truncated[...period]).trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.count >= 40 { return sentence }
        }
        return truncated
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let index = text.index(text.startIndex, offsetBy: limit)
        return String(text[..<index]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
