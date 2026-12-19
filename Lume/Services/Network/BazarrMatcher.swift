//
//  BazarrMatcher.swift
//  Lume
//
//  Finds the playing title in the user's Radarr/Sonarr library as Bazarr
//  lists it, and narrows its subtitle files to the ones Lume can load. Pure:
//  the library and the TMDB lookup come in from `BazarrService`.
//

import Foundation

/// What the subtitle sheet knows about the playing title, in Bazarr's terms.
nonisolated struct BazarrLookup: Hashable {
    typealias Kind = SubtitleLookup.Kind

    var kind: Kind
    /// The movie's name, or the series' name for an episode.
    var title: String?
    var year: Int?
    /// The movie's, or the series' for an episode.
    var imdbID: String?
    /// The movie's, or the series' for an episode.
    var tmdbID: Int?

    var isMovie: Bool {
        kind == .movie
    }
}

/// A Radarr movie or Sonarr series as Bazarr lists it.
nonisolated protocol BazarrLibraryItem {
    var title: String { get }
    var year: Int? { get }
    var imdbID: String? { get }
}

nonisolated extension BazarrMovie: BazarrLibraryItem {}
nonisolated extension BazarrSeries: BazarrLibraryItem {}

/// Bazarr has no TMDB ids, so a title is matched on one key at a time, never
/// several together: the stored IMDb id, else the IMDb id TMDB has for the
/// stored TMDB id, else the exact cleaned title with an equal year.
nonisolated enum BazarrMatcher {
    /// The IMDb id to match on. `resolve` asks TMDB for the id of a movie
    /// (`isMovie`) or series, and runs only when none is stored.
    static func imdbID(
        for lookup: BazarrLookup,
        resolve: (_ tmdbID: Int, _ isMovie: Bool) async -> String?
    ) async -> String? {
        if let stored = normalizedIMDbID(lookup.imdbID) {
            return stored
        }
        guard let tmdbID = lookup.tmdbID else { return nil }
        return await normalizedIMDbID(resolve(tmdbID, lookup.isMovie))
    }

    static func match<Item: BazarrLibraryItem>(_ lookup: BazarrLookup, imdbID: String?, in items: [Item]) -> Item? {
        if let imdbID = normalizedIMDbID(imdbID),
           let hit = items.first(where: { normalizedIMDbID($0.imdbID) == imdbID })
        {
            return hit
        }
        guard let wantedTitle = comparableTitle(lookup.title),
              let wantedYear = lookup.year ?? trailingYear(in: lookup.title)
        else { return nil }
        return items.first { item in
            item.year == wantedYear && comparableTitle(item.title) == wantedTitle
        }
    }

    static func episode(season: Int, episode: Int, in episodes: [BazarrEpisode]) -> BazarrEpisode? {
        episodes.first { $0.season == season && $0.episode == episode }
    }

    /// The files next to the media in one of `languages`, the codes of the
    /// shared Subtitle Languages selection (empty keeps every language).
    /// Tracks inside the media file are dropped: the IPTV stream doesn't carry them.
    static func subtitles(in files: [BazarrSubtitleFile], languages: [String]) -> [BazarrSubtitle] {
        files
            .filter { matches($0, languages: languages) }
            .compactMap(BazarrSubtitle.init(file:))
    }

    // MARK: - Keys

    /// `tt` plus digits, lowercased; nil for anything else.
    static func normalizedIMDbID(_ raw: String?) -> String? {
        guard let digits = OpenSubtitlesClient.normalizedIMDbId(raw) else { return nil }
        return "tt" + digits
    }

    /// The title as OpenSubtitles searches it (provider tag and trailing year
    /// dropped), folded for case- and diacritic-insensitive equality.
    static func comparableTitle(_ raw: String?) -> String? {
        OpenSubtitlesClient.searchText(from: raw)?
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// IPTV catalogs often carry the year only in the name, `Title (2024)`.
    static func trailingYear(in title: String?) -> Int? {
        guard let title,
              let range = title.range(of: #"(19|20)\d{2}(?=[\)\]]?\s*$)"#, options: .regularExpression)
        else { return nil }
        return Int(title[range])
    }

    // MARK: - Languages

    /// Whether `file` is in one of `languages` (`en`, `pt-br`, `zh-tw`).
    static func matches(_ file: BazarrSubtitleFile, languages: [String]) -> Bool {
        guard !languages.isEmpty else { return true }
        let codes = Set([file.code2, file.code3].compactMap { $0?.lowercased() })
        return languages.contains { language in
            !codes.isDisjoint(with: bazarrCodes(for: language))
        }
    }

    /// Bazarr names Brazilian Portuguese `pb` and traditional Chinese `zt`.
    static func bazarrCodes(for language: String) -> Set<String> {
        let code = language.lowercased()
        switch code {
        case "pt-br": return ["pb", "pob", code]
        case "zh-tw": return ["zt", "zht", code]
        case "zh-cn": return ["zh", "zho", "chi", code]
        default: return [code]
        }
    }
}
