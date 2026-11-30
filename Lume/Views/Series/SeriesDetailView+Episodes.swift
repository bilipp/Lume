//
//  SeriesDetailView+Episodes.swift
//  Lume
//
//  Keeping a cached episode list current: the silent refresh once the playlist
//  has synced past it, and the manual check (pull-to-refresh on iOS, a header
//  button on macOS and visionOS).
//

import SwiftUI

extension SeriesDetailView {
    /// A manual re-check is offered once episodes are cached; before that the
    /// empty state's Retry covers it.
    var canRefreshEpisodes: Bool {
        !shown.episodes.isEmpty && seriesPlaylist?.supportsPerSeriesEpisodeFetch == true
    }

    var episodeRefreshFailedNote: some View {
        Label("Couldn't check for new episodes.", systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DetailMetrics.contentPadding)
    }

    #if os(macOS) || os(visionOS)
        var refreshEpisodesButton: some View {
            Button {
                Task { await refreshEpisodes() }
            } label: {
                if episodeLoader.isLoading(shown) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .disabled(episodeLoader.isLoading(shown))
            .help("Check for New Episodes")
            .accessibilityLabel("Check for New Episodes")
        }
    #endif

    /// Re-pulls a cached episode list once the playlist has synced past it. The
    /// cached episodes stay on screen while it runs and new ones merge in, so
    /// this is silent unless something actually changed. The empty case is the
    /// blocking `loadEpisodesIfNeeded` path's job.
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

    /// Pull-to-refresh, or the Episodes header's button.
    func refreshEpisodes() async {
        let target = shown
        guard let playlist = playlists.owner(ofContentID: target.id) else { return }
        await episodeLoader.refresh(target, playlist: playlist, context: modelContext)
    }
}
