//
//  SyncPartialFailureStore.swift
//  Lume
//

import Foundation

/// When a sync last finished with a content phase failed, per playlist.
///
/// Device-local, like the digests: it describes this device's last sync.
/// `PlaylistDeletion` clears it.
nonisolated enum SyncPartialFailureStore {
    static func key(playlistId: UUID) -> String {
        "sync.partialFailure.\(playlistId.uuidString)"
    }

    static func date(playlistId: UUID) -> Date? {
        let stamp = UserDefaults.standard.double(forKey: key(playlistId: playlistId))
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    static func record(_ date: Date, playlistId: UUID) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: key(playlistId: playlistId))
    }

    /// Records a sync that finished with steps failed, or clears the record
    /// once one finishes without.
    static func note(_ outcome: SyncOutcome, playlistId: UUID) {
        if outcome.failedSteps.isEmpty {
            clear(playlistId: playlistId)
        } else {
            record(Date(), playlistId: playlistId)
        }
    }

    static func clear(playlistId: UUID) {
        UserDefaults.standard.removeObject(forKey: key(playlistId: playlistId))
    }
}

/// How a sync that didn't throw went: the content steps that failed while the
/// rest carried on.
nonisolated struct SyncOutcome: Equatable {
    var failedSteps: [SyncStep] = []
}

extension SyncOutcome {
    /// The viewer-facing summary of a sync that finished with some steps
    /// failed, or nil when none did.
    var partialFailureMessage: String? {
        guard !failedSteps.isEmpty else { return nil }
        let names = failedSteps.sorted { $0.rawValue < $1.rawValue }
            .map { String(localized: $0.title) }.formatted(.list(type: .and))
        return String(localized: "Some content couldn’t be updated: \(names). The rest of the playlist synced.")
    }
}
