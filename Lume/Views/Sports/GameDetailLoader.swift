//
//  GameDetailLoader.swift
//  Lume
//
//  What the iOS/macOS and tvOS game-detail sheets load for their fixture: the
//  channels the presenter didn't hand over, the league table and the event detail.
//

import Foundation
import Observation
import SwiftData

@Observable
final class GameDetailLoader {
    private(set) var eventDetail: SportsEventDetail?
    private(set) var isLoadingDetail = false
    private(set) var channels: [ResolvedChannel] = []
    private var fetchedStandings: [SportsStandingRow] = []
    private let store = SportsStore.shared

    /// The store's table, else the one fetched here.
    func standings(for fixture: SportsFixture) -> [SportsStandingRow] {
        let cached = store.snapshot(for: fixture.leagueId)?.standings ?? []
        return cached.isEmpty ? fetchedStandings : cached
    }

    func resolveChannels(
        for fixture: SportsFixture,
        container: ModelContainer,
        restriction: ContentRestriction
    ) async {
        guard SportsCatalog.league(id: fixture.leagueId) != nil, fixture.status.state != .final else { return }
        channels = await SportsChannelResolver.resolve(
            container: container,
            fixtures: [fixture],
            now: Date(),
            restriction: restriction
        )[fixture.id] ?? []
    }

    /// Fetches the league table when the store holds none.
    func loadStandings(for fixture: SportsFixture, provider: any SportsDataProvider) async {
        guard SportsEntitlement.allowsRequests, standings(for: fixture).isEmpty,
              let league = SportsCatalog.league(id: fixture.leagueId) else { return }
        let rows = await (try? provider.standings(league: league)) ?? []
        guard !Task.isCancelled else { return }
        fetchedStandings = rows
    }

    /// Runs again whenever the game changes state or Lume Pro resolves. A failed or
    /// superseded request keeps the detail already on screen.
    func loadEventDetail(for fixture: SportsFixture, provider: any SportsDataProvider) async {
        let league = SportsCatalog.league(id: fixture.leagueId)
        isLoadingDetail = SportsEntitlement.allowsRequests && fixture.hasEventDetail
        guard isLoadingDetail, let league else { return }
        let detail = try? await provider.eventDetail(league: league, eventId: fixture.eventId)
        guard !Task.isCancelled else { return }
        isLoadingDetail = false
        if let detail { eventDetail = detail }
    }
}
