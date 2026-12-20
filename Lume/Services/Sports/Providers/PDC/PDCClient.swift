//
//  PDCClient.swift
//  Lume
//
//  The `SportsDataProvider` for darts, backed by the PDC website's keyless
//  JSON:API services. Like `EuroLeagueClient` it is a `nonisolated struct` with
//  an injectable `URLSession`, and a failure degrades to an empty result plus a
//  `Logger.network` warning, never a thrown error.
//
//  Every darts league is a slice of one feed: a month of fixtures is downloaded
//  once (`PDCMonthCache`) and each league keeps the tournament types it stands
//  for. The feed only ever reports a match as "Fixture" or "Result", never live,
//  so darts is results-only: no live score and no per-match request on refresh.
//

import Foundation
import OSLog

nonisolated struct PDCClient: SportsDataProvider {
    static let shared = PDCClient()

    /// The UK zone the feed's dates and times are written in.
    static let timeZone = TimeZone(identifier: "Europe/London")!

    static let londonCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    private let http: PDCHTTP
    private let months: PDCMonthCache
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private let followedTeamIds: @Sendable () -> [String]

    /// `calendar` cuts the feed's UK dates and times into instants and must be
    /// in `Europe/London`. `followedTeamIds` supplies the players the PDC
    /// Players league follows.
    init(
        session: URLSession = .shared,
        requestTimeout: TimeInterval = 15,
        calendar: Calendar = PDCClient.londonCalendar,
        now: @escaping @Sendable () -> Date = { Date() },
        followedTeamIds: @escaping @Sendable () -> [String] = { SportsFollowService.shared.followedTeamIds }
    ) {
        let http = PDCHTTP(session: session, requestTimeout: requestTimeout)
        self.http = http
        months = PDCMonthCache(http: http, now: now)
        self.calendar = calendar
        self.now = now
        self.followedTeamIds = followedTeamIds
    }

    // MARK: - SportsDataProvider

    func fixtures(league: SportsLeague, month: DateComponents) async throws -> [SportsFixture] {
        guard let year = month.year, let monthValue = month.month else { return [] }
        return await fixtures(league: league, year: year, month: monthValue) { _ in true }
    }

    func fixtures(league: SportsLeague, day: Date) async throws -> [SportsFixture] {
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        guard let year = components.year, let month = components.month, let dayValue = components.day else { return [] }
        let date = PDCMonth.dayString(year: year, month: month, day: dayValue)
        return await fixtures(league: league, year: year, month: month) { $0.startDate == date }
    }

    func dayTimeZone(for _: SportsLeague) -> TimeZone {
        Self.timeZone
    }

    /// The Tour Card holders, by world ranking, for the PDC Players league: the
    /// one darts league players are followed under.
    func teams(league: SportsLeague) async throws -> [SportsTeam] {
        guard league.slug == PDCSeries.playersSlug, let players = await http.tourCardHolders() else { return [] }
        return players
            .sorted { ($0.attributes.ranking ?? .max, $0.id) < ($1.attributes.ranking ?? .max, $1.id) }
            .compactMap { entry in
                Self.mapPlayer(
                    id: entry.id,
                    firstName: entry.attributes.firstName,
                    lastName: entry.attributes.lastName,
                    countryCode: entry.attributes.countryCode,
                    image: entry.attributes.media?.image,
                    leagueId: league.id
                )
            }
    }

    /// The Order of Merit for the PDC Players league, the points table for the
    /// Premier League; no other darts league has one.
    func standings(league: SportsLeague) async throws -> [SportsStandingRow] {
        switch league.slug {
        case PDCSeries.playersSlug:
            guard let ranking = await http.ranking(PDCHTTP.orderOfMerit) else { return [] }
            return Self.mapRanking(ranking, valueIsPrizeMoney: true)
        case PDCSeries.premierLeagueSlug:
            // Next year's table exists, empty, before its first night.
            let year = calendar.component(.year, from: now())
            guard let current = await http.ranking(PDCHTTP.premierLeague(year: year)) else { return [] }
            if current.positions?.isEmpty == false { return Self.mapRanking(current, valueIsPrizeMoney: false) }
            guard let previous = await http.ranking(PDCHTTP.premierLeague(year: year - 1)) else { return [] }
            return Self.mapRanking(previous, valueIsPrizeMoney: false)
        default:
            return []
        }
    }

    /// Legs per set and the players' match stats, which the feed has only once
    /// a match is over.
    func eventDetail(league _: SportsLeague, eventId: String) async throws -> SportsEventDetail? {
        guard let timeline = await http.timeline(fixtureId: eventId) else { return nil }
        return Self.mapTimeline(timeline)
    }

    /// The league's slice of a month. The PDC Players league, which shows only
    /// followed players, asks for nothing while it follows none.
    private func fixtures(
        league: SportsLeague,
        year: Int,
        month: Int,
        where includes: (PDCFixture) -> Bool
    ) async -> [SportsFixture] {
        let players: Set<String>? = league.slug == PDCSeries.playersSlug ? followedPlayers(league: league) : nil
        guard players?.isEmpty != true,
              let key = PDCMonth(year: year, month: month, calendar: calendar),
              let fixtures = await months.fixtures(key)
        else { return [] }
        return fixtures.compactMap { entry in
            guard includes(entry.attributes), PDCSeries.includes(entry.attributes, in: league) else { return nil }
            if let players, !entry.attributes.participantIDs.contains(where: players.contains) { return nil }
            return Self.mapFixture(entry.attributes, id: entry.id, league: league, calendar: calendar)
        }
    }

    /// The participant ids of the players followed under `league`.
    private func followedPlayers(league: SportsLeague) -> Set<String> {
        let prefix = league.id + ":"
        return Set(followedTeamIds().compactMap { id in
            id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil
        })
    }
}

// MARK: - Leagues

/// Which tournament types each darts league shows. The slugs are the last part
/// of the synced league ids, so they never change.
nonisolated enum PDCSeries {
    /// Followed players' matches across the TV series and the floor events.
    static let playersSlug = "players"
    static let premierLeagueSlug = "premier-league"
    /// Every darts player is a team of this league, whichever series the match
    /// is in, so a player is followed under one key everywhere.
    static let playersLeagueID = SportsLeague.makeID(source: .pdc, sport: "darts", slug: playersSlug)

    static let slugsByType: [String: String] = [
        "1": "world-championship",
        "3": "premier-league",
        "54": "premier-league",
        "15": "world-matchplay",
        "6": "world-grand-prix",
        "9": "grand-slam",
        "4": "uk-open",
        "30": "players-championship-finals",
        "7": "european-championship",
        "19": "world-masters",
        "18": "world-series",
        "17": "world-cup"
    ]

    /// Players Championship and European Tour: shown only for followed players.
    static let floorTypes: Set<String> = ["29", "14"]

    static let worldCupType = "17"

    static func includes(_ fixture: PDCFixture, in league: SportsLeague) -> Bool {
        guard let type = fixture.tournamentTypeID else { return false }
        if league.slug == playersSlug { return slugsByType[type] != nil || floorTypes.contains(type) }
        return slugsByType[type] == league.slug
    }
}

nonisolated extension SportsLeague {
    /// Whether the league's fixtures are only the matches of the players
    /// followed under it, so a follow change changes its feed.
    var listsFollowedPlayers: Bool {
        id == PDCSeries.playersLeagueID
    }
}

nonisolated extension SportsFixture {
    /// Whether either side is one of `teamKeys`.
    func involves(anyOf teamKeys: Set<String>) -> Bool {
        [home?.team.id, away?.team.id].contains { $0.map(teamKeys.contains) ?? false }
    }
}

nonisolated extension PDCFixture {
    var tournamentTypeID: String? {
        SportsParsing.nonEmpty(type?.tournamentTypeID?.stringValue ?? tournament?.tournamentTypeID?.stringValue)
    }

    var participantIDs: [String] {
        [participant1?.participantID ?? participant1ID, participant2?.participantID ?? participant2ID]
            .compactMap { $0?.stringValue.flatMap(SportsParsing.nonEmpty) }
    }
}

// MARK: - Mapping

nonisolated extension PDCClient {
    /// The match as a two-player fixture, or `nil` until both players are
    /// known: the feed lists a draw not yet made as "N/A vs N/A".
    static func mapFixture(_ fixture: PDCFixture, id: String, league: SportsLeague, calendar: Calendar) -> SportsFixture? {
        guard let start = startDate(fixture, calendar: calendar) else { return nil }
        let isWorldCup = fixture.tournamentTypeID == PDCSeries.worldCupType
        let status = mapStatus(fixture.status)
        let showsScore = status.state == .final || status.state == .inProgress
        let winner = fixture.winnerParticipantID?.stringValue

        func competitor(_ participant: PDCParticipant?, id fallbackID: PDCFlexible?, score: PDCFlexible?) -> SportsCompetitor? {
            guard let team = mapPlayer(
                participant, fallbackID: fallbackID, leagueId: PDCSeries.playersLeagueID, isNation: isWorldCup
            )
            else { return nil }
            return SportsCompetitor(
                team: team,
                score: showsScore ? score?.intValue : nil,
                isWinner: status.state == .final && winner == team.teamId
            )
        }

        guard let home = competitor(fixture.participant1, id: fixture.participant1ID, score: fixture.participant1Score),
              let away = competitor(fixture.participant2, id: fixture.participant2ID, score: fixture.participant2Score)
        else { return nil }

        return SportsFixture(
            id: id,
            leagueId: league.id,
            leagueName: league.name,
            leagueAbbreviation: league.abbreviation,
            startDate: start.date,
            status: status,
            home: home,
            away: away,
            venue: SportsParsing.nonEmpty(fixture.tournament?.venue) ?? SportsParsing.nonEmpty(fixture.tournament?.city),
            name: SportsParsing.nonEmpty(fixture.tournament?.name),
            leagueLogoURL: imageURL(fixture.tournament?.tournamentLogo),
            round: SportsParsing.nonEmpty(fixture.stage?.name),
            startTimeIsTentative: start.isTentative ? true : nil,
            scoreUnit: scoreUnit(fixture)
        )
    }

    /// Sets when the stage is played over more than one set. A fixture list
    /// without the stage's format falls back to the series: the World
    /// Championship and the World Grand Prix are the sets events.
    static func scoreUnit(_ fixture: PDCFixture) -> SportsScoreUnit {
        if let sets = fixture.tournamentStage?.numberOfSets ?? fixture.stage?.numberOfSets {
            return sets > 1 ? .sets : .legs
        }
        return setsTypes.contains(fixture.tournamentTypeID ?? "") ? .sets : .legs
    }

    private static let setsTypes: Set<String> = ["1", "6"]

    /// The feed's UK date and wall-clock time as an instant. Without a time the
    /// match is placed at the start of its day and called tentative.
    static func startDate(_ fixture: PDCFixture, calendar: Calendar) -> (date: Date, isTentative: Bool)? {
        let day = (fixture.startDate ?? "").split(separator: "-").compactMap { Int($0) }
        guard day.count == 3 else { return nil }
        let time = (fixture.startTime ?? "").split(separator: ":").compactMap { Int($0) }
        var components = DateComponents(year: day[0], month: day[1], day: day[2])
        components.timeZone = calendar.timeZone
        if time.count >= 2 {
            components.hour = time[0]
            components.minute = time[1]
            components.second = time.count > 2 ? time[2] : 0
        }
        guard let date = calendar.date(from: components) else { return nil }
        return (date, time.count < 2)
    }

    /// Type names are ESPN's, which `SportsLabels` reads. "Abandoned" is a match
    /// called off, not a result.
    static func mapStatus(_ status: String?) -> SportsFixtureStatus {
        switch status?.lowercased() {
        case "result": SportsFixtureStatus(state: .final, typeName: "STATUS_FINAL")
        case "live": SportsFixtureStatus(state: .inProgress, typeName: "STATUS_IN_PROGRESS")
        case "postponed": SportsFixtureStatus(state: .postponed, typeName: "STATUS_POSTPONED")
        case "abandoned": SportsFixtureStatus(state: .postponed, typeName: "STATUS_ABANDONED")
        case "cancelled", "canceled": SportsFixtureStatus(state: .postponed, typeName: "STATUS_CANCELED")
        default: SportsFixtureStatus(state: .scheduled, typeName: "STATUS_SCHEDULED")
        }
    }

    /// A player as the fixture's "team", crested with their flag like a tennis
    /// player. A World Cup side is a country's pair and is named by the country.
    static func mapPlayer(
        _ participant: PDCParticipant?,
        fallbackID: PDCFlexible?,
        leagueId: String,
        isNation: Bool = false
    ) -> SportsTeam? {
        guard let id = (participant?.participantID ?? fallbackID)?.stringValue else { return nil }
        return mapPlayer(
            id: id,
            firstName: participant?.firstName,
            lastName: participant?.lastName,
            countryCode: participant?.countryCode,
            image: participant?.media?.image,
            leagueId: leagueId,
            isNation: isNation
        )
    }

    static func mapPlayer(
        id: String,
        firstName: String?,
        lastName: String?,
        countryCode: String?,
        image: String? = nil,
        leagueId: String,
        isNation: Bool = false
    ) -> SportsTeam? {
        guard let id = SportsParsing.nonEmpty(id), id != "0" else { return nil }
        let first = trimmed(firstName)
        let last = trimmed(lastName)
        let fullName = [first, last].compactMap(\.self).joined(separator: " ")
        guard !fullName.isEmpty, fullName.uppercased() != "N/A" else { return nil }
        let country = countryCode.flatMap(SportsParsing.nonEmpty)
        let name = isNation ? (country.flatMap(countryName) ?? fullName) : fullName
        return SportsTeam(
            leagueId: leagueId,
            teamId: id,
            name: name,
            shortName: isNation ? name : (last ?? name),
            abbreviation: "",
            logoURL: country.flatMap(flagURL),
            photoURL: isNation ? nil : imageURL(image),
            countryCode: isNation ? nil : country
        )
    }

    private static func trimmed(_ text: String?) -> String? {
        SportsParsing.nonEmpty(text?.trimmingCharacters(in: .whitespaces))
    }

    /// A PDC image through the CDN's 200 px resize; the original runs to
    /// megabytes.
    static func imageURL(_ file: String?) -> URL? {
        guard let file = SportsParsing.nonEmpty(file), !file.contains("/") else { return nil }
        return URL(string: "https://images.gc.pdcservices.co.uk/fit-in/200x200/\(file)")
    }

    /// The country's flag from ESPN's image CDN, where tennis flags come from.
    static func flagURL(countryCode: String) -> URL? {
        espnCountryCodes[countryCode.uppercased()].flatMap {
            URL(string: "https://a.espncdn.com/i/teamlogos/countries/500/\($0).png")
        }
    }

    /// The country's name in the device language; England, Scotland, Wales
    /// and Northern Ireland by name rather than as the United Kingdom.
    static func countryName(_ countryCode: String) -> String? {
        let code = countryCode.uppercased()
        if let nation = ukNations[code] { return String(localized: nation) }
        return Locale.current.localizedString(forRegionCode: code)
    }

    private static let ukNations: [String: LocalizedStringResource] = [
        "GB-ENG": "England", "GB-SCT": "Scotland", "GB-WLS": "Wales", "GB-NIR": "Northern Ireland"
    ]

    /// The feed's ISO 3166 codes and UK subdivisions to ESPN's flag file names.
    private static let espnCountryCodes: [String: String] = [
        "GB-ENG": "eng", "GB-SCT": "sco", "GB-WLS": "wal", "GB-NIR": "nir", "GB": "gbr", "IE": "irl",
        "NL": "ned", "BE": "bel", "DE": "ger", "AT": "aut", "CH": "sui", "LU": "lux", "FR": "fra",
        "ES": "esp", "PT": "por", "IT": "ita", "GR": "gre", "GI": "gib", "DK": "den", "SE": "swe",
        "NO": "nor", "FI": "fin", "IS": "isl", "EE": "est", "LV": "lva", "LT": "ltu", "PL": "pol",
        "CZ": "cze", "SK": "svk", "HU": "hun", "SI": "svn", "HR": "cro", "RS": "srb", "RO": "rou",
        "UA": "ukr", "AU": "aus", "NZ": "nzl", "US": "usa", "CA": "can", "BR": "bra", "AR": "arg",
        "GY": "guy", "ZA": "rsa", "KE": "ken", "UG": "uga", "BH": "bhr", "IN": "ind", "CN": "chn",
        "HK": "hkg", "JP": "jpn", "KR": "kor", "PH": "phi", "SG": "sin", "MY": "mas", "TH": "tha"
    ]
}

nonisolated extension SportsTeam {
    /// A darts player's country by name, for the label under their portrait.
    var countryName: String? {
        countryCode.flatMap(PDCClient.countryName)
    }
}

// MARK: - Month cache

/// A resource of a PDC list with its id, which the attributes lack.
nonisolated struct PDCListed<Attributes> {
    let id: String
    let attributes: Attributes
}

/// A calendar month of the feed, in the UK.
nonisolated struct PDCMonth: Hashable {
    let year: Int
    let month: Int
    let lastDay: Int

    init?(year: Int, month: Int, calendar: Calendar) {
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first)
        else { return nil }
        self.year = year
        self.month = month
        lastDay = days.count
    }

    var firstDayString: String {
        Self.dayString(year: year, month: month, day: 1)
    }

    var lastDayString: String {
        Self.dayString(year: year, month: month, day: lastDay)
    }

    static func dayString(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

/// Holds each month's fixtures for `lifetime`, which every darts league shares.
/// Callers arriving during a download wait for it; a failure is never cached as
/// an empty month, and that month is not asked again for `failureBackoff`.
actor PDCMonthCache {
    /// Under `SportsSyncService.freshness`, so every full refresh sees new
    /// results, while the leagues of one refresh, and the day polls between
    /// refreshes, share one download.
    static let lifetime: TimeInterval = 4 * 60
    static let failureBackoff: TimeInterval = 60

    private let http: PDCHTTP
    private let now: @Sendable () -> Date
    private var cached: [PDCMonth: (fixtures: [PDCListed<PDCFixture>], fetchedAt: Date)] = [:]
    private var downloads: [PDCMonth: Task<[PDCListed<PDCFixture>]?, Never>] = [:]
    private var retryAfter: [PDCMonth: Date] = [:]

    init(http: PDCHTTP, now: @escaping @Sendable () -> Date) {
        self.http = http
        self.now = now
    }

    /// The month's fixtures, or `nil` when they could not be loaded.
    func fixtures(_ month: PDCMonth) async -> [PDCListed<PDCFixture>]? {
        if let download = downloads[month] { return await download.value }
        let startedAt = now()
        if let entry = cached[month], startedAt.timeIntervalSince(entry.fetchedAt) < Self.lifetime { return entry.fixtures }
        if let retry = retryAfter[month], startedAt < retry { return nil }

        // Unstructured, so one caller's cancellation doesn't fail the others.
        let task = Task { [http] in await http.monthFixtures(month) }
        downloads[month] = task
        let fixtures = await task.value
        downloads[month] = nil
        if let fixtures {
            cached[month] = (fixtures, startedAt)
            retryAfter[month] = nil
        } else {
            retryAfter[month] = now().addingTimeInterval(Self.failureBackoff)
        }
        return fixtures
    }
}

// MARK: - Networking

nonisolated struct PDCHTTP {
    let session: URLSession
    let requestTimeout: TimeInterval

    static let fixturesBase = URL(string: "https://fixtures.darts.web.gc.pdcservices.co.uk/v2")!
    /// The API's largest page.
    static let pageSize = 1000
    /// A month runs to a few hundred matches; this only bounds a feed that
    /// keeps promising more.
    private static let maxPages = 10

    static func monthURL(_ month: PDCMonth, page: Int) -> URL {
        pageURL(
            fixturesBase,
            pageSize: pageSize,
            filters: ["startDate:gte:\(month.firstDayString)", "startDate:lte:\(month.lastDayString)"],
            page: page
        )
    }

    static func pageURL(_ base: URL, pageSize: Int, filters: [String], page: Int) -> URL {
        var items = [URLQueryItem(name: "page.size", value: String(pageSize))]
        items += filters.map { URLQueryItem(name: "filter", value: $0) }
        if page > 1 { items.append(URLQueryItem(name: "page.number", value: String(page))) }
        return base.appending(queryItems: items)
    }

    /// Every fixture dated in `month`, paged; `nil` if any page fails.
    func monthFixtures(_ month: PDCMonth) async -> [PDCListed<PDCFixture>]? {
        await pages(pageSize: Self.pageSize, maxPages: Self.maxPages, label: "fixture in \(month.firstDayString)") { page in
            Self.monthURL(month, page: page)
        }
    }

    /// Every resource of a paged list; `nil` if any page fails.
    func pages<Attributes: Decodable>(
        pageSize: Int,
        maxPages: Int,
        label: String,
        url: (Int) -> URL
    ) async -> [PDCListed<Attributes>]? {
        var listed: [PDCListed<Attributes>] = []
        for page in 1 ... maxPages {
            guard let response: PDCListResponse<Attributes> = await fetch(url(page)), let entries = response.data
            else { return nil }
            let readable = entries.compactMap { entry -> PDCListed<Attributes>? in
                guard let resource = entry.value, let id = resource.id?.stringValue.flatMap(SportsParsing.nonEmpty),
                      let attributes = resource.attributes
                else { return nil }
                return PDCListed(id: id, attributes: attributes)
            }
            // Entries that are all unreadable are a changed format, not an empty list.
            guard entries.isEmpty || !readable.isEmpty else {
                Logger.network.warning("PDC: no readable \(label, privacy: .public)")
                return nil
            }
            listed += readable
            let hasMore = response.meta?.totalCount.map { page * pageSize < $0 } ?? (response.links?.next != nil)
            guard hasMore, !entries.isEmpty else { break }
        }
        return listed
    }

    func fetch<T: Decodable>(_ url: URL) async -> T? {
        await SportsHTTP.fetch(url, session: session, timeout: requestTimeout, ignoringCache: true, label: "PDC")
    }
}
