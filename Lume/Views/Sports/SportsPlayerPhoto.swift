//
//  SportsPlayerPhoto.swift
//  Lume
//

import SwiftUI

/// A player's portrait in a circle, or their flag (`TeamCrest`) when there is
/// no portrait or it fails to load.
struct SportsPlayerPhoto: View {
    let team: SportsTeam
    let size: CGFloat

    var body: some View {
        if let photoURL = team.photoURL {
            CachedAsyncImage(url: photoURL, maxPixelSize: size * 2) { phase in
                switch phase {
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size, alignment: .top)
                        .background(.quaternary)
                        .clipShape(Circle())
                default:
                    TeamCrest(team: team, size: size)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        } else {
            TeamCrest(team: team, size: size)
        }
    }
}
