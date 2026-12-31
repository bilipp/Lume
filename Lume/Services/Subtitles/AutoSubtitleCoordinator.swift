//
//  AutoSubtitleCoordinator.swift
//  Lume
//
//  Automatic subtitle discovery when playback begins without an active subtitle
//  track: checks Bazarr first (if configured), then falls back to OpenSubtitles,
//  downloads and attaches the best match for the viewer's preferred language
//  (English / Arabic), and surfaces a quiet, non-blocking status banner.
//

import Foundation
import OSLog
import SwiftData
import SwiftUI

@MainActor
@Observable
final class AutoSubtitleCoordinator {
    static let enabledKey = "player.autoDownloadSubtitles"

    struct StatusBanner: Equatable, Sendable {
        let message: String
        let source: String?
        let isError: Bool
    }

    /// Quiet, auto-dismissing status banner shown over the video when a subtitle is auto-loaded.
    private(set) var banner: StatusBanner?
    private(set) var isSearching = false

    /// The active sidecar subtitle (auto-loaded OR manually picked), shared with
    /// `MacSubtitleTranslator`, `SubtitleDelayController`, and `PlayerCatchUpService`.
    private(set) var lastLoadedSubtitle: ExternalSubtitle?
    private(set) var lastLoadedLanguage: String?

    @ObservationIgnored private var attemptedMediaIDs: Set<String> = []
    @ObservationIgnored private var bannerTask: Task<Void, Never>?

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(Self.enabledKey, default: true) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    /// Records a subtitle picked manually or loaded by translation so downstream tools know about it.
    func registerLoadedSubtitle(_ subtitle: ExternalSubtitle, language: String? = nil) {
        lastLoadedSubtitle = subtitle
        if let language {
            lastLoadedLanguage = language.lowercased()
        } else if lastLoadedLanguage == nil {
            lastLoadedLanguage = Self.inferLanguageCode(from: subtitle)
        }
    }

    func resetForMedia(_ mediaID: String) {
        if attemptedMediaIDs.contains(mediaID) == false {
            lastLoadedSubtitle = nil
            lastLoadedLanguage = nil
        }
    }

    /// Attempts to find, download, and apply a subtitle track for `media` once playback is ready.
    /// Never throws and never interrupts playback if Bazarr or OpenSubtitles is offline or out of quota.
    func attemptIfNeeded(
        media: PlayableMedia,
        ready: Bool,
        manualSheetOpen: Bool,
        modelContext: ModelContext,
        hasActiveSubtitle: () -> Bool,
        load: (ExternalSubtitle) -> Void
    ) async {
        guard isEnabled,
              ready,
              !manualSheetOpen,
              !attemptedMediaIDs.contains(media.id),
              SubtitleSources.supportsSearch(for: media)
        else { return }

        // Give embedded tracks and preferred-language auto-selection a moment to settle.
        do {
            try await Task.sleep(for: .seconds(3))
        } catch {
            return
        }

        guard !Task.isCancelled, !hasActiveSubtitle(), !manualSheetOpen else { return }

        let languages = Self.preferredLanguages()
        guard !languages.isEmpty else { return }
        guard let lookup = SubtitleLookup.resolve(for: media.contentRef, in: modelContext) else { return }

        attemptedMediaIDs.insert(media.id)
        isSearching = true
        defer { isSearching = false }

        let bazarr = BazarrService.shared
        let openSubtitles = OpenSubtitlesService.shared

        // 1. Bazarr first (local library, fast, no quota cost).
        if bazarr.isConfigured, let key = lookup.bazarrLookup {
            if let picked = await fetchFromBazarr(bazarr: bazarr, lookup: key, languages: languages),
               !Task.isCancelled, !hasActiveSubtitle()
            {
                registerLoadedSubtitle(picked.subtitle, language: picked.language)
                load(picked.subtitle)
                showBanner(
                    message: String(localized: "Loaded \(picked.languageName) subtitles"),
                    source: "Bazarr"
                )
                return
            }
        }

        guard !Task.isCancelled, !hasActiveSubtitle() else { return }

        // 2. Fall back to OpenSubtitles when configured and signed in.
        if openSubtitles.isConfigured, openSubtitles.isSignedIn {
            if let picked = await fetchFromOpenSubtitles(
                service: openSubtitles,
                query: lookup.openSubtitlesQuery,
                languages: languages
            ), !Task.isCancelled, !hasActiveSubtitle() {
                registerLoadedSubtitle(picked.subtitle, language: picked.language)
                load(picked.subtitle)
                showBanner(
                    message: String(localized: "Loaded \(picked.languageName) subtitles"),
                    source: "OpenSubtitles"
                )
                return
            }
        }
    }

    func showBanner(message: String, source: String? = nil, isError: Bool = false) {
        banner = StatusBanner(message: message, source: source, isError: isError)
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            banner = nil
        }
    }

    func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
    }

    // MARK: - Language preferences

    static func preferredLanguages() -> [String] {
        let playerPrefs = PlayerLanguageOptions.load().preferredSubtitleLanguages
        if !playerPrefs.isEmpty {
            return playerPrefs
        }
        let openPrefs = OpenSubtitlesService.shared.preferredLanguages
        if !openPrefs.isEmpty {
            return openPrefs
        }
        let appLang = Locale(identifier: Locale.preferredLanguages.first ?? "en")
            .language.languageCode?.identifier ?? "en"
        return appLang == "ar" ? ["ar", "en"] : ["en", "ar"]
    }

    // MARK: - Source lookups

    private struct PickedSubtitle {
        let subtitle: ExternalSubtitle
        let language: String
        let languageName: String
    }

    private func fetchFromBazarr(
        bazarr: BazarrService,
        lookup: BazarrLookup,
        languages: [String]
    ) async -> PickedSubtitle? {
        do {
            guard case let .subtitles(files) = try await bazarr.availableSubtitles(for: lookup, languages: languages) else {
                return nil
            }
            let eligible = files.filter { !$0.isForced }
            for language in languages {
                let matches = eligible.filter { $0.languageCode.lowercased() == language.lowercased() }
                // Prefer standard tracks over hearing-impaired tracks.
                guard let chosen = matches.first(where: { !$0.isHearingImpaired }) ?? matches.first else {
                    continue
                }
                let url = try await bazarr.download(chosen)
                let subtitle = ExternalSubtitle(
                    id: "bazarr-\(chosen.id)",
                    label: "\(chosen.languageName) · Bazarr",
                    fileURL: url
                )
                return PickedSubtitle(
                    subtitle: subtitle,
                    language: chosen.languageCode.lowercased(),
                    languageName: chosen.languageName
                )
            }
        } catch {
            Logger.player.info("AutoSubtitleCoordinator Bazarr lookup skipped: \(error.localizedDescription, privacy: .public)")
        }
        return nil
    }

    private func fetchFromOpenSubtitles(
        service: OpenSubtitlesService,
        query: OpenSubtitlesQuery,
        languages: [String]
    ) async -> PickedSubtitle? {
        do {
            let results = try await service.search(query)
            guard !results.isEmpty else { return nil }
            for language in languages {
                let candidates = results.filter {
                    $0.languageCode.lowercased() == language.lowercased() && !$0.isMachineTranslated
                }
                let ranked = candidates.sorted { lhs, rhs in
                    if lhs.isFromTrusted != rhs.isFromTrusted { return lhs.isFromTrusted }
                    if lhs.isHearingImpaired != rhs.isHearingImpaired { return !lhs.isHearingImpaired }
                    return lhs.downloadCount > rhs.downloadCount
                }
                guard let chosen = ranked.first else { continue }
                let url = try await service.download(chosen)
                let subtitle = ExternalSubtitle(
                    id: chosen.id,
                    label: "\(chosen.languageName) · OpenSubtitles",
                    fileURL: url
                )
                return PickedSubtitle(
                    subtitle: subtitle,
                    language: chosen.languageCode.lowercased(),
                    languageName: chosen.languageName
                )
            }
        } catch {
            Logger.player.info("AutoSubtitleCoordinator OpenSubtitles lookup skipped: \(error.localizedDescription, privacy: .public)")
        }
        return nil
    }

    private static func inferLanguageCode(from subtitle: ExternalSubtitle) -> String? {
        let components = subtitle.fileURL.lastPathComponent.lowercased().components(separatedBy: ".")
        // Matches `<id>.en.srt`, `<hash>.ar.vtt`, etc.
        if components.count >= 3 {
            let candidate = components[components.count - 2]
            if candidate.count == 2 || candidate == "pt-br" || candidate == "zh-cn" {
                return candidate
            }
        }
        if subtitle.label.localizedCaseInsensitiveContains("arabic") || subtitle.label.contains("العربية") {
            return "ar"
        }
        if subtitle.label.localizedCaseInsensitiveContains("english") {
            return "en"
        }
        return nil
    }
}

// MARK: - SwiftUI modifier & quiet status banner

struct AutoSubtitlesModifier: ViewModifier {
    @Bindable var coordinator: AutoSubtitleCoordinator
    let media: PlayableMedia
    let ready: Bool
    let manualSheetOpen: Bool
    let hasActiveSubtitle: () -> Bool
    let onLoad: (ExternalSubtitle) -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage(AutoSubtitleCoordinator.enabledKey) private var enabled = true

    func body(content: Content) -> some View {
        content
            .task(id: "\(media.id)|\(ready)|\(manualSheetOpen)|\(enabled)") {
                await coordinator.attemptIfNeeded(
                    media: media,
                    ready: ready,
                    manualSheetOpen: manualSheetOpen,
                    modelContext: modelContext,
                    hasActiveSubtitle: hasActiveSubtitle,
                    load: onLoad
                )
            }
    }
}

extension View {
    /// Attaches non-blocking automatic Bazarr -> OpenSubtitles subtitle discovery to a player host.
    func autoSubtitles(
        coordinator: AutoSubtitleCoordinator,
        media: PlayableMedia,
        ready: Bool,
        manualSheetOpen: Bool = false,
        hasActiveSubtitle: @escaping () -> Bool,
        onLoad: @escaping (ExternalSubtitle) -> Void
    ) -> some View {
        modifier(
            AutoSubtitlesModifier(
                coordinator: coordinator,
                media: media,
                ready: ready,
                manualSheetOpen: manualSheetOpen,
                hasActiveSubtitle: hasActiveSubtitle,
                onLoad: onLoad
            )
        )
    }
}

/// Quiet, translucent capsule displayed briefly when automatic subtitles attach.
struct AutoSubtitleStatusBanner: View {
    let banner: AutoSubtitleCoordinator.StatusBanner

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: banner.isError ? "captions.bubble" : "captions.bubble.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(banner.isError ? Color.orange : Color.accentColor)
            Text(banner.message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
            if let source = banner.source, !source.isEmpty {
                Text(verbatim: "· \(source)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.black.opacity(0.68), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
