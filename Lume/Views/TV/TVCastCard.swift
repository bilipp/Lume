//
//  TVCastCard.swift
//  Lume
//

#if os(tvOS)

    import SwiftUI

    /// A cast member's card, opening their person page. Takes plain values:
    /// re-enrichment deletes and reinserts `CastMember` rows.
    struct TVCastLink: View {
        let route: PersonRoute
        let role: String?

        var body: some View {
            NavigationLink(value: route) {
                card
            }
            .buttonStyle(TVCardButtonStyle())
            .accessibilityHint(Text("person.cast.hint"))
        }

        private var card: some View {
            VStack(spacing: 14) {
                ProfileImage(
                    path: route.profilePath,
                    size: "w342",
                    maxPixelSize: 160,
                    placeholderFill: Color.white.opacity(0.08),
                    iconFont: .system(size: 56),
                    iconStyle: Color.white.opacity(0.5)
                )
                .frame(width: TVDetailMetrics.castAvatar, height: TVDetailMetrics.castAvatar)
                .clipShape(Circle())

                VStack(spacing: 4) {
                    Text(route.name)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let role, !role.isEmpty {
                        Text(role)
                            .font(.system(size: 22))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
                .frame(width: TVDetailMetrics.castCardWidth)
            }
        }
    }

#endif
