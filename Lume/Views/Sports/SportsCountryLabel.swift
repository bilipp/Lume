//
//  SportsCountryLabel.swift
//  Lume
//

import SwiftUI

/// A darts player's country as a small capsule under their name on the game
/// page, where the portrait takes the place of the flag. Draws nothing for a
/// team or a player without one.
struct SportsCountryLabel: View {
    let team: SportsTeam

    var body: some View {
        if let country = team.countryName {
            Text(verbatim: country)
                .font(Metrics.font)
                .foregroundStyle(Metrics.foreground)
                .lineLimit(1)
                .padding(.horizontal, Metrics.horizontalPadding)
                .padding(.vertical, Metrics.verticalPadding)
                .background(Metrics.fill, in: Capsule())
        }
    }

    private enum Metrics {
        #if os(tvOS)
            static let font = Font.system(size: 22, weight: .semibold)
            static let foreground = Color.white.opacity(0.75)
            static let fill = Color.white.opacity(0.12)
            static let horizontalPadding: CGFloat = 14
            static let verticalPadding: CGFloat = 5
        #else
            static let font = Font.caption.weight(.medium)
            static let foreground = Color.secondary
            static let fill = Color.secondary.opacity(0.14)
            static let horizontalPadding: CGFloat = 8
            static let verticalPadding: CGFloat = 3
        #endif
    }
}
