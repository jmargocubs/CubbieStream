import Foundation

/// Sample Live TV + Sports-shaped data so the tvOS shell can demonstrate focus
/// navigation before a provider is connected. Uses shared `IPTVChannel` / `EPGProgram`
/// / sports catalog types from this repo's Domain and Sports modules.
enum HayReelPreviewCatalog {
    static let providerID = UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!

    /// Public Apple HLS sample used so preview tunes exercise AetherEngine without a provider.
    /// Real IPTV stream URLs replace this once `IPTVService` is wired into the tvOS target.
    static let previewStreamURL = URL(
        string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"
    )!

    static func channels(now: Date = .now) -> [IPTVChannel] {
        let specs: [(String, String, String, String?)] = [
            ("espn", "ESPN", "Sports", "1"),
            ("espn2", "ESPN2", "Sports", "2"),
            ("fs1", "FS1", "Sports", "3"),
            ("nflnet", "NFL Network", "Sports", "4"),
            ("nbcsn", "NBC Sports", "Sports", "5"),
            ("cnn", "CNN", "News", "10"),
            ("msnbc", "MSNBC", "News", "11"),
            ("foxnews", "Fox News", "News", "12"),
            ("hbo", "HBO", "Premium", "20"),
            ("amc", "AMC", "Entertainment", "21"),
            ("tnt", "TNT", "Entertainment", "22"),
            ("usa", "USA Network", "Entertainment", "23"),
            ("disc", "Discovery", "Lifestyle", "30"),
            ("food", "Food Network", "Lifestyle", "31"),
            ("natgeo", "National Geographic", "Lifestyle", "32"),
        ]
        return specs.map { id, name, category, number in
            IPTVChannel(
                id: "preview|\(id)",
                providerID: providerID,
                guideID: id,
                name: name,
                streamURL: previewStreamURL,
                logoURL: nil,
                category: category,
                number: number
            )
        }
    }

    static func programs(for channels: [IPTVChannel], now: Date = .now) -> [EPGProgram] {
        // League prefixes so SportsHubCatalog.parse can classify guide matchups
        // the same way a real EPG with "NBA: …" / "NFL: …" titles does.
        let titles: [String: [String]] = [
            "Sports": [
                "NBA: Lakers vs Celtics",
                "NFL: Chiefs vs Bills",
                "NHL: Rangers vs Bruins",
                "MLB: Yankees vs Red Sox",
                "Premier League: Arsenal vs Chelsea",
                "NBA: Warriors vs Suns",
                "NFL: Eagles vs Cowboys",
                "SportsCenter",
            ],
            "News": ["Evening News", "World Report", "Politics Now", "Market Watch"],
            "Premium": ["Feature Presentation", "Original Series", "Documentary Special"],
            "Entertainment": ["Drama Hour", "Late Night", "Movie Night", "Reality Check"],
            "Lifestyle": ["Explorer", "Kitchen Live", "Wild Earth", "Home Makeover"],
        ]
        var programs: [EPGProgram] = []
        let slot: TimeInterval = 60 * 60
        let startBase = Calendar.current.date(
            bySettingHour: Calendar.current.component(.hour, from: now),
            minute: 0, second: 0, of: now
        ) ?? now
        let windowStart = startBase.addingTimeInterval(-2 * slot)

        for channel in channels {
            let pool = titles[channel.category] ?? ["Program"]
            for index in 0..<8 {
                let start = windowStart.addingTimeInterval(TimeInterval(index) * slot)
                let title = pool[index % pool.count]
                programs.append(
                    EPGProgram(
                        id: "\(channel.id)|\(Int(start.timeIntervalSince1970))",
                        channelID: channel.guideID ?? channel.id,
                        title: title,
                        startDate: start,
                        endDate: start.addingTimeInterval(slot),
                        synopsis: "\(title) on \(channel.name)"
                    )
                )
            }
        }
        return programs
    }

    static func listings(now: Date = .now) -> [SportsListing] {
        let channels = channels(now: now)
        let programs = programs(for: channels, now: now)
        let byGuide = Dictionary(grouping: programs, by: \.channelID)
        return channels.map { channel in
            let key = channel.guideID ?? channel.id
            return SportsListing(channel: channel, programs: byGuide[key] ?? [])
        }
    }
}
