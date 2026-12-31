//
//  SeriesCardView.swift
//  Lume
//
//  Card view for displaying a series cover and title
//

import SwiftData
import SwiftUI

struct SeriesCardView: View {
    let series: Series
    /// Set by the category / genre grids so the card sizes to its cell rather
    /// than the fixed rail width — see `View.posterArtworkFrame(fillsWidth:)`.
    var fillsWidth: Bool = false
    /// What the title's other copies hold, looked up once per page by the
    /// surface. Absent shows this row's state alone.
    @Environment(\.titleGroupStates) private var groupStates

    @Environment(\.modelContext) private var modelContext
    @State private var isFullyWatched = false
    #if os(macOS)
        @State private var isHovering = false
    #endif

    var body: some View {
        let badges = PosterBadgeMetadata.forSeries(series)
        VStack(alignment: .leading, spacing: PosterCardMetrics.titleSpacing) {
            // Cover
            CachedAsyncImage(url: URL(string: series.cover ?? ""), maxPixelSize: PosterCardMetrics.posterHeight) { phase in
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
                            Image(systemName: "tv")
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
            .watchedBadge(isFullyWatched || series.titleGroupKey.flatMap { groupStates.series[$0] }?.isWatched == true)
            // `.task` restarts on every appear, so the badge catches up after
            // episodes are marked watched on the detail screen.
            .task(id: series.id) {
                isFullyWatched = SeriesEpisodeProgress.allEpisodesWatched(seriesID: series.id, in: modelContext)
            }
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
            Text(series.name)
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
    SeriesCardView(
        series: Series(
            id: "preview-1",
            seriesId: 1,
            name: "Sample Series"
        )
    )
}

#Preview("With Cover") {
    SeriesCardView(
        series: Series(
            id: "preview-2",
            seriesId: 2,
            name: "Breaking Bad",
            cover: "https://image.tmdb.org/t/p/w185/ggFHVNu6YYI5L9T5f7jFpBZdXl.jpg",
            rating: "9.5"
        )
    )
}

#Preview("With TMDB") {
    let series = Series(
        id: "preview-3",
        seriesId: 3,
        name: "Stranger Things",
        cover: "https://image.tmdb.org/t/p/w185/49WJfeN0m4b6B1JYbMqG0Y6j6aM.jpg",
        rating: "8.7"
    )
    series.tmdbId = 66732
    series.contentRating = "TV-14"
    return SeriesCardView(series: series)
}
