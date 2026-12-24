//
//  PersonHeaderView.swift
//  Lume
//

#if !os(tvOS)
    import SwiftUI

    /// Photo, name and life details. Shows the route's name and photo before
    /// `details` arrive.
    struct PersonHeaderView: View {
        let name: String
        let profilePath: String?
        let details: TMDBPersonDetails?
        /// Off for restricted profiles.
        let showsLinks: Bool

        private static let photoSize = CGSize(width: 120, height: 180)

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    photo
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: name)
                            .font(.title2.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let department = details?.knownForDepartment {
                            PersonPageFormat.departmentText(department)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if let details {
                            facts(details)
                                .padding(.top, 6)
                        }
                    }
                }
                if showsLinks, let details {
                    links(details)
                }
            }
        }

        private var photo: some View {
            ProfileImage(
                path: profilePath,
                size: "h632",
                maxPixelSize: Self.photoSize.height,
                placeholderFill: Color.gray.opacity(0.25),
                iconFont: .largeTitle,
                iconStyle: .secondary
            )
            .frame(width: Self.photoSize.width, height: Self.photoSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
        }

        private func facts(_ details: TMDBPersonDetails) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(PersonPageFormat.facts(for: details), id: \.label) { row in
                    fact(LocalizedStringKey(row.label), value: Text(verbatim: row.value))
                }
            }
        }

        private func fact(_ label: LocalizedStringKey, value: Text) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                value
                    .font(.callout)
            }
            .accessibilityElement(children: .combine)
        }

        @ViewBuilder
        private func links(_ details: TMDBPersonDetails) -> some View {
            let imdb = PersonPageFormat.imdbURL(details.imdbId)
            let instagram = PersonPageFormat.instagramURL(details.instagramId)
            if imdb != nil || instagram != nil {
                HStack(spacing: 12) {
                    if let imdb {
                        Link(destination: imdb) {
                            Label { Text(verbatim: "IMDb") } icon: { Image(systemName: "arrow.up.right.square") }
                        }
                    }
                    if let instagram {
                        Link(destination: instagram) {
                            Label { Text(verbatim: "Instagram") } icon: { Image(systemName: "arrow.up.right.square") }
                        }
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }
#endif
