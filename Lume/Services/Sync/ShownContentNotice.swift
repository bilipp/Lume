//
//  ShownContentNotice.swift
//  Lume
//
//  Content a sync skipped (`SyncSkipSet`) stays as stored until the next sync
//  of its playlist; showing it again starts no sync or import. This holds the
//  playlists with such content for this session, so the screen it was shown
//  in can say it loads with the next sync. In memory only: nothing persisted
//  or synced, and changes arriving from another device are never noted.
//

import Foundation
import Observation
import SwiftData

@Observable
final class ShownContentNotice {
    static let shared = ShownContentNotice { AutoSync.profileHiddenStateSource() }

    @ObservationIgnored private let profiles: () -> ProfileHiddenStateSource?

    init(profiles: @escaping () -> ProfileHiddenStateSource?) {
        self.profiles = profiles
    }

    /// Per playlist, the kinds and categories shown again that the skip set
    /// left out, until a sync of that playlist covers them.
    private(set) var pending: [UUID: SyncSkipSet] = [:]

    func isPending(_ playlistID: UUID) -> Bool {
        pending[playlistID] != nil
    }

    /// Records a change to what `playlistID` hides. Whatever `before` skipped
    /// and `after` no longer does becomes pending; whatever `after` skips again
    /// stops being pending.
    func noteHideChange(playlistID: UUID, before: SyncSkipSet, after: SyncSkipSet) {
        var entry = pending[playlistID] ?? .none
        entry.kinds = entry.kinds.union(before.kinds).subtracting(after.kinds)
        entry.categoryIDs = entry.categoryIDs.union(before.categoryIDs).subtracting(after.categoryIDs)
        store(entry, for: playlistID)
    }

    /// Runs `change` on the catalog's hidden categories of `playlistID`,
    /// noting what it shows again. Reads through `context`, so unsaved toggles
    /// on it count.
    func recordHideChange(playlistID: UUID, context: ModelContext, _ change: () -> Void) {
        let source = profiles()
        var readOthers: [Set<String>]??
        let others: (String) -> [Set<String>]? = { prefix in
            if let readOthers { return readOthers }
            let read = source.map { SyncSkipResolver.otherProfilesHiddenCategories(prefix: prefix, source: $0) } ?? []
            readOthers = read
            return read
        }
        let before = SyncSkipResolver.resolve(playlistId: playlistID, context: context, otherProfilesHidden: others)
        change()
        let after = SyncSkipResolver.resolve(playlistId: playlistID, context: context, otherProfilesHidden: others)
        noteHideChange(playlistID: playlistID, before: before, after: after)
    }

    /// What is pending for `playlistID` as a sync of it starts: the most a
    /// successful finish of that sync may clear.
    func snapshot(_ playlistID: UUID) -> SyncSkipSet {
        pending[playlistID] ?? .none
    }

    /// A sync of `playlistID` that started with `covered` pending finished
    /// successfully. Anything shown again while it ran stays pending: its skip
    /// set was resolved before.
    func syncSucceeded(_ playlistID: UUID, covering covered: SyncSkipSet) {
        guard var entry = pending[playlistID] else { return }
        entry.kinds.subtract(covered.kinds)
        entry.categoryIDs.subtract(covered.categoryIDs)
        store(entry, for: playlistID)
    }

    private func store(_ entry: SyncSkipSet, for playlistID: UUID) {
        pending[playlistID] = entry.isEmpty ? nil : entry
    }
}
