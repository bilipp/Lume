//
//  TVPosterLink.swift
//  Lume
//

#if os(tvOS)

    import SwiftUI

    /// A poster card that opens a library title's detail page, for the rails of
    /// the tvOS detail and person pages.
    struct TVPosterLink: View {
        let item: HomeMediaItem
        var title: String?
        var imageURL: URL?
        var subtitle: String?

        var body: some View {
            switch item {
            case let .movie(movie):
                NavigationLink(value: movie) { card }
                    .buttonStyle(TVCardButtonStyle())
            case let .series(series):
                NavigationLink(value: series) { card }
                    .buttonStyle(TVCardButtonStyle())
            case .live:
                EmptyView()
            }
        }

        private var card: some View {
            TVPosterCard(title: title ?? item.title, imageURL: imageURL ?? item.imageURL, subtitle: subtitle)
        }
    }

#endif
