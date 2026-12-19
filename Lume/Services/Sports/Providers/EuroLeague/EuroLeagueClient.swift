//
//  EuroLeagueClient.swift
//  Lume
//
//  The `SportsDataProvider` for the EuroLeague, backed by the league's public,
//  keyless competition API. Like `ESPNClient` it is a `nonisolated struct` with
//  an injectable `URLSession`, and a failure degrades to an empty result plus a
//  `Logger.network` warning, never a thrown error.
//
//  The games endpoint ignores its date filters and always returns the whole
//  season, so month, day and team requests are all answered from one download
//  that `EuroLeagueSeasonCache` keeps in memory. Day requests, which the live poll
//  sends, add the live score of every game under way (`EuroLeagueLiveScores`).
//

import Foundation
import OSLog

nonisolated struct EuroLeagueClient: SportsDataProvider {
    static let shared = EuroLeagueClient()

    private let http: EuroLeagueHTTP
    private let seasons: EuroLeagueSeasonCache
    private let liveScores: EuroLeagueLiveScores
    private let calendar: Calendar
    private let now: @Sendable () -> Date

    /// `calendar` decides which month and day a game falls on, and must be the one
    /// the requested `DateComponents` were built with.
    init(
        session: URLSession = .shared,
        requestTimeout: TimeInterval = 15,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let http = EuroLeagueHTTP(session: session, requestTimeout: requestTimeout)
        self.http = http
        self.calendar = calendar
        self.now = now
        seasons = EuroLeagueSeasonCache(http: http, now: now)
        liveScores = EuroLeagueLiveScores(http: http)
    }

    // MARK: - SportsDataProvider

    func fixtures(league: SportsLeague, month: DateComponents) async throws -> [SportsFixture] {
        guard let year = month.year, let monthValue = month.month else { return [] }
        return await fixtures(league: league, refreshingScores: false) { tipOff in
            let components = calendar.dateComponents([.year, .month], from: tipOff)
            return components.year == year && components.month == monthValue
        }
    }

    func fixtures(league: SportsLeague, day: Date) async throws -> [SportsFixture] {
        await fixtures(league: league, refreshingScores: true) { calendar.isDate($0, inSameDayAs: day) }
    }

    func monthFixturesIncludeLiveScores(for _: SportsLeague) -> Bool {
        false
    }

    func teams(league: SportsLeague) async throws -> [SportsTeam] {
        guard let season = await seasons.current() else { return [] }
        var seen: Set<String> = []
        return season.games
            .flatMap { [$0.game.local?.club, $0.game.road?.club] }
            .compactMap { Self.mapTeam($0, leagueId: league.id) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name < $1.name }
    }

    func standings(league _: SportsLeague) async throws -> [SportsStandingRow] {
        guard let season = await seasons.current() else { return [] }
        let live = await liveScores.held(now: now())
        guard let round = season.latestPlayedRound(live: live) else { return [] }
        let url = EuroLeagueHTTP.url(version: "v3", path: "seasons/\(season.code)/rounds/\(round)/basicstandings")
        guard let response: EuroLeagueStandingsResponse = await http.fetch(url) else { return [] }
        return (response.teams ?? []).enumerated().compactMap { index, entry in
            entry.value.flatMap { Self.mapStanding($0, fallbackRank: index + 1) }
        }
    }

    func eventDetail(league _: SportsLeague, eventId: String) async throws -> SportsEventDetail? {
        // Any season in memory knows the tip-off, however old its scores are.
        var season = await seasons.held
        if season == nil { season = await seasons.current() }
        guard let entry = season?.games.first(where: { $0.game.identifier == eventId }),
              Self.hasTippedOff(entry.game, tipOff: entry.tipOff, now: now()),
              let url = EuroLeagueHTTP.statsURL(gameId: eventId),
              let stats: EuroLeagueGameStats = await http.fetch(url, ignoringCache: entry.game.played != true)
        else { return nil }
        let teamStats = Self.mapTeamStats(stats)
        return teamStats.isEmpty ? nil : SportsEventDetail(teamStats: teamStats)
    }

    private func fixtures(
        league: SportsLeague,
        refreshingScores: Bool,
        where includes: (Date) -> Bool
    ) async -> [SportsFixture] {
        guard let season = await seasons.current() else { return [] }
        let now = now()
        let games = season.games.filter { includes($0.tipOff) }
        if refreshingScores {
            let oldest = now.addingTimeInterval(-SportsSyncService.overdueLookback)
            await liveScores.refresh(games.compactMap { entry in
                guard let id = entry.game.identifier, entry.game.played != true, entry.tipOff > oldest,
                      Self.hasTippedOff(entry.game, tipOff: entry.tipOff, now: now)
                else { return nil }
                return (id, entry.tipOff)
            }, now: now)
        }
        let live = await liveScores.held(now: now)
        return games.compactMap { entry in
            Self.mapGame(
                entry.game,
                tipOff: entry.tipOff,
                league: league,
                now: now,
                live: entry.game.identifier.flatMap { live[$0] }
            )
        }
    }
}

// MARK: - Mapping

nonisolated extension EuroLeagueClient {
    static func mapGame(
        _ game: EuroLeagueGame,
        tipOff: Date,
        league: SportsLeague,
        now: Date,
        live: EuroLeagueLiveResult?
    ) -> SportsFixture? {
        guard let id = game.identifier else { return nil }
        let played = game.played == true
        let status = mapStatus(game, tipOff: tipOff, now: now, live: live)
        let homeScore = played ? game.local?.score : live?.homeScore
        let awayScore = played ? game.road?.score : live?.awayScore

        func competitor(_ side: EuroLeagueGameSide?, score: Int?, opponentScore: Int?) -> SportsCompetitor? {
            guard let team = mapTeam(side?.club, leagueId: league.id) else { return nil }
            let isWinner = if status.state == .final, let score, let opponentScore { score > opponentScore } else { false }
            return SportsCompetitor(team: team, score: score, isWinner: isWinner)
        }

        return SportsFixture(
            id: id,
            leagueId: league.id,
            leagueName: league.name,
            leagueAbbreviation: league.abbreviation,
            startDate: tipOff,
            status: status,
            home: competitor(game.local, score: homeScore, opponentScore: awayScore),
            away: competitor(game.road, score: awayScore, opponentScore: homeScore),
            venue: SportsParsing.nonEmpty(game.venue?.name),
            startTimeIsTentative: isTentative(game) ? true : nil
        )
    }

    private static func isTentative(_ game: EuroLeagueGame) -> Bool {
        game.confirmedDate == false || game.confirmedHour == false
    }

    /// Whether play can have begun: never for a game called off, or one whose
    /// time is only a placeholder.
    private static func hasTippedOff(_ game: EuroLeagueGame, tipOff: Date, now: Date) -> Bool {
        game.played == true || (tipOff <= now && stoppage(game) == nil && !isTentative(game))
    }

    /// The season list only knows played and unplayed games, so one past its
    /// tip-off without a live result is called live without a score. Type names
    /// are ESPN's, which `SportsLabels` reads.
    private static func mapStatus(
        _ game: EuroLeagueGame,
        tipOff: Date,
        now: Date,
        live: EuroLeagueLiveResult?
    ) -> SportsFixtureStatus {
        if game.played == true {
            let overtimes = game.local?.partials?.value?.extraPeriods?.count ?? 0
            return SportsFixtureStatus(state: .final, typeName: "STATUS_FINAL", period: 4 + overtimes)
        }
        if let stoppage = stoppage(game) {
            return SportsFixtureStatus(state: .postponed, typeName: stoppage)
        }
        if let live { return live.status }
        if hasTippedOff(game, tipOff: tipOff, now: now),
           now < tipOff.addingTimeInterval(EuroLeagueLiveScores.inProgressWindow)
        {
            return SportsFixtureStatus(state: .inProgress, typeName: "STATUS_IN_PROGRESS")
        }
        return SportsFixtureStatus(state: .scheduled, typeName: "STATUS_SCHEDULED")
    }

    private static func stoppage(_ game: EuroLeagueGame) -> String? {
        let gameStatus = (game.gameStatus ?? "").uppercased()
        return stoppages.first { gameStatus.contains($0.needle) }?.typeName
    }

    private static let stoppages: [(needle: String, typeName: String)] = [
        ("POSTPON", "STATUS_POSTPONED"), ("CANCEL", "STATUS_CANCELED"), ("ABANDON", "STATUS_ABANDONED")
    ]

    static func mapTeam(_ club: EuroLeagueClub?, leagueId: String) -> SportsTeam? {
        guard let club, let code = SportsParsing.nonEmpty(club.code) else { return nil }
        let name = displayName(club, code: code)
        return SportsTeam(
            leagueId: leagueId,
            teamId: code,
            name: name,
            shortName: name,
            abbreviation: SportsParsing.nonEmpty(club.tvCode) ?? code,
            logoURL: club.images?.crest.flatMap(URL.init(string:))
        )
    }

    private static func displayName(_ club: EuroLeagueClub, code: String) -> String {
        nameOverrides[code] ?? SportsParsing.nonEmpty(club.abbreviatedName) ?? SportsParsing.nonEmpty(club.name) ?? code
    }

    /// Clubs whose `abbreviatedName` carries the title sponsor, or is a word the
    /// channel matcher would also find in another club's football fixture: AC
    /// Milan, Hapoel Be'er Sheva, Maccabi Haifa.
    private static let nameOverrides = [
        "ASV": "ASVEL",
        "HTA": "Hapoel Tel Aviv",
        "MIL": "Olimpia Milano",
        "TEL": "Maccabi Tel Aviv"
    ]

    static func mapStanding(_ standing: EuroLeagueStanding, fallbackRank: Int) -> SportsStandingRow? {
        guard let club = standing.club, let code = SportsParsing.nonEmpty(club.code) else { return nil }
        var extra: [String: String] = [:]
        if let percentage = standing.winPercentage?.stringValue.flatMap(SportsParsing.nonEmpty) {
            extra["winPercent"] = percentage
        }
        return SportsStandingRow(
            id: code,
            teamId: code,
            name: displayName(club, code: code),
            rank: standing.position ?? fallbackRank,
            played: standing.gamesPlayed,
            wins: standing.gamesWon,
            losses: standing.gamesLost,
            goalDifference: standing.pointsDifference?.stringValue.flatMap { Int($0) },
            extra: extra
        )
    }

    /// The team totals under ESPN's basketball stat keys, in its order. Empty
    /// until a point was scored: before that every total is a placeholder zero.
    static func mapTeamStats(_ stats: EuroLeagueGameStats) -> [SportsTeamStat] {
        guard let home = stats.local?.total, let away = stats.road?.total,
              (home.points ?? 0) + (away.points ?? 0) > 0
        else { return [] }

        return shotStats(home: home, away: away) + countStats(home: home, away: away)
    }

    /// Made and attempted ("22-71") plus the rounded percentage of each shot type.
    private static func shotStats(home: EuroLeagueStatTotals, away: EuroLeagueStatTotals) -> [SportsTeamStat] {
        typealias Shots = (made: Double?, attempted: Double?)
        func rows(_ name: String, key: String, percentKey: String, _ home: Shots, _ away: Shots) -> [SportsTeamStat] {
            guard let homeMade = home.made, let homeAttempted = home.attempted,
                  let awayMade = away.made, let awayAttempted = away.attempted
            else { return [] }
            let made = SportsTeamStat(
                name: name,
                key: key,
                homeValue: homeMade,
                awayValue: awayMade,
                homeDisplay: "\(Int(homeMade))-\(Int(homeAttempted))",
                awayDisplay: "\(Int(awayMade))-\(Int(awayAttempted))"
            )
            let percent = countStat(
                "\(name) %",
                key: percentKey,
                home: homeAttempted > 0 ? (homeMade / homeAttempted * 100).rounded() : 0,
                away: awayAttempted > 0 ? (awayMade / awayAttempted * 100).rounded() : 0
            )
            return [made, percent].compactMap(\.self)
        }
        return rows(
            "Field goals", key: "fieldGoalsMade-fieldGoalsAttempted", percentKey: "fieldGoalPct",
            (home.fieldGoalsMadeTotal, home.fieldGoalsAttemptedTotal), (away.fieldGoalsMadeTotal, away.fieldGoalsAttemptedTotal)
        ) + rows(
            "Three-pointers", key: "threePointFieldGoalsMade-threePointFieldGoalsAttempted", percentKey: "threePointFieldGoalPct",
            (home.fieldGoalsMade3, home.fieldGoalsAttempted3), (away.fieldGoalsMade3, away.fieldGoalsAttempted3)
        ) + rows(
            "Free throws", key: "freeThrowsMade-freeThrowsAttempted", percentKey: "freeThrowPct",
            (home.freeThrowsMade, home.freeThrowsAttempted), (away.freeThrowsMade, away.freeThrowsAttempted)
        )
    }

    private static func countStats(home: EuroLeagueStatTotals, away: EuroLeagueStatTotals) -> [SportsTeamStat] {
        [
            countStat("Rebounds", key: "totalRebounds", home: home.totalRebounds, away: away.totalRebounds),
            countStat("Offensive rebounds", key: "offensiveRebounds", home: home.offensiveRebounds, away: away.offensiveRebounds),
            countStat("Defensive rebounds", key: "defensiveRebounds", home: home.defensiveRebounds, away: away.defensiveRebounds),
            countStat("Assists", key: "assists", home: home.assistances, away: away.assistances),
            countStat("Steals", key: "steals", home: home.steals, away: away.steals),
            countStat("Blocks", key: "blocks", home: home.blocksFavour, away: away.blocksFavour),
            countStat("Turnovers", key: "turnovers", home: home.turnovers, away: away.turnovers),
            countStat("Fouls", key: "fouls", home: home.foulsCommited, away: away.foulsCommited)
        ].compactMap(\.self)
    }

    private static func countStat(_ name: String, key: String, home: Double?, away: Double?) -> SportsTeamStat? {
        guard let home, let away else { return nil }
        return SportsTeamStat(
            name: name,
            key: key,
            homeValue: home,
            awayValue: away,
            homeDisplay: String(Int(home)),
            awayDisplay: String(Int(away))
        )
    }
}

// MARK: - Season cache

nonisolated struct EuroLeagueSeason {
    let code: String
    let games: [(game: EuroLeagueGame, tipOff: Date)]

    /// Counts a game whose live result is final, which `games` may still list as
    /// unplayed.
    func latestPlayedRound(live: [String: EuroLeagueLiveResult]) -> Int? {
        games.lazy.map(\.game).filter { game in
            game.played == true || game.identifier.flatMap { live[$0] }?.status.state == .final
        }.compactMap(\.round).max()
    }
}

/// Holds one season's games for up to `lifetime`. Callers that arrive during a
/// download wait for it, and after a failed one nothing is asked again until
/// `failureBackoff` has passed.
actor EuroLeagueSeasonCache {
    /// The API's own `Cache-Control: max-age` for the games list.
    private static let lifetime: TimeInterval = 2 * 60 * 60
    private static let failureBackoff: TimeInterval = 2 * 60

    private let http: EuroLeagueHTTP
    private let now: @Sendable () -> Date
    private var cached: (season: EuroLeagueSeason, fetchedAt: Date)?
    private var download: Task<EuroLeagueSeason?, Never>?
    private var retryAfter: Date?

    init(http: EuroLeagueHTTP, now: @escaping @Sendable () -> Date) {
        self.http = http
        self.now = now
    }

    /// The season in memory, however old. Sends nothing.
    var held: EuroLeagueSeason? {
        cached?.season
    }

    /// The season to show, or `nil` when it could not be loaded.
    func current() async -> EuroLeagueSeason? {
        if let download { return await download.value }
        let startedAt = now()
        if let cached, startedAt.timeIntervalSince(cached.fetchedAt) < Self.lifetime { return cached.season }
        if let retryAfter, startedAt < retryAfter { return nil }

        // Unstructured, so one caller's cancellation doesn't fail the others.
        let task = Task { [http] in await Self.load(http: http, now: startedAt) }
        download = task
        let season = await task.value
        download = nil
        if let season {
            cached = (season, startedAt)
            retryAfter = nil
        } else {
            retryAfter = now().addingTimeInterval(Self.failureBackoff)
        }
        return season
    }

    /// The newest season that has started, or the one before it while the new
    /// one has no games yet: the API opens a season on 1 July, before its
    /// schedule is published.
    private static func load(http: EuroLeagueHTTP, now: Date) async -> EuroLeagueSeason? {
        let url = EuroLeagueHTTP.url(version: "v2", path: "seasons")
        guard let response: EuroLeagueListResponse<EuroLeagueSeasonInfo> = await http.fetch(url, ignoringCache: true)
        else { return nil }
        let started = (response.data ?? [])
            .compactMap { entry -> (code: String, start: Date)? in
                guard let code = entry.value?.code,
                      let start = entry.value?.startDate.flatMap({ SportsParsing.parseDate($0 + "Z") }),
                      start <= now
                else { return nil }
                return (code, start)
            }
            .sorted { $0.start > $1.start }

        var newest: EuroLeagueSeason?
        for season in started.prefix(2) {
            guard let loaded = await loadGames(season: season.code, http: http) else { return nil }
            if !loaded.games.isEmpty { return loaded }
            newest = newest ?? loaded
        }
        return newest
    }

    private static func loadGames(season code: String, http: EuroLeagueHTTP) async -> EuroLeagueSeason? {
        let url = EuroLeagueHTTP.url(version: "v2", path: "seasons/\(code)/games")
        guard let response: EuroLeagueListResponse<EuroLeagueGame> = await http.fetch(url, ignoringCache: true),
              let entries = response.data
        else { return nil }
        let games = entries.compactMap { entry -> (game: EuroLeagueGame, tipOff: Date)? in
            guard let game = entry.value, let tipOff = SportsParsing.parseDate(game.utcDate) else { return nil }
            return (game, tipOff)
        }
        // Games that are all unreadable are a changed format, not an empty season.
        guard entries.isEmpty || !games.isEmpty else {
            Logger.network.warning("EuroLeague: no readable game in season \(code, privacy: .public)")
            return nil
        }
        return EuroLeagueSeason(code: code, games: games)
    }
}

// MARK: - Networking

nonisolated struct EuroLeagueHTTP {
    let session: URLSession
    let requestTimeout: TimeInterval

    private static let base = URL(string: "https://api-live.euroleague.net")!
    private static let liveBase = URL(string: "https://live.euroleague.net/api")!
    /// The EuroLeague's competition code, which also prefixes its season codes.
    private static let competition = "E"

    static func url(version: String, path: String) -> URL {
        base.appending(path: "\(version)/competitions/\(competition)/\(path)")
    }

    /// The live service's header for a game. Its body is empty before tip-off.
    static func headerURL(gameId: String) -> URL? {
        guard let game = split(gameId) else { return nil }
        return liveBase.appending(path: "Header").appending(queryItems: [
            URLQueryItem(name: "gamecode", value: game.code), URLQueryItem(name: "seasoncode", value: game.season)
        ])
    }

    static func statsURL(gameId: String) -> URL? {
        split(gameId).map { url(version: "v2", path: "seasons/\($0.season)/games/\($0.code)/stats") }
    }

    /// "E2026_379" into its season and game code.
    private static func split(_ gameId: String) -> (season: String, code: String)? {
        let parts = gameId.split(separator: "_")
        return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
    }

    /// `ignoringCache` keeps `URLCache` from adding its own two hours on top of
    /// `EuroLeagueSeasonCache`'s, and from holding a live score back for a minute.
    func fetch<T: Decodable>(_ url: URL, ignoringCache: Bool = false) async -> T? {
        await SportsHTTP.fetch(
            url, session: session, timeout: requestTimeout, ignoringCache: ignoringCache, label: "EuroLeague"
        )
    }
}
