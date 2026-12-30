//
//  ContentSyncManager+M3U.swift
//  Lume
//
//  The m3u sync pipeline: download the playlist file, stream-parse it in
//  batches, classify every entry as live / movie / series episode, and upsert
//  into the same SwiftData models the Xtream pipeline fills — so every view
//  (browsing, search, favorites, EPG) works identically for both source types.
//

import Foundation
import OSLog
import SwiftData

// MARK: - Classification

/// Decides what kind of content an m3u entry is. m3u playlists mix live
/// channels, movies and series episodes in one flat list, so we classify by
/// the signals providers actually emit, in priority order: a season/episode
/// token in the title; an explicit `type="video"` attribute marking VOD; then
/// the URL shape — Xtream-style `/movie/`–`/series/` paths or a video-file
/// extension mark VOD, while live streaming endpoints (`/channel/`–`/live/`
/// paths, an `index.*` segment filename, or a `.ts`/`.m3u8`/no extension) are
/// live. The live-endpoint signal is checked *before* the extension test
/// because some providers serve live channels through `…/index.mpeg`-style
/// URLs whose extension would otherwise read as on-demand video; the `type`
/// attribute, when present, is the only thing distinguishing a movie from a
/// live channel for providers that serve both through that same endpoint shape.
nonisolated enum M3UClassifier {
    nonisolated enum Kind: Equatable {
        case live
        case movie
        case episode(series: String, season: Int, episode: Int)
    }

    /// File extensions that mark an entry as on-demand video. Deliberately
    /// excludes `ts` and `m3u8`, which are live/HLS container formats.
    static let vodExtensions: Set<String> = [
        "mp4", "mkv", "avi", "mov", "wmv", "flv", "webm", "m4v", "mpg", "mpeg"
    ]

    /// URL path segments that mark a live streaming endpoint — the live-side
    /// mirror of the `/movie/`–`/series/` VOD markers.
    static let liveStreamPathMarkers = ["/channel/", "/live/", "/stream/"]

    /// Explicit `type="…"` values that mark an entry as on-demand video. Some
    /// providers serve live channels and movies through identical URLs and
    /// only this attribute tells them apart.
    static let vodTypeMarkers: Set<String> = ["video", "movie", "vod"]

    /// The compiled season/episode token matcher. Hoisted because building it
    /// per call recompiles the same ICU pattern once per entry, which is ~40 s
    /// over a 1.7M-entry playlist. Matching on a shared instance is thread-safe.
    private static let episodeToken = try! NSRegularExpression( // swiftlint:disable:this force_try
        pattern: #"\bS\d{1,3}\s*E\d{1,4}\b|\b\d{1,3}x\d{1,4}\b"#,
        options: [.caseInsensitive]
    )

    static func classify(_ entry: M3UEntry) -> Kind {
        classification(of: entry).kind
    }

    /// `classify`, plus the episode title taken from the very token match that
    /// decided the entry is an episode. The import path reads the title from
    /// here instead of calling `ContentSyncManager.cleanEpisodeTitle`, which
    /// would run the identical pattern a second time over every episode name.
    static func classification(of entry: M3UEntry) -> (kind: Kind, episodeTitle: String) {
        if let info = episodeInfo(in: entry.name) {
            return (.episode(series: info.series, season: info.season, episode: info.episode), info.title)
        }

        // An explicit VOD `type` is the strongest signal — it wins over the URL
        // heuristics, which can't distinguish live from on-demand when a
        // provider serves both through the same `…/index.mpeg` endpoint shape.
        if let type = entry.type?.lowercased(), vodTypeMarkers.contains(type) {
            return (.movie, "")
        }

        let lowerURL = entry.url.lowercased()
        if lowerURL.contains("/movie/") || lowerURL.contains("/series/") {
            return (.movie, "")
        }
        if isLiveStreamURL(lowerURL) {
            return (.live, "")
        }
        if let ext = pathExtension(of: lowerURL), vodExtensions.contains(ext) {
            return (.movie, "")
        }
        return (.live, "")
    }

    /// Whether a URL is a live streaming endpoint rather than a VOD file.
    /// Two signals: a known live path segment, or an `index.*` filename — the
    /// streaming-manifest convention IPTV channels use (e.g.
    /// `…/channel/<id>/index.mpeg`), as opposed to a per-title VOD filename.
    /// Expects an already-lowercased URL.
    static func isLiveStreamURL(_ lowerURL: String) -> Bool {
        if liveStreamPathMarkers.contains(where: { lowerURL.contains($0) }) {
            return true
        }
        var path = Substring(lowerURL)
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            path = path[..<cut]
        }
        let filenameStart = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        return path[filenameStart...].hasPrefix("index.")
    }

    /// Finds the first `SxxExx` / `NxM` token in a title and splits it into the
    /// series name (everything before the token), the season/episode numbers,
    /// and the episode title (everything after it — byte-identical to what
    /// `ContentSyncManager.cleanEpisodeTitle` derives from the same name).
    static func episodeInfo(in name: String) -> (series: String, season: Int, episode: Int, title: String)? {
        guard let found = episodeToken.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let match = Range(found.range, in: name)
        else {
            return nil
        }

        let token = name[match].lowercased().filter { !$0.isWhitespace }
        let season: Int?
        let episode: Int?
        if token.hasPrefix("s"), let eIndex = token.firstIndex(of: "e") {
            season = Int(token[token.index(after: token.startIndex) ..< eIndex])
            episode = Int(token[token.index(after: eIndex)...])
        } else if let xIndex = token.firstIndex(of: "x") {
            season = Int(token[..<xIndex])
            episode = Int(token[token.index(after: xIndex)...])
            // The bare NxM form is ambiguous with video resolutions
            // ("640x480") in channel names; no show has hundreds of seasons.
            if let season, season > 100 { return nil }
        } else {
            return nil
        }
        guard let season, let episode else { return nil }

        let separators = CharacterSet(charactersIn: " -–—·:|.").union(.whitespacesAndNewlines)
        var series = String(name[..<match.lowerBound]).trimmingCharacters(in: separators)
        if series.isEmpty {
            // Token-first titles ("S01E01 Pilot"): fall back to whatever
            // follows so episodes still cluster under a stable name.
            series = String(name[match.upperBound...]).trimmingCharacters(in: separators)
        }
        guard !series.isEmpty else { return nil }
        return (series, season, episode, String(name[match.upperBound...]).trimmingCharacters(in: separators))
    }

    /// The path extension of a URL string, ignoring query and fragment.
    /// String-based (not `URL`) because it runs for every entry of very large
    /// playlists, and provider URLs aren't always RFC-valid.
    static func pathExtension(of urlString: String) -> String? {
        var path = Substring(urlString)
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            path = path[..<cut]
        }
        guard let dot = path.lastIndex(of: "."),
              let slash = path.lastIndex(of: "/"),
              dot > slash
        else { return nil }
        let ext = path[path.index(after: dot)...]
        guard !ext.isEmpty, ext.count <= 5, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return ext.lowercased()
    }
}

// MARK: - Identity

/// Stable identity for m3u content. m3u entries have no provider IDs, so the
/// stream URL is the identity: it's hashed with FNV-1a 64 (deterministic
/// across launches — unlike `Hashable`'s seeded `hashValue`) into the same
/// id/streamId shapes the Xtream pipeline uses, keeping re-syncs idempotent.
nonisolated enum M3UIdentity {
    static func hash64(_ string: String) -> UInt64 {
        hash64(string.utf8)
    }

    static func hash64(_ bytes: some Sequence<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// Compact string key for composing element ids.
    static func key(for string: String) -> String {
        String(hash64(string), radix: 36)
    }

    /// Positive `Int` for model fields that mirror Xtream's numeric stream ids.
    static func numericId(for string: String) -> Int {
        Int(bitPattern: UInt(truncatingIfNeeded: hash64(string)) & 0x7FFF_FFFF_FFFF_FFFF)
    }

    // The composed row ids. `LumePerformanceTests` builds these to seed the
    // stores it then times the shipped upsert against — a benchmark composing
    // the shape by hand would silently measure inserts once this changed.

    static func seriesId(playlistId: UUID, name: String) -> String {
        "\(playlistId.uuidString)-series-\(key(for: name))"
    }

    static func episodeId(seriesId: String, url: String) -> String {
        "\(seriesId)-episode-\(key(for: url))"
    }

    /// A live channel's row id: one row per (stream URL, group, name).
    ///
    /// Curated playlists list the same stream in several groups — a channel
    /// under a country guide and again under a genre group — and point many
    /// differently named entries at one feed inside a group (separator rows,
    /// or an event and its backup). A row holds one `categoryId` and one
    /// name, so keying on the URL alone let every later occurrence take the
    /// row over, and a group whose channels all reappear further down the
    /// file came out empty.
    ///
    /// The first occurrence of a URL keeps the URL-only id every earlier build
    /// wrote, so favorites, history and custom order stay on that row; each
    /// other (group, name) gets its own row, suffixed with their key. An exact
    /// repeat — same URL, group and name — still collapses to one row.
    ///
    /// `firstOccurrences` maps the URL hash to the hash of its first (group,
    /// name), and must live for the whole file (`M3UImportState`): the batches
    /// split a file at arbitrary points.
    static func liveId(playlistId: UUID, entry: M3UEntry, firstOccurrences: inout [UInt64: UInt64]) -> String {
        let base = "\(playlistId.uuidString)-live-\(key(for: entry.url))"
        // U+001F can't appear in either field, so ("a", "bc") and ("ab", "c")
        // never hash alike.
        let occurrence = hash64("\(entry.group ?? "")\u{1F}\(entry.name)")
        let urlHash = hash64(entry.url)
        guard let first = firstOccurrences[urlHash] else {
            firstOccurrences[urlHash] = occurrence
            return base
        }
        return first == occurrence ? base : "\(base)-o\(String(occurrence, radix: 36))"
    }
}

// MARK: - Sync pipeline

extension ContentSyncManager {
    private static let uncategorizedGroup = "Uncategorized"

    /// The m3u pipeline: download → classify/import → EPG.
    func performM3USync(playlist: Playlist, playlistId: UUID, progress: SyncProgress?, skip: SyncSkipSet = .none) async throws {
        let serverURL = playlist.serverURL
        let storedEPGURL = playlist.epgURL
        let userAgent = playlist.effectiveUserAgent
        let client = M3UClient()

        await progress?.start(.playlistDownload)
        // Local imported files are parsed in place; only downloads are temp
        // files we own and must clean up.
        let isRemote = !(URL(string: serverURL)?.isFileURL ?? false)
        // `Perf.measure` ends the interval in a `defer`: a failed download and a
        // cancelled one both throw, and an interval left open never resolves in
        // a trace.
        let download = try await Perf.measure(.m3uDownload) {
            try await client.downloadPlaylist(from: serverURL, userAgent: userAgent)
        }
        let fileURL = download.url
        defer { if isRemote { try? FileManager.default.removeItem(at: fileURL) } }
        await progress?.complete(.playlistDownload)

        let digest = download.digest.map(skip.combinedDigest)
        if m3uImportIsRedundant(digest: digest, playlistId: playlistId) {
            await completeSkippedM3USync(
                playlistId: playlistId, fileURL: fileURL, storedEPGURL: storedEPGURL, progress: progress
            )
            return
        }

        await progress?.start(.playlistImport)
        // Download and import are separate intervals on purpose: profiling a
        // 600k-entry playlist showed the SwiftData import — not the download —
        // owning the multi-minute wait, and one combined number hid that.
        // `Perf.measure` again, for the same reason: a cancelled import throws,
        // and that is now a routine path rather than an edge case.
        let summary = try await Perf.measure(.m3uImport) {
            try await importM3UFile(fileURL, playlistId: playlistId, progress: progress, skip: skip)
        }
        let imported = summary.liveCount + summary.movieCount + summary.episodeCount
        recordM3UDigest(digest, playlistId: playlistId, importedCount: imported)
        Logger.database.info(
            "m3u import finished: \(summary.liveCount) live, \(summary.movieCount) movies, \(summary.episodeCount) episodes"
        )
        await progress?.update(detail: "\(imported) items", fraction: 1)
        await progress?.complete(.playlistImport)

        // When the user didn't supply a guide URL, adopt (and remember) the
        // playlist's own url-tvg header so its EPG source is configured
        // automatically. The guide itself is fetched separately by EPGSyncManager.
        if storedEPGURL == nil, let discovered = summary.headerEPGURL {
            persistDiscoveredEPGURL(discovered, playlistId: playlistId)
        }

        markPlaylistUpdated(playlistId)
    }

    // MARK: - Batch import

    /// Writes one already-classified batch. Classification happens off this
    /// actor, in `M3UBatchClassifier`, so everything here is store work.
    func importBatch(_ batch: M3UClassifiedBatch, playlistId: UUID, state: M3UImportState) throws {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false

        try ensureCategories(for: batch, playlistId: playlistId, state: state, context: context)
        var touched = TitleGroupPrimaries.Touched()
        let skip = state.skip
        if !skip.skipsKind(.live) {
            Perf.measure(.m3uUpsertLive) { importLive(batch.live, playlistId: playlistId, state: state, context: context) }
        }
        if !skip.skipsKind(.vod) {
            Perf.measure(.m3uUpsertMovies) {
                importMovies(batch.movies, playlistId: playlistId, state: state, context: context, touched: &touched.movies)
            }
        }
        if !skip.skipsKind(.series) {
            Perf.measure(.m3uUpsertEpisodes) {
                importEpisodes(batch.episodes, playlistId: playlistId, state: state, context: context, touched: &touched.series)
            }
        }
        // Elected once after the last batch (`electDeferredTitleGroupPrimaries`):
        // a title split across batches would otherwise be re-fetched and
        // re-elected by every batch that adds a copy.
        state.titleGroups?.add(touched)

        // A re-sync where the provider changed nothing leaves the context clean
        // (see ContentSyncManager+M3UFields): skip save() entirely rather than
        // pay a full transaction for zero rows.
        if context.hasChanges { try Perf.measure(.m3uBatchSave) { try context.save() } }
    }

    /// The import's one `isCategoryGroupPrimary` election, after its last
    /// batch and before the sweep.
    func electDeferredTitleGroupPrimaries(_ state: M3UImportState) throws {
        do {
            try Perf.measure(.m3uTitleGroupPrimaries) { try state.titleGroups?.run(in: modelContainer) }
        } catch {
            throw SyncError.databaseError(error)
        }
    }

    /// Creates any categories this batch references for the first time.
    /// Group titles double as the category's `apiId` — m3u has no numeric ids.
    private func ensureCategories(
        for batch: M3UClassifiedBatch,
        playlistId: UUID,
        state: M3UImportState,
        context: ModelContext
    ) throws {
        var needed: [(type: CategoryType, group: String)] = []
        func collect(_ group: String?, type: CategoryType) {
            let name = (group?.isEmpty == false) ? group! : Self.uncategorizedGroup
            let key = "\(type.rawValue)|\(name)"
            // Record every category referenced this sync — including ones that
            // already exist — so the post-import sweep keeps them.
            state.seenCategoryKeys.insert(key)
            guard !state.knownCategories.contains(key) else { return }
            state.knownCategories.insert(key)
            needed.append((type, name))
        }
        for entry in batch.live {
            collect(entry.group, type: .live)
        }
        for entry in batch.movies {
            collect(entry.group, type: .vod)
        }
        for (entry, _, _, _, _) in batch.episodes {
            collect(entry.group, type: .series)
        }

        guard !needed.isEmpty else { return }
        guard let playlist = try context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { throw SyncError.playlistNotFound }

        for (type, group) in needed {
            let category = Category(apiId: group, name: group, parentId: 0, type: type, playlist: playlist)
            var order = state.categoryOrder[type.rawValue, default: 0]
            category.sortOrder = order
            order += 1
            state.categoryOrder[type.rawValue] = order
            category.lastRefreshed = Date()
            context.insert(category)
        }
    }

    func categoryId(for group: String?, type: CategoryType, playlistId: UUID) -> String {
        let name = (group?.isEmpty == false) ? group! : Self.uncategorizedGroup
        return "\(playlistId.uuidString)-\(type.rawValue)-\(name)"
    }

    private func importLive(_ entries: [M3UEntry], playlistId: UUID, state: M3UImportState, context: ModelContext) {
        guard !entries.isEmpty else { return }
        state.importedLive += entries.count
        let kept = keptLive(entries, playlistId: playlistId, state: state)
        guard !kept.isEmpty else { return }
        let ids = kept.map(\.id)
        state.seenLiveIds.formUnion(ids.lazy.map(M3UIdentity.hash64))
        var existing: [String: LiveStream] = [:]
        let fetched = (try? context.fetch(
            FetchDescriptor<LiveStream>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        for stream in fetched {
            existing[stream.id] = stream
        }

        for (entry, id, category) in kept {
            let stream: LiveStream
            if let found = existing[id] {
                stream = found
            } else {
                stream = LiveStream(id: id, streamId: M3UIdentity.numericId(for: entry.url), name: "")
                context.insert(stream)
                existing[id] = stream
                // Assigned only on insert, and only ever past the highest `num`
                // this playlist stores (see `M3UImportState.liveNum`): an
                // existing row keeps its original `num` forever, so a reordered
                // file leaves the whole tail clean for the dirty check.
                stream.num = state.liveNum
                state.liveNum += 1
            }
            applyM3ULiveStreamFields(from: entry, to: stream, categoryId: category)
            Self.applyM3UCatchupFields(from: entry, to: stream)
        }
    }

    private func importMovies(
        _ entries: [M3UEntry],
        playlistId: UUID,
        state: M3UImportState,
        context: ModelContext,
        touched: inout Set<TitleGroupPrimaries.CategoryKey>
    ) {
        guard !entries.isEmpty else { return }
        state.importedMovies += entries.count
        let kept = keptMovies(entries, playlistId: playlistId, state: state)
        guard !kept.isEmpty else { return }
        let ids = kept.map(\.id)
        state.seenMovieIds.formUnion(ids.lazy.map(M3UIdentity.hash64))
        var existing: [String: Movie] = [:]
        let fetched = (try? context.fetch(
            FetchDescriptor<Movie>(predicate: #Predicate { ids.contains($0.id) })
        )) ?? []
        for movie in fetched {
            existing[movie.id] = movie
        }

        for (entry, id, category) in kept {
            let movie: Movie
            if let found = existing[id] {
                movie = found
            } else {
                movie = Movie(id: id, streamId: M3UIdentity.numericId(for: entry.url), name: "")
                context.insert(movie)
                existing[id] = movie
                // Assigned only on insert, for the reason spelled out in
                // `importLive`.
                movie.num = state.movieNum
                state.movieNum += 1
            }
            TitleGroupPrimaries.track(movie, into: &touched) {
                applyM3UMovieFields(from: entry, to: movie, categoryId: category)
            }
        }
    }

    private func importEpisodes(
        _ allEntries: [M3UClassifiedEpisode],
        playlistId: UUID,
        state: M3UImportState,
        context: ModelContext,
        touched: inout Set<TitleGroupPrimaries.CategoryKey>
    ) {
        let entries = keptEpisodes(allEntries, playlistId: playlistId, state: state)
        guard !entries.isEmpty else { return }

        let seriesIds = entries.map { M3UIdentity.seriesId(playlistId: playlistId, name: $0.series) }
        let episodeIds = entries.enumerated().map { index, entry in
            M3UIdentity.episodeId(seriesId: seriesIds[index], url: entry.0.url)
        }
        state.seenSeriesIds.formUnion(seriesIds.lazy.map(M3UIdentity.hash64))
        state.seenEpisodeIds.formUnion(episodeIds.lazy.map(M3UIdentity.hash64))
        var seriesById = existingSeries(ids: seriesIds, context: context)
        var existingEpisodes = existingEpisodes(ids: episodeIds, context: context)
        // The series fields are per-series, not per-episode: one show can carry
        // ~2,800 episodes in a provider file, all naming the same group title.
        // This cache is deliberately local to the batch — every batch runs on a
        // fresh ModelContext, so it can never stand in for rows this context
        // does not hold. Only 44 of ~47,440 series in a provider file span more
        // than one group title; for those the batch's first entry wins.
        var seriesApplied = Set<String>()

        for (index, item) in entries.enumerated() {
            let (entry, seriesName, season, episodeNum, episodeTitle) = item
            let seriesId = seriesIds[index]

            let series: Series
            if let found = seriesById[seriesId] {
                series = found
            } else {
                series = Series(id: seriesId, seriesId: M3UIdentity.numericId(for: seriesName), name: seriesName)
                series.num = state.seriesNum
                state.seriesNum += 1
                context.insert(series)
                seriesById[seriesId] = series
            }
            // A series with no cover yet keeps consulting later entries, so an
            // early episode without artwork doesn't leave the show blank.
            if seriesApplied.insert(seriesId).inserted || series.cover == nil {
                TitleGroupPrimaries.track(series, into: &touched) {
                    let category = categoryId(for: entry.group, type: .series, playlistId: playlistId)
                    applyM3USeriesFields(from: entry, to: series, categoryId: category)
                }
            }

            let episodeId = episodeIds[index]
            let episode: Episode
            if let found = existingEpisodes[episodeId] {
                episode = found
            } else {
                episode = Episode(
                    id: episodeId,
                    episodeId: M3UIdentity.key(for: entry.url),
                    title: "",
                    containerExtension: M3UClassifier.pathExtension(of: entry.url) ?? "mp4",
                    seasonNum: season,
                    episodeNum: episodeNum
                )
                context.insert(episode)
                // Assigned after `insert`, never through the initializer:
                // wiring the inverse on an instance the context does not hold
                // yet makes `insert` migrate it out of the transient backing
                // store. 150k episodes, same catalog: 125.5 s / 557 MB peak
                // that way, 25.1 s / 74 MB this way.
                // See `M3UEpisodeRelationshipBenchmarks`.
                episode.series = series
                existingEpisodes[episodeId] = episode
            }
            applyM3UEpisodeFields(from: entry, title: episodeTitle, to: episode)
            state.importedEpisodes += 1
        }
    }

    // MARK: - Playlist bookkeeping

    func persistDiscoveredEPGURL(_ url: String, playlistId: UUID) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        guard let playlist = try? context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { return }
        playlist.epgURL = url
        EPGSourceReconciler.reconcile(playlist, in: context)
        try? context.save()
        Logger.database.info("Adopted EPG URL from playlist url-tvg header")
    }

    func markPlaylistUpdated(_ playlistId: UUID) {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        guard let playlist = try? context.fetch(
            FetchDescriptor<Playlist>(predicate: #Predicate { $0.id == playlistId })
        ).first else { return }
        playlist.lastUpdated = Date()
        try? context.save()
    }
}
