//
//  TVSeriesDetailView+Episodes.swift
//  Lume
//
//  Keeping a cached episode list current on tvOS: the silent refresh once the
//  playlist has synced past it, and the Check for New Episodes chip next to the
//  season selector.
//

#if os(tvOS)

    import SwiftUI

    extension TVSeriesDetailView {
        /// A manual re-check is offered once episodes are cached; before that the
        /// empty state's Retry covers it.
        var canRefreshEpisodes: Bool {
            !shown.episodes.isEmpty && seriesPlaylist?.supportsPerSeriesEpisodeFetch == true
        }

        var episodeRefreshFailedNote: some View {
            Label("Couldn't check for new episodes.", systemImage: "exclamationmark.triangle")
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, TVDetailMetrics.horizontalInset)
        }

        /// Stays enabled while a check runs: disabling a focused button on tvOS
        /// throws focus somewhere else on the screen.
        var refreshEpisodesChip: some View {
            Button {
                guard !isLoadingEpisodes else { return }
                Task { await refreshEpisodes() }
            } label: {
                HStack(spacing: 10) {
                    if isLoadingEpisodes {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text("Check for New Episodes")
                }
            }
            .buttonStyle(TVChipButtonStyle(isSelected: false))
            .focused($focus, equals: .refreshEpisodes)
        }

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

        /// The Check for New Episodes chip.
        func refreshEpisodes() async {
            let target = shown
            guard let playlist = playlists.owner(ofContentID: target.id) else { return }
            await episodeLoader.refresh(target, playlist: playlist, context: modelContext)
        }
    }

#endif
