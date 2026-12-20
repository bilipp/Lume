//
//  ContentSyncManager+ContentPhases.swift
//  Lume
//
//  Keeps a sync going past a content phase that fails, for every source that
//  syncs its kinds as separate phases.
//

import Foundation
import OSLog

/// How one source's content phase reports and classifies a failure.
nonisolated struct ContentPhaseErrors {
    /// How the sync log names the phase, source included.
    let label: String
    /// Whether an error ends the whole sync rather than this phase.
    let endsSync: (Error) -> Bool
    /// The source's own log description of an error, if it has one.
    let reason: (Error) -> String?
}

extension ContentSyncManager {
    /// Runs one content phase, recording a failure that leaves the other
    /// phases to run, even when every phase fails. An error
    /// `errors.endsSync` accepts ends the sync instead.
    func runContentPhase(
        _ step: SyncStep,
        errors: ContentPhaseErrors,
        progress: SyncProgress?,
        failures: inout [SyncStep],
        _ phase: () async throws -> Void
    ) async throws {
        do {
            try await phase()
        } catch {
            if errors.endsSync(error) { throw error }
            let label = errors.label
            let reason = errors.reason(error) ?? String(describing: type(of: error))
            Logger.database.error(
                "\(label, privacy: .public) failed (\(reason, privacy: .public)); continuing with the other phases"
            )
            failures.append(step)
            await progress?.fail(step)
        }
    }

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Whether `error` ends the whole sync whatever the source: a
    /// cancellation, or a `SyncError` about the playlist or the run itself.
    /// Each source's own check adds its client's account errors.
    nonisolated static func endsContentSync(_ error: Error) -> Bool {
        if isCancellation(error) { return true }
        switch error as? SyncError {
        case .invalidCredentials, .playlistNotFound, .syncInProgress, .notImplemented: return true
        case .networkError, .databaseError, nil: return false
        }
    }
}
