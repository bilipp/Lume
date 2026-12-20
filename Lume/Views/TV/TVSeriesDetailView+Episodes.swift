//
//  TVSeriesDetailView+Episodes.swift
//  Lume
//
//  Keeping a cached episode list current on tvOS: the silent refresh every time
//  the series opens.
//

#if os(tvOS)

    import SwiftUI

    extension TVSeriesDetailView {
        /// Re-pulls a cached episode list when the series opens, unless it was
        /// pulled moments ago (`Series.episodesAreStale`). The cached episodes stay
        /// on screen while it runs and new ones merge in, so this is silent unless
        /// something actually changed, and a failed pull just leaves the cache. The
        /// empty case is the blocking `loadEpisodesIfNeeded` path's job.
        ///
        /// m3u and WebDAV are skipped: they import and prune episodes alongside the
        /// rest of the catalog on every sync, so there is nothing to pull
        /// per-series there.
        func refreshEpisodesIfStale() async {
            guard let active = activeSeries,
                  !active.episodes.isEmpty,
                  let playlist = playlists.owner(ofContentID: active.id),
                  playlist.supportsPerSeriesEpisodeFetch,
                  active.episodesAreStale(lastSyncedAt: playlist.lastSyncDate)
            else { return }
            await loadEpisodes(resetsSeason: false)
        }

        /// - Parameter resetsSeason: whether to re-pick the season to open on.
        ///   False for a background refresh, which must not yank the selector
        ///   out from under someone browsing a season.
        func loadEpisodes(resetsSeason: Bool = true) async {
            let target = shown
            guard let playlist = playlists.owner(ofContentID: target.id) else { return }
            let loaded = await episodeLoader.load(target, playlist: playlist, context: modelContext)
            if loaded, resetsSeason, shown.id == target.id {
                selectedSeason = determineDefaultSeason()
            }
        }
    }

#endif
