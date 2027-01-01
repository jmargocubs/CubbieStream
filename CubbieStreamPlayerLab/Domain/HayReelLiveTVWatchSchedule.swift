import Foundation

/// Details for the channel that is on now: the airing programme, how far through it is, and what comes next.
struct HayReelLiveTVWatchSchedule: Equatable {
    struct Airing: Equatable, Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let start: Date
        let end: Date
        let summary: String?
        let category: String?
        let episode: String?

        init(id: String, title: String, subtitle: String? = nil, start: Date, end: Date,
             summary: String? = nil, category: String? = nil, episode: String? = nil) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.start = start
            self.end = end
            self.summary = summary
            self.category = category
            self.episode = episode
        }

        init(_ program: EPGProgram) {
            self.init(id: program.id, title: program.title, subtitle: nil, start: program.startDate,
                      end: program.endDate, summary: program.synopsis, category: nil, episode: nil)
        }
    }

    let channelName: String
    let channelCategory: String?
    let current: Airing?
    let progress: Double?
    let upcoming: [Airing]

    static let upcomingLimit = 6
    static let lookahead: TimeInterval = 12 * 60 * 60

    static func make(channel: IPTVChannel, programs: [EPGProgram], now: Date) -> Self {
        let horizon = now.addingTimeInterval(lookahead)
        let visible = programs
            .filter { $0.endDate > now && $0.startDate < horizon }
            .sorted { $0.startDate < $1.startDate }
        let currentProgram = visible.first { $0.startDate <= now && now < $0.endDate }
        let current = currentProgram.map(Airing.init)
        let after = current?.end ?? now
        let upcoming = visible.filter { $0.startDate >= after }.prefix(upcomingLimit).map(Airing.init)
        let category = channel.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(channelName: channel.name,
                    channelCategory: category.isEmpty ? nil : category,
                    current: current,
                    progress: current.map { fraction(start: $0.start, end: $0.end, now: now) },
                    upcoming: Array(upcoming))
    }

    /// Running time of a listing: "30 min", "2 hr", or "1 hr 15 min".
    static func durationText(start: Date, end: Date) -> String {
        phrase(max(0, Int((end.timeIntervalSince(start) / 60).rounded())))
    }

    /// "Starting now", or "Starts in 12 min" / "Starts in 1 hr 5 min". Minutes round up.
    static func startsInText(start: Date, now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0 else { return "Starting now" }
        return "Starts in \(phrase(minutes))"
    }

    private static func fraction(start: Date, end: Date, now: Date) -> Double {
        let duration = end.timeIntervalSince(start)
        guard duration > 0 else { return 0 }
        return min(max(now.timeIntervalSince(start) / duration, 0), 1)
    }

    private static func phrase(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }
}
