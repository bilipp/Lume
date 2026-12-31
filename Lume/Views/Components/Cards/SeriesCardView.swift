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
    @Environment(\.precomputedWatchedSeriesIDs) private var precomputedWatched
    @State private var isFullyWatched = false

    private var watched: Bool {
        let localWatched = precomputedWatched?.contains(series.id) ?? isFullyWatched
        return localWatched || series.titleGroupKey.flatMap { groupStates.series[$0] }?.isWatched == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PosterCardMetrics.titleSpacing) {
            // Cover
            CachedAsyncImage(
                url: TMDBClient.upgradedPosterURL(URL(string: series.cover ?? "")),
                maxPixelSize: PosterCardMetrics.posterHeight
            ) { phase in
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
            .watchedBadge(watched)
            // `.task` restarts on every appear, so the badge catches up after
            // episodes are marked watched on the detail screen. Runs on a
            // background `ModelContext` when not already precomputed for the row.
            .task(id: series.id) {
                guard precomputedWatched == nil else { return }
                let seriesID = series.id
                let container = modelContext.container
                let done = await Task.detached(priority: .utility) {
                    SeriesEpisodeProgress.allEpisodesWatched(seriesID: seriesID, in: ModelContext(container))
                }.value
                if !Task.isCancelled { isFullyWatched = done }
            }
            .clipShape(RoundedRectangle(cornerRadius: PosterCardMetrics.cornerRadius))
            // A shadow applied after clipShape forces an offscreen render pass per
            // card every frame. On tvOS the focus style already supplies depth and
            // a 2pt shadow is invisible on the 10-foot UI, so we skip it there.
            #if !os(tvOS)
                .shadow(radius: 2)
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
