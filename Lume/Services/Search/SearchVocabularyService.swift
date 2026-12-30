//
//  SearchVocabularyService.swift
//  Lume
//
//  Keeps the file-backed `SearchVocabulary` in step with the catalog and
//  hands it to Search. It only reads the catalog, page by page, and writes
//  nothing to SwiftData. A list that lags the catalog only costs a missed
//  typo correction.
//

import Foundation
import OSLog
import SwiftData
#if canImport(UIKit)
    import UIKit
#endif

@MainActor
final class SearchVocabularyService {
    static let shared = SearchVocabularyService()

    private let fileURL: URL?
    private let isEnabled: Bool
    private let isBusy: @MainActor @Sendable () -> Bool
    private let makeBuilder: @MainActor (ModelContainer, URL) -> SearchVocabularyBuilder

    /// Passes run since launch, skipped ones included.
    private(set) var completedPasses = 0
    private var rebuild: Task<Void, Never>?
    private var rerunRequested = false
    private var loaded: SearchVocabulary?
    private var loading: Task<SearchVocabulary?, Never>?

    init(
        fileURL: URL? = SearchVocabulary.defaultFileURL,
        isEnabled: Bool = !LumeApp.isTestOrPreviewHost,
        isBusy: @escaping @MainActor @Sendable () -> Bool = { ContentIndexingService.shared.isForegroundBusy },
        makeBuilder: @escaping @MainActor (ModelContainer, URL) -> SearchVocabularyBuilder = {
            SearchVocabularyBuilder(modelContainer: $0, fileURL: $1)
        }
    ) {
        self.fileURL = fileURL
        self.isEnabled = isEnabled
        self.isBusy = isBusy
        self.makeBuilder = makeBuilder
        #if canImport(UIKit)
            NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseLoadedList() }
            }
        #endif
    }

    /// Rebuilds the list unless it still matches the catalog. A trigger while
    /// a pass runs is folded into one more pass after it.
    func rebuildIfNeeded(container: ModelContainer) {
        guard isEnabled, let fileURL else { return }
        guard rebuild == nil else {
            rerunRequested = true
            return
        }
        let builder = makeBuilder(container, fileURL)
        let isBusy = isBusy
        rebuild = Task(priority: .utility) {
            defer { rebuild = nil }
            repeat {
                rerunRequested = false
                do {
                    if let built = try await builder.run(isBusy: { @MainActor in isBusy() }) {
                        adopt(built)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    let nsError = error as NSError
                    Logger.indexing.error(
                        "Search word list build failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)"
                    )
                }
                completedPasses += 1
            } while rerunRequested
        }
    }

    /// The list for Search, read from its file on first use and then kept in
    /// memory. Nil until a first build has written it.
    func load() async -> SearchVocabulary? {
        if let loaded { return loaded }
        if let loading { return await loading.value }
        guard let fileURL else { return nil }
        let task = Task.detached(priority: .userInitiated) { SearchVocabulary.load(from: fileURL) }
        loading = task
        let vocabulary = await task.value
        guard loading == task else { return vocabulary }
        loading = nil
        loaded = vocabulary
        return vocabulary
    }

    func releaseLoadedList() {
        loaded = nil
        loading = nil
    }

    /// Waits for the running pass, and any rerun it picked up, to finish.
    func waitUntilIdle() async {
        while let rebuild {
            await rebuild.value
        }
    }

    /// Search only keeps a list in memory once it asked for one.
    private func adopt(_ built: SearchVocabulary) {
        guard loaded != nil || loading != nil else { return }
        loading = nil
        loaded = built
    }
}

actor SearchVocabularyBuilder {
    /// A list this old is rebuilt even when the row counts still match: a
    /// sync can replace titles without changing how many there are.
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    private let modelContainer: ModelContainer
    private let fileURL: URL
    private let pageSize: Int
    private let pagePause: Duration
    private let busyPause: Duration
    private let now: @Sendable () -> Date

    init(
        modelContainer: ModelContainer,
        fileURL: URL,
        pageSize: Int = 5000,
        pagePause: Duration = .milliseconds(100),
        busyPause: Duration = .seconds(20),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.modelContainer = modelContainer
        self.fileURL = fileURL
        self.pageSize = pageSize
        self.pagePause = pagePause
        self.busyPause = busyPause
        self.now = now
    }

    /// Builds and writes the list, or returns nil when the stored one still
    /// matches the catalog's row counts and is younger than `maxAge`.
    func run(isBusy: @Sendable () async -> Bool) async throws -> SearchVocabulary? {
        try await waitWhileBusy(isBusy)
        let rowCounts = try countRows()
        if let stored = SearchVocabulary.header(at: fileURL), isCurrent(stored, rowCounts: rowCounts) {
            return nil
        }

        var builder = SearchVocabulary.Builder()
        try await readNames(
            id: \Movie.id,
            name: \.name,
            where: { cursor in #Predicate { $0.id > cursor } },
            isBusy: isBusy,
            add: { builder.add($0) }
        )
        try await readNames(
            id: \Series.id,
            name: \.name,
            where: { cursor in #Predicate { $0.id > cursor } },
            isBusy: isBusy,
            add: { builder.add($0) }
        )
        try await readNames(
            id: \LiveStream.id,
            name: \.name,
            where: { cursor in #Predicate { $0.id > cursor } },
            isBusy: isBusy,
            add: { builder.add($0) }
        )
        try Task.checkCancellation()

        let vocabulary = builder.build(rowCounts: rowCounts, builtAt: now())
        try vocabulary.write(to: fileURL)
        Logger.indexing.info("Search word list built: \(vocabulary.wordCount) words")
        return vocabulary
    }

    private func isCurrent(_ stored: SearchVocabulary.Header, rowCounts: SearchVocabulary.RowCounts) -> Bool {
        let age = now().timeIntervalSince(stored.builtAt)
        return stored.rowCounts == rowCounts && age >= 0 && age < Self.maxAge
    }

    private func countRows() throws -> SearchVocabulary.RowCounts {
        let context = ModelContext(modelContainer)
        return try SearchVocabulary.RowCounts(
            movies: context.fetchCount(FetchDescriptor<Movie>()),
            series: context.fetchCount(FetchDescriptor<Series>()),
            liveStreams: context.fetchCount(FetchDescriptor<LiveStream>())
        )
    }

    private func readNames<Model: PersistentModel>(
        id: KeyPath<Model, String> & Sendable,
        name: KeyPath<Model, String>,
        where predicate: (_ cursor: String) -> Predicate<Model>,
        isBusy: @Sendable () async -> Bool,
        add: (String) -> Void
    ) async throws {
        var cursor: String? = ""
        while let after = cursor {
            try await waitWhileBusy(isBusy)
            cursor = try PagedRead.page(
                in: modelContainer,
                id: id,
                after: after,
                pageSize: pageSize,
                reading: [name],
                where: predicate,
                body: { add($0[keyPath: name]) }
            )
            if cursor != nil { try await Task.sleep(for: pagePause) }
        }
    }

    private func waitWhileBusy(_ isBusy: @Sendable () async -> Bool) async throws {
        try await Playlist.waitUntilIdle(in: modelContainer, isBusy: isBusy, pause: busyPause)
    }
}
