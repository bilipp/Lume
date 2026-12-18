//
//  SportsSyncService+Roster.swift
//  Lume
//
//  The roster a league's team list asks for when it is opened.
//

import Foundation

extension SportsSyncService {
    /// Fetches the league's teams and merges them into the store, unless the
    /// cached roster is fresh or Lume Pro is missing. `nil` when nothing new came.
    func refreshTeams(of league: SportsLeague, provider: any SportsDataProvider) async -> [SportsTeam]? {
        guard SportsEntitlement.allowsRequests,
              !Self.teamsCacheIsFresh(store.snapshot(for: league.id), now: Date()) else { return nil }
        let fetched = await (try? provider.teams(league: league)) ?? []
        guard !fetched.isEmpty else { return nil }
        store.mergeTeams(fetched, for: league.id)
        return fetched
    }
}
