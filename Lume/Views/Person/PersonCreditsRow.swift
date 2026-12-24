//
//  PersonCreditsRow.swift
//  Lume
//

#if !os(tvOS)
    import SwiftUI

    /// One filmography row. Library titles open their detail page; the others
    /// are dimmed and inert.
    struct PersonCreditsRow: View {
        let credits: [PersonCredits.Item]

        var body: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(credits) { credit in
                        cell(credit)
                    }
                }
                .padding(.horizontal, DetailMetrics.contentPadding)
            }
        }

        @ViewBuilder
        private func cell(_ credit: PersonCredits.Item) -> some View {
            switch credit.item {
            case let .movie(movie)?:
                NavigationLink(value: movie) { card(credit) }
                    .buttonStyle(.plain)
                    .detailCardHoverEffect(cornerRadius: 8)
            case let .series(series)?:
                NavigationLink(value: series) { card(credit) }
                    .buttonStyle(.plain)
                    .detailCardHoverEffect(cornerRadius: 8)
            case .live?, nil:
                card(credit)
                    .opacity(0.4)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(Text("person.notInLibrary"))
            }
        }

        private func card(_ credit: PersonCredits.Item) -> some View {
            DetailPosterCard(
                title: credit.entry.title,
                imageURL: TMDBClient.posterURL(credit.entry.posterPath) ?? credit.item?.imageURL,
                subtitle: credit.entry.character
            )
        }
    }
#endif
