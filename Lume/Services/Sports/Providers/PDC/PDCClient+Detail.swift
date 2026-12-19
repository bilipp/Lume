//
//  PDCClient+Detail.swift
//  Lume
//
//  The PDC requests outside the fixtures feed: the rankings behind the darts
//  standings, the Tour Card holders the PDC Players league follows, and a
//  finished match's timeline. Split from `PDCClient.swift` to keep that file
//  under the length cap.
//

import Foundation

// MARK: - Mapping

nonisolated extension PDCClient {
    /// A ranking as player rows. The Order of Merit ranks on prize money, which
    /// goes in `extra` (`SportsStandingRow.prizeMoney`), never in `points`.
    static func mapRanking(_ ranking: PDCRanking, valueIsPrizeMoney: Bool) -> [SportsStandingRow] {
        (ranking.positions ?? []).enumerated().compactMap { index, entry in
            guard let position = entry.value, let participant = position.participant,
                  let player = mapPlayer(participant, fallbackID: nil, leagueId: "")
            else { return nil }
            var extra: [String: String] = [:]
            if let country = participant.countryCode.flatMap(SportsParsing.nonEmpty).flatMap(countryName) {
                extra["country"] = country
            }
            let value = position.value?.intValue
            if valueIsPrizeMoney, let value { extra[SportsStandingRow.prizeMoneyKey] = String(value) }
            if player.photoURL != nil { extra[SportsStandingRow.photoKey] = participant.media?.image }
            if player.logoURL != nil { extra[SportsStandingRow.flagKey] = participant.countryCode }
            return SportsStandingRow(
                id: player.teamId,
                kind: .player,
                teamId: player.teamId,
                name: player.name,
                rank: position.position ?? index + 1,
                points: valueIsPrizeMoney ? nil : value,
                extra: extra
            )
        }
    }

    /// Legs per set (sets-format matches only) and each player's 3-dart
    /// average, 180s, checkout percentage and highest checkout, or `nil` when
    /// the timeline has neither yet.
    static func mapTimeline(_ timeline: PDCTimeline) -> SportsEventDetail? {
        let sets: [SportsPeriodScore] = if timeline.resultMetric?.lowercased() == "sets" {
            (timeline.summary?.setScores ?? [])
                .compactMap { entry -> (number: Int, home: Int, away: Int)? in
                    guard let set = entry.value, let home = set.participant1Legs, let away = set.participant2Legs
                    else { return nil }
                    return (set.setNumber ?? 0, home, away)
                }
                .enumerated()
                .sorted { ($0.element.number, $0.offset) < ($1.element.number, $1.offset) }
                .map { SportsPeriodScore(home: $0.element.home, away: $0.element.away) }
        } else {
            []
        }
        let stats = matchStats(home: timeline.fixtureMeta?.participant1Data, away: timeline.fixtureMeta?.participant2Data)
        guard !sets.isEmpty || !stats.isEmpty else { return nil }
        return SportsEventDetail(teamStats: stats, periodScores: sets.isEmpty ? nil : sets)
    }

    private static func matchStats(home: PDCPlayerMatchStats?, away: PDCPlayerMatchStats?) -> [SportsTeamStat] {
        guard let home, let away else { return [] }
        let average = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        let count = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        let percent = FloatingPointFormatStyle<Double>.Percent.percent.precision(.fractionLength(0 ... 2))

        func stat(_ name: String, key: String, _ value: (PDCPlayerMatchStats) -> PDCFlexible?, display: (Double) -> String) -> SportsTeamStat? {
            guard let homeValue = value(home)?.doubleValue, let awayValue = value(away)?.doubleValue else { return nil }
            return SportsTeamStat(
                name: name,
                key: key,
                homeValue: homeValue,
                awayValue: awayValue,
                homeDisplay: display(homeValue),
                awayDisplay: display(awayValue)
            )
        }

        return [
            stat("3-dart average", key: "threeDartAverage", \.threeDartAverage) { $0.formatted(average) },
            stat("180s", key: "score180", \.score180) { $0.formatted(count) },
            stat("Checkout %", key: "checkoutPercentage", \.checkoutPercentage) { ($0 / 100).formatted(percent) },
            stat("Highest checkout", key: "highestCheckout", \.highestCheckout) { $0.formatted(count) }
        ].compactMap(\.self)
    }
}

nonisolated extension SportsStandingRow {
    static let prizeMoneyKey = "prizeMoney"

    /// A darts Order of Merit row's prize money in pounds sterling.
    var prizeMoney: Int? {
        extra[Self.prizeMoneyKey].flatMap { Int($0) }
    }

    /// The PDC image file name and the country code, not their URLs: a
    /// cached Order of Merit holds ~250 rows.
    static let photoKey = "photo"
    static let flagKey = "flag"

    /// A darts ranking row's player, carrying just the portrait and flag the
    /// standings draw; `nil` for every other row, which draws neither.
    var portraitPlayer: SportsTeam? {
        let photo = PDCClient.imageURL(extra[Self.photoKey])
        let flag = extra[Self.flagKey].flatMap { PDCClient.flagURL(countryCode: $0) }
        guard photo != nil || flag != nil else { return nil }
        return SportsTeam(
            leagueId: "",
            teamId: id,
            name: name,
            shortName: name,
            abbreviation: "",
            logoURL: flag,
            photoURL: photo
        )
    }
}

// MARK: - Networking

nonisolated extension PDCHTTP {
    private static let rankingsBase = URL(string: "https://rankings.darts.web.gc.pdcservices.co.uk/v2")!
    private static let participantsBase = URL(string: "https://participants.darts.web.gc.pdcservices.co.uk/v2/")!

    /// The world ranking: two years' prize money.
    static let orderOfMerit = "2YEAR"
    /// Above the Order of Merit's and the Tour Card's ~128 entries.
    static let listPageSize = 250
    private static let maxPlayerPages = 4

    static func premierLeague(year: Int) -> String {
        "PL-\(year)"
    }

    static func rankingURL(_ id: String) -> URL {
        rankingsBase.appending(path: id).appending(queryItems: [URLQueryItem(name: "page.size", value: String(listPageSize))])
    }

    static func timelineURL(fixtureId: String) -> URL {
        fixturesBase.appending(path: fixtureId).appending(path: "timeline")
    }

    static func tourCardHoldersURL(page: Int) -> URL {
        pageURL(participantsBase, pageSize: listPageSize, filters: ["isCurrentTourCardHolder:eq:1"], page: page)
    }

    /// The ranking, or `nil` when it could not be loaded.
    func ranking(_ id: String) async -> PDCRanking? {
        let response: PDCSingleResponse<PDCRanking>? = await fetch(Self.rankingURL(id))
        return response?.data?.attributes
    }

    func timeline(fixtureId: String) async -> PDCTimeline? {
        guard !fixtureId.isEmpty, fixtureId.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let response: PDCSingleResponse<PDCTimeline>? = await fetch(Self.timelineURL(fixtureId: fixtureId))
        return response?.data?.attributes
    }

    /// Every current Tour Card holder, paged; `nil` if any page fails.
    func tourCardHolders() async -> [PDCListed<PDCPlayer>]? {
        await pages(pageSize: Self.listPageSize, maxPages: Self.maxPlayerPages, label: "Tour Card holder") { page in
            Self.tourCardHoldersURL(page: page)
        }
    }
}
