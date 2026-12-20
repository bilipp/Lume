//
//  ContentSyncManager+XtreamDigest.swift
//  Lume
//
//  Skip-if-unchanged for the Xtream pipeline's three bulk phases. The m3u and
//  WebDAV pipelines already skip an unchanged source; Xtream re-decoded,
//  re-compared and re-swept its whole catalog on every scheduled refresh —
//  about 18 s on a Mac for a 280k-row provider, behind the blocking sync cover.
//

import Foundation
import OSLog
import SwiftData

extension ContentSyncManager {
    /// Downloads one bulk phase's payload, or answers `.unchanged` when the
    /// bytes match the last import and the rows it left are still there.
    /// Touches no rows and no progress, so it can run while the previous
    /// phase is still writing.
    func fetchXtreamPhase(
        _ endpoint: XtreamDigestStore.Endpoint,
        playlist: Playlist,
        playlistId: UUID,
        reuseUnchanged: Bool,
        skip: SyncSkipSet
    ) async throws -> XtreamPhasePayload {
        let known = trustedXtreamDigest(endpoint, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip)
        switch endpoint {
        case .movies:
            let fetch = try await xtreamClient.getVODStreamsIfChanged(playlist: playlist, knownDigest: known)
            XtreamDigestStore.storePayloadBytes(fetch.byteCount, playlistId: playlistId, endpoint: .movies)
            switch fetch {
            case .unchanged: return .unchanged(.movies)
            case let .fetched(items, digest, _): return .movies(items, digest: digest)
            }
        case .series:
            let fetch = try await xtreamClient.getSeriesIfChanged(playlist: playlist, knownDigest: known)
            XtreamDigestStore.storePayloadBytes(fetch.byteCount, playlistId: playlistId, endpoint: .series)
            switch fetch {
            case .unchanged: return .unchanged(.series)
            case let .fetched(items, digest, _): return .series(items, digest: digest)
            }
        case .live:
            let fetch = try await xtreamClient.getLiveStreamsIfChanged(playlist: playlist, knownDigest: known)
            XtreamDigestStore.storePayloadBytes(fetch.byteCount, playlistId: playlistId, endpoint: .live)
            switch fetch {
            case .unchanged: return .unchanged(.live)
            case let .fetched(items, digest, _): return .live(items, digest: digest)
            }
        }
    }

    /// Imports a fetched payload and completes its step; an unchanged one
    /// completes the step with no decode, upsert or sweep.
    ///
    /// The digest is cleared before the rows are written and recorded again by
    /// `finishXtreamPhase`, so a run that dies partway leaves nothing the next
    /// sync would trust.
    ///
    /// Consumes the payload so the import holds the only reference to the
    /// decoded rows and can release them before its sweep.
    func importXtreamPhase(
        _ payload: consuming XtreamPhasePayload,
        playlistId: UUID,
        progress: SyncProgress?,
        skip: SyncSkipSet
    ) async throws {
        switch consume payload {
        case let .unchanged(endpoint):
            noteUnchangedXtreamPayload(endpoint, playlistId: playlistId)
            await progress?.complete(endpoint.step)
        case .movies(var items, let digest):
            await prepareXtreamImport(.movies, count: items.count, playlistId: playlistId, progress: progress)
            try await importMovies(&items, digest: digest, playlistId: playlistId, progress: progress, skip: skip)
        case .series(var items, let digest):
            await prepareXtreamImport(.series, count: items.count, playlistId: playlistId, progress: progress)
            try await importSeries(&items, digest: digest, playlistId: playlistId, progress: progress, skip: skip)
        case .live(var items, let digest):
            await prepareXtreamImport(.live, count: items.count, playlistId: playlistId, progress: progress)
            try await importLiveStreams(&items, digest: digest, playlistId: playlistId, progress: progress, skip: skip)
        }
    }

    private func prepareXtreamImport(
        _ endpoint: XtreamDigestStore.Endpoint,
        count: Int,
        playlistId: UUID,
        progress: SyncProgress?
    ) async {
        XtreamDigestStore.remove(playlistId: playlistId, endpoint: endpoint)
        let label = endpoint.label
        // swiftformat:disable:next redundantSelf
        Logger.database.info("Fetched \(count) \(label), syncing in batches of \(self.batchSize)")
        await progress?.update(detail: "0 of \(count)", fraction: 0)
    }

    /// Ends a bulk phase that imported: runs its sweep, records the payload's
    /// digest, and completes the step.
    func finishXtreamPhase(
        _ endpoint: XtreamDigestStore.Endpoint,
        payload: (digest: String, count: Int),
        playlistId: UUID,
        progress: SyncProgress?,
        prune: () -> Void
    ) async {
        let (digest, count) = payload
        let pruneInterval = Perf.begin(endpoint.pruneSignpost)
        prune()
        recordXtreamDigest(digest, endpoint, playlistId: playlistId, fetchedCount: count)
        Perf.end(pruneInterval)

        let label = endpoint.label
        Logger.database.info("Completed syncing \(count) \(label)")
        await progress?.complete(endpoint.step)
    }

    /// The digest a phase may skip against, or nil when it must import.
    ///
    /// Only trusted while the store still holds exactly the rows that import
    /// left: anything else (a recreated store, a partly deleted playlist) means
    /// the bytes may match while the catalog does not.
    ///
    /// A different skip set means the rows were written under other rules, so
    /// the digest is not trusted either.
    func trustedXtreamDigest(
        _ endpoint: XtreamDigestStore.Endpoint,
        playlistId: UUID,
        reuseUnchanged: Bool,
        skip: SyncSkipSet
    ) -> String? {
        guard reuseUnchanged, let entry = XtreamDigestStore.entry(playlistId: playlistId, endpoint: endpoint),
              let digest = skip.payloadDigest(inCombined: entry.digest)
        else {
            return nil
        }
        guard storedRowCount(endpoint, playlistId: playlistId) == entry.rowCount else {
            XtreamDigestStore.remove(playlistId: playlistId, endpoint: endpoint)
            return nil
        }
        return digest
    }

    /// Notes a phase skipped because its payload matched the last import.
    ///
    /// A false match freezes that part of the catalog silently, so the skip is
    /// logged at `notice`, which `DebugLogExporter` carries.
    func noteUnchangedXtreamPayload(_ endpoint: XtreamDigestStore.Endpoint, playlistId: UUID) {
        let kind = endpoint.rawValue
        Logger.database.notice(
            "Xtream \(kind, privacy: .public) for playlist \(playlistId.uuidString, privacy: .public) unchanged: skipping import and prune"
        )
    }

    /// Records the digest of a payload this device has now imported and swept.
    ///
    /// Not while that kind's sweep is being held back by the coverage gate —
    /// the gate defers deletions to a later sync, which a recorded digest would
    /// stop from running — nor for an empty payload, which is what a provider
    /// outage looks like.
    func recordXtreamDigest(
        _ digest: String,
        _ endpoint: XtreamDigestStore.Endpoint,
        playlistId: UUID,
        fetchedCount: Int
    ) {
        guard fetchedCount > 0, !SweepSkipDefaults.isHoldingBack(playlistId: playlistId, kind: endpoint.sweepKind) else {
            return
        }
        let entry = XtreamDigestStore.Entry(digest: digest, rowCount: storedRowCount(endpoint, playlistId: playlistId))
        XtreamDigestStore.store(entry, playlistId: playlistId, endpoint: endpoint)
    }

    /// The playlist's rows of `endpoint`'s kind — a range count on the unique
    /// `id` index, since every id starts with the playlist UUID.
    private func storedRowCount(_ endpoint: XtreamDigestStore.Endpoint, playlistId: UUID) -> Int {
        let context = ModelContext(modelContainer)
        let prefix = "\(playlistId.uuidString)-\(endpoint.idInfix)-"
        let count: Int? = switch endpoint {
        case .movies:
            try? context.fetchCount(FetchDescriptor<Movie>(predicate: #Predicate { $0.id.starts(with: prefix) }))
        case .series:
            try? context.fetchCount(FetchDescriptor<Series>(predicate: #Predicate { $0.id.starts(with: prefix) }))
        case .live:
            try? context.fetchCount(FetchDescriptor<LiveStream>(predicate: #Predicate { $0.id.starts(with: prefix) }))
        }
        return count ?? -1
    }
}

/// One bulk phase's download, handed from the fetch to the import.
nonisolated enum XtreamPhasePayload {
    case unchanged(XtreamDigestStore.Endpoint)
    case movies([XtreamVODStream], digest: String)
    case series([XtreamSeries], digest: String)
    case live([XtreamLiveStream], digest: String)
}

nonisolated extension XtreamDigestStore.Endpoint {
    /// The order a sync imports the bulk phases in. Live TV first: its list is
    /// small, while a large provider's movie and series lists take minutes and
    /// peak in memory, and a sync cut short during those starts over next time.
    static let syncOrder: [Self] = [.live, .movies, .series]

    var categoryType: CategoryType {
        switch self {
        case .movies: .vod
        case .series: .series
        case .live: .live
        }
    }

    /// The kind segment of this endpoint's row ids ("<playlist>-movie-<id>").
    var idInfix: String {
        switch self {
        case .movies: "movie"
        case .series: "series"
        case .live: "live"
        }
    }

    /// The sync step this endpoint's phase reports progress under.
    var step: SyncStep {
        SyncStep(kind: categoryType)
    }

    /// How the sync log names the rows.
    var label: String {
        switch self {
        case .movies: "movies"
        case .series: "series"
        case .live: "live streams"
        }
    }

    /// The phase's whole interval, download included, as on a sequential sync.
    var syncSignpost: PerfSignpost {
        switch self {
        case .movies: .syncMovies
        case .series: .syncSeries
        case .live: .syncLiveStreams
        }
    }

    var pruneSignpost: PerfSignpost {
        switch self {
        case .movies: .pruneMovies
        case .series: .pruneSeries
        case .live: .pruneLiveStreams
        }
    }

    /// The kind `sweepIsAllowed` keys its skip counter on.
    var sweepKind: String {
        switch self {
        case .movies: "movie"
        case .series: "series"
        case .live: "live"
        }
    }
}
