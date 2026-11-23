import SwiftUI
import UniformTypeIdentifiers
import OSLog

private let iptvSearchSignposter = OSSignposter(subsystem: "com.cubbiestream.app", category: "IPTVSearch")

private enum IPTVPalette {
    static var background: Color { KyroTheme.background }
    static var surface: Color { KyroTheme.surface }
    static var accent: Color { KyroTheme.accent }
    static var highlight: Color { KyroTheme.highlight }
    static var textPrimary: Color { KyroTheme.textPrimary }
    static var textSecondary: Color { KyroTheme.textSecondary }
    static var burgundy: Color { KyroTheme.burgundy }
}

struct LiveTVView: View {
    @Bindable var service: IPTVService
    @State private var query = ""
    @State private var results: [IPTVChannelSearchResult] = []
    @State private var resultLimit = 80
    @State private var searchGeneration = IPTVSearchGenerationGate()
    @State private var showProviders = false
    @State private var showAddProvider = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                header
                if let progress = service.importProgress {
                    IPTVSetupProgressView(progress: progress) {
                        service.dismissImportProgress()
                    }
                }
                if service.providers.isEmpty {
                    emptyProviderState
                } else {
                    searchField
                    if !query.isEmpty { searchResults }
                    else {
                        channelRow(title: "Favorites", icon: "star.fill", channels: service.favorites)
                        channelRow(title: "Recently Watched", icon: "clock.fill", channels: service.recentlyWatched)
                        categorySection
                    }
                }
                if let error = service.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 30)
        }
        .background(IPTVPalette.background)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showProviders) { IPTVProviderManagerView(service: service) }
        .sheet(isPresented: $showAddProvider) { AddIPTVProviderView(service: service) }
        .onChange(of: query) { _, _ in
            resultLimit = 80
            searchGeneration.advance()
        }
        .onChange(of: service.selectedProviderID) { _, _ in
            results = []
            resultLimit = 80
            searchGeneration.advance()
        }
        .task(id: "\(service.selectedProviderID?.uuidString ?? "none"):\(query):\(resultLimit)") {
            let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { results = []; return }
            let generation = searchGeneration.current
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let computeState = iptvSearchSignposter.beginInterval("Compute")
            let matches = await service.searchChannels(query: value, limit: resultLimit)
            iptvSearchSignposter.endInterval("Compute", computeState)
            guard !Task.isCancelled, searchGeneration.accepts(generation) else { return }
            let publishState = iptvSearchSignposter.beginInterval("Publish")
            results = matches
            iptvSearchSignposter.endInterval("Publish", publishState)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("LIVE TV").font(.caption.bold()).tracking(3).foregroundStyle(IPTVPalette.highlight)
                    Text("What’s on now").font(.largeTitle.bold())
                    if let provider = service.providers.first(where: { $0.id == service.selectedProviderID }) {
                        Text("\(provider.name) · \(provider.channelCount) channels")
                            .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
                    }
                }
                Spacer()
                NavigationLink {
                    SportsHubView(service: service)
                        .navigationTitle("Sports")
                        .toolbarTitleDisplayMode(.inline)
                } label: {
                    Image(systemName: "sportscourt")
                        .font(.headline).frame(width: 44, height: 44)
                        .background(IPTVPalette.surface, in: Circle())
                }
                .accessibilityLabel("Sports Hub")
                Button { showProviders = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.headline).frame(width: 44, height: 44)
                        .background(IPTVPalette.surface, in: Circle())
                }
                .accessibilityLabel("Manage IPTV providers")
            }
            if service.providers.count > 1 {
                Menu {
                    ForEach(service.providers) { provider in
                        Button {
                            service.selectProvider(id: provider.id)
                            query = ""
                        } label: {
                            if provider.id == service.selectedProviderID {
                                Label(provider.name, systemImage: "checkmark")
                            } else { Text(provider.name) }
                        }
                    }
                } label: {
                    Label("Switch provider", systemImage: "rectangle.2.swap")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(IPTVPalette.surface, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 12)
    }

    private var emptyProviderState: some View {
        VStack(spacing: 16) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 46)).foregroundStyle(IPTVPalette.highlight)
            Text("Add an IPTV provider").font(.title2.bold())
            Text("Import an M3U playlist or connect an Xtream Codes provider to browse live channels.")
                .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary).multilineTextAlignment(.center)
            Button("Add Provider") { showAddProvider = true }
                .buttonStyle(.borderedProminent).tint(IPTVPalette.accent).foregroundStyle(IPTVPalette.textPrimary)
        }
        .padding(28).frame(maxWidth: .infinity)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 20)
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(IPTVPalette.highlight)
            TextField("Search channels", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
            }
        }
        .padding(15).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 20)
    }

    @ViewBuilder private var searchResults: some View {
        if results.isEmpty {
            EmptyState(title: "No channels found", message: "Try a channel or category name.", icon: "magnifyingglass")
                .padding(.horizontal, 20)
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Results").font(.title2.bold()).padding(.horizontal, 20)
                ForEach(results) { result in
                    NavigationLink {
                        IPTVChannelDetailView(service: service, channel: result.channel,
                                              channelList: service.visibleChannels)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            IPTVChannelListRow(service: service, channel: result.channel)
                            if result.categoryMatch {
                                Text("Category match · \(result.channel.category)")
                                    .font(.caption2.weight(.semibold)).foregroundStyle(IPTVPalette.highlight)
                            }
                        }
                    }
                    .buttonStyle(.plain).padding(.horizontal, 20)
                    .onAppear {
                        if result.id == results.last?.id, results.count == resultLimit, resultLimit < 400 {
                            resultLimit = min(400, resultLimit + 80)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func channelRow(title: String, icon: String, channels: [IPTVChannel]) -> some View {
        if !channels.isEmpty {
            VStack(alignment: .leading, spacing: 13) {
                Label(title, systemImage: icon).font(.title2.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(channels) { channel in
                            NavigationLink {
                                IPTVChannelDetailView(service: service, channel: channel,
                                                      channelList: service.visibleChannels)
                            } label: { IPTVChannelCard(service: service, channel: channel) }
                                .buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 20)
                }
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Categories").font(.title2.bold()).padding(.horizontal, 20)
            LazyVStack(spacing: 10) {
                ForEach(service.categories) { category in
                    NavigationLink {
                        IPTVCategoryView(service: service, category: category)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "rectangle.stack.fill")
                                .foregroundStyle(IPTVPalette.highlight)
                                .frame(width: 42, height: 42)
                                .background(IPTVPalette.highlight.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(category.name).font(.headline).foregroundStyle(IPTVPalette.textPrimary)
                                Text("\(category.channelCount) channels").font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(IPTVPalette.textSecondary)
                        }
                        .padding(14).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 17))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20)
        }
    }
}

private struct IPTVSetupProgressView: View {
    let progress: IPTVImportProgress
    let explore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connected to \(progress.providerName)").font(.headline)
                    Text(progress.canExplore ? "Your channels are ready while the rest continues loading." : "Preparing your IPTV library…")
                        .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                }
                Spacer()
                if progress.canExplore {
                    Button("Explore now", action: explore)
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderedProminent).tint(IPTVPalette.accent)
                        .foregroundStyle(IPTVPalette.textPrimary)
                }
            }
            stage("TV Channels", state: progress.channels, count: progress.channelCount, message: progress.channelsMessage)
            stage("Movies", state: progress.movies, count: progress.movieCount, message: progress.moviesMessage)
            stage("Series", state: progress.series, count: progress.seriesCount, message: progress.seriesMessage)
            stage("Program Guide", state: progress.guide, count: progress.guideCount, message: progress.guideMessage)
        }
        .padding(18)
        .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 20)
    }

    @ViewBuilder private func stage(_ title: String, state: IPTVStageState, count: Int?, message: String?) -> some View {
        HStack(spacing: 10) {
            Group {
                switch state {
                case .waiting: Image(systemName: "clock").foregroundStyle(IPTVPalette.textSecondary)
                case .loading: ProgressView().controlSize(.small)
                case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
                case .unavailable: Image(systemName: "minus.circle.fill").foregroundStyle(IPTVPalette.textSecondary)
                }
            }.frame(width: 20)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            if let count {
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
            } else if state == .loading || state == .waiting {
                Text(state == .waiting ? "Waiting" : "Loading")
                    .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
            } else if let message {
                Text(message).font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
            }
        }
    }
}

private struct IPTVCategoryView: View {
    let service: IPTVService
    let category: IPTVCategory
    private var channels: [IPTVChannel] { service.channels(in: category.name) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(channels) { channel in
                    NavigationLink {
                        IPTVChannelDetailView(service: service, channel: channel, channelList: channels)
                    } label: { IPTVChannelListRow(service: service, channel: channel) }
                        .buttonStyle(.plain)
                }
            }.padding(20)
        }
        .background(IPTVPalette.background).navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct IPTVChannelCard: View {
    let service: IPTVService
    let channel: IPTVChannel
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            IPTVChannelLogo(channel: channel).frame(width: 150, height: 92)
            Text(channel.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(service.currentProgram(for: channel)?.title ?? channel.category)
                .font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
        }.frame(width: 150, alignment: .leading)
    }
}

private struct IPTVChannelListRow: View {
    let service: IPTVService
    let channel: IPTVChannel
    var body: some View {
        HStack(spacing: 13) {
            IPTVChannelLogo(channel: channel).frame(width: 76, height: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(channel.name).font(.headline).foregroundStyle(IPTVPalette.textPrimary).lineLimit(1)
                Text(service.currentProgram(for: channel)?.title ?? "Guide unavailable")
                    .font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(1)
            }
            Spacer()
            if service.isFavorite(channel) { Image(systemName: "star.fill").foregroundStyle(IPTVPalette.highlight) }
            Image(systemName: "play.fill").font(.caption).foregroundStyle(IPTVPalette.highlight)
        }
        .padding(12).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 15))
    }
}

private struct IPTVChannelLogo: View {
    let channel: IPTVChannel
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13).fill(IPTVPalette.surface)
            Image(systemName: "tv.fill").font(.title2).foregroundStyle(IPTVPalette.highlight)
        }.clipShape(RoundedRectangle(cornerRadius: 13))
    }
}

struct IPTVChannelDetailView: View {
    let service: IPTVService
    let channel: IPTVChannel
    let channelList: [IPTVChannel]
    @Environment(PlaybackCoordinator.self) private var playback
    @State private var now = Date.now
    @State private var controlsVisible = true
    @State private var controlsTask: Task<Void, Never>?

    private var activeChannel: IPTVChannel {
        playback.currentLiveChannel ?? channel
    }
    private var schedule: [EPGProgram] { service.programs(for: activeChannel) }
    private var current: EPGProgram? { schedule.first { $0.isCurrent(at: now) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                livePlayer
                channelHeader
                scheduleSection
            }
        }
        .background(IPTVPalette.background).scrollIndicators(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: channel.id) {
            play(channel)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
        .onDisappear {
            controlsTask?.cancel()
            if playback.presentation == .inline { playback.minimize() }
        }
    }

    private var livePlayer: some View {
        ZStack {
            Color.black
            if playback.isCurrent(itemID: activeChannel.id), let session = playback.session,
               playback.mountsVideo(.inline) {
                session.engine?.surface
            } else {
                IPTVChannelLogo(channel: activeChannel).padding(70)
            }
            if let session = playback.session, playback.mountsVideo(.inline), session.showSpinner {
                ProgressView().tint(.white)
            }
            if let session = playback.session, playback.mountsVideo(.inline), session.showVideoRecovery {
                VStack(spacing: 10) {
                    Text("Video isn’t available. Audio is still playing.")
                        .font(.caption).multilineTextAlignment(.center)
                    Button("Retry") { Task { await session.retry() } }.buttonStyle(.borderedProminent)
                }.padding(20)
            }
            if let error = playback.session?.errorMessage {
                VStack(spacing: 12) {
                    Text(error).font(.caption).multilineTextAlignment(.center)
                    Button("Retry") { play(activeChannel) }.buttonStyle(.borderedProminent)
                }.padding(24)
            }
            if controlsVisible {
                VStack {
                    Spacer()
                    ZStack {
                        Button { playback.session?.togglePlayPause(); showControls() } label: {
                            Image(systemName: playback.session?.isPlaying == true ? "pause.fill" : "play.fill")
                                .font(.title2).frame(width: 54, height: 54).background(.white, in: Circle()).foregroundStyle(.black)
                        }
                        .accessibilityLabel(playback.session?.isPlaying == true ? "Pause" : "Play")

                        HStack {
                            if playback.liveChannels.count > 1 {
                                Button { playback.previousLiveChannel(); markActiveWatchedSoon(); showControls() } label: {
                                    Image(systemName: "backward.end.fill")
                                }.accessibilityLabel("Previous channel")
                                Button { playback.nextLiveChannel(); markActiveWatchedSoon(); showControls() } label: {
                                    Image(systemName: "forward.end.fill")
                                }.accessibilityLabel("Next channel")
                            }
                            Spacer()
                            Button { playback.expand() } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                            }.accessibilityLabel("Open fullscreen")
                        }
                    }
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.62))
                }
                .transition(.opacity)
            }
            Button { playback.close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(IPTVPalette.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.62), in: Circle())
                    .overlay(Circle().stroke(IPTVPalette.textSecondary.opacity(0.18), lineWidth: 1))
            }
            .accessibilityLabel("Close player")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(12)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { showControls() }
        .onChange(of: playback.session?.isPlaying) { _, _ in showControls() }
        .onAppear { showControls() }
    }

    private var channelHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 13) {
                IPTVChannelLogo(channel: activeChannel).frame(width: 64, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(activeChannel.name).font(.title2.bold())
                    Text(activeChannel.category).font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                }
                Spacer()
                Button { service.toggleFavorite(activeChannel) } label: {
                    Image(systemName: service.isFavorite(activeChannel) ? "star.fill" : "star")
                        .font(.title3).foregroundStyle(service.isFavorite(activeChannel) ? IPTVPalette.highlight : IPTVPalette.textPrimary)
                        .frame(width: 44, height: 44).background(IPTVPalette.surface, in: Circle())
                }.accessibilityLabel("Favorite channel")
            }
            HStack(spacing: 8) {
                Text("LIVE").font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.red, in: Capsule())
                Text(current?.title ?? "Live programming").font(.headline).lineLimit(2)
            }
            if let current {
                ProgressView(value: progress(current)).tint(IPTVPalette.highlight)
                HStack {
                    Text(time(current.startDate))
                    Spacer()
                    Text(time(current.endDate))
                }.font(.caption2.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
                if let synopsis = current.synopsis {
                    Text(synopsis).font(.subheadline).foregroundStyle(IPTVPalette.textSecondary).lineLimit(4)
                }
            } else {
                Text("Program information is unavailable for this channel.")
                    .font(.subheadline).foregroundStyle(IPTVPalette.textSecondary)
            }
        }.padding(20)
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Schedule").font(.title2.bold())
                Spacer()
                Button { Task { await service.refreshSelectedGuide() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").font(.caption.weight(.semibold))
                }.disabled(service.isLoading)
            }
            if schedule.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.exclamationmark").font(.title)
                    Text("No guide data available").font(.headline)
                    Text("You can still watch this channel live. Add or refresh an XMLTV guide from provider settings.")
                        .font(.caption).foregroundStyle(IPTVPalette.textSecondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(30)
                    .background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 18))
            } else {
                scheduleGroup("Today", items: schedule.filter { Calendar.current.isDateInToday($0.startDate) })
                scheduleGroup("Upcoming", items: schedule.filter { !Calendar.current.isDateInToday($0.startDate) && $0.endDate > now })
            }
        }.padding(.horizontal, 20).padding(.bottom, 32)
    }

    @ViewBuilder private func scheduleGroup(_ title: String, items: [EPGProgram]) -> some View {
        if !items.isEmpty {
            Text(title.uppercased()).font(.caption.bold()).tracking(1.3).foregroundStyle(IPTVPalette.highlight)
                .padding(.top, 8)
            ForEach(items) { program in
                Button {
                    if program.isCurrent(at: now) { play(activeChannel) }
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(time(program.startDate)).font(.subheadline.monospacedDigit().weight(.semibold))
                            Text(time(program.endDate)).font(.caption.monospacedDigit()).foregroundStyle(IPTVPalette.textSecondary)
                        }.frame(width: 66, alignment: .leading)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(program.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                if program.isCurrent(at: now) {
                                    Text("LIVE").font(.caption2.bold()).foregroundStyle(.red)
                                }
                            }
                            if let synopsis = program.synopsis {
                                Text(synopsis).font(.caption).foregroundStyle(IPTVPalette.textSecondary).lineLimit(2)
                            } else if program.startDate > now {
                                Text("Starts \(program.startDate.formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if program.isCurrent(at: now) {
                            Image(systemName: "play.circle.fill").foregroundStyle(IPTVPalette.highlight)
                        }
                    }.padding(13).background(IPTVPalette.surface, in: RoundedRectangle(cornerRadius: 15))
                }.buttonStyle(.plain)
            }
        }
    }

    private func play(_ value: IPTVChannel) {
        service.markWatched(value)
        playback.startLive(channel: value, channels: channelList, inline: true)
        showControls()
    }

    private func showControls() {
        controlsTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { controlsVisible = true }
        controlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.22)) { controlsVisible = false }
        }
    }

    private func markActiveWatchedSoon() {
        Task { @MainActor in
            await Task.yield()
            if let channel = playback.currentLiveChannel { service.markWatched(channel) }
        }
    }

    private func progress(_ program: EPGProgram) -> Double {
        let length = program.endDate.timeIntervalSince(program.startDate)
        guard length > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(program.startDate) / length))
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

private struct IPTVProviderManagerView: View {
    @Bindable var service: IPTVService
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var removal = IPTVProviderRemovalState()

    var body: some View {
        NavigationStack {
            List {
                if service.providers.isEmpty {
                    ContentUnavailableView("No IPTV Providers", systemImage: "antenna.radiowaves.left.and.right",
                                           description: Text("Add an M3U or Xtream Codes provider."))
                }
                ForEach(service.providers) { provider in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            service.selectProvider(id: provider.id)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(provider.name).font(.headline)
                                    Text("\(provider.kind.rawValue) · \(provider.channelCount) channels")
                                        .font(.caption).foregroundStyle(IPTVPalette.textSecondary)
                                    if provider.catalogTruncated == true {
                                        Text("Channel limit reached: only the first \(IPTVCatalogLimits.maximumChannels.formatted()) channels were imported.")
                                            .font(.caption2).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                if service.isLoading && provider.id == service.selectedProviderID { ProgressView() }
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold)).foregroundStyle(IPTVPalette.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        HStack {
                            Button("Use") { service.selectProvider(id: provider.id) }
                                .disabled(service.selectedProviderID == provider.id)
                                .buttonStyle(.borderless)
                            Button { Task { try? await service.refresh(providerID: provider.id) } } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless)
                            .tint(KyroTheme.highlight)
                            Button(role: .destructive) { removal.request(provider) } label: {
                                Label("Remove", systemImage: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .font(.caption.weight(.semibold))
                    }.padding(.vertical, 5)
                }
                if let error = service.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("IPTV Providers")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button { showAdd = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $showAdd) { AddIPTVProviderView(service: service) }
            .confirmationDialog("Remove \(removal.provider?.name ?? "provider")?", isPresented: Binding(
                get: { removal.provider != nil },
                set: { if !$0 { removal.cancel() } }
            ), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let id = removal.confirm() { service.removeProvider(id: id) }
                }
                Button("Cancel", role: .cancel) { removal.cancel() }
            } message: {
                Text("This removes the saved provider and its downloaded IPTV data from this iPhone.")
            }
        }
    }
}

private struct AddIPTVProviderView: View {
    let service: IPTVService
    @Environment(\.dismiss) private var dismiss
    @State private var kind: IPTVProviderKind = .m3uURL
    @State private var name = ""
    @State private var sourceURL = ""
    @State private var epgURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Provider Type", selection: $kind) {
                    ForEach(IPTVProviderKind.allCases) { Text($0.rawValue).tag($0) }
                }
                Section("Provider") {
                    TextField("Name", text: $name)
                    if kind == .m3uURL {
                        TextField("M3U playlist URL", text: $sourceURL)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("XMLTV guide URL (optional)", text: $epgURL)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else if kind == .xtream {
                        TextField("Server URL", text: $sourceURL)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password", text: $password)
                    } else {
                        Button(isSaving ? "Importing…" : "Choose M3U File") { showImporter = true }
                            .disabled(isSaving)
                    }
                }
                if let errorMessage { Section { Text(errorMessage).foregroundStyle(.red) } }
            }
            .navigationTitle("Add Provider")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if kind != .m3uFile {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isSaving ? "Adding…" : "Add") { Task { await saveRemote() } }
                            .disabled(isSaving || sourceURL.isEmpty || (kind == .xtream && (username.isEmpty || password.isEmpty)))
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .data]) { result in
                Task { await importFile(result) }
            }
        }
    }

    @MainActor private func saveRemote() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if kind == .m3uURL {
                try await service.addM3UURL(name: name, playlistURL: sourceURL, epgURL: epgURL)
            } else {
                try await service.addXtream(name: name, serverURL: sourceURL, username: username, password: password)
            }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    @MainActor private func importFile(_ result: Result<URL, Error>) async {
        isSaving = true
        defer { isSaving = false }
        do {
            let url = try result.get()
            // The security scope stays open until the (off-main) parse finishes with the mapped data.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= IPTVCatalogLimits.maximumPlaylistBytes else { throw IPTVError.sourceTooLarge }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            try await service.addM3UFile(name: name.nonempty ?? url.deletingPathExtension().lastPathComponent, data: data)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

private extension String {
    var nonempty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
