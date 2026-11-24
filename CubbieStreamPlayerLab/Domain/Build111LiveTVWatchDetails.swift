import Foundation

// Kyro-original Build 111, 840a9406807043bf81a235b17f054ce6850efd02:
// LiveTVWatchScreen.swift, adapted only for X EPG field names and optional metadata.
struct Build111LiveTVWatchDetails: Equatable {
    struct Airing: Equatable, Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let start: Date
        let end: Date
        let summary: String?
        let category: String?
        let episode: String?
    }

    let channelName: String
    let channelCategory: String?
    /// The programme airing now, nil when the guide has no listing for this moment.
    let current: Airing?
    /// Elapsed share of the current programme, 0...1.
    let progress: Double?
    /// Listings after the current one, in airing order.
    let upcoming: [Airing]

    static let upcomingLimit = 6
    /// Fits "11:00 PM" at the row's text size, so every Up Next title starts on one line.
    static let upNextTimeColumnWidth: Double = 70
    /// How far ahead the Details tab reads the guide.
    static let lookahead: TimeInterval = 12 * 60 * 60

    static func make(channel: IPTVChannel, programs: [EPGProgram],
                     now: Date) -> Self {
        let sorted = programs.filter { $0.endDate > now && $0.startDate < now.addingTimeInterval(lookahead) }
            .sorted { $0.startDate < $1.startDate }
        let currentProgram = sorted.first { $0.startDate <= now && now < $0.endDate }
        let current = currentProgram.map(Airing.init)
        let upcoming = sorted.filter { $0.startDate >= (current?.end ?? now) }.map(Airing.init)
        let category = channel.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(channelName: channel.name,
                    channelCategory: category.isEmpty ? nil : category,
                    current: current,
                    progress: current.map { progress(start: $0.start, end: $0.end, now: now) },
                    upcoming: Array(upcoming.prefix(upcomingLimit)))
    }

    /// "12 min left", "1 hr 5 min left", rounded up so a programme never reads as over early.
    static func remainingText(end: Date, now: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min left" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) hr left" : "\(hours) hr \(rest) min left"
    }

    static func progress(start: Date, end: Date, now: Date) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(max(now.timeIntervalSince(start) / total, 0), 1)
    }

    /// "30 min", "1 hr", "1 hr 15 min": an Up Next listing's running time.
    static func durationText(start: Date, end: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(start) / 60).rounded()))
        return hoursAndMinutes(minutes)
    }

    /// "Starts in 12 min", "Starts in 1 hr 5 min", or "Starting now" for the next listing.
    static func startsInText(start: Date, now: Date) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0 else { return "Starting now" }
        return "Starts in \(hoursAndMinutes(minutes))"
    }

    private static func hoursAndMinutes(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }
}


extension Build111LiveTVWatchDetails.Airing {
    init(_ program: EPGProgram) {
        self.init(id: program.id, title: program.title, subtitle: nil, start: program.startDate,
                  end: program.endDate, summary: program.synopsis, category: nil, episode: nil)
    }
}
