//
//  HomeView+Sports.swift
//  Lume
//
//  Home's side of the Sports Hub: whether the Sports rail has anything to render
//  (the empty-state check shares `SportsRailPlanner` with the rail itself) and
//  the warm that keeps it fed.
//
//  The warm lives on Home rather than inside `SportsHomeRail` on purpose. The
//  rail renders nothing at all while a followed league has no fixtures — which
//  is exactly the state that needs a fetch — so its own `onAppear` never fires
//  there and the row stayed empty for the whole session unless the viewer found
//  Settings › Sports › Refresh Now. The warm is keyed so it re-runs when the
//  entitlement or the followed set finally lands, and when the app returns to the
//  foreground. A rail that has cards refreshes itself as it scrolls into view, so
//  the warm sends nothing for it.
//

import SwiftUI

extension HomeView {
    /// Re-runs the Sports warm whenever something that could unblock it changes:
    /// the entitlement resolving (StoreKit answers after the first render), the
    /// followed set arriving (iCloud reconcile, profile switch) or the row being
    /// switched on.
    var sportsWarmKey: String {
        guard isSectionEnabled(.sports), premium.isPremium else { return "off" }
        return sportsFollows.follows.map(\.key).joined(separator: ",")
    }

    /// Loads the cached snapshots and, when the rail would still be empty,
    /// re-fetches anything missing or stale.
    func warmSports() {
        guard isSectionEnabled(.sports), premium.isPremium else { return }
        sportsStore.loadCached(
            leagueIds: SportsRailPlanner.displayLeagueIds(for: sportsFollows.follows)
        )
        guard !sportsRailHasContent else { return }
        SportsSyncService.shared.refreshIfStale()
    }

    /// Whether the Sports rail would render anything — the same rule the rail
    /// itself applies (`SportsRailPlanner`), so a viewer whose only Home content
    /// is followed-team fixtures (or the onboarding card) never sees the empty state.
    var sportsRailHasContent: Bool {
        let lockedRowShown = true
        guard isSectionEnabled(.sports) else { return false }
        return SportsRailPlanner.hasContent(
            isPremium: premium.isPremium,
            follows: sportsFollows.follows,
            store: sportsStore,
            lockedRowShown: lockedRowShown
        )
    }
}

extension View {
    /// Runs `perform` when Home appears, returns to the foreground or `key`
    /// changes, but never while Home is off screen: its tab stays alive there.
    func sportsWarm(key: String, perform: @escaping () -> Void) -> some View {
        modifier(SportsWarmModifier(key: key, perform: perform))
    }
}

/// Reads the foreground flag here rather than in `HomeView`, whose body would
/// otherwise re-render on every scene-phase change.
private struct SportsWarmModifier: ViewModifier {
    let key: String
    let perform: () -> Void
    @State private var isOnScreen = false

    func body(content: Content) -> some View {
        let activeKey = isOnScreen && SportsSyncService.shared.isForeground ? key : nil
        content
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
            .task(id: activeKey) {
                if activeKey != nil { perform() }
            }
    }
}
