//
//  ContentSyncManager+XtreamPhases.swift
//  Lume
//
//  Runs the Xtream content phases: skips the kinds whose tab is hidden,
//  downloads the next phase while the current one is still writing, and keeps
//  going past a phase that fails.
//

import Foundation
import os
import OSLog

extension ContentSyncManager {
    /// Free memory below which the next phase is never downloaded during the
    /// current phase's import, whatever its last payload weighed.
    static let phasePrefetchMemoryFloor: UInt64 = 400 * 1024 * 1024

    /// How many times its last response body the next phase must find free:
    /// the body, its decoded rows, and the phase still being written.
    static let phasePrefetchPayloadFactor: UInt64 = 3

    /// Imports live, movies and series, in that order, and answers the steps
    /// that failed.
    ///
    /// Requests stay one at a time: the next phase's download starts only once
    /// the current one's has finished, so it overlaps the current phase's
    /// decode, upsert and sweep rather than another request, and is still
    /// spaced from the previous request by `spaceContentPhaseRequests`.
    ///
    /// A phase that fails is logged and reported on its step; the others still
    /// run. Every phase failing is still a partial failure: the category lists
    /// synced. Only cancellation and account errors (`endsXtreamSync`) end the
    /// sync.
    func syncXtreamContent(
        playlist: Playlist,
        playlistId: UUID,
        progress: SyncProgress?,
        reuseUnchanged: Bool,
        skip: SyncSkipSet
    ) async throws -> [SyncStep] {
        let phases = XtreamDigestStore.Endpoint.syncOrder.filter { !skip.skipsKind($0.categoryType) }

        var failed: [SyncStep] = []
        // Held outside the loop's task so a cancelled sync takes the next
        // phase's download down at once, not at the current import's next batch.
        let prefetch = XtreamPrefetchSlot()
        defer { prefetch.cancel() }

        try await withTaskCancellationHandler {
            for (index, endpoint) in phases.enumerated() {
                if index > 0, !prefetch.isHolding { try await spaceContentPhaseRequests() }
                let interval = Perf.begin(endpoint.syncSignpost)
                defer { Perf.end(interval) }
                await progress?.start(endpoint.step)
                let errors = ContentPhaseErrors(
                    label: "Xtream \(endpoint.label)",
                    endsSync: Self.endsXtreamSync,
                    reason: { ($0 as? XtreamError)?.logDescription }
                )
                try await runContentPhase(endpoint.step, errors: errors, progress: progress, failures: &failed) {
                    let payload: XtreamPhasePayload = if let pending = prefetch.take() {
                        try await withTaskCancellationHandler {
                            try await Self.value(of: pending)
                        } onCancel: {
                            pending.cancel()
                        }
                    } else {
                        try await fetchXtreamPhase(
                            endpoint, playlist: playlist, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip
                        )
                    }

                    if index + 1 < phases.count {
                        prefetch.hold(prefetchXtreamPhase(
                            phases[index + 1], playlist: playlist, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip
                        ))
                    }

                    try await importXtreamPhase(payload, playlistId: playlistId, progress: progress, skip: skip)
                }
            }
        } onCancel: {
            prefetch.cancel()
        }
        return failed
    }

    /// Starts downloading `endpoint`'s payload, or answers nil when free
    /// memory leaves no room for it next to the phase being written.
    private func prefetchXtreamPhase(
        _ endpoint: XtreamDigestStore.Endpoint,
        playlist: Playlist,
        playlistId: UUID,
        reuseUnchanged: Bool,
        skip: SyncSkipSet
    ) -> Task<XtreamPhasePayload, Error>? {
        let lastPayload = XtreamDigestStore.payloadBytes(playlistId: playlistId, endpoint: endpoint)
        guard Self.canPrefetchNextPhase(lastPayloadBytes: lastPayload) else { return nil }
        return Task {
            let interval = Perf.begin(.xtreamPrefetch)
            defer { Perf.end(interval) }
            try await self.spaceContentPhaseRequests()
            return try await self.fetchXtreamPhase(
                endpoint, playlist: playlist, playlistId: playlistId, reuseUnchanged: reuseUnchanged, skip: skip
            )
        }
    }

    /// The prefetched payload. A separate function so the finished task, which
    /// keeps its result alive, is released as soon as the payload is out.
    private static func value(of task: Task<XtreamPhasePayload, Error>) async throws -> XtreamPhasePayload {
        try await task.value
    }

    /// Whether there is room to hold the next phase's download next to the
    /// phase being written. Where the OS reports no limit, there is.
    nonisolated static func canPrefetchNextPhase(lastPayloadBytes: Int?) -> Bool {
        #if os(iOS) || os(tvOS) || os(visionOS)
            let available = UInt64(os_proc_available_memory())
            guard available > 0 else { return true }
            guard available >= prefetchMemoryThreshold(lastPayloadBytes: lastPayloadBytes) else {
                let megabytes = available / (1024 * 1024)
                Logger.database.notice(
                    "Xtream prefetch off: \(megabytes, privacy: .public) MB free; downloading the next phase after this one"
                )
                return false
            }
            return true
        #else
            return true
        #endif
    }

    /// Free memory the next phase's download needs before it may overlap the
    /// current phase's import.
    nonisolated static func prefetchMemoryThreshold(lastPayloadBytes: Int?) -> UInt64 {
        let payload = UInt64(max(0, lastPayloadBytes ?? 0))
        return max(phasePrefetchMemoryFloor, payload.multipliedReportingOverflow(by: phasePrefetchPayloadFactor).partialValue)
    }

    /// Whether `error` ends the whole sync rather than one phase: a
    /// cancellation, or the provider refusing the account.
    nonisolated static func endsXtreamSync(_ error: Error) -> Bool {
        if endsContentSync(error) { return true }
        switch error as? XtreamError {
        case .authenticationFailed, .invalidURL: return true
        case let .networkError(underlying): return (underlying as? URLError)?.code == .cancelled
        case .decodingError, .invalidResponse, .serverError, nil: return false
        }
    }
}

/// The next Xtream phase's download, while the current phase is written.
///
/// Readable from a cancellation handler, which runs off the sync's actor: once
/// cancelled it cancels whatever it holds and every task handed to it later.
final nonisolated class XtreamPrefetchSlot: Sendable {
    private nonisolated struct State {
        var task: Task<XtreamPhasePayload, Error>?
        var isCancelled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var isHolding: Bool {
        state.withLock { $0.task != nil }
    }

    func hold(_ task: Task<XtreamPhasePayload, Error>?) {
        guard let task else { return }
        let isCancelled = state.withLock { state in
            if !state.isCancelled { state.task = task }
            return state.isCancelled
        }
        if isCancelled { task.cancel() }
    }

    func take() -> Task<XtreamPhasePayload, Error>? {
        state.withLock { state in
            defer { state.task = nil }
            return state.task
        }
    }

    func cancel() {
        let task = state.withLock { state in
            state.isCancelled = true
            defer { state.task = nil }
            return state.task
        }
        task?.cancel()
    }
}
