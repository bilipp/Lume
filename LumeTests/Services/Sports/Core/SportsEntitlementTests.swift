//
//  SportsEntitlementTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

@MainActor
struct SportsEntitlementTests {
    @Test func `a request key changes with its value and with the entitlement`() {
        let locked = SportsRequestKey("game", allowsRequests: false)
        #expect(locked == SportsRequestKey("game", allowsRequests: false))
        #expect(locked != SportsRequestKey("game", allowsRequests: true))
        #expect(locked != SportsRequestKey("other", allowsRequests: false))
        #expect(SportsRequestKey("game").allowsRequests == SportsEntitlement.allowsRequests)
    }

    @Test func `a darts game page reloads when Lume Pro resolves and asks only for a result`() {
        let state = SportsFixtureState.final
        let locked = SportsRequestKey(state, allowsRequests: false)
        #expect(locked != SportsRequestKey(state, allowsRequests: true))
        #expect(match(state).hasEventDetail)
        #expect(!match(.scheduled).hasEventDetail)
    }

    private func match(_ state: SportsFixtureState) -> SportsFixture {
        SportsFixture(
            id: "1",
            leagueId: "pdc:darts/world-championship",
            leagueName: "",
            leagueAbbreviation: "",
            startDate: .now,
            status: SportsFixtureStatus(state: state)
        )
    }
}
