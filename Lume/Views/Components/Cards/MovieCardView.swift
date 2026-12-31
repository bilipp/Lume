//
//  MovieCardView.swift
//  Lume
//
//  Card view for displaying a movie poster and title
//

import SwiftUI

struct MovieCardView: View {
    let movie: Movie
    /// Set by the category / genre grids so the card sizes to its cell rather
    /// than the fixed rail width — see `View.posterArtworkFrame(fillsWidth:)`.
    var fillsWidth: Bool = false
    /// What the title's other copies hold, looked up once per page by the
    /// surface. Absent shows this row's state alone.
    @Environment(\.titleGroupStates) private var groupStates
    #if os(macOS)
        @State private var isHovering = false
    #endif

    var body: some View {
        let badges = PosterBadgeMetadata.forMovie(movie)
        VStack(alignment: .leading, spacing: PosterCardMetrics.titleSpacing) {
            // Poster
            CachedAsyncImage(url: URL(string: movie.streamIcon ?? ""), maxPixelSize: PosterCardMetrics.posterHeight) { phase in
                switch phase {
                case .empty:
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .overlay {
                            ProgressView()
                        }
                case let .success(image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .failure:
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .overlay {
                            Image(systemName: "film")
                                .foregroundStyle(.secondary)
                                .font(.largeTitle)
                        }
                @unknown default:
                    EmptyView()
                }
            }
            .posterArtworkFrame(fillsWidth: fillsWidth)
            #if os(macOS)
                .posterBadges(badges, isHovered: isHovering)
            #else
                .posterBadges(badges)
            #endif
            .watchedBadge(movie.isWatched || movie.titleGroupKey.flatMap { groupStates.movies[$0] }?.isWatched == true)
            .clipShape(RoundedRectangle(cornerRadius: PosterCardMetrics.cornerRadius))
            // A shadow applied after clipShape forces an offscreen render pass per
            // card every frame. On tvOS the focus style already supplies depth and
            // a 2pt shadow is invisible on the 10-foot UI, so we skip it there.
            #if !os(tvOS)
                .shadow(radius: 2)
            #endif
            #if os(macOS)
                .onHover { isHovering = $0 }
            #endif

            // Title
            Text(movie.name)
                .font(PosterCardMetrics.titleFont)
                // Reserve both lines so a one-line title keeps the card as tall
                // as a wrapped one: the rails and grids centre cards vertically,
                // so a shorter card shifted its poster out of line (#269).
                .lineLimit(2, reservesSpace: true)
                .posterTitleFrame(fillsWidth: fillsWidth)
        }
    }
}

#Preview("Basic") {
    MovieCardView(
        movie: Movie(
            id: "preview-1",
            streamId: 1,
            name: "Sample Movie",
            streamIcon: nil
        )
    )
}

#Preview("With Poster") {
    MovieCardView(
        movie: Movie(
            id: "preview-2",
            streamId: 2,
            name: "The Matrix",
            streamIcon: "https://image.tmdb.org/t/p/w185/f89U3ADr1oiB1s9GkdPOEpXUk5H.jpg",
            rating: 8.7,
            rating5Based: 4.4
        )
    )
}

#Preview("With TMDB") {
    let movie = Movie(
        id: "preview-3",
        streamId: 3,
        name: "Inception",
        streamIcon: "https://image.tmdb.org/t/p/w185/oYuLEt3zVCKq57qu2F8dT7NIa6f.jpg",
        rating: 8.8,
        rating5Based: 4.5
    )
    movie.tmdbId = 27205
    movie.contentRating = "PG-13"
    movie.plot = "A thief who steals corporate secrets through dream-sharing technology."
    return MovieCardView(movie: movie)
}
