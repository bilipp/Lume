//
//  SeriesEpisodeLoader.swift
//  Lume
//
//  Fetches the lazily-loaded episode list (Xtream, Stalker, media servers) for
//  the series detail screens, and decides when a cached list is pulled again.
//

import SwiftData
import SwiftUI

/// Loads a series' episodes from its provider and merges them into the view
/// context.
///
/// Each request runs in a task of its own, not in the caller's. A detail
/// screen's `.task` is cancelled whenever its id changes or the screen goes
/// away, and a cancelled `get_series_info` leaves the cache stale with nothing
/// to show for it; providers saw those as client aborts a few milliseconds in.
/// A call for a row that already has a request in flight joins that request.
@Observable
final class SeriesEpisodeLoader {
    private var inFlight: [String: Task<Bool, Never>] = [:]
    /// The row whose last manual refresh failed. Any later successful load of
    /// that row clears it.
    private(set) var failedRefreshSeriesID: String?

    func isLoading(_ series: Series) -> Bool {
        inFlight[series.id] != nil
    }

    func refreshFailed(for series: Series) -> Bool {
        failedRefreshSeriesID == series.id
    }

    /// Fetches `target`'s episodes and merges them in.
    ///
    /// - Returns: whether the provider answered. A failed fetch never reaches
    ///   `insertEpisodes`, which stamps the cache fresh.
    @discardableResult
    func load(_ target: Series, playlist: Playlist, context: ModelContext) async -> Bool {
        let task = inFlight[target.id] ?? start(target, playlist: playlist, context: context)
        return await task.value
    }

    /// A load the viewer asked for: a failure is remembered so the screen can
    /// say the check didn't go through.
    func refresh(_ target: Series, playlist: Playlist, context: ModelContext) async {
        let succeeded = await load(target, playlist: playlist, context: context)
        if !succeeded { failedRefreshSeriesID = target.id }
    }

    private func start(_ target: Series, playlist: Playlist, context: ModelContext) -> Task<Bool, Never> {
        let id = target.id
        let task = Task { [weak self] in
            defer { self?.inFlight[id] = nil }
            let manager = ContentSyncManager(modelContainer: context.container)
            guard let parsed = try? await manager.fetchEpisodes(
                seriesId: target.seriesId,
                seriesElementId: id,
                playlist: playlist
            ) else { return false }
            // The view's own context, attached to `target`, so its episodes
            // relationship (and the screen) update synchronously.
            target.insertEpisodes(parsed, into: context)
            if self?.failedRefreshSeriesID == id { self?.failedRefreshSeriesID = nil }
            return true
        }
        inFlight[id] = task
        return task
    }
}

#if os(iOS)
    extension View {
        /// Pull-to-refresh only where the provider can be asked for one series'
        /// episodes; an m3u list would spin and change nothing.
        @ViewBuilder
        func episodeRefreshable(_ enabled: Bool, action: @escaping () async -> Void) -> some View {
            if enabled {
                refreshable { await action() }
            } else {
                self
            }
        }
    }
#endif

/// What a detail screen's stale-cache refresh is keyed on. A sync that
/// finishes, or a `lastModified` the provider bumps, while the screen is open
/// changes the key and re-runs the check, so the screen doesn't wait to be
/// reopened.
struct EpisodeRefreshKey: Hashable {
    let seriesID: String?
    let lastModified: String?
    let lastSyncDate: Date?

    init(series: Series?, playlists: [Playlist]) {
        seriesID = series?.id
        lastModified = series?.lastModified
        lastSyncDate = series.flatMap { playlists.owner(ofContentID: $0.id) }?.lastSyncDate
    }
}
