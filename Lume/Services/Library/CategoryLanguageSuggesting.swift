//
//  CategoryLanguageSuggesting.swift
//  Lume
//
//  Language suggestions for provider category names that `CategoryLanguage`
//  could not read. Only a suggestion: the selection model shows it marked as
//  such and the viewer can change it.
//

import Foundation

/// Suggestions for one batch of the names passed in. `range` covers every
/// input index the batch looked at, so a batch that found nothing still
/// reports those names as done.
nonisolated struct CategoryLanguageSuggestionBatch: Equatable {
    let range: Range<Int>
    /// Input index to bare ISO 639-1 code, only for names that got one.
    let codes: [Int: String]
}

nonisolated protocol CategoryLanguageSuggesting: Sendable {
    /// Batches in input order. The stream finishes after the last batch, or
    /// early when the consumer stops iterating or its task is cancelled.
    /// A batch that fails arrives empty; nothing is retried.
    func suggestions(
        for names: [String],
        allowedCodes: Set<String>
    ) -> AsyncStream<CategoryLanguageSuggestionBatch>
}

/// One answer as the model wrote it: an index into its batch and a code.
nonisolated struct RawCategoryLanguageGuess: Equatable {
    let index: Int
    let code: String
}

nonisolated enum CategoryLanguageSuggestions {
    /// The suggester this device can run, or nil when it has none.
    static func suggesterForThisDevice() -> (any CategoryLanguageSuggesting)? {
        #if canImport(FoundationModels) && !os(tvOS)
            if #available(iOS 26, macOS 26, visionOS 26, *) {
                return FoundationModelCategoryLanguageSuggester.makeIfAvailable()
            }
        #endif
        return nil
    }

    /// Consecutive index ranges of at most `size` covering `0 ..< count`.
    static func batchRanges(count: Int, size: Int) -> [Range<Int>] {
        guard count > 0, size > 0 else { return [] }
        return stride(from: 0, to: count, by: size).map { $0 ..< min($0 + size, count) }
    }

    /// Keeps the guesses that point at a name in `batch` and name a language
    /// in `allowedCodes`, keyed by input index. Guess indices are relative to
    /// the batch. A name the model answered twice keeps its first answer.
    static func validated(
        _ guesses: [RawCategoryLanguageGuess],
        batch: Range<Int>,
        allowedCodes: Set<String>
    ) -> [Int: String] {
        var result: [Int: String] = [:]
        for guess in guesses {
            guard guess.index >= 0, guess.index < batch.count else { continue }
            let inputIndex = batch.lowerBound + guess.index
            guard result[inputIndex] == nil,
                  let code = TrackLanguageMatcher.normalize(guess.code),
                  allowedCodes.contains(code)
            else { continue }
            result[inputIndex] = code
        }
        return result
    }
}
