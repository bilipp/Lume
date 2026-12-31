//
//  MacSubtitleTranslator.swift
//  Lume
//
//  On-device English -> Arabic subtitle translation on macOS using Apple's
//  native `Translation` framework (`.translationTask`). Preserves exact
//  timestamps, WebVTT headers/settings, and cue ordering; caches translated
//  files locally so re-toggling is instant.
//

import CryptoKit
import Foundation
import OSLog
import SwiftUI

#if os(macOS)
    import Translation
#endif

@MainActor
@Observable
final class MacSubtitleTranslator {
    enum State: Equatable {
        case idle
        case checkingAvailability
        case needsLanguagePack
        case translating(done: Int, total: Int)
        case completed(ExternalSubtitle)
        case unavailable(String)
        case failed(String)

        var isTranslating: Bool {
            if case .translating = self { return true }
            return false
        }

        var progressFraction: Double {
            if case let .translating(done, total) = self, total > 0 {
                return Double(done) / Double(total)
            }
            return 0
        }
    }

    private(set) var state: State = .idle
    private(set) var originalSubtitle: ExternalSubtitle?
    private(set) var translatedSubtitle: ExternalSubtitle?
    private(set) var showingArabic = false

    #if os(macOS)
        /// Bound to `.translationTask(translator.configuration)` inside `MacSubtitleEnhancementsView`.
        var configuration: TranslationSession.Configuration?
    #endif

    @ObservationIgnored private var pendingSource: ExternalSubtitle?
    @ObservationIgnored private var pendingOnComplete: ((ExternalSubtitle) -> Void)?
    @ObservationIgnored private var activeRunID = UUID()

    static let sourceLanguage = Locale.Language(identifier: "en")
    static let targetLanguage = Locale.Language(identifier: "ar")
    private static let batchSize = 40

    var isSupportedOnPlatform: Bool {
        #if os(macOS)
            if #available(macOS 15.0, *) { return true }
        #endif
        return false
    }

    /// Resets translator state when switching to a different video.
    func reset() {
        activeRunID = UUID()
        pendingSource = nil
        pendingOnComplete = nil
        originalSubtitle = nil
        translatedSubtitle = nil
        showingArabic = false
        state = .idle
        #if os(macOS)
            configuration = nil
        #endif
    }

    /// Switches live between the cached Arabic translation and the original English file.
    func toggleOriginalOrArabic(apply: (ExternalSubtitle) -> Void) {
        if showingArabic, let original = originalSubtitle {
            showingArabic = false
            apply(original)
        } else if let arabic = translatedSubtitle {
            showingArabic = true
            apply(arabic)
        }
    }

    /// Starts (or restores from cache) an on-device English -> Arabic translation of `subtitle`.
    func translateToArabic(
        _ subtitle: ExternalSubtitle,
        onComplete: @escaping (ExternalSubtitle) -> Void
    ) {
        originalSubtitle = subtitle

        // 1. Instant cache hit.
        if let cached = Self.cachedTranslation(for: subtitle) {
            translatedSubtitle = cached
            showingArabic = true
            state = .completed(cached)
            onComplete(cached)
            return
        }

        #if os(macOS)
            guard #available(macOS 15.0, *) else {
                state = .unavailable(String(localized: "Requires macOS 15 or later."))
                return
            }

            let runID = UUID()
            activeRunID = runID
            pendingSource = subtitle
            pendingOnComplete = onComplete
            state = .checkingAvailability

            Task {
                let status = await LanguageAvailability().status(
                    from: Self.sourceLanguage,
                    to: Self.targetLanguage
                )
                guard activeRunID == runID else { return }

                switch status {
                case .installed:
                    triggerSession()
                case .supported:
                    // Apple's `.translationTask` automatically presents the native
                    // language-pack download sheet when the session executes.
                    state = .needsLanguagePack
                    triggerSession()
                case .unsupported:
                    state = .unavailable(String(localized: "English to Arabic translation isn't available on this Mac."))
                @unknown default:
                    state = .unavailable(String(localized: "Translation language status is unavailable."))
                }
            }
        #else
            state = .unavailable(String(localized: "On-device subtitle translation is available on Mac."))
        #endif
    }

    func cancel() {
        activeRunID = UUID()
        pendingSource = nil
        pendingOnComplete = nil
        #if os(macOS)
            configuration = nil
        #endif
        if case .translating = state {
            state = .idle
        } else if case .needsLanguagePack = state {
            state = .idle
        } else if case .checkingAvailability = state {
            state = .idle
        }
    }

    #if os(macOS)
        @available(macOS 15.0, *)
        private func triggerSession() {
            if configuration == nil {
                configuration = TranslationSession.Configuration(
                    source: Self.sourceLanguage,
                    target: Self.targetLanguage
                )
            } else {
                configuration?.invalidate()
            }
        }

        /// Executed by SwiftUI's `.translationTask(translator.configuration)`.
        @available(macOS 15.0, *)
        func performTranslation(using session: TranslationSession) async {
            guard let source = pendingSource else { return }
            let runID = activeRunID
            let onComplete = pendingOnComplete

            // Parse off the main actor.
            let parsed = await Task.detached(priority: .userInitiated) {
                SubtitleDocument.load(from: source.fileURL)
            }.value

            guard activeRunID == runID else { return }
            guard var document = parsed, !document.cues.isEmpty else {
                state = .failed(String(localized: "Could not read this subtitle file (SRT or WebVTT required)."))
                return
            }

            let requests: [TranslationSession.Request] = document.cues.compactMap { cue in
                let clean = cue.plainText
                guard !clean.isEmpty else { return nil }
                return TranslationSession.Request(
                    sourceText: clean,
                    clientIdentifier: String(cue.index)
                )
            }

            guard !requests.isEmpty else {
                state = .failed(String(localized: "No translatable subtitle text was found."))
                return
            }

            do {
                try await session.prepareTranslation()
            } catch {
                guard activeRunID == runID else { return }
                state = .needsLanguagePack
                Logger.player.info("MacSubtitleTranslator prepareTranslation stopped: \(error.localizedDescription, privacy: .public)")
                return
            }

            guard activeRunID == runID else { return }
            state = .translating(done: 0, total: requests.count)

            var completedCount = 0
            do {
                for start in stride(from: 0, to: requests.count, by: Self.batchSize) {
                    try Task.checkCancellation()
                    guard activeRunID == runID else { return }

                    let end = min(start + Self.batchSize, requests.count)
                    let batch = Array(requests[start ..< end])
                    let responses = try await session.translations(from: batch)

                    for response in responses {
                        guard let idString = response.clientIdentifier,
                              let cueIndex = Int(idString),
                              document.cues.indices.contains(cueIndex)
                        else { continue }
                        let trimmed = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            document.cues[cueIndex].text = trimmed
                        }
                    }

                    completedCount = end
                    state = .translating(done: completedCount, total: requests.count)
                }
            } catch is CancellationError {
                return
            } catch {
                guard activeRunID == runID else { return }
                Logger.player.error("MacSubtitleTranslator batch error: \(error.localizedDescription, privacy: .public)")
                state = .failed(String(localized: "Translation paused: \(error.localizedDescription)"))
                return
            }

            guard activeRunID == runID else { return }

            let docSnapshot = document
            let written = await Task.detached(priority: .userInitiated) {
                Self.writeTranslatedFile(document: docSnapshot, for: source)
            }.value

            guard activeRunID == runID else { return }
            guard let result = written else {
                state = .failed(String(localized: "Could not save the translated subtitle file."))
                return
            }

            translatedSubtitle = result
            showingArabic = true
            pendingSource = nil
            pendingOnComplete = nil
            state = .completed(result)
            onComplete?(result)
        }
    #endif

    // MARK: - On-disk cache

    nonisolated static func cacheDirectory() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TranslatedSubtitles", isDirectory: true)
    }

    nonisolated static func cacheKey(for subtitle: ExternalSubtitle) -> String {
        let digest = SHA256.hash(data: Data("\(subtitle.id)|\(subtitle.fileURL.lastPathComponent)".utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func cachedTranslation(for subtitle: ExternalSubtitle) -> ExternalSubtitle? {
        let dir = cacheDirectory()
        let key = cacheKey(for: subtitle)
        for ext in ["srt", "vtt"] {
            let candidate = dir.appendingPathComponent("ar-\(key).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return ExternalSubtitle(
                    id: "\(subtitle.id)-ar",
                    label: "العربية · Apple",
                    fileURL: candidate
                )
            }
        }
        return nil
    }

    nonisolated static func writeTranslatedFile(
        document: SubtitleDocument,
        for source: ExternalSubtitle
    ) -> ExternalSubtitle? {
        let dir = cacheDirectory()
        let key = cacheKey(for: source)
        let destination = dir.appendingPathComponent("ar-\(key).\(document.format.fileExtension)")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let content = document.serialize()
            try content.write(to: destination, atomically: true, encoding: .utf8)
            return ExternalSubtitle(
                id: "\(source.id)-ar",
                label: "العربية · Apple",
                fileURL: destination
            )
        } catch {
            Logger.player.error("MacSubtitleTranslator write failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
