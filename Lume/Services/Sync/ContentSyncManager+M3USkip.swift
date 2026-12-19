//
//  ContentSyncManager+M3USkip.swift
//  Lume
//
//  Splits each m3u batch into the rows the import writes and the rows in
//  skipped categories, which it leaves as stored and marks frozen for the
//  sweeps (`FrozenRows`).
//

import Foundation

extension ContentSyncManager {
    typealias M3UKeptRow = (entry: M3UEntry, id: String, categoryId: String)

    func keptLive(_ entries: [M3UEntry], playlistId: UUID, state: M3UImportState) -> [M3UKeptRow] {
        // Every entry gets its id, skipped or not: `liveId` depends on which
        // occurrence of a URL came first in the file.
        let ids = entries.map {
            M3UIdentity.liveId(playlistId: playlistId, entry: $0, firstOccurrences: &state.liveFirstOccurrences)
        }
        return keptRows(Array(zip(entries, ids)), type: .live, playlistId: playlistId, state: state, frozen: \.frozenLiveIds)
    }

    func keptMovies(_ entries: [M3UEntry], playlistId: UUID, state: M3UImportState) -> [M3UKeptRow] {
        let ids = entries.map { "\(playlistId.uuidString)-movie-\(M3UIdentity.key(for: $0.url))" }
        return keptRows(Array(zip(entries, ids)), type: .vod, playlistId: playlistId, state: state, frozen: \.frozenMovieIds)
    }

    private func keptRows(
        _ pairs: [(M3UEntry, String)],
        type: CategoryType,
        playlistId: UUID,
        state: M3UImportState,
        frozen: ReferenceWritableKeyPath<M3UImportState, Set<UInt64>>
    ) -> [M3UKeptRow] {
        var kept: [M3UKeptRow] = []
        kept.reserveCapacity(pairs.count)
        for (entry, id) in pairs {
            let category = categoryId(for: entry.group, type: type, playlistId: playlistId)
            if state.skip.skipsCategory(category) {
                state[keyPath: frozen].insert(M3UIdentity.hash64(id))
            } else {
                kept.append((entry, id, category))
            }
        }
        return kept
    }

    /// The episodes outside skipped series categories. The skipped ones count
    /// as imported (the file named them) and are frozen for the sweeps.
    func keptEpisodes(
        _ entries: [M3UClassifiedEpisode],
        playlistId: UUID,
        state: M3UImportState
    ) -> [M3UClassifiedEpisode] {
        guard !state.skip.categoryIDs.isEmpty else { return entries }
        return entries.filter { item in
            guard state.skip.skipsCategory(categoryId(for: item.0.group, type: .series, playlistId: playlistId)) else {
                return true
            }
            let seriesId = M3UIdentity.seriesId(playlistId: playlistId, name: item.1)
            state.frozenSeriesIds.insert(M3UIdentity.hash64(seriesId))
            state.frozenEpisodeIds.insert(M3UIdentity.hash64(M3UIdentity.episodeId(seriesId: seriesId, url: item.0.url)))
            state.importedEpisodes += 1
            return false
        }
    }
}
