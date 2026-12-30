//
//  ContentSyncManager+StalkerStandIns.swift
//  Lume
//
//  The `series` categories that stand in for a Stalker portal's `vod`
//  categories (see `StalkerVODSeries`): when they appear, what they take over
//  from their source, and when they go.
//

import Foundation
import OSLog
import SwiftData

extension ContentSyncManager {
    // MARK: - Categories

    /// Records what a completed walk found: whether each category holds only
    /// series, and whether its stand-in is up to date or holds nothing.
    /// `hidesSeriesTab`: a category stays in Movies whatever it holds, since
    /// its stand-in can't be reached.
    func settleStalkerVODCategories(
        _ contents: StalkerVODSeries.CategoryContents,
        playlistId: UUID,
        skip: SyncSkipSet = .none,
        hidesSeriesTab: Bool = false
    ) {
        let skipsSeries = skip.skipsKind(.series)
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let sources = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .vod)
        let standIns = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .series)
        for apiId in contents.withMovies.union(contents.withSeries) {
            guard let source = sources[apiId] else { continue }
            let holdsSeries = contents.withSeries.contains(apiId)
            let holdsOnlySeries: Bool? = if contents.withMovies.contains(apiId) {
                false
            } else {
                skipsSeries || hidesSeriesTab ? nil : true
            }
            if source.holdsOnlySeries != holdsOnlySeries { source.holdsOnlySeries = holdsOnlySeries }
            // Its series weren't written, so opening it still has to load them.
            if skipsSeries, holdsSeries { source.contentImportedAt = nil }
            guard let standIn = standIns[StalkerVODSeries.standInApiId(for: apiId)] else { continue }
            let emptied: Bool? = holdsSeries ? nil : false
            if standIn.holdsOnlySeries != emptied { standIn.holdsOnlySeries = emptied }
            if !skipsSeries, !skip.skipsCategory(standIn.id) { standIn.contentImportedAt = Date() }
        }
        if context.hasChanges { try? context.save() }
    }

    /// Adds the missing stand-ins for these `vod` categories.
    func addStalkerSeriesStandIns(for apiIds: Set<String>, playlistId: UUID, profiles: ProfileHiddenStateSource?) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let sources = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .vod)
        let standIns = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .series)
        var added: [String: String] = [:]
        for apiId in apiIds where standIns[StalkerVODSeries.standInApiId(for: apiId)] == nil {
            guard let source = sources[apiId] else { continue }
            added[source.id] = insertStalkerSeriesStandIn(for: source, in: context)
        }
        guard !added.isEmpty else { return }
        try? context.save()
        copyOtherProfilesState(from: added, to: .category, profiles: profiles)
    }

    /// The stand-in starts with everything the user set on its source. Returns
    /// its id.
    private func insertStalkerSeriesStandIn(for source: Category, in context: ModelContext) -> String {
        let standIn = Category(
            apiId: StalkerVODSeries.standInApiId(for: source.apiId),
            name: source.name, parentId: 0, type: .series, playlist: source.playlist
        )
        standIn.sortOrder = source.sortOrder
        standIn.customOrder = source.customOrder
        standIn.customIcon = source.customIcon
        standIn.isHidden = source.isHidden
        standIn.isRestricted = source.isRestricted
        standIn.lastRefreshed = Date()
        context.insert(standIn)
        return standIn.id
    }

    /// Brings the stand-ins in line with a sync's category lists. On a portal
    /// with no series section, a category whose name says "series" gets one
    /// before its content is known. While the playlist hides its Series tab, no
    /// category leaves Movies for it.
    func syncStalkerSeriesStandIns(
        vodCategories: [StalkerCategory],
        seriesCategories: [StalkerCategory],
        playlistId: UUID,
        skip: SyncSkipSet = .none,
        profiles: ProfileHiddenStateSource? = nil
    ) {
        guard !vodCategories.isEmpty else { return }
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        let sources = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .vod)
        let series = buildExistingCategoryLookup(context: context, playlistId: playlistId, type: .series)

        updateStalkerSeriesStandIns(series, sources: sources, in: context)
        var added: [String: String] = [:]
        if skip.skipsKind(.series) {
            for source in sources.values where source.holdsOnlySeries == true {
                source.holdsOnlySeries = nil
            }
        } else if !hasStalkerSeriesSection(seriesCategories, stored: series) {
            added = guessStalkerSeriesCategories(sources: sources, standIns: series, in: context)
        }
        if context.hasChanges { try? context.save() }
        copyOtherProfilesState(from: added, to: .category, profiles: profiles)
    }

    /// Follows each source's name, order and lock, and removes the stand-ins
    /// whose source is gone or holds no series.
    private func updateStalkerSeriesStandIns(
        _ series: [String: Category],
        sources: [String: Category],
        in context: ModelContext
    ) {
        for (apiId, standIn) in series {
            guard let sourceId = StalkerVODSeries.sourceCategory(of: apiId) else { continue }
            guard let source = sources[sourceId], standIn.holdsOnlySeries != false else {
                context.delete(standIn)
                continue
            }
            if standIn.name != source.name { standIn.name = source.name }
            if standIn.sortOrder != source.sortOrder { standIn.sortOrder = source.sortOrder }
            if source.isRestricted, !standIn.isRestricted { standIn.isRestricted = true }
        }
    }

    /// Whether the portal lists series in a section of their own.
    private func hasStalkerSeriesSection(_ listed: [StalkerCategory], stored: [String: Category]) -> Bool {
        listed.contains { $0.id != "*" }
            || stored.keys.contains { $0 != "*" && StalkerVODSeries.sourceCategory(of: $0) == nil }
    }

    /// Whether a full download walks the `vod` list. With the Movies tab hidden
    /// it does so only where that list is known or likely to hold series: the
    /// walk can take thousands of requests.
    func walksStalkerVOD(seriesCategories: [StalkerCategory], playlistId: UUID, skip: SyncSkipSet) -> Bool {
        guard skip.skipsKind(.vod) else { return true }
        guard !skip.skipsKind(.series) else { return false }
        let stored = buildExistingCategoryLookup(
            context: ModelContext(modelContainer), playlistId: playlistId, type: .series
        )
        return !hasStalkerSeriesSection(seriesCategories, stored: stored)
            || stored.keys.contains { StalkerVODSeries.sourceCategory(of: $0) != nil }
    }

    /// Guesses only for a category never opened: one with stored content keeps
    /// its place until the portal's list says what it holds. Returns the
    /// stand-ins it added, by source id.
    private func guessStalkerSeriesCategories(
        sources: [String: Category],
        standIns: [String: Category],
        in context: ModelContext
    ) -> [String: String] {
        var added: [String: String] = [:]
        for (apiId, source) in sources where source.holdsOnlySeries == nil && source.contentImportedAt == nil {
            guard StalkerVODSeries.nameSuggestsSeries(source.name), !holdsMovies(source, in: context) else { continue }
            source.holdsOnlySeries = true
            if standIns[StalkerVODSeries.standInApiId(for: apiId)] == nil {
                added[source.id] = insertStalkerSeriesStandIn(for: source, in: context)
            }
        }
        return added
    }

    private func holdsMovies(_ category: Category, in context: ModelContext) -> Bool {
        let id = category.id
        var descriptor = FetchDescriptor<Movie>(predicate: #Predicate { $0.categoryId == id })
        descriptor.fetchLimit = 1
        return (try? context.fetchCount(descriptor)) ?? 0 > 0
    }

    // MARK: - Other profiles

    /// The catalog holds the active profile's state only. When a row takes over
    /// from another (`targets`: new id by old id), this gives the other
    /// profiles' mirror records of the old one a counterpart, so a category
    /// they hid stays hidden and a favorite stays a favorite. A record that
    /// already exists for the new row wins.
    func copyOtherProfilesState(
        from targets: [String: String],
        to kind: SyncedContentKind,
        profiles: ProfileHiddenStateSource?
    ) {
        guard !targets.isEmpty, let profiles else { return }
        let context = ModelContext(profiles.mirrorContainer)
        context.autosaveEnabled = false
        let ids = Array(targets.keys) + Array(targets.values)
        let records: [UserContentState]
        do {
            records = try context.fetch(
                FetchDescriptor<UserContentState>(predicate: #Predicate { ids.contains($0.contentId) })
            )
        } catch {
            Logger.database.warning("Stalker: other profiles' state unreadable; not carried over")
            return
        }
        func key(_ profileID: UUID, _ contentId: String) -> String {
            "\(profileID.uuidString)|\(contentId)"
        }
        var present = Set(records.map { key($0.profileID ?? UserProfile.defaultProfileID, $0.contentId) })
        for record in records {
            let profileID = record.profileID ?? UserProfile.defaultProfileID
            guard profileID != profiles.activeProfileID, let target = targets[record.contentId] else { continue }
            let copy = UserContentState(
                contentId: target, kind: kind, profileID: profileID,
                isFavorite: record.isFavorite,
                addedToWatchlistDate: record.addedToWatchlistDate,
                favoriteOrder: record.favoriteOrder,
                recommendationVoteRaw: record.recommendationVoteRaw,
                isHidden: record.isHidden,
                customOrder: record.customOrder
            )
            let carries = copy.isFavorite || copy.addedToWatchlistDate != nil || copy.recommendationVoteRaw != 0
                || copy.isHidden || copy.customOrder != nil
            guard carries, present.insert(key(profileID, target)).inserted else { continue }
            context.insert(copy)
        }
        if context.hasChanges { try? context.save() }
    }

    // MARK: - Full download

    /// The `vod` categories a full walk requests: the visible ones, and the
    /// hidden ones whose stand-in is visible.
    func stalkerVODCategoriesToWalk(
        _ categories: [StalkerCategory],
        playlistId: UUID,
        skip: SyncSkipSet
    ) -> [StalkerCategory] {
        let prefix = "\(playlistId.uuidString)-\(CategoryType.vod.rawValue)-"
        let walked = Set(Self.stalkerCategoriesToWalk(categories, playlistPrefix: prefix, skip: skip).map(\.id))
        guard walked.count < categories.count, !skip.skipsKind(.series) else {
            return categories.filter { walked.contains($0.id) }
        }
        let standIns = buildExistingCategoryLookup(
            context: ModelContext(modelContainer), playlistId: playlistId, type: .series
        )
        return categories.filter { category in
            if walked.contains(category.id) { return true }
            guard let standIn = standIns[StalkerVODSeries.standInApiId(for: category.id)] else { return false }
            return !skip.skipsCategory(standIn.id)
        }
    }
}
