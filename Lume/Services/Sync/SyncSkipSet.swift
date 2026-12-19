//
//  SyncSkipSet.swift
//  Lume
//
//  What a catalog sync leaves out: the content kinds whose tab the playlist
//  hides, and the categories every profile on this device hides. Skipped rows
//  are neither written nor swept, so favorites, progress and downloads in them
//  survive until the next sync after the category or tab is shown again: the
//  skip set's fingerprint changes, so the digest no longer vouches for it.
//
//  Derived on every sync from state the device already has; nothing here is
//  persisted or synced.
//

import CryptoKit
import Foundation
import OSLog
import SwiftData

nonisolated struct SyncSkipSet: Equatable {
    /// Content kinds the sync neither requests nor writes.
    var kinds: Set<CategoryType> = []
    /// `Category.id`s (playlist UUID, type and provider id) whose rows are
    /// neither written nor swept.
    var categoryIDs: Set<String> = []

    static let none = SyncSkipSet()

    var isEmpty: Bool {
        kinds.isEmpty && categoryIDs.isEmpty
    }

    func skipsKind(_ type: CategoryType) -> Bool {
        kinds.contains(type)
    }

    /// Whether a row filed under `categoryId` (a full `Category.id`) is left
    /// alone. A row with no category is never skipped.
    func skipsCategory(_ categoryId: String?) -> Bool {
        guard let categoryId, !categoryIDs.isEmpty else { return false }
        return categoryIDs.contains(categoryId)
    }

    /// The skipped categories of one type.
    func categoryIDs(of type: CategoryType, playlistId: UUID) -> Set<String> {
        let prefix = "\(playlistId.uuidString)-\(type.rawValue)-"
        return categoryIDs.filter { $0.hasPrefix(prefix) }
    }

    /// SHA-256 over the sorted skipped kinds and category ids, so a stored
    /// payload digest stops matching once the skip set changes. Empty when
    /// nothing is skipped, which keeps digests written before skipping existed
    /// valid for a playlist that skips nothing.
    var fingerprint: String {
        guard !isEmpty else { return "" }
        let kindPart = kinds.map(\.rawValue).sorted().joined(separator: ",")
        let categoryPart = categoryIDs.sorted().joined(separator: "\n")
        let data = Data("\(kindPart)\u{1F}\(categoryPart)".utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The digest a source stores for a payload: `digest` joined with the
    /// skip set's fingerprint when anything is skipped, so a changed skip set
    /// makes the same bytes import again. Nothing skipped keeps the plain
    /// digest every earlier build stored.
    func combinedDigest(_ digest: String) -> String {
        let fingerprint = fingerprint
        return fingerprint.isEmpty ? digest : "\(digest)+\(fingerprint)"
    }

    /// The payload digest inside a stored `combinedDigest`, or nil when it was
    /// stored under another skip set.
    func payloadDigest(inCombined stored: String) -> String? {
        let fingerprint = fingerprint
        guard !fingerprint.isEmpty else { return stored.contains("+") ? nil : stored }
        let suffix = "+\(fingerprint)"
        return stored.hasSuffix(suffix) ? String(stored.dropLast(suffix.count)) : nil
    }
}

nonisolated extension PlaylistTab {
    var categoryType: CategoryType {
        switch self {
        case .movies: .vod
        case .series: .series
        case .liveTV: .live
        }
    }
}

// MARK: - Profiles

/// Where the other profiles' Content Management state lives: the active sync
/// backend's mirror store, and which profile the catalog currently projects.
nonisolated struct ProfileHiddenStateSource {
    let mirrorContainer: ModelContainer
    let activeProfileID: UUID
}

// MARK: - Resolution

nonisolated enum SyncSkipResolver {
    /// The kinds a playlist's hidden tabs leave out. A kind the playlist
    /// contributes to the Combined selection is always synced: Combined shows
    /// it whatever this playlist's own tabs say.
    static func skippedKinds(hiddenTabsRaw: String, combinedTypesRaw: String) -> Set<CategoryType> {
        let hidden = PlaylistTab.decode(hiddenTabsRaw).subtracting(PlaylistTab.decode(combinedTypesRaw))
        return Set(hidden.map(\.categoryType))
    }

    /// The categories hidden in every profile: the catalog's own flag for the
    /// active profile, the mirror's records for the others. Anything that
    /// can't be read counts as visible.
    static func hiddenInEveryProfile(
        locallyHidden: Set<String>,
        otherProfilesHidden: [Set<String>]?
    ) -> Set<String> {
        guard let otherProfilesHidden else { return [] }
        return otherProfilesHidden.reduce(locallyHidden) { $0.intersection($1) }
    }

    /// The skip set for one playlist, read from the catalog and, when there is
    /// one, the profile mirror.
    static func resolve(
        playlistId: UUID,
        catalog: ModelContainer,
        profiles: ProfileHiddenStateSource?
    ) -> SyncSkipSet {
        resolve(playlistId: playlistId, context: ModelContext(catalog), profiles: profiles)
    }

    /// The skip set as `context` sees it, its unsaved changes included.
    static func resolve(
        playlistId: UUID,
        context: ModelContext,
        profiles: ProfileHiddenStateSource?
    ) -> SyncSkipSet {
        resolve(playlistId: playlistId, context: context) { prefix in
            profiles.map { otherProfilesHiddenCategories(prefix: prefix, source: $0) } ?? []
        }
    }

    /// The skip set as `context` sees it, with the other profiles' hidden
    /// categories of the playlist read through `otherProfilesHidden` (called
    /// with the playlist's category id prefix, only when the active profile
    /// hides any).
    static func resolve(
        playlistId: UUID,
        context: ModelContext,
        otherProfilesHidden: (String) -> [Set<String>]?
    ) -> SyncSkipSet {
        guard let playlist = try? context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { return .none }

        let kinds = skippedKinds(hiddenTabsRaw: playlist.hiddenTabsRaw, combinedTypesRaw: playlist.combinedTypesRaw)

        let prefix = "\(playlistId.uuidString)-"
        guard let hidden = try? context.fetch(
            FetchDescriptor<Category>(predicate: #Predicate { $0.isHidden == true && $0.id.starts(with: prefix) })
        ) else { return SyncSkipSet(kinds: kinds) }
        let locallyHidden = Set(hidden.map(\.id))
        guard !locallyHidden.isEmpty else { return SyncSkipSet(kinds: kinds) }

        let others = otherProfilesHidden(prefix)
        let categories = hiddenInEveryProfile(locallyHidden: locallyHidden, otherProfilesHidden: others)
        return SyncSkipSet(kinds: kinds, categoryIDs: categories)
    }

    /// Each other profile's hidden categories of this playlist, or nil when the
    /// mirror can't be read.
    static func otherProfilesHiddenCategories(prefix: String, source: ProfileHiddenStateSource) -> [Set<String>]? {
        let context = ModelContext(source.mirrorContainer)
        let category = SyncedContentKind.category.rawValue
        do {
            let profileIDs = try Set(context.fetch(FetchDescriptor<UserProfile>()).map(\.id))
            let others = profileIDs.subtracting([source.activeProfileID])
            guard !others.isEmpty else { return [] }
            let records = try context.fetch(FetchDescriptor<UserContentState>(
                predicate: #Predicate { $0.kindRaw == category && $0.isHidden == true }
            ))
            var hiddenByProfile: [UUID: Set<String>] = [:]
            for record in records where record.contentId.hasPrefix(prefix) {
                guard let profileID = record.profileID, others.contains(profileID) else { continue }
                hiddenByProfile[profileID, default: []].insert(record.contentId)
            }
            return others.map { hiddenByProfile[$0] ?? [] }
        } catch {
            Logger.database.warning("Sync skip: profile hidden state unreadable; skipping no categories")
            return nil
        }
    }
}
