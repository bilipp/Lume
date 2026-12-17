//
//  SportsChannelResolver.swift
//  Lume
//
//  Resolves a batch of `SportsFixture`s to the channels in the viewer's own
//  playlists that carry them, entirely off the main thread. Modelled on
//  `ChannelEPGLoader`/`EPGGuideLoader`: it runs on its own `ModelContext` inside
//  a detached task, bounds every fetch, and returns plain `Sendable` value
//  snapshots so nothing managed crosses back to the caller.
//
//  Three passes, in this order because each is cheaper than the last only once
//  the earlier ones have narrowed the work:
//   1. One scoped fetch of candidate `LiveStream`s across *all* playlists —
//      hidden channels and parental-/user-restricted categories excluded in
//      SQLite, not in Swift.
//   2. One `EPGListing` fetch per kickoff window (merged where fixtures
//      overlap), bounded by the candidate channel ids too — never the
//      unscoped time-only scan that froze the guide.
//   3. Matching in Swift, via the pure `SportsMatcher` token logic, plus the
//      viewer's remembered picks and a channel-name fallback — run only on the
//      channels `CandidateIndex` finds for each fixture (see
//      SportsChannelResolver+Index.swift).
//

import Foundation
import SwiftData

// MARK: - Result value types

/// Why a channel was offered for a fixture, ordered by confidence. Its `rank`
/// is the sort key — a lower rank is a stronger signal.
nonisolated enum ResolvedChannelSource: String, Codable, Hashable {
    /// The viewer pinned this channel for the competition.
    case userPick
    /// The EPG programme names both teams together in its title or sub-title —
    /// the fixture line itself.
    case epgTitleSubtitle
    /// The EPG programme names both teams, but split across the title and
    /// sub-title rather than together in one field.
    case epgSingleField
    /// The programme's description names both teams — a multi-game
    /// conference ("Sonntags-Konferenz, 6. Spieltag") whose title says nothing
    /// about this fixture but whose body lists it among the games carried.
    case epgDescription
    /// No EPG match; the channel's own name names both teams
    /// ("DAZN 5 | Bayern vs Dortmund").
    case channelName
    /// An umbrella programme for the whole tour, on air at the start, that
    /// names no match ("Live ATP & WTA: Die Topspiele des Tages"). It may or
    /// may not show this one, so it is offered but never one-tap.
    case epgCompetition

    var rank: Int {
        switch self {
        case .userPick: 0
        case .epgTitleSubtitle: 1
        case .epgSingleField: 2
        case .epgDescription: 3
        case .channelName: 4
        case .epgCompetition: 5
        }
    }
}

/// A plain snapshot of the fields a resolved channel row needs — enough to
/// render the picker and to re-fetch the `LiveStream` by `id` when the viewer
/// chooses to watch.
nonisolated struct ResolvedStreamSummary: Codable, Hashable {
    let id: String
    let name: String
    let streamIcon: String?
    let epgChannelId: String?
}

/// One channel that can carry a fixture, with why and how well it matched.
nonisolated struct ResolvedChannel: Codable, Hashable, Identifiable {
    let stream: ResolvedStreamSummary
    let playlistID: UUID
    /// The matched EPG programme's title, when the match came from the guide.
    let matchedTitle: String?
    /// The matched programme's start, when known.
    let matchedStart: Date?
    /// Weighted match score, used to order channels within a `source` tier.
    let score: Int
    let source: ResolvedChannelSource
    /// True only when this is the single channel at the strongest tier for its
    /// fixture — the one case a live card offers one-tap playback.
    var isConfident: Bool

    var id: String {
        stream.id
    }
}

// MARK: - Resolver

nonisolated enum SportsChannelResolver {
    /// A visible channel plus the pre-normalised name the channel-name fallback
    /// matches against — built once in pass 1 so a wide fixture batch doesn't
    /// re-fold the same names per fixture.
    struct Channel {
        let summary: ResolvedStreamSummary
        let playlistID: UUID
        let nameHaystack: String
        /// `SportsChannelPicks.channelKey`, folded once here rather than per
        /// fixture.
        let key: String
    }

    /// The `EPGListing` fetch shape, exposed for the query-shape contract test.
    /// Bounded by the kickoff window *and* the candidate channel ids. Unlike the
    /// guide loaders it does fetch `listingDescription`: a conference programme
    /// only names its games there, and the window keeps the row count small.
    nonisolated static func epgCandidateDescriptor(
        channelIds: [String],
        windowStart: Date,
        windowEnd: Date
    ) -> FetchDescriptor<EPGListing> {
        var descriptor = FetchDescriptor<EPGListing>(
            predicate: #Predicate {
                channelIds.contains($0.channelId) && $0.start < windowEnd && $0.end > windowStart
            },
            // No SQL sort: every window's rows would go through a temp B-tree
            // no index serves. `buildGuide` orders each channel's handful of
            // rows by start instead, which is all the matchers read in order.
            sortBy: []
        )
        descriptor.propertiesToFetch = [
            \.channelId, \.title, \.subtitle, \.category, \.listingDescription, \.start, \.end
        ]
        return descriptor
    }

    /// The candidate-channel fetch shape: every visible channel across all
    /// playlists, hidden channels and excluded categories dropped in SQLite.
    nonisolated static func candidateStreamDescriptor(
        restriction: ContentRestriction
    ) -> FetchDescriptor<LiveStream> {
        // Optionals so the predicate can test the optional `categoryId` directly
        // against the excluded set — the pattern `LiveChannelNavigator` uses.
        let excluded = Set(restriction.excludedCategoryIDs.map(String?.some))
        let filters = !excluded.isEmpty
        var descriptor = FetchDescriptor<LiveStream>(
            predicate: #Predicate {
                !$0.isHidden && (!filters || $0.categoryId == nil || !excluded.contains($0.categoryId))
            }
        )
        descriptor.propertiesToFetch = [\.id, \.name, \.streamIcon, \.epgChannelId, \.categoryId]
        return descriptor
    }

    /// Resolves `fixtures` to the channels carrying them, keyed by `fixture.id`.
    ///
    /// `restriction` defaults to permissive so the two-pass fetch is callable in
    /// isolation; the hub passes the active viewer's restriction so a child
    /// profile never sees a locked category's channel. `picks` is read once, up
    /// front, into a `Sendable` snapshot so no `UserDefaults`-bearing value has
    /// to cross into the detached task. `cache` is the process-wide one; tests
    /// that assert on caching pass their own, since it holds one generation and
    /// any other resolve running in parallel replaces it.
    nonisolated static func resolve(
        container: ModelContainer,
        fixtures: [SportsFixture],
        now _: Date,
        restriction: ContentRestriction = ContentRestriction(),
        picks: SportsChannelPicks = SportsChannelPicks(),
        cache: ResolveCache = .shared
    ) async -> [String: [ResolvedChannel]] {
        // A finished game has nothing left to watch; skip it before the guide scan.
        let fixtures = fixtures.filter { $0.status.state != .final }
        guard !fixtures.isEmpty else { return [:] }
        let pickIndex = picks.snapshot()

        // Detached to keep `.utility` priority, with the caller's cancellation
        // forwarded: `.task(id:)` restarts a resolve whenever the fixture set
        // or the sync state flips, and a detached task used to run each
        // superseded one to completion.
        let task = Task.detached(priority: .utility) { () -> [String: [ResolvedChannel]] in
            let interval = Perf.begin(.sportsChannelResolve)
            defer { Perf.end(interval) }

            let context = ModelContext(container)
            let generation = CacheGeneration(container: container, context: context, restriction: restriction, picks: pickIndex)
            let hits = cache.lookup(fixtures, generation: generation)
            let misses = fixtures.filter { hits[$0.id] == nil }
            guard !misses.isEmpty else { return hits }

            // Pass 1 — candidate channels across all playlists.
            let streams = (try? context.fetch(candidateStreamDescriptor(restriction: restriction))) ?? []
            guard !streams.isEmpty, !Task.isCancelled else { return hits }
            let (channels, channelIds) = buildChannels(from: streams)

            // Pass 2 — the guide around each uncached kickoff, not the span
            // between the earliest and the latest one.
            let guide = buildGuide(context: context, channelIds: channelIds, windows: guideWindows(for: misses))
            guard !Task.isCancelled else { return hits }

            // Pass 3 — match each fixture against the channels that can match it.
            let index = CandidateIndex(channels: channels, guide: guide, pickIndex: pickIndex)
            var resolved: [String: [ResolvedChannel]] = [:]
            for fixture in misses {
                guard !Task.isCancelled else { return hits }
                let homeTokens = fixture.home.map { SportsMatcher.tokens(for: $0.team) }
                let awayTokens = fixture.away.map { SportsMatcher.tokens(for: $0.team) }
                let candidateIndices = index.candidates(for: fixture, homeTokens: homeTokens, awayTokens: awayTokens)
                resolved[fixture.id] = resolveOne(
                    fixture: fixture,
                    channels: candidateIndices.map { channels[$0] },
                    guide: guide,
                    pickIndex: pickIndex,
                    homeTokens: homeTokens,
                    awayTokens: awayTokens
                )
            }
            cache.store(resolved, for: misses, generation: generation)
            return hits.merging(resolved) { cached, _ in cached }
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Maps candidate `LiveStream`s to `Channel`s (with normalized name
    /// haystacks) and collects their non-empty EPG channel ids for the Pass 2
    /// fetch.
    private nonisolated static func buildChannels(
        from streams: [LiveStream]
    ) -> (channels: [Channel], channelIds: Set<String>) {
        var channels: [Channel] = []
        channels.reserveCapacity(streams.count)
        var channelIds: Set<String> = []
        for stream in streams {
            guard let playlistID = UUID(uuidString: String(stream.id.prefix(36))) else { continue }
            channels.append(Channel(
                summary: ResolvedStreamSummary(
                    id: stream.id,
                    name: stream.name,
                    streamIcon: stream.streamIcon,
                    epgChannelId: stream.epgChannelId
                ),
                playlistID: playlistID,
                nameHaystack: SportsMatcher.normalize(stream.name),
                key: SportsChannelPicks.channelKey(epgChannelId: stream.epgChannelId, name: stream.name)
            ))
            if let cid = stream.epgChannelId, !cid.isEmpty { channelIds.insert(cid) }
        }
        return (channels, channelIds)
    }

    /// An EPG candidate with its title, subtitle and the head of its description
    /// normalized once at guide-build time, so `bestEPGHit` reuses them across
    /// every fixture sharing the channel rather than re-normalizing per fixture.
    struct NormalizedCandidate {
        let title: String
        let normalizedTitle: String
        let normalizedSubtitle: String
        let normalizedDescription: String
        let start: Date
        let end: Date
    }

    /// How much of a description is searched. A conference body lists its games
    /// up front ("Der 6. Spieltag mit Hannover 96 - VfL Bochum, …"); the tail is
    /// commentators and filler.
    private static let descriptionScanLength = 400

    /// Runs one bounded EPG fetch per kickoff window and groups the listings by
    /// channel id, folding each listing's title, subtitle and description once.
    private nonisolated static func buildGuide(
        context: ModelContext,
        channelIds: Set<String>,
        windows: [ClosedRange<Date>]
    ) -> [String: [NormalizedCandidate]] {
        guard !channelIds.isEmpty else { return [:] }
        let ids = Array(channelIds)
        let listings = windows.flatMap { window in
            (try? context.fetch(epgCandidateDescriptor(
                channelIds: ids, windowStart: window.lowerBound, windowEnd: window.upperBound
            ))) ?? []
        }
        var guide: [String: [NormalizedCandidate]] = [:]
        for listing in listings {
            guide[listing.channelId, default: []].append(NormalizedCandidate(
                title: listing.title,
                normalizedTitle: SportsMatcher.normalize(listing.title),
                normalizedSubtitle: SportsMatcher.normalize(listing.subtitle ?? ""),
                normalizedDescription: SportsMatcher.normalize(
                    String(listing.listingDescription.prefix(descriptionScanLength))
                ),
                start: listing.start,
                end: listing.end
            ))
        }
        for channelId in guide.keys {
            guide[channelId]?.sort { $0.start < $1.start }
        }
        return guide
    }

    // MARK: - Per-fixture matching

    /// The best EPG signal for one channel and fixture.
    private struct EPGHit {
        let score: Int
        let inOneField: Bool
        /// Both teams were found only in the description — a conference.
        let descriptionOnly: Bool
        let title: String
        let start: Date
    }

    private static func resolveOne(
        fixture: SportsFixture,
        channels: [Channel],
        guide: [String: [NormalizedCandidate]],
        pickIndex: [String: String],
        homeTokens: Set<String>? = nil,
        awayTokens: Set<String>? = nil
    ) -> [ResolvedChannel] {
        guard let home = fixture.home?.team, let away = fixture.away?.team else {
            // A race session has no two teams; it matches on series and session.
            let race = resolveRace(fixture: fixture, channels: channels, guide: guide, pickIndex: pickIndex)
            return ranked(race, kickoff: fixture.startDate)
        }
        let homeTokens = homeTokens ?? SportsMatcher.tokens(for: home)
        let awayTokens = awayTokens ?? SportsMatcher.tokens(for: away)
        guard !homeTokens.isEmpty, !awayTokens.isEmpty else { return [] }

        let homePaddedTokens = homeTokens.map { " \($0) " }
        let awayPaddedTokens = awayTokens.map { " \($0) " }

        let context = FixtureMatchContext(
            competitionKey: fixture.leagueId,
            homePaddedTokens: homePaddedTokens,
            awayPaddedTokens: awayPaddedTokens,
            kickoff: fixture.startDate,
            fixture: fixture
        )

        var memoizedHits = MemoizedGuideHits()
        var resolved: [ResolvedChannel] = []
        for channel in channels {
            if let match = matchChannel(
                channel,
                context: context,
                guide: guide,
                pickIndex: pickIndex,
                memoizedHits: &memoizedHits
            ) {
                resolved.append(match)
            }
        }

        return ranked(resolved, kickoff: context.kickoff)
    }

    /// Orders channels by tier, then score, then proximity to kickoff, and marks
    /// the leader confident only when it holds the strongest tier alone.
    private static func ranked(_ channels: [ResolvedChannel], kickoff: Date) -> [ResolvedChannel] {
        var resolved = channels.sorted { lhs, rhs in
            if lhs.source.rank != rhs.source.rank { return lhs.source.rank < rhs.source.rank }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return gap(lhs, kickoff) < gap(rhs, kickoff)
        }
        if let best = resolved.first, best.source != .epgCompetition {
            let bestRank = best.source.rank
            let atBest = resolved.prefix { $0.source.rank == bestRank }.count
            if atBest == 1 { resolved[0].isConfident = true }
        }
        return resolved
    }

    /// The pre-padded tokens, competition and kickoff a channel is scored against —
    /// bundled so `matchChannel` stays within the parameter-count limit.
    private struct FixtureMatchContext {
        let competitionKey: String
        let homePaddedTokens: [String]
        let awayPaddedTokens: [String]
        let kickoff: Date
        let fixture: SportsFixture
    }

    /// Memoized guide hit and umbrella results for one fixture resolve, avoiding
    /// re-evaluating the same EPG channel listings across quality clones or shared guides.
    private struct MemoizedGuideHits {
        private var epgHits: [String: EPGHit] = [:]
        private var epgMisses: Set<String> = []
        private var umbrellaHits: [String: CompetitionHit] = [:]
        private var umbrellaMisses: Set<String> = []

        mutating func epgHit(
            for channelId: String,
            compute: () -> EPGHit?
        ) -> EPGHit? {
            if let hit = epgHits[channelId] { return hit }
            if epgMisses.contains(channelId) { return nil }
            if let hit = compute() {
                epgHits[channelId] = hit
                return hit
            } else {
                epgMisses.insert(channelId)
                return nil
            }
        }

        mutating func umbrellaHit(
            for channelId: String,
            compute: () -> CompetitionHit?
        ) -> CompetitionHit? {
            if let hit = umbrellaHits[channelId] { return hit }
            if umbrellaMisses.contains(channelId) { return nil }
            if let hit = compute() {
                umbrellaHits[channelId] = hit
                return hit
            } else {
                umbrellaMisses.insert(channelId)
                return nil
            }
        }
    }

    /// Scores one channel against a fixture, returning the resolved channel or
    /// `nil` when it carries neither a user pick, an EPG hit, nor a name match.
    private static func matchChannel(
        _ channel: Channel,
        context: FixtureMatchContext,
        guide: [String: [NormalizedCandidate]],
        pickIndex: [String: String],
        memoizedHits: inout MemoizedGuideHits
    ) -> ResolvedChannel? {
        let isPick = pickIndex[
            SportsChannelPicks.compositeKey(competitionKey: context.competitionKey, channelKey: channel.key)
        ] != nil

        let epg: EPGHit?
        if let epgId = channel.summary.epgChannelId, !epgId.isEmpty {
            epg = memoizedHits.epgHit(for: epgId) {
                guide[epgId].flatMap {
                    bestEPGHit(
                        in: $0,
                        homePaddedTokens: context.homePaddedTokens,
                        awayPaddedTokens: context.awayPaddedTokens,
                        kickoff: context.kickoff
                    )
                }
            }
        } else {
            epg = nil
        }

        let nameMatched = teamPresent(context.homePaddedTokens, in: channel.nameHaystack)
            && teamPresent(context.awayPaddedTokens, in: channel.nameHaystack)

        let source: ResolvedChannelSource
        let score: Int
        if isPick {
            source = .userPick
            score = pickScoreBase + (epg?.score ?? 0)
        } else if let epg {
            source = epg.descriptionOnly ? .epgDescription : (epg.inOneField ? .epgTitleSubtitle : .epgSingleField)
            score = epg.score
        } else if nameMatched {
            source = .channelName
            score = nameMatchScore
        } else if let epgId = channel.summary.epgChannelId,
                  !epgId.isEmpty,
                  let umbrella = memoizedHits.umbrellaHit(for: epgId, compute: {
                      guide[epgId].flatMap { competitionHit(in: $0, fixture: context.fixture) }
                  })
        {
            return ResolvedChannel(
                stream: channel.summary,
                playlistID: channel.playlistID,
                matchedTitle: umbrella.title,
                matchedStart: umbrella.start,
                score: umbrella.score,
                source: .epgCompetition,
                isConfident: false
            )
        } else {
            return nil
        }

        return ResolvedChannel(
            stream: channel.summary,
            playlistID: channel.playlistID,
            matchedTitle: epg?.title,
            matchedStart: epg?.start,
            score: score,
            source: source,
            isConfident: false
        )
    }

    /// The best-scoring EPG programme for a channel within the kickoff window,
    /// or `nil` when none names both teams. `inOneField` is set when both teams
    /// appear together in the title or the sub-title (the fixture line), the
    /// stronger tier; a programme that names them only in its description — a
    /// conference — still qualifies, as the weakest EPG tier.
    private static func bestEPGHit(
        in candidates: [NormalizedCandidate],
        homePaddedTokens: [String],
        awayPaddedTokens: [String],
        kickoff: Date
    ) -> EPGHit? {
        let windowStart = kickoff.addingTimeInterval(-SportsMatcher.leadTime)
        let windowEnd = kickoff.addingTimeInterval(SportsMatcher.lateStart)

        var best: EPGHit?
        for candidate in candidates {
            guard candidate.start >= windowStart, candidate.start <= windowEnd else { continue }
            let title = candidate.normalizedTitle
            let subtitle = candidate.normalizedSubtitle
            let description = candidate.normalizedDescription

            let homeInTitle = teamPresent(homePaddedTokens, in: title)
            let homeInSub = teamPresent(homePaddedTokens, in: subtitle)
            let awayInTitle = teamPresent(awayPaddedTokens, in: title)
            let awayInSub = teamPresent(awayPaddedTokens, in: subtitle)
            let homeInHeadline = homeInTitle || homeInSub
            let awayInHeadline = awayInTitle || awayInSub
            let homeInBody = homeInHeadline || teamPresent(homePaddedTokens, in: description)
            let awayInBody = awayInHeadline || teamPresent(awayPaddedTokens, in: description)
            guard homeInBody, awayInBody else { continue }

            let inOneField = (homeInTitle && awayInTitle) || (homeInSub && awayInSub)
            let descriptionOnly = !(homeInHeadline && awayInHeadline)
            let score = (homeInSub ? subtitleWeight : 0) + (awayInSub ? subtitleWeight : 0)
                + (homeInTitle ? titleWeight : 0) + (awayInTitle ? titleWeight : 0)
                + (descriptionOnly ? descriptionWeight : 0)
            let hit = EPGHit(
                score: score,
                inOneField: inOneField,
                descriptionOnly: descriptionOnly,
                title: candidate.title,
                start: candidate.start
            )

            if isBetterHit(hit, than: best, kickoff: kickoff) { best = hit }
        }
        return best
    }

    private static func isBetterHit(_ lhs: EPGHit, than rhs: EPGHit?, kickoff: Date) -> Bool {
        guard let rhs else { return true }
        if lhs.descriptionOnly != rhs.descriptionOnly { return !lhs.descriptionOnly }
        if lhs.inOneField != rhs.inOneField { return lhs.inOneField }
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        return abs(lhs.start.timeIntervalSince(kickoff)) < abs(rhs.start.timeIntervalSince(kickoff))
    }

    private static func gap(_ channel: ResolvedChannel, _ kickoff: Date) -> TimeInterval {
        guard let start = channel.matchedStart else { return .greatestFiniteMagnitude }
        return abs(start.timeIntervalSince(kickoff))
    }

    /// A team is present when any distinctive token appears as a whole word.
    /// `haystack` must already be `SportsMatcher.normalize`d (space-padded).
    /// `paddedTokens` are pre-padded with spaces (e.g. " \(token) ").
    private static func teamPresent(_ paddedTokens: [String], in haystack: String) -> Bool {
        paddedTokens.contains { haystack.contains($0) }
    }

    // Mirror `SportsMatcher`'s field weights so the EPG tier ordering agrees
    // with the matcher's own scoring; a user pick outscores any EPG match, and
    // a channel-name-only hit is the weakest positive signal.
    static let subtitleWeight = 3
    static let titleWeight = 2
    static let descriptionWeight = 1
    static let pickScoreBase = 1000
    static let nameMatchScore = 1
}
