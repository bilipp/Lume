//
//  ContentSyncManager+M3UPrune.swift
//  Lume
//
//  The m3u import's post-import mark-and-sweep. Split from
//  ContentSyncManager+M3U.swift, which sits against SwiftLint's file-length
//  limit. The sweeps themselves live in ContentSyncManager+Prune.swift; this is
//  only the order they run in, the gate they are handed, and the point each
//  seen-set is released.
//

import Foundation
import SwiftData

extension ContentSyncManager {
    /// The post-import sweeps, one signpost each: at provider scale they are a
    /// multi-minute phase of their own and a single import number hides that.
    ///
    /// Every sweep goes through the guarded entry points, never `pruneStale*`
    /// directly. A total of zero means the download or parse produced nothing
    /// and nothing is swept at all; past that, the coverage gate is what stops a
    /// download cut mid-file — which parses into a perfectly valid short
    /// playlist — from deleting the rows its missing tail would have named.
    ///
    /// Each set is dropped as soon as its own sweep returns: they are only ever
    /// read once, and holding all five to the end of the last sweep is the peak
    /// this import is measured at.
    ///
    /// A kind the import skipped outright is not swept at all; rows in skipped
    /// categories are kept by every sweep (`FrozenRows`).
    func pruneStaleM3URows(playlistId: UUID, state: M3UImportState) {
        let imported = state.totalImported
        let skip = state.skip
        if !skip.skipsKind(.live) {
            let frozen = FrozenRows(categoryIDs: skip.categoryIDs(of: .live, playlistId: playlistId), hashes: state.frozenLiveIds)
            Perf.measure(.m3uPruneLive) {
                pruneLiveStreams(playlistId: playlistId, seenHashes: state.seenLiveIds, importedCount: imported, frozen: frozen)
            }
        }
        state.seenLiveIds = []
        state.frozenLiveIds = []
        if !skip.skipsKind(.vod) {
            let frozen = FrozenRows(categoryIDs: skip.categoryIDs(of: .vod, playlistId: playlistId), hashes: state.frozenMovieIds)
            Perf.measure(.m3uPruneMovies) {
                pruneMovies(playlistId: playlistId, seenHashes: state.seenMovieIds, importedCount: imported, frozen: frozen)
            }
        }
        state.seenMovieIds = []
        state.frozenMovieIds = []
        if !skip.skipsKind(.series) {
            pruneStaleM3USeries(playlistId: playlistId, state: state)
        }
        state.seenEpisodeIds = []
        state.frozenEpisodeIds = []
        state.seenSeriesIds = []
        state.frozenSeriesIds = []
        Perf.measure(.m3uPruneCategories) {
            for type in CategoryType.allCases {
                let typePrefix = "\(type.rawValue)|"
                // A hidden category outlives its group leaving the file, so
                // its frozen rows keep a category to show again under.
                let hiddenPrefix = "\(playlistId.uuidString)-\(type.rawValue)-"
                let hiddenApiIds = skip.categoryIDs(of: type, playlistId: playlistId)
                    .map { String($0.dropFirst(hiddenPrefix.count)) }
                let seenApiIds = Set(
                    state.seenCategoryKeys
                        .filter { $0.hasPrefix(typePrefix) }
                        .map { String($0.dropFirst(typePrefix.count)) }
                ).union(hiddenApiIds)
                pruneCategories(
                    playlistId: playlistId, type: type, seenApiIds: seenApiIds, importedCount: imported
                )
            }
        }
        state.seenCategoryKeys = []
    }

    /// Episodes first, then the series shells they hang off.
    private func pruneStaleM3USeries(playlistId: UUID, state: M3UImportState) {
        let imported = state.totalImported
        let seriesCategories = state.skip.categoryIDs(of: .series, playlistId: playlistId)
        let frozenEpisodes = FrozenRows(categoryIDs: seriesCategories, hashes: state.frozenEpisodeIds)
        Perf.measure(.m3uPruneEpisodes) {
            pruneEpisodes(
                playlistId: playlistId, seenHashes: state.seenEpisodeIds, importedCount: imported, frozen: frozenEpisodes
            )
        }
        state.seenEpisodeIds = []
        state.frozenEpisodeIds = []
        let frozenSeries = FrozenRows(categoryIDs: seriesCategories, hashes: state.frozenSeriesIds)
        Perf.measure(.m3uPruneSeries) {
            pruneSeries(playlistId: playlistId, seenHashes: state.seenSeriesIds, importedCount: imported, frozen: frozenSeries)
        }
    }
}
