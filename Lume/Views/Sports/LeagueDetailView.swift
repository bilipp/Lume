//
//  LeagueDetailView.swift
//  Lume
//
//  The full-screen league detail, pushed onto `DeepLinkRouter.sportsPath` from a
//  standings table's league tap or the game-detail sheet. The whole screen is
//  washed with the league's colour — falling back to the leading team's colour,
//  since a league itself carries none — over which a Yesterday | Today | Upcoming
//  segmented control walks that league's fixtures (reusing `FixtureCard`) and an
//  embedded `StandingsTable` shows the table. For Formula 1 the fixtures become a
//  race-weekend session list and the table splits into driver and constructor
//  standings.
//
//  Channel resolution, playback routing and the game-detail / channel-picker
//  sheets mirror `SportsHubView`: one off-main resolve per visible fixture set,
//  playback through the existing `PlayableMedia` lookup, sheets dismissed before
//  a player is presented.
//

import SwiftData
import SwiftUI

struct LeagueDetailView: View {
    let league: SportsLeague
    var provider: any SportsDataProvider = SportsProviderRouter.shared

    @Environment(\.modelContext) private var modelContext
    @Environment(\.contentRestriction) private var restriction
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #endif

    @State private var store = SportsStore.shared
    @State private var follows = SportsFollowService.shared
    @State private var epg = EPGSyncService.shared

    @State private var segment: SportsHubSegment = .today
    @State private var resolved: [String: [ResolvedChannel]] = [:]
    @State private var fetchedFixtures: [SportsFixture] = []
    @State private var fetchedStandings: [SportsStandingRow] = []
    @State private var isLoading = false
    @State private var selectedFixture: SportsFixture?
    @State private var pickerFixture: SportsFixture?
    /// Unused on macOS (playback opens a window), but declared on every platform
    /// so the shared `leagueDetailPlayer(media:)` chrome has a binding to take.
    @State private var playingMedia: PlayableMedia?
    /// Playback queued behind a dismissing sheet; see `present(_:afterSheet:)`.
    @State private var pendingMedia: PlayableMedia?
    /// The sheet to reopen when the player closes; see `reopenGame`.
    @State private var watchReturn: SportsWatchReturn?
    /// The channel the open game sheet marks as just watched.
    @State private var lastWatchedChannelID: String?

    private var isF1: Bool {
        league.sport == "racing"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                rangePicker
                fixturesSection
                standingsSection
            }
            .padding()
        }
        .background(background.ignoresSafeArea())
        .navigationTitle(Text(verbatim: league.name))
        .task(id: SportsEntitlement.allowsRequests) { await load() }
        .task(id: resolveKey) { await runResolve() }
        .onAppear { SportsSyncService.shared.beginLivePolling() }
        .onDisappear { SportsSyncService.shared.endLivePolling() }
        .sheet(item: $selectedFixture, onDismiss: presentPendingMedia) { fixture in
            GameDetailSheet(openedFixture: fixture, resolved: resolved[fixture.id] ?? [], onWatch: watch, lastWatchedChannelID: lastWatchedChannelID)
        }
        .sheet(item: $pickerFixture, onDismiss: presentPendingMedia) { fixture in
            ChannelPickerSheet(fixture: fixture, resolved: resolved[fixture.id] ?? [], onWatch: watch, lastWatchedChannelID: lastWatchedChannelID)
        }
        .leagueDetailPlayer(media: $playingMedia, onDismiss: reopenGame)
    }

    // MARK: - Range picker

    private var rangePicker: some View {
        Picker("Range", selection: $segment) {
            ForEach(SportsHubSegment.allCases) { segment in
                Text(segment.title).tag(segment)
            }
        }
        .hubSegmentedPickerStyle()
    }

    // MARK: - Fixtures

    @ViewBuilder
    private var fixturesSection: some View {
        let fixtures = visibleFixtures
        if isLoading, fixtures.isEmpty {
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else if fixtures.isEmpty {
            SportsNoGamesView()
        } else if isF1 {
            ForEach(fixtures) { weekendCard($0) }
        } else if segment == .upcoming {
            ForEach(SportsFixtureGroup.byDay(fixtures)) { group in
                dayGroup(group)
            }
        } else {
            ForEach(fixtures) { fixtureCard($0) }
        }
    }

    /// `showsDate` is off under a day header, where the card's date would only
    /// repeat it; the Results list keeps it, since it mixes days without one.
    private func fixtureCard(_ fixture: SportsFixture, showsDate: Bool = true) -> some View {
        FixtureCard(
            fixture: fixture,
            resolved: resolved[fixture.id] ?? [],
            isFollowed: { follows.isFollowing($0.id) },
            showsLeagueMark: false,
            showsDate: showsDate,
            onOpenDetail: { selectedFixture = fixture },
            onWatch: watch,
            onFollowToggle: toggleFollow,
            onPickChannel: { pickerFixture = fixture }
        )
    }

    private func dayGroup(_ group: SportsFixtureGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: group.title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Divider().offset(y: 6) }
                .padding(.bottom, 6)
            ForEach(group.fixtures) { fixtureCard($0, showsDate: false) }
        }
    }

    /// A race weekend: the round's name and venue, then each session's time (or
    /// the single start for series without session data).
    private func weekendCard(_ fixture: SportsFixture) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: fixture.eventTitle)
                .font(.headline)
            if let subtitle = fixture.eventSubtitle {
                Text(verbatim: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if fixture.sessions.isEmpty {
                sessionRow(name: fixture.leagueAbbreviation, date: fixture.startDate)
            } else {
                ForEach(Array(fixture.sessions.enumerated()), id: \.offset) { _, session in
                    sessionRow(name: String(localized: session.kind.displayName), date: session.date)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffectCompat(.regular, in: RoundedRectangle(cornerRadius: 16))
    }

    private func sessionRow(name: String, date: Date) -> some View {
        HStack {
            Text(verbatim: name)
                .font(.subheadline.weight(.medium))
            Spacer()
            Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Standings

    @ViewBuilder
    private var standingsSection: some View {
        let rows = teamStandings
        if !rows.isEmpty {
            card("Standings") {
                GroupedStandingsTable(rows: rows, sport: league.sport, followedTeamIds: follows.followedKeys)
            }
        }
    }

    private func card(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity)
        .glassEffectCompat(.regular, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Derived data

    private var snapshotFixtures: [SportsFixture] {
        let cached = store.snapshot(for: league.id)?.fixtures ?? []
        return prefersFetched(over: cached, fetchedFixtures) ? fetchedFixtures : cached
    }

    private var teamStandings: [SportsStandingRow] {
        let cached = store.snapshot(for: league.id)?.standings ?? []
        return prefersFetched(over: cached, fetchedStandings) ? fetchedStandings : cached
    }

    private func prefersFetched<Row>(over cached: [Row], _ fetched: [Row]) -> Bool {
        !fetched.isEmpty && (cached.isEmpty || !isRefreshed)
    }

    /// Only followed leagues are refreshed; any other league's cached snapshot
    /// stays as old as it is.
    private var isRefreshed: Bool {
        SportsSyncService.shared.leaguesToRefresh().contains(league.id)
    }

    private var visibleFixtures: [SportsFixture] {
        let range = SportsHubView.dateRange(for: segment, now: Date())
        return snapshotFixtures
            .filter { range.contains($0.startDate) }
            .sorted(by: SportsFixture.displayOrder)
    }

    // MARK: - Background wash

    private var background: some View {
        LinearGradient(
            colors: [tintColor.opacity(0.28), tintColor.opacity(0.05), .clear],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var tintColor: Color {
        if let hex = leaderTeamColorHex, let usable = TeamPalette.usableTint(fromHex: hex) {
            return usable
        }
        return TeamPalette.neutral.primary
    }

    private var leaderTeamColorHex: String? {
        let rows = teamStandings
        guard let leader = rows.first(where: { $0.kind == .team }) ?? rows.first else { return nil }
        let teamId = leader.teamId ?? leader.id
        return store.team(by: teamId)?.colorHex
    }

    // MARK: - Loading

    private func load() async {
        store.loadCached(leagueIds: [league.id])
        guard SportsEntitlement.allowsRequests else { return }
        let snapshot = store.snapshot(for: league.id)
        let isCurrent = isRefreshed || SportsSyncService.isFresh(snapshot, now: Date())
        let needsFixtures = (!isCurrent || snapshot?.fixtures.isEmpty ?? true) && fetchedFixtures.isEmpty
        let needsStandings = (!isCurrent || snapshot?.standings.isEmpty ?? true) && fetchedStandings.isEmpty
        guard needsFixtures || needsStandings else { return }

        if needsFixtures { isLoading = true }
        defer { isLoading = false }

        if needsFixtures {
            var byID: [String: SportsFixture] = [:]
            for month in monthsToFetch() {
                let fetched = await (try? provider.fixtures(league: league, month: month)) ?? []
                for fixture in fetched {
                    byID[fixture.id] = fixture
                }
            }
            guard !Task.isCancelled else { return }
            fetchedFixtures = byID.values.sorted(by: SportsFixture.displayOrder)
        }
        if needsStandings {
            let rows = await (try? provider.standings(league: league)) ?? []
            guard !Task.isCancelled else { return }
            fetchedStandings = rows
        }
    }

    /// Previous, current and next month, so both the Yesterday window near a
    /// month start and the seven-day Upcoming window near a month end are covered.
    private func monthsToFetch(now: Date = Date(), calendar: Calendar = .current) -> [DateComponents] {
        var months: [DateComponents] = []
        for offset in -1 ... 1 {
            if let date = calendar.date(byAdding: .month, value: offset, to: now) {
                months.append(calendar.dateComponents([.year, .month], from: date))
            }
        }
        return months
    }

    // MARK: - Resolve

    private var resolveKey: String {
        visibleFixtures.map(\.id).joined(separator: ",") + "|" + String(epg.isSyncing)
    }

    private func runResolve() async {
        let fixtures = visibleFixtures
        guard !fixtures.isEmpty else {
            resolved = [:]
            return
        }
        // The next day and a half first, so the top of a long list isn't
        // waiting on the guide for the rest of the week; the full pass then only
        // computes what the cache doesn't already hold.
        if let soon = SportsChannelResolver.nearTermSubset(of: fixtures, now: Date()) {
            let first = await SportsChannelResolver.resolve(
                container: modelContext.container, fixtures: soon, now: Date(), restriction: restriction
            )
            guard !Task.isCancelled else { return }
            resolved = first
        }
        let result = await SportsChannelResolver.resolve(
            container: modelContext.container,
            fixtures: fixtures,
            now: Date(),
            restriction: restriction
        )
        // A resolve superseded by a newer `.task(id:)` pass must not overwrite it.
        guard !Task.isCancelled else { return }
        resolved = result
    }

    // MARK: - Actions

    private func toggleFollow(_ team: SportsTeam) {
        follows.toggle(team.id, kind: .team)
    }

    private func watch(_ channel: ResolvedChannel) {
        guard let media = SportsPlayback.media(for: channel, in: modelContext) else { return }

        let hadSheet = selectedFixture != nil || pickerFixture != nil
        #if os(macOS)
            // The player opens in a window of its own, so the card stays up
            // behind it, marking the channel playing.
            if hadSheet { lastWatchedChannelID = channel.id }
        #else
            watchReturn = SportsWatchReturn(channel: channel, detail: selectedFixture, picker: pickerFixture)
            selectedFixture = nil
            pickerFixture = nil
        #endif
        present(media, afterSheet: hadSheet)
    }

    /// A sheet's dismissal is not done when its binding drops to `nil`, and a
    /// `fullScreenCover` presented while it is still animating out is torn down
    /// and re-presented by UIKit once the sheet has gone — two player instances,
    /// two stream opens, and the second one trips the provider's connection cap
    /// (LumeEngine fails, KSPlayer gets HTTP 429). So when a sheet was open the
    /// media waits here and the sheet's `onDismiss` presents it.
    private func present(_ media: PlayableMedia, afterSheet: Bool) {
        #if os(macOS)
            MacPlayerWindowRouter.shared.play(media, using: openWindow)
        #elseif os(iOS) || os(visionOS)
            if afterSheet {
                pendingMedia = media
            } else {
                playingMedia = media
            }
        #endif
    }

    private func presentPendingMedia() {
        lastWatchedChannelID = nil
        #if os(iOS) || os(visionOS)
            guard let media = pendingMedia else { return }
            pendingMedia = nil
            playingMedia = media
        #endif
    }

    /// Closing the player lands back on the sheet it was started from, with
    /// the channel just watched marked, so the next source is one tap away.
    /// Presented from the player cover's `onDismiss` for the same reason the
    /// player is presented from the sheet's.
    private func reopenGame() {
        #if os(iOS) || os(visionOS)
            guard let watchReturn else { return }
            self.watchReturn = nil
            let fixture = watchReturn.currentFixture(in: SportsStore.shared)
            lastWatchedChannelID = watchReturn.channelToMark(among: resolved[fixture.id] ?? [])
            switch watchReturn.card {
            case .detail: selectedFixture = fixture
            case .picker: pickerFixture = fixture
            }
        #endif
    }
}

// MARK: - F1 standings

private extension View {
    /// The full-screen player cover, iOS/visionOS only, kept in one `#if` so
    /// SwiftFormat cannot reindent an adjacent conditional in the modifier chain.
    @ViewBuilder
    func leagueDetailPlayer(media: Binding<PlayableMedia?>, onDismiss: @escaping () -> Void) -> some View {
        #if os(iOS) || os(visionOS)
            fullScreenCover(item: media, onDismiss: onDismiss) { media in
                FullScreenPlayerView(media: media)
            }
        #else
            self
        #endif
    }
}
