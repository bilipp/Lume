//
//  ContentSyncManager+StalkerPhases.swift
//  Lume
//
//  Which errors end a Stalker sync rather than one of its content phases.
//

import Foundation

extension ContentSyncManager {
    /// Whether `error` ends the whole Stalker sync rather than one phase: a
    /// cancellation, or the portal refusing this device.
    nonisolated static func endsStalkerSync(_ error: Error) -> Bool {
        if endsContentSync(error) { return true }
        switch error as? StalkerError {
        case .invalidURL, .handshakeFailed, .authenticationFailed, .deviceBlocked: return true
        case let .networkError(underlying): return (underlying as? URLError)?.code == .cancelled
        case .noStreamURL, .decodingError, .invalidResponse, .serverError, nil: return false
        }
    }

    /// `runContentPhase` for a Stalker phase.
    func runStalkerPhase(
        _ step: SyncStep,
        progress: SyncProgress?,
        failures: inout [SyncStep],
        _ phase: () async throws -> Void
    ) async throws {
        let errors = ContentPhaseErrors(
            label: "Stalker \(String(describing: step))",
            endsSync: Self.endsStalkerSync,
            reason: { ($0 as? StalkerError)?.logDescription }
        )
        try await runContentPhase(step, errors: errors, progress: progress, failures: &failures, phase)
    }
}
