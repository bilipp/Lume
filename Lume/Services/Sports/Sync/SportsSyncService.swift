//
//  SportsSyncService.swift
//  Lume
//
//  Owns the Sports Hub's refresh and its live-score polling. There is no schedule:
//  sports data is a short-lived cache (`freshness`), re-fetched whenever a sports
//  surface asks for it — the Home rail or hub appearing, and, while one of them is
//  on screen, the app returning to the foreground, a follow change, Lume Pro
//  resolving and every tick of the live loop. With no surface on screen, or
//  without Lume Pro, nothing is requested.
//
//  Two refresh shapes:
//  - the full refresh (`refreshIfStale`): whole months (plus teams once a
//    week, and standings when a game ended or they are an hour old)
//    for every followed league whose snapshot is older than `freshness`;
//  - the live poll (`beginLivePolling`): every 60 s while a sports surface is
//    visible, the full refresh for any league gone stale plus the days of every
//    live or overdue fixture whose score that refresh does not bring. Darts is
//    results-only (`SportsSource.reportsLiveScores`): its leagues get the full
//    refresh alone, never a day or per-match request.
//
//  A refresh hits ESPN, the EuroLeague API or the PDC's, whichever `SportsProviderRouter`
//  picks for the league, never the IPTV provider's host, so the one-connection
//  account cap that gates `EPGSyncService` does not apply here. The
//  fetching runs on a utility Task; only the finished, `Sendable` snapshots cross
//  back to `SportsStore` on the main actor. A failure leaves the previous snapshot
//  in place and flags `SportsStore.refreshError` rather than blanking the hub; the
//  league stays stale, so the next surface to appear tries again.
//

import Foundation
import Observation
import OSLog
#if os(iOS)
    import UIKit
#endif

// MARK: - Sync service

@Observable
final class SportsSyncService {
    static let shared = SportsSyncService()

    private(set) var isSyncing = false

    private var provider: (any SportsDataProvider)?
    private var followSource: any SportsFollowSource
    private var isEntitled: () -> Bool = { true }
    let store: SportsStore
    private let crestTints: SportsCrestTintCache
    private let defaults: UserDefaults
    private var pass: (task: Task<Void, Never>, leagueIds: Set<String>)?
    /// When each league was last sent a full refresh, successful or not, and how
    /// often in a row it had no fixtures to give. ESPN answers a failure and an
    /// off-season league alike with nothing, and either leaves the league stale —
    /// this keeps it from being re-asked on every appearance of a surface (a tvOS
    /// Home rail appears on every scroll past it).
    private var attempts: [String: SportsBackoff] = [:]
    private var standingsSchedule = SportsStandingsSchedule()
    /// The followed players each `listsFollowedPlayers` league was last asked
    /// for. Its feed changes with them, so a different set makes it stale.
    private var playerFeeds: [String: Set<String>] = [:]

    /// Whether the app is foregrounded, updated from the scene-phase hook. Live
    /// polling pauses while the app is not active; coming back to the foreground
    /// with a sports surface on screen refreshes whatever went stale, so hours in
    /// the background never leave a game "live" on the rail.
    var isForeground = true {
        didSet {
            if isForeground, !oldValue { refreshIfVisible() }
        }
    }

    private var liveTask: Task<Void, Never>?
    private var liveClients = 0

    /// `@AppStorage` key for the Sports tab toggle.
    static let tabEnabledKey = "sports.tabEnabled"
    /// `@AppStorage` key for spoiler-free fixture cards: no score, no winner
    /// emphasis. The game detail still shows the score once opened.
    static let hideScoresKey = "sports.hideScores"
    /// Default for the Sports tab toggle: on everywhere except iPhone, where iOS
    /// fits four regular tabs plus the Search pill — a fifth would push both
    /// Sports and Search into "More". There the Home rail's "See All" opens the
    /// hub and the tab can be enabled in Settings › Sports.
    static var tabEnabledDefault: Bool {
        #if os(iOS)
            UIDevice.current.userInterfaceIdiom != .phone
        #else
            true
        #endif
    }

    private static let lastRefreshKey = "lume.sportsLastRefresh"

    /// Teams (crests, colours) change rarely; reuse the cached roster for a week.
    private static let teamCacheLifetime: TimeInterval = 7 * 24 * 60 * 60
    /// How long a league's full refresh counts as current. Kickoff times move and
    /// fixtures get added through the day, and a refresh is a handful of small
    /// ESPN requests per league, so this is kept short: any surface appearing
    /// after it re-fetches.
    static let freshness: TimeInterval = 5 * 60
    /// How often live scores re-poll while a sports surface is visible.
    static let livePollInterval: TimeInterval = 60
    /// How soon a league whose last full refresh came back empty is asked again.
    nonisolated static let retryInterval: TimeInterval = 60
    /// The longest wait `retryInterval` doubles up to while a league with no known
    /// fixtures keeps coming back empty. A long outage looks the same, so this also
    /// bounds how late such a league recovers from one.
    nonisolated static let maxRetryInterval: TimeInterval = 15 * 60
    /// How far back a fixture still called "scheduled" or "live" past its kickoff
    /// keeps the poll going. Beyond this the month refresh owns it; the bound
    /// keeps a fixture the provider dropped from polling forever.
    nonisolated static let overdueLookback: TimeInterval = 3 * 24 * 60 * 60
    /// How many leagues refresh at once — the sports sources, not the capped provider host.
    private static let maxConcurrentLeagueRefreshes = 4

    init(
        store: SportsStore = .shared,
        followSource: any SportsFollowSource = EmptySportsFollowSource(),
        defaults: UserDefaults = .standard,
        crestTints: SportsCrestTintCache = .shared
    ) {
        self.store = store
        self.followSource = followSource
        self.defaults = defaults
        self.crestTints = crestTints
    }

    /// Wires the data source and the follow service. Warms the store from disk
    /// so the hub renders before the first network refresh. `isEntitled` gates
    /// every request; reading observable state in it lets a surface already on
    /// screen fill as soon as the entitlement arrives.
    func configure(
        provider: any SportsDataProvider = SportsProviderRouter.shared,
        followSource: (any SportsFollowSource)? = nil,
        isEntitled: @escaping () -> Bool = { true }
    ) {
        self.provider = provider
        self.isEntitled = isEntitled
        if let followSource { self.followSource = followSource }
        store.loadCached(leagueIds: leaguesToRefresh())
        observeEntitlement()
    }

    /// `withObservationTracking` fires once, so the change handler re-arms it.
    private func observeEntitlement() {
        withObservationTracking {
            _ = isEntitled()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshIfVisible()
                self?.observeEntitlement()
            }
        }
    }

    // MARK: - Triggers

    /// Manual pull (a "Refresh" affordance): refreshes every followed league now,
    /// fresh or not.
    func syncNow() {
        Task { await refreshAll() }
    }

    /// Surface-appear trigger: refreshes every followed league whose snapshot is
    /// missing or older than `freshness`. Cheap to call as often as a view likes —
    /// with everything fresh it sends nothing.
    func refreshIfStale() {
        Task { await refreshStale() }
    }

    /// Foreground / follow-change / entitlement trigger: `refreshIfStale()`, but
    /// only while a sports surface is on screen. A Home row still without fixtures
    /// is not one; `HomeView.warmSports` asks for it.
    func refreshIfVisible() {
        guard liveClients > 0, isForeground else { return }
        refreshIfStale()
    }

    /// One full refresh over the followed leagues. Awaitable so callers (and tests)
    /// can sequence work after it; `syncNow()` wraps it in a fire-and-forget Task.
    func refreshAll() async {
        guard isEntitled() else { return }
        let ids = leaguesToRefresh().filter { SportsCatalog.league(id: $0) != nil }
        for id in ids {
            standingsSchedule.reset(id)
        }
        await refresh(leagueIds: ids, now: Date())
    }

    /// One refresh over the stale followed leagues. Awaitable so tests can
    /// sequence on it (and move the clock); `refreshIfStale()` wraps it in a
    /// fire-and-forget Task.
    func refreshStale(now: Date = Date()) async {
        guard isEntitled() else { return }
        await refresh(leagueIds: staleLeagueIds(now: now), now: now)
    }

    /// Followed leagues with no snapshot, or one older than `freshness`, that were
    /// not already tried within their retry interval. Warms the store from disk first,
    /// so a snapshot that is merely not loaded yet is judged by its own age. A
    /// league the catalogue doesn't know can never be fetched, so it is never
    /// counted stale.
    private func staleLeagueIds(now: Date) -> [String] {
        let ids = leaguesToRefresh()
        store.loadCached(leagueIds: ids)
        return ids.filter { id in
            guard let league = SportsCatalog.league(id: id) else { return false }
            if league.listsFollowedPlayers, playerFeeds[id] != followedPlayers(in: id) { return true }
            guard !Self.isFresh(store.snapshot(for: id), now: now) else { return false }
            return attempts[id]?.allowsRetry(now: now) ?? true
        }
    }

    /// Whether a league's snapshot is recent enough to skip a full refresh.
    nonisolated static func isFresh(_ snapshot: SportsLeagueSnapshot?, now: Date) -> Bool {
        guard let snapshot else { return false }
        return now.timeIntervalSince(snapshot.fetchedAt) < freshness
    }

    /// Runs one full refresh of the given leagues. A refresh already in flight is
    /// joined rather than doubled; afterwards only the leagues it did not cover are
    /// fetched, and only those still stale.
    private func refresh(leagueIds: [String], now: Date) async {
        guard provider != nil else { return }
        var leagueIds = leagueIds
        var joined = false
        while let running = pass {
            joined = true
            await running.task.value
            leagueIds.removeAll { running.leagueIds.contains($0) }
            if leagueIds.isEmpty { return }
        }
        if joined {
            guard isEntitled() else { return }
            let stale = Set(staleLeagueIds(now: now))
            leagueIds.removeAll { !stale.contains($0) }
        }
        guard !leagueIds.isEmpty else { return }
        let months = Self.monthsToFetch(for: now)
        let task = Task(priority: .utility) { [weak self, leagueIds] in
            guard let self else { return }
            await performRefresh(leagueIds: leagueIds, months: months, now: now)
            // Cleared before the task ends: a caller that joined it may resume first.
            pass = nil
            isSyncing = false
        }
        pass = (task, Set(leagueIds))
        isSyncing = true
        await task.value
    }

    /// The last successful refresh timestamp, for display in Settings. `nil` until
    /// the first successful refresh.
    var lastRefresh: Date? {
        lastRefreshDate
    }

    private var lastRefreshDate: Date? {
        get {
            let stamp = defaults.double(forKey: Self.lastRefreshKey)
            return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        }
        set {
            defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Self.lastRefreshKey)
        }
    }

    // MARK: - Live scores

    /// Called by a sports surface (tab / rail / detail) as it appears. Reference
    /// counted, so overlapping surfaces keep one shared 60s loop alive.
    func beginLivePolling() {
        liveClients += 1
        startLiveLoopIfNeeded()
    }

    /// Called as a sports surface disappears; the loop stops when the last one goes.
    func endLivePolling() {
        liveClients = max(0, liveClients - 1)
        if liveClients == 0 {
            liveTask?.cancel()
            liveTask = nil
        }
    }

    private func startLiveLoopIfNeeded() {
        guard liveTask == nil, liveClients > 0 else { return }
        liveTask = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let self, liveClients > 0 else { break }
                if isForeground, !ContentIndexingService.shared.isPlaybackActive {
                    await pollTick()
                }
                try? await Task.sleep(for: .seconds(Self.livePollInterval))
            }
            self?.liveTask = nil
        }
    }

    /// One pass of the live loop: a full refresh for every league gone stale while
    /// the surface stayed open and, alongside it, for each of the rest, the days of
    /// its own live or overdue fixtures. A league being refreshed waits for that to
    /// finish, and a stale one is then polled only if its full refresh brings no
    /// live scores (`monthFixturesIncludeLiveScores(for:)`).
    /// Internal so tests can await a pass and set the clock.
    func pollTick(now: Date = Date()) async {
        guard isEntitled(), let provider else { return }
        let stale = staleLeagueIds(now: now)
        let refreshing = (pass?.leagueIds ?? []).union(stale)
        async let settledPoll = pollLiveDays(now: now, provider: provider) { !refreshing.contains($0.id) }
        await refresh(leagueIds: stale, now: now)
        await pollLiveDays(now: now, provider: provider) {
            refreshing.contains($0.id) && (!stale.contains($0.id) || !provider.monthFixturesIncludeLiveScores(for: $0))
        }
        // Scores that arrived outrank a refresh that failed after them.
        if await settledPoll { store.refreshError = false }
    }

    /// Returns whether any fixture came back.
    @discardableResult
    private func pollLiveDays(
        now: Date,
        provider: any SportsDataProvider,
        where includes: @Sendable (SportsLeague) -> Bool
    ) async -> Bool {
        let requests = leaguesToRefresh()
            .compactMap { SportsCatalog.league(id: $0) }
            .filter { $0.source.reportsLiveScores && includes($0) }
            .flatMap { league in
                Self.pollDays(
                    fixtures: store.snapshot(for: league.id)?.fixtures ?? [],
                    now: now,
                    timeZone: provider.dayTimeZone(for: league)
                ).map { (league: league, day: $0) }
            }
        return await refreshDays(requests, provider: provider)
    }

    // MARK: - Refresh

    /// Refreshes the given leagues and returns the ids that actually came back
    /// with something — the caller's evidence of which fetches succeeded, as
    /// opposed to which were merely attempted.
    @discardableResult
    private func performRefresh(leagueIds: [String], months: [DateComponents], now: Date) async -> Set<String> {
        let leagues = leagueIds.compactMap { SportsCatalog.league(id: $0) }
        for league in leagues {
            attempts[league.id, default: SportsBackoff(attemptedAt: now)].attemptedAt = now
            if league.listsFollowedPlayers { playerFeeds[league.id] = followedPlayers(in: league.id) }
        }
        let refreshed = await withTaskGroup(of: (String, Bool).self) { group in
            var iterator = leagues.makeIterator()
            for _ in 0 ..< Self.maxConcurrentLeagueRefreshes {
                guard let league = iterator.next() else { break }
                group.addTask { await (league.id, self.refreshLeague(league, months: months, now: now)) }
            }
            var succeeded: Set<String> = []
            while let (leagueId, success) = await group.next() {
                if success { succeeded.insert(leagueId) }
                if let league = iterator.next() {
                    group.addTask { await (league.id, self.refreshLeague(league, months: months, now: now)) }
                }
            }
            return succeeded
        }
        // "Scores unavailable" only when nothing followed is current: a pass over
        // one off-season league that answered empty is not an outage while the
        // other leagues refreshed a minute ago.
        if refreshed.isEmpty {
            if !leaguesToRefresh().contains(where: { Self.isFresh(store.snapshot(for: $0), now: now) }) {
                store.markRefreshFailed()
            }
        } else {
            lastRefreshDate = now
        }
        return refreshed
    }

    /// Fetches one league's months, teams (reusing the weekly roster cache) and,
    /// when due, standings, then publishes a merged snapshot. Returns whether
    /// anything fresh arrived; on a total failure it leaves the existing snapshot
    /// untouched.
    private func refreshLeague(_ league: SportsLeague, months: [DateComponents], now: Date) async -> Bool {
        guard let provider else { return false }
        let held = store.snapshot(for: league.id)
        let teamsCacheFresh = Self.teamsCacheIsFresh(held, now: now)
        let standingsDue = standingsSchedule.isDue(held, leagueId: league.id, now: now)

        async let fetchedMonths = Self.fetchFixtures(provider: provider, league: league, months: months)
        async let fetchedTeams = teamsCacheFresh ? [] : ((try? provider.teams(league: league)) ?? [])
        async let dueStandings = standingsDue ? fetchStandings(league, provider: provider, now: now) : []

        let (monthFixtures, gotFixtures) = await fetchedMonths
        let teamsResult = await fetchedTeams
        var standingsResult = await dueStandings

        noteAnswer(gotFixtures: gotFixtures, league: league, months: months, timeZone: provider.dayTimeZone(for: league))
        if !standingsDue {
            let current = store.snapshot(for: league.id)
            standingsSchedule.noteResults(monthFixtures, snapshot: current, leagueId: league.id)
            // With no fixtures, the standings tell an off-season league from an outage.
            if !gotFixtures || standingsSchedule.isDue(current, leagueId: league.id, now: now) {
                standingsResult = await fetchStandings(league, provider: provider, now: now)
            }
        }

        // An unfollowed player's matches go even when nothing new came.
        let players = league.listsFollowedPlayers ? followedPlayers(in: league.id) : nil
        let prunes = players.map { keys in
            store.snapshot(for: league.id)?.fixtures.contains { !$0.involves(anyOf: keys) } == true
        } ?? false
        guard gotFixtures || prunes || !teamsResult.isEmpty || !standingsResult.isEmpty else { return false }

        await publish(for: league.id) { snapshot in
            snapshot.fetchedAt = now
            snapshot.mergeFixtures(monthFixtures)
            if let players { snapshot.fixtures.removeAll { !$0.involves(anyOf: players) } }
            if !standingsResult.isEmpty {
                snapshot.standings = standingsResult
                snapshot.standingsFetchedAt = now
            }
            if !teamsResult.isEmpty {
                snapshot.teams = teamsResult
                snapshot.teamsFetchedAt = now
            }
        }
        return true
    }

    /// Updates the league's retry interval. An empty answer only counts towards a
    /// longer one when no fixture of those months is held: otherwise it can't be
    /// the off-season, so the request failed.
    private func noteAnswer(gotFixtures: Bool, league: SportsLeague, months: [DateComponents], timeZone: TimeZone) {
        let expectedFixtures = store.snapshot(for: league.id)?.hasFixtures(in: months, timeZone: timeZone) ?? false
        if gotFixtures || expectedFixtures {
            attempts[league.id]?.emptyAnswers = 0
        } else {
            attempts[league.id]?.emptyAnswers += 1
        }
    }

    private func fetchStandings(_ league: SportsLeague, provider: any SportsDataProvider, now: Date) async -> [SportsStandingRow] {
        standingsSchedule.willFetch(league.id)
        let rows = await (try? provider.standings(league: league)) ?? []
        standingsSchedule.didFetch(rows, leagueId: league.id, now: now)
        return rows
    }

    /// Applies `change` to the league's snapshot and stores it with every
    /// colourless team tinted from its crest. Tints already known go in at once;
    /// crests never analysed are fetched after the snapshot is on screen, then
    /// merged into whatever the store holds by then.
    ///
    /// A month refresh and a day poll can overlap, so `change` is applied again
    /// when the store's snapshot moved on during the tint lookup.
    private func publish(for leagueId: String, _ change: (inout SportsLeagueSnapshot) -> Void) async {
        func changed(_ held: SportsLeagueSnapshot?) -> SportsLeagueSnapshot {
            var snapshot = held ?? SportsLeagueSnapshot(fetchedAt: .distantPast)
            change(&snapshot)
            return snapshot
        }
        let held = store.snapshot(for: leagueId)
        var merged = changed(held)
        let crests = merged.crestsNeedingTint
        let known = await crestTints.cachedTints(for: crests)
        let current = store.snapshot(for: leagueId)
        if current != held { merged = changed(current) }
        store.update(merged.withCrestTints(from: known), for: leagueId)

        let unseen = await crestTints.unseen(crests)
        guard !unseen.isEmpty else { return }
        let learned = await crestTints.learnTints(for: unseen)
        guard !learned.isEmpty, let current = store.snapshot(for: leagueId) else { return }
        store.update(current.withCrestTints(from: learned), for: leagueId)
    }

    /// Whether the cached roster is present and still within its week-long life.
    nonisolated static func teamsCacheIsFresh(_ existing: SportsLeagueSnapshot?, now: Date) -> Bool {
        guard let existing, !existing.teams.isEmpty, let fetchedAt = existing.teamsFetchedAt else {
            return false
        }
        return now.timeIntervalSince(fetchedAt) < teamCacheLifetime
    }

    /// Fetches a league's months concurrently and merges them in month order, so
    /// per-league latency is the slowest month rather than their sum.
    private nonisolated static func fetchFixtures(
        provider: any SportsDataProvider,
        league: SportsLeague,
        months: [DateComponents]
    ) async -> (fixtures: [SportsFixture], gotAny: Bool) {
        await withTaskGroup(of: (Int, [SportsFixture]).self) { group in
            for (index, month) in months.enumerated() {
                group.addTask {
                    await (index, (try? provider.fixtures(league: league, month: month)) ?? [])
                }
            }
            var byIndex: [Int: [SportsFixture]] = [:]
            for await (index, fetched) in group {
                byIndex[index] = fetched
            }
            var all: [SportsFixture] = []
            var gotAny = false
            for index in months.indices {
                let fetched = byIndex[index] ?? []
                if !fetched.isEmpty { gotAny = true }
                all.append(contentsOf: fetched)
            }
            return (all, gotAny)
        }
    }

    /// Re-fetches each league's given days and merges the fresh fixtures into the
    /// league's snapshot, leaving the rest of the month intact.
    /// A league whose every day came back empty is left untouched (that is what a
    /// failed request looks like). `fetchedAt` is left alone: it dates the last
    /// full refresh, and a live game polled all afternoon must not keep the rest
    /// of its league's schedule from ever counting as stale. Returns whether any
    /// fixture came back.
    private func refreshDays(
        _ requests: [(league: SportsLeague, day: Date)],
        provider: any SportsDataProvider
    ) async -> Bool {
        guard !requests.isEmpty else { return false }
        let fetchedByLeague = await withTaskGroup(of: (String, [SportsFixture]).self) { group in
            for (league, day) in requests {
                group.addTask {
                    await (league.id, (try? provider.fixtures(league: league, day: day)) ?? [])
                }
            }
            var out: [String: [SportsFixture]] = [:]
            for await (leagueId, fixtures) in group {
                out[leagueId, default: []].append(contentsOf: fixtures)
            }
            return out
        }

        var updated = false
        for (leagueId, fetched) in fetchedByLeague {
            guard !fetched.isEmpty else { continue }
            standingsSchedule.noteResults(fetched, snapshot: store.snapshot(for: leagueId), leagueId: leagueId)
            await publish(for: leagueId) { $0.mergeFixtures(fetched) }
            updated = true
        }
        if updated { store.noteLiveScoreUpdate() }
        return updated
    }

    // MARK: - Helpers

    /// The union of followed leagues and the leagues of followed teams, in follow
    /// order with duplicates removed.
    func leaguesToRefresh() -> [String] {
        var ids: [String] = []
        var seen: Set<String> = []
        for leagueId in followSource.followedLeagueIds where seen.insert(leagueId).inserted {
            ids.append(leagueId)
        }
        for teamId in followSource.followedTeamIds {
            guard let leagueId = Self.leagueId(fromTeamID: teamId) else { continue }
            if seen.insert(leagueId).inserted { ids.append(leagueId) }
        }
        return ids
    }

    /// The followed team keys under `leagueId`.
    private func followedPlayers(in leagueId: String) -> Set<String> {
        Set(followSource.followedTeamIds.filter { Self.leagueId(fromTeamID: $0) == leagueId })
    }

    /// The league id embedded in a team id ("espn:soccer/ger.1:132" → "espn:soccer/ger.1").
    nonisolated static func leagueId(fromTeamID teamID: String) -> String? {
        guard let range = teamID.range(of: ":", options: .backwards) else { return nil }
        return String(teamID[..<range.lowerBound])
    }

    /// The calendar months a refresh should fetch: the current month, plus the
    /// next month when the date is within 7 days of the current month's end (so a
    /// fixture list never runs dry at a month boundary), plus the previous month
    /// on the 1st (yesterday's late games, and time zones where the provider's
    /// day differs from the viewer's). Pure, so it is unit-tested.
    nonisolated static func monthsToFetch(for date: Date, calendar: Calendar = .current) -> [DateComponents] {
        let current = calendar.dateComponents([.year, .month], from: date)
        var months = [current]
        let day = calendar.component(.day, from: date)
        if day == 1, let previousMonth = calendar.date(byAdding: .month, value: -1, to: date) {
            months.insert(calendar.dateComponents([.year, .month], from: previousMonth), at: 0)
        }
        if let range = calendar.range(of: .day, in: .month, for: date),
           range.count - day <= 7,
           let nextMonth = calendar.date(byAdding: .month, value: 1, to: date)
        {
            months.append(calendar.dateComponents([.year, .month], from: nextMonth))
        }
        return months
    }
}
