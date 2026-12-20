//
//  SeriesDetailView+Episodes.swift
//  Lume
//
//  Keeping a cached episode list current: the silent refresh every time the
//  series opens.
//

import SwiftUI

extension SeriesDetailView {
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
        await loadEpisodes()
    }

    func loadEpisodes() async {
        let target = shown
        guard let playlist = playlists.owner(ofContentID: target.id) else { return }
        await episodeLoader.load(target, playlist: playlist, context: modelContext)
    }
}
