//
//  SportsEntitlement.swift
//  Lume
//
//  Whether the app may call a sports provider at all: only with Lume Pro. One
//  check for every source (ESPN, EuroLeague, PDC); `SportsSyncService` and every
//  surface that leads to a sports request ask here.
//

import Foundation

nonisolated enum SportsEntitlement {
    /// Reads observable state, so a view body or `withObservationTracking` that
    /// uses it updates when the entitlement resolves.
    @MainActor static var allowsRequests: Bool {
        PremiumManager.shared.isPremium
    }
}

/// A `.task(id:)` key for a view that asks a provider: the load runs again when
/// `value` changes and when the entitlement resolves with the view already open.
nonisolated struct SportsRequestKey<Value: Equatable>: Equatable {
    let value: Value
    let allowsRequests: Bool

    init(_ value: Value, allowsRequests: Bool) {
        self.value = value
        self.allowsRequests = allowsRequests
    }

    @MainActor init(_ value: Value) {
        self.init(value, allowsRequests: SportsEntitlement.allowsRequests)
    }
}
