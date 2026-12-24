//
//  PersonRoute.swift
//  Lume
//

import SwiftUI

/// Pushes a cast member's person page. Carries plain values, never the
/// `CastMember` model: re-enrichment deletes and reinserts those rows, and a
/// held fault traps.
nonisolated struct PersonRoute: Hashable {
    let tmdbPersonId: Int
    let name: String
    let profilePath: String?
}

extension PersonRoute {
    init(member: CastMember) {
        self.init(tmdbPersonId: member.tmdbPersonId, name: member.name, profilePath: member.profilePath)
    }
}

extension View {
    /// Registered exactly once per tab stack (Home, Movies, Series, Search).
    func personDestination() -> some View {
        navigationDestination(for: PersonRoute.self) { route in
            PersonDetailView(route: route)
        }
    }
}
