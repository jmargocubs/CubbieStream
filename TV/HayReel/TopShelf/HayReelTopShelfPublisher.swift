import Foundation

/// Builds the Apple TV Top Shelf snapshot from the current HayReel session.
/// Sections mirror living-room priorities: Continue Watching, Live TV, Sports Today.
@MainActor
enum HayReelTopShelfPublisher {
    static func snapshot(from session: HayReelSession, now: Date = .now) -> HayReelTopShelfSnapshot {
        var sections: [HayReelTopShelfSnapshot.Section] = []

        let continueItems = session.continueWatching.prefix(8).map { item in
            HayReelTopShelfSnapshot.Item(
                id: "cw-\(item.id)",
                title: item.title,
                subtitle: item.seriesName ?? item.year.map(String.init) ?? item.subtitle,
                badge: "RESUME",
                imageShape: .poster,
                deepLink: HayReelDeepLink.playLibrary(itemID: item.id).absoluteString
            )
        }
        if !continueItems.isEmpty {
            sections.append(.init(id: "continue", title: "Continue Watching", items: Array(continueItems)))
        }

        let continueListenItems = session.continueListening.prefix(6).map { item -> HayReelTopShelfSnapshot.Item in
            let deepLink: String
            switch item.source {
            case .audiobookChapter(_, let chapterID):
                deepLink = HayReelDeepLink.playAudio(audioID: chapterID).absoluteString
            case .podcastEpisode(let episodeID):
                deepLink = HayReelDeepLink.playAudio(audioID: episodeID).absoluteString
            }
            return HayReelTopShelfSnapshot.Item(
                id: "cl-\(item.id)",
                title: item.title,
                subtitle: item.subtitle,
                badge: item.kind == .audiobook ? "BOOK" : "PODCAST",
                imageShape: .landscape,
                deepLink: deepLink
            )
        }
        if !continueListenItems.isEmpty {
            sections.append(.init(id: "continue-listen", title: "Continue Listening", items: Array(continueListenItems)))
        } else if !session.audiobooks.isEmpty || !session.podcastShows.isEmpty {
            sections.append(
                .init(
                    id: "listen",
                    title: "Listen",
                    items: [
                        HayReelTopShelfSnapshot.Item(
                            id: "listen-hub",
                            title: "Audiobooks & Podcasts",
                            subtitle: "\(session.audiobooks.count) books · \(session.podcastShows.count) shows",
                            badge: nil,
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.listen).absoluteString
                        )
                    ]
                )
            )
        }

        let programmeReminders = HayReelLiveTVPresentation.livingRoomProgrammeReminderCards(
            session.liveTVProgrammeReminderCards(now: now),
            limit: 6
        )
        let programmeReminderItems: [HayReelTopShelfSnapshot.Item] = programmeReminders.compactMap { card in
            guard let note = session.notifications.first(where: { $0.sourceKey == card.id }) else {
                return nil
            }
            return HayReelTopShelfSnapshot.Item(
                id: "remind-live-\(card.programID)",
                title: card.programTitle,
                subtitle: "\(card.channelName) · \(card.statusLine)",
                badge: HayReelLiveTVPresentation.topShelfProgrammeReminderBadge(for: card.dueState),
                imageShape: .landscape,
                deepLink: HayReelDeepLink.openNotification(notificationID: note.id).absoluteString
            )
        }
        if !programmeReminderItems.isEmpty {
            sections.append(
                .init(
                    id: "my-reminders",
                    title: HayReelLiveTVPresentation.myRemindersShelfTitle,
                    items: programmeReminderItems
                )
            )
        }

        let tipOffReminders = SportsHubPresentation.livingRoomTipOffReminderCards(
            session.sportsTipOffReminderCards(now: now),
            limit: 6
        )
        let tipOffReminderItems: [HayReelTopShelfSnapshot.Item] = tipOffReminders.compactMap { card in
            guard let note = session.notifications.first(where: { $0.sourceKey == card.id }) else {
                return nil
            }
            return HayReelTopShelfSnapshot.Item(
                id: "remind-sports-\(card.gameID)",
                title: card.title,
                subtitle: "\(card.league.rawValue) · \(card.statusLine)",
                badge: SportsHubPresentation.topShelfTipOffReminderBadge(for: card.dueState),
                imageShape: .landscape,
                deepLink: HayReelDeepLink.openNotification(notificationID: note.id).absoluteString
            )
        }
        if !tipOffReminderItems.isEmpty {
            sections.append(
                .init(
                    id: "starting-soon",
                    title: SportsHubPresentation.startingSoonShelfTitle,
                    items: tipOffReminderItems
                )
            )
        }

        let favoriteLive = session.favoriteChannels.prefix(8).map { channel in
            let program = session.currentProgram(for: channel)
            return HayReelTopShelfSnapshot.Item(
                id: "fav-\(channel.id)",
                title: channel.name,
                subtitle: program?.title ?? channel.category,
                badge: "LIVE",
                imageShape: .landscape,
                deepLink: HayReelDeepLink.playLive(channelID: channel.id).absoluteString
            )
        }
        if !favoriteLive.isEmpty {
            sections.append(.init(id: "favorite-live", title: "Favorite Live TV", items: Array(favoriteLive)))
        } else {
            let recentLive = session.recentChannels.prefix(8).map { channel in
                let program = session.currentProgram(for: channel)
                return HayReelTopShelfSnapshot.Item(
                    id: "recent-\(channel.id)",
                    title: channel.name,
                    subtitle: program?.title ?? channel.category,
                    badge: "LIVE",
                    imageShape: .landscape,
                    deepLink: HayReelDeepLink.playLive(channelID: channel.id).absoluteString
                )
            }
            if !recentLive.isEmpty {
                sections.append(.init(id: "recent-live", title: "Recently Watched Live TV", items: Array(recentLive)))
            }
        }

        let sportsItems = session.liveSportsEvents.prefix(8).map { event -> HayReelTopShelfSnapshot.Item in
            if let channel = event.channels.first {
                return HayReelTopShelfSnapshot.Item(
                    id: "sport-\(event.id)",
                    title: event.title,
                    subtitle: event.league.rawValue,
                    badge: "LIVE",
                    imageShape: .landscape,
                    deepLink: HayReelDeepLink.playSports(eventID: event.id, channelID: channel.id).absoluteString
                )
            }
            return HayReelTopShelfSnapshot.Item(
                id: "sport-\(event.id)",
                title: event.title,
                subtitle: event.league.rawValue,
                badge: "LIVE",
                imageShape: .landscape,
                deepLink: HayReelDeepLink.openSports(eventID: event.id).absoluteString
            )
        }
        if !sportsItems.isEmpty {
            sections.append(.init(id: "sports-today", title: "Sports Today", items: Array(sportsItems)))
        } else {
            let upcoming = session.upcomingSportsEvents.prefix(6).map { event in
                HayReelTopShelfSnapshot.Item(
                    id: "upcoming-\(event.id)",
                    title: event.title,
                    subtitle: event.start.formatted(date: .abbreviated, time: .shortened),
                    badge: event.league.rawValue,
                    imageShape: .landscape,
                    deepLink: HayReelDeepLink.openSports(eventID: event.id).absoluteString
                )
            }
            if !upcoming.isEmpty {
                sections.append(.init(id: "sports-upcoming", title: "Upcoming Sports", items: Array(upcoming)))
            }
        }

        let favoriteMovies = session.favoriteMovies.prefix(6).map { item in
            HayReelTopShelfSnapshot.Item(
                id: "favmovie-\(item.id)",
                title: item.title,
                subtitle: item.year.map(String.init),
                badge: nil,
                imageShape: .poster,
                deepLink: HayReelDeepLink.openLibrary(itemID: item.id).absoluteString
            )
        }
        if !favoriteMovies.isEmpty {
            sections.append(.init(id: "favorite-movies", title: "Favorite Movies", items: Array(favoriteMovies)))
        }

        let readyDownloads = session.readyDownloads.prefix(6).map { item in
            HayReelTopShelfSnapshot.Item(
                id: "dl-\(item.id)",
                title: item.title,
                subtitle: item.subtitle,
                badge: "READY",
                imageShape: .poster,
                deepLink: HayReelDeepLink.playLibrary(itemID: item.id).absoluteString
            )
        }
        if !readyDownloads.isEmpty {
            sections.append(.init(id: "downloads-ready", title: "Downloads Ready", items: Array(readyDownloads)))
        } else if !session.downloads.isEmpty {
            sections.append(
                .init(
                    id: "downloads",
                    title: "Downloads",
                    items: [
                        HayReelTopShelfSnapshot.Item(
                            id: "downloads-hub",
                            title: "Downloads",
                            subtitle: "\(session.activeDownloads.count) active",
                            badge: nil,
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.downloads).absoluteString
                        )
                    ]
                )
            )
        }

        if let party = session.activeWatchParty {
            sections.append(
                .init(
                    id: "watch-together",
                    title: "Watch Together",
                    items: [
                        HayReelTopShelfSnapshot.Item(
                            id: "party-\(party.id)",
                            title: party.title,
                            subtitle: "Code \(party.code) · \(party.participantCount) people",
                            badge: party.phase == .playing ? "LIVE" : party.phase.title.uppercased(),
                            imageShape: .poster,
                            deepLink: HayReelDeepLink.openWatchParty(partyID: party.id).absoluteString
                        )
                    ]
                )
            )
        } else if !session.watchParties.isEmpty {
            sections.append(
                .init(
                    id: "watch-together",
                    title: "Watch Together",
                    items: [
                        HayReelTopShelfSnapshot.Item(
                            id: "together-hub",
                            title: "Watch Together",
                            subtitle: "Start or join a party",
                            badge: nil,
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.together).absoluteString
                        )
                    ]
                )
            )
        }

        let availableRequests = session.availableMediaRequests.prefix(6).map { item in
            HayReelTopShelfSnapshot.Item(
                id: "req-\(item.id)",
                title: item.title,
                subtitle: item.year.map(String.init) ?? item.subtitle,
                badge: "AVAILABLE",
                imageShape: .poster,
                deepLink: HayReelDeepLink.openRequest(requestID: item.id).absoluteString
            )
        }
        if !availableRequests.isEmpty {
            sections.append(.init(id: "requests-available", title: "Requests Available", items: Array(availableRequests)))
        } else if !session.openMediaRequests.isEmpty {
            sections.append(
                .init(
                    id: "requests",
                    title: "Requests",
                    items: [
                        HayReelTopShelfSnapshot.Item(
                            id: "requests-hub",
                            title: "Requests",
                            subtitle: "\(session.openMediaRequests.count) in progress",
                            badge: nil,
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.requests).absoluteString
                        )
                    ]
                )
            )
        }

        let unreadAlerts = session.unreadNotifications.prefix(6).map { item in
            HayReelTopShelfSnapshot.Item(
                id: "alert-\(item.id)",
                title: item.title,
                subtitle: item.body,
                badge: "NEW",
                imageShape: .landscape,
                deepLink: HayReelDeepLink.openNotification(notificationID: item.id).absoluteString
            )
        }
        if !unreadAlerts.isEmpty {
            sections.append(.init(id: "alerts", title: "Alerts", items: Array(unreadAlerts)))
        } else if !session.notifications.isEmpty {
            sections.append(
                .init(
                    id: "alerts",
                    title: "Alerts",
                    items: [
                        HayReelTopShelfSnapshot.Item(
                            id: "alerts-hub",
                            title: "Alerts",
                            subtitle: "\(session.notifications.count) in inbox",
                            badge: nil,
                            imageShape: .landscape,
                            deepLink: HayReelDeepLink.tab(.notifications).absoluteString
                        )
                    ]
                )
            )
        }

        if sections.isEmpty {
            return .previewFallback(now: now)
        }
        return HayReelTopShelfSnapshot(updatedAt: now, sections: sections)
    }

    @discardableResult
    static func publish(from session: HayReelSession, now: Date = .now) -> HayReelTopShelfSnapshot {
        let snapshot = snapshot(from: session, now: now)
        HayReelTopShelfStore.save(snapshot)
        return snapshot
    }
}
