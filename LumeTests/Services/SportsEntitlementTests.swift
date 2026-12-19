//
//  SportsEntitlementTests.swift
//  LumeTests
//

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
}
