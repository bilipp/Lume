//
//  SearchVocabularyServiceTests.swift
//  LumeTests
//
//  Building Search's word list from a catalog on a real store file: the
//  paged reads seek by id with a `.lexical` sort, which an in-memory store
//  evaluates in Swift instead of SQL.
//

import Foundation
@testable import Lume
import SwiftData
import Testing

@MainActor
struct SearchVocabularyServiceTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("SearchVocabularyServiceTests-\(UUID().uuidString)", isDirectory: true)

    private var fileURL: URL {
        directory.appendingPathComponent("words.bin")
    }

    private func withCatalog<T>(_ body: (ModelContainer) async throws -> T) async throws -> T {
        defer { try? FileManager.default.removeItem(at: directory) }
        return try await OnDiskCatalogStore.withContext { context in
            let movies = ["The Hollow Lighthouse", "Søren and the Lighthouse", "Grey’s Station", "Spider-Man Returns"]
            for (index, name) in movies.enumerated() {
                context.insert(Movie(id: "m-\(index)", streamId: index, name: name))
            }
            for (index, name) in ["Lighthouse Keepers", "Night Harbour"].enumerated() {
                context.insert(Series(id: "s-\(index)", seriesId: index, name: name))
            }
            for (index, name) in ["Harbour News HD", "Lighthouse Kids"].enumerated() {
                context.insert(LiveStream(id: "l-\(index)", streamId: index, name: name))
            }
            try context.save()
            return try await body(context.container)
        }
    }

    private func builder(
        _ container: ModelContainer,
        now: @escaping @Sendable () -> Date = { .now }
    ) -> SearchVocabularyBuilder {
        SearchVocabularyBuilder(
            modelContainer: container,
            fileURL: fileURL,
            pageSize: 2,
            pagePause: .zero,
            busyPause: .milliseconds(5),
            now: now
        )
    }

    @Test func `builds from every title type and round trips through the file`() async throws {
        try await withCatalog { container in
            let built = try #require(try await builder(container).run { false })

            #expect(built.rowCounts == SearchVocabulary.RowCounts(movies: 4, series: 2, liveStreams: 2))
            #expect(built.occurrences(of: "lighthouse") == 4)
            #expect(built.occurrences(of: "harbour") == 2)
            #expect(built.spellings(containing: "soren") == ["Søren"])
            #expect(built.corrections(for: "lighthosue") == ["lighthouse"])
            #expect(SearchVocabulary.load(from: fileURL) == built)
        }
    }

    @Test func `skips while the row counts match and the list is young`() async throws {
        try await withCatalog { container in
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
            _ = try await builder(container) { start }.run { false }

            let sixDays = start.addingTimeInterval(6 * 24 * 60 * 60)
            #expect(try await builder(container) { sixDays }.run { false } == nil)

            let eightDays = start.addingTimeInterval(8 * 24 * 60 * 60)
            #expect(try await builder(container) { eightDays }.run { false } != nil)

            let context = ModelContext(container)
            context.insert(Movie(id: "m-9", streamId: 9, name: "Harbour Lights"))
            try context.save()
            let rebuilt = try #require(try await builder(container) { eightDays }.run { false })
            #expect(rebuilt.rowCounts.movies == 5)
            #expect(rebuilt.occurrences(of: "harbour") == 3)
        }
    }

    @Test func `rebuilds when the file is corrupt`() async throws {
        try await withCatalog { container in
            _ = try await builder(container).run { false }
            try Data("not a word list".utf8).write(to: fileURL)

            #expect(try await builder(container).run { false } != nil)
            #expect(SearchVocabulary.load(from: fileURL) != nil)
        }
    }

    @Test func `waits while the app is busy`() async throws {
        try await withCatalog { container in
            let gate = BusyGate(busyChecks: 3)

            let built = try await builder(container).run { await gate.isBusy() }

            #expect(built != nil)
            #expect(await gate.checks > 3)
        }
    }

    @Test func `folds triggers during a pass into one more pass`() async throws {
        try await withCatalog { container in
            let gate = MainActorGate()
            var builders = 0
            let service = SearchVocabularyService(
                fileURL: fileURL,
                isEnabled: true,
                isBusy: { gate.check() },
                makeBuilder: { container, url in
                    builders += 1
                    return SearchVocabularyBuilder(
                        modelContainer: container, fileURL: url, pagePause: .zero, busyPause: .milliseconds(5)
                    )
                }
            )

            service.rebuildIfNeeded(container: container)
            while gate.checks == 0 {
                try await Task.sleep(for: .milliseconds(5))
            }
            service.rebuildIfNeeded(container: container)
            service.rebuildIfNeeded(container: container)
            gate.isOpen = true
            await service.waitUntilIdle()

            #expect(builders == 1)
            #expect(service.completedPasses == 2)
            #expect(SearchVocabulary.load(from: fileURL) != nil)
        }
    }

    @Test func `loads on demand and keeps a rebuilt list once loaded`() async throws {
        try await withCatalog { container in
            let service = SearchVocabularyService(
                fileURL: fileURL,
                isEnabled: true,
                isBusy: { false },
                makeBuilder: { SearchVocabularyBuilder(modelContainer: $0, fileURL: $1, pagePause: .zero) }
            )
            #expect(await service.load() == nil)

            service.rebuildIfNeeded(container: container)
            await service.waitUntilIdle()
            let loaded = try #require(await service.load())
            #expect(loaded.occurrences(of: "lighthouse") == 4)

            let context = ModelContext(container)
            context.insert(Series(id: "s-9", seriesId: 9, name: "Lighthouse Harbour"))
            try context.save()
            service.rebuildIfNeeded(container: container)
            await service.waitUntilIdle()
            #expect(await service.load()?.occurrences(of: "lighthouse") == 5)

            service.releaseLoadedList()
            #expect(await service.load()?.occurrences(of: "lighthouse") == 5)
        }
    }

    @Test func `does nothing when disabled`() async throws {
        try await withCatalog { container in
            let service = SearchVocabularyService(fileURL: fileURL, isEnabled: false, isBusy: { false })

            service.rebuildIfNeeded(container: container)
            await service.waitUntilIdle()

            #expect(service.completedPasses == 0)
            #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        }
    }
}

private actor BusyGate {
    private let busyChecks: Int
    private(set) var checks = 0

    init(busyChecks: Int) {
        self.busyChecks = busyChecks
    }

    func isBusy() -> Bool {
        checks += 1
        return checks <= busyChecks
    }
}

@MainActor
private final class MainActorGate {
    var isOpen = false
    private(set) var checks = 0

    func check() -> Bool {
        checks += 1
        return !isOpen
    }
}
