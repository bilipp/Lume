//
//  SubtitleLanguageList.swift
//  Lume
//
//  The language list the subtitle language picker falls back to when the
//  OpenSubtitles list is unavailable (no API key in the build, or the fetch
//  failed), so the shared selection that filters Bazarr stays editable.
//

import Foundation

nonisolated enum SubtitleLanguageList {
    @MainActor private static var cache: (localeID: String, languages: [OpenSubtitlesLanguage])?

    /// `deviceLanguages(locale:)`, built once per locale.
    @MainActor
    static func cachedDeviceLanguages(locale: Locale = .current) -> [OpenSubtitlesLanguage] {
        if let cache, cache.localeID == locale.identifier {
            return cache.languages
        }
        let languages = deviceLanguages(locale: locale)
        cache = (locale.identifier, languages)
        return languages
    }

    /// Every ISO 639-1 language the device can name, keyed by the bare
    /// lowercase code `OpenSubtitlesService.preferredLanguages` stores.
    static func deviceLanguages(locale: Locale = .current) -> [OpenSubtitlesLanguage] {
        var seen = Set<String>()
        var languages: [OpenSubtitlesLanguage] = []
        for languageCode in Locale.LanguageCode.isoLanguageCodes {
            let code = languageCode.identifier.lowercased()
            guard code.count == 2, seen.insert(code).inserted,
                  let name = locale.localizedString(forLanguageCode: code), !name.isEmpty
            else { continue }
            languages.append(OpenSubtitlesLanguage(code: code, name: name.prefix(1).uppercased(with: locale) + name.dropFirst()))
        }
        return languages.sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
    }
}
