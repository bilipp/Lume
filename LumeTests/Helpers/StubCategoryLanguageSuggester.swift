//
//  StubCategoryLanguageSuggester.swift
//  LumeTests
//
//  A scripted `CategoryLanguageSuggesting`: answers from a name-to-code table
//  in batches of `batchSize`, through the same validation as the real one.
//  `holdsBatches` keeps every batch back until `release()`, for tests of
//  what happens while suggestions are still running.
//

import Foundation
@testable import Lume
import os

final nonisolated class StubCategoryLanguageSuggester: CategoryLanguageSuggesting {
    private struct State {
        var requests: [[String]] = []
        var released = false
    }

    let answers: [String: String]
    let batchSize: Int
    let holdsBatches: Bool
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(answers: [String: String], batchSize: Int = 40, holdsBatches: Bool = false) {
        self.answers = answers
        self.batchSize = batchSize
        self.holdsBatches = holdsBatches
    }

    /// The name lists `suggestions(for:allowedCodes:)` was called with.
    var requests: [[String]] {
        state.withLock(\.requests)
    }

    /// Lets held batches through.
    func release() {
        state.withLock { $0.released = true }
    }

    func suggestions(
        for names: [String],
        allowedCodes: Set<String>
    ) -> AsyncStream<CategoryLanguageSuggestionBatch> {
        state.withLock { $0.requests.append(names) }
        let answers = answers
        let batchSize = batchSize
        let holdsBatches = holdsBatches
        let state = state
        return AsyncStream { continuation in
            let work = Task.detached {
                for range in CategoryLanguageSuggestions.batchRanges(count: names.count, size: batchSize) {
                    while holdsBatches, !state.withLock(\.released) {
                        guard !Task.isCancelled else { break }
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    if Task.isCancelled { break }
                    let guesses = range.compactMap { index in
                        answers[names[index]].map { RawCategoryLanguageGuess(index: index - range.lowerBound, code: $0) }
                    }
                    let codes = CategoryLanguageSuggestions.validated(guesses, batch: range, allowedCodes: allowedCodes)
                    continuation.yield(CategoryLanguageSuggestionBatch(range: range, codes: codes))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}
