//
//  NaturalSearchParser.swift
//  Lume
//
//  Fast, purely local natural-language parser for English and Arabic search
//  queries (e.g. "action movies", "أفلام أكشن", "unwatched sci-fi over 8",
//  "90s comedies", "short thrillers under 100 min", "4K movies").
//
//  Never calls the network or ChatGPT. Runs in microseconds and returns a
//  structured filter that executes off the main thread against SwiftData.
//

import Foundation
import SwiftData

/// Structured filter produced by ``NaturalSearchParser`` from a simple natural
/// English or Arabic query.
nonisolated struct ParsedNaturalQuery: Equatable, Sendable {
    enum MediaTarget: String, Equatable, Sendable {
        case any
        case movies
        case series
    }

    var target: MediaTarget = .any
    /// Canonical English genre names matched against `Movie.genre` / `Series.genre`.
    var genres: [String] = []
    /// Optional rating lower bound (0...10).
    var minRating: Double?
    /// Optional inclusive year bounds.
    var minYear: Int?
    var maxYear: Int?
    /// Optional runtime bounds in minutes (movies only unless unspecified).
    var minRuntimeMinutes: Int?
    var maxRuntimeMinutes: Int?
    /// Only unwatched items.
    var unwatchedOnly: Bool = false
    /// Only watched items.
    var watchedOnly: Bool = false
    /// Only favorites.
    var favoritesOnly: Bool = false
    /// Only titles tagged 4K / UHD / 2160p.
    var fourKOnly: Bool = false
    /// Only titles tagged HDR / HDR10 / DV / Dolby Vision.
    var hdrOnly: Bool = false
    /// Optional origin/language keyword hint matched against name/genre/plot.
    var originKeyword: String?
    /// Human-readable chip labels (English keys or short tokens) describing what was parsed.
    var matchedSummaryTokens: [String] = []
    /// Residual unmatched words (empty when the query was completely understood as filters).
    var leftoverTerms: [String] = []

    /// True when at least one structured filter was recognized AND the query
    /// looks like a filter request rather than a literal movie title (e.g. "Action Jackson").
    var isActionable: Bool {
        let hasStructuredFilter = target != .any
            || !genres.isEmpty
            || minRating != nil
            || minYear != nil
            || maxYear != nil
            || minRuntimeMinutes != nil
            || maxRuntimeMinutes != nil
            || unwatchedOnly
            || watchedOnly
            || favoritesOnly
            || fourKOnly
            || hdrOnly
            || originKeyword != nil
        guard hasStructuredFilter else { return false }
        // If there are meaningful leftover words besides trivial stop words,
        // treat it as a normal title search unless the user explicitly specified
        // strong qualifiers (rating, runtime, year, quality, watched state).
        if leftoverTerms.isEmpty { return true }
        let strongQualifier = minRating != nil
            || minYear != nil
            || maxYear != nil
            || minRuntimeMinutes != nil
            || maxRuntimeMinutes != nil
            || unwatchedOnly
            || watchedOnly
            || favoritesOnly
            || fourKOnly
            || hdrOnly
        return strongQualifier && leftoverTerms.count <= 2
    }

    var wantsMovies: Bool { target == .any || target == .movies }
    var wantsSeries: Bool { target == .any || target == .series }
}

nonisolated enum NaturalSearchParser {
    // MARK: - Lexicons

    private static let movieWords: Set<String> = [
        "movie", "movies", "film", "films", "cinema", "flick", "flicks",
        "فيلم", "افلام", "أفلام", "فلم",
    ]
    private static let seriesWords: Set<String> = [
        "series", "show", "shows", "tv", "tvshow", "drama-series", "sitcom", "sitcoms", "season", "seasons",
        "مسلسل", "مسلسلات", "برنامج", "برامج",
    ]
    private static let unwatchedWords: Set<String> = [
        "unwatched", "unseen", "new-to-me",
        "غير", "مشاهد", "مشاهده", "ماشفت", "لم", "اشاهد",
    ]
    private static let watchedWords: Set<String> = [
        "watched", "seen", "finished",
        "مشاهده", "شاهدت", "شفتها", "منتهي",
    ]
    private static let favoriteWords: Set<String> = [
        "favorite", "favorites", "favourite", "favourites", "fav", "favs", "starred", "saved",
        "مفضل", "مفضله", "المفضله", "المفضلات", "احبها",
    ]
    private static let shortWords: Set<String> = [
        "short", "quick", "brief",
        "قصير", "قصيره", "قصار", "سريع", "سريعه",
    ]
    private static let longWords: Set<String> = [
        "long", "epic",
        "طويل", "طويله", "طوال",
    ]
    private static let highRatedWords: Set<String> = [
        "great", "best", "top", "good", "acclaimed", "masterpiece",
        "ممتاز", "افضل", "أفضل", "رائع", "تقييم", "عالي", "قوي",
    ]

    /// Maps folded English & Arabic genre phrases to canonical TMDB/provider English genres.
    /// Ordered longest-first so multi-word phrases ("sci fi", "خيال علمي") match before single words.
    private static let genrePhrases: [(phrase: String, canonical: String, display: String)] = [
        // Multi-word EN
        ("science fiction", "Sci-Fi", "Sci-Fi"),
        ("sci-fi", "Sci-Fi", "Sci-Fi"),
        ("sci fi", "Sci-Fi", "Sci-Fi"),
        ("scifi", "Sci-Fi", "Sci-Fi"),
        ("rom com", "Romance", "Romance"),
        ("rom-com", "Romance", "Romance"),
        ("romcom", "Romance", "Romance"),
        ("true crime", "Crime", "Crime"),
        ("stand up", "Comedy", "Comedy"),
        ("stand-up", "Comedy", "Comedy"),
        // Multi-word AR (folded)
        ("خيال علمي", "Sci-Fi", "Sci-Fi"),
        ("رسوم متحركه", "Animation", "Animation"),
        ("رعب واثاره", "Horror", "Horror"),
        ("اكشن ومغامره", "Action", "Action"),
        ("تلفزيون الواقع", "Reality", "Reality"),
        // Single EN
        ("action", "Action", "Action"),
        ("adventure", "Adventure", "Adventure"),
        ("animation", "Animation", "Animation"),
        ("animated", "Animation", "Animation"),
        ("anime", "Animation", "Anime"),
        ("biography", "Biography", "Biography"),
        ("biopic", "Biography", "Biography"),
        ("comedy", "Comedy", "Comedy"),
        ("comedies", "Comedy", "Comedy"),
        ("comic", "Comedy", "Comedy"),
        ("funny", "Comedy", "Comedy"),
        ("crime", "Crime", "Crime"),
        ("detective", "Crime", "Crime"),
        ("documentary", "Documentary", "Documentary"),
        ("documentaries", "Documentary", "Documentary"),
        ("doc", "Documentary", "Documentary"),
        ("docs", "Documentary", "Documentary"),
        ("drama", "Drama", "Drama"),
        ("dramas", "Drama", "Drama"),
        ("family", "Family", "Family"),
        ("kids", "Family", "Kids"),
        ("children", "Family", "Family"),
        ("fantasy", "Fantasy", "Fantasy"),
        ("history", "History", "History"),
        ("historical", "History", "History"),
        ("horror", "Horror", "Horror"),
        ("scary", "Horror", "Horror"),
        ("music", "Music", "Music"),
        ("musical", "Music", "Music"),
        ("mystery", "Mystery", "Mystery"),
        ("mysteries", "Mystery", "Mystery"),
        ("romance", "Romance", "Romance"),
        ("romantic", "Romance", "Romance"),
        ("thriller", "Thriller", "Thriller"),
        ("thrillers", "Thriller", "Thriller"),
        ("suspense", "Thriller", "Thriller"),
        ("war", "War", "War"),
        ("western", "Western", "Western"),
        ("sport", "Sport", "Sport"),
        ("sports", "Sport", "Sport"),
        // Single AR (folded: أ/إ/آ→ا, ة→ه, ى→ي, no diacritics)
        ("اكشن", "Action", "Action"),
        ("حركه", "Action", "Action"),
        ("مغامره", "Adventure", "Adventure"),
        ("مغامرات", "Adventure", "Adventure"),
        ("انمي", "Animation", "Anime"),
        ("انيميشن", "Animation", "Animation"),
        ("كرتون", "Animation", "Animation"),
        ("كوميديا", "Comedy", "Comedy"),
        ("كوميدي", "Comedy", "Comedy"),
        ("كوميديه", "Comedy", "Comedy"),
        ("مضحك", "Comedy", "Comedy"),
        ("مضحكه", "Comedy", "Comedy"),
        ("جريمه", "Crime", "Crime"),
        ("تحقيق", "Crime", "Crime"),
        ("وثائقي", "Documentary", "Documentary"),
        ("وثائقيه", "Documentary", "Documentary"),
        ("وثائقيات", "Documentary", "Documentary"),
        ("دراما", "Drama", "Drama"),
        ("درامي", "Drama", "Drama"),
        ("دراميه", "Drama", "Drama"),
        ("عائلي", "Family", "Family"),
        ("عائليه", "Family", "Family"),
        ("اطفال", "Family", "Kids"),
        ("فانتازيا", "Fantasy", "Fantasy"),
        ("خيال", "Fantasy", "Fantasy"),
        ("خيالي", "Fantasy", "Fantasy"),
        ("تاريخي", "History", "History"),
        ("تاريخيه", "History", "History"),
        ("رعب", "Horror", "Horror"),
        ("مخيف", "Horror", "Horror"),
        ("موسيقي", "Music", "Music"),
        ("موسيقيه", "Music", "Music"),
        ("غموض", "Mystery", "Mystery"),
        ("رومانسي", "Romance", "Romance"),
        ("رومانسيه", "Romance", "Romance"),
        ("رومانس", "Romance", "Romance"),
        ("اثاره", "Thriller", "Thriller"),
        ("تشويق", "Thriller", "Thriller"),
        ("حرب", "War", "War"),
        ("حربي", "War", "War"),
        ("حربيه", "War", "War"),
        ("رياضي", "Sport", "Sport"),
        ("رياضه", "Sport", "Sport"),
    ]

    /// Maps folded origin/language tokens to keyword hints matched in category/name/plot.
    private static let originLexicon: [(phrase: String, keyword: String, display: String)] = [
        ("korean", "korean", "Korean"),
        ("k-drama", "korean", "Korean"),
        ("kdrama", "korean", "Korean"),
        ("كوري", "korean", "Korean"),
        ("كوريه", "korean", "Korean"),
        ("كوريا", "korean", "Korean"),
        ("arabic", "arabic", "Arabic"),
        ("arab", "arabic", "Arabic"),
        ("عربي", "arabic", "Arabic"),
        ("عربيه", "arabic", "Arabic"),
        ("turkish", "turkish", "Turkish"),
        ("تركي", "turkish", "Turkish"),
        ("تركيه", "turkish", "Turkish"),
        ("japanese", "japanese", "Japanese"),
        ("ياباني", "japanese", "Japanese"),
        ("يابانيه", "japanese", "Japanese"),
        ("french", "french", "French"),
        ("فرنسي", "french", "French"),
        ("فرنسيه", "french", "French"),
        ("spanish", "spanish", "Spanish"),
        ("اسباني", "spanish", "Spanish"),
        ("اسبانيه", "spanish", "Spanish"),
        ("indian", "indian", "Indian"),
        ("bollywood", "indian", "Indian"),
        ("هندي", "indian", "Indian"),
        ("هنديه", "indian", "Indian"),
        ("egyptian", "egyptian", "Egyptian"),
        ("مصري", "egyptian", "Egyptian"),
        ("مصريه", "egyptian", "Egyptian"),
        ("saudi", "saudi", "Saudi"),
        ("سعودي", "saudi", "Saudi"),
        ("سعوديه", "saudi", "Saudi"),
    ]

    private static let decadeLexicon: [(phrase: String, start: Int, end: Int, label: String)] = [
        ("1950s", 1950, 1959, "50s"), ("50s", 1950, 1959, "50s"), ("الخمسينات", 1950, 1959, "50s"), ("خمسينات", 1950, 1959, "50s"),
        ("1960s", 1960, 1969, "60s"), ("60s", 1960, 1969, "60s"), ("الستينات", 1960, 1969, "60s"), ("ستينات", 1960, 1969, "60s"),
        ("1970s", 1970, 1979, "70s"), ("70s", 1970, 1979, "70s"), ("السبعينات", 1970, 1979, "70s"), ("سبعينات", 1970, 1979, "70s"),
        ("1980s", 1980, 1989, "80s"), ("80s", 1980, 1989, "80s"), ("الثمانينات", 1980, 1989, "80s"), ("ثمانينات", 1980, 1989, "80s"),
        ("1990s", 1990, 1999, "90s"), ("90s", 1990, 1999, "90s"), ("التسعينات", 1990, 1999, "90s"), ("تسعينات", 1990, 1999, "90s"),
        ("2000s", 2000, 2009, "2000s"), ("00s", 2000, 2009, "2000s"), ("الالفينات", 2000, 2009, "2000s"), ("الفينات", 2000, 2009, "2000s"),
        ("2010s", 2010, 2019, "2010s"), ("10s", 2010, 2019, "2010s"),
        ("2020s", 2020, 2029, "2020s"), ("20s", 2020, 2029, "2020s"),
    ]

    private static let stopWords: Set<String> = [
        "a", "an", "the", "of", "in", "on", "with", "for", "and", "or", "to", "from", "by", "that",
        "are", "is", "me", "my", "some", "any", "give", "find", "show", "watch", "want", "looking",
        "over", "above", "under", "below", "than", "rated", "rating", "score", "min", "mins", "minute",
        "minutes", "hour", "hours", "hr", "hrs", "between", "least", "at", "more", "less", "not", "yet",
        "have", "havent", "haven't", "didnt", "didn't", "only", "resolution", "quality", "imdb",
        "من", "في", "على", "مع", "عن", "او", "و", "اعلى", "اقل", "فوق", "تحت", "اكثر", "اكتر", "دقيقه",
        "دقائق", "ساعه", "ساعات", "تقييم", "تقييمها", "غير", "لم", "ما", "مشاهده", "ابي", "ابغى", "ابحث",
        "عرض", "بجوده", "جوده", "اللي", "الذي", "التي", "كل", "اي", "بين", "الى", "حتى",
    ]

    // MARK: - Parse

    /// Parses a query string in English or Arabic into a structured filter.
    /// Returns `nil` if the query doesn't look like a natural filter query.
    static func parse(_ rawQuery: String) -> ParsedNaturalQuery? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { return nil }

        // Normalize Eastern Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩) to ASCII digits and
        // turn list punctuation (",", "/", "،", ";", ":") into spaces so
        // "action, comedy" and "أكشن/كوميديا" match cleanly.
        let normalizedDigits = normalizeDigits(trimmed)
        let folded = SearchText.fold(normalizedDigits)
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "،", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: ";", with: " ")
            .replacingOccurrences(of: ":", with: " ")
        var working = " \(folded) "
        var parsed = ParsedNaturalQuery()

        // 1. Arabic multi-word watched state ("غير مشاهدة", "لم أشاهد", "ما شفت")
        if working.contains(" غير مشاهد") || working.contains(" غير مشاهدة") || working.contains(" غير مشاهده")
            || working.contains(" لم اشاهد") || working.contains(" ما شفت") || working.contains(" ماشفت")
            || working.contains(" not watched") || working.contains(" haven't watched") || working.contains(" havent watched")
            || working.contains(" never watched") || working.contains(" unwatched") || working.contains(" unseen")
        {
            parsed.unwatchedOnly = true
            parsed.matchedSummaryTokens.append("Unwatched")
            for phrase in [
                "غير مشاهدها", "غير مشاهده", "غير مشاهد", "لم اشاهد", "ما شفتها", "ما شفت", "ماشفت",
                "not watched", "haven't watched", "havent watched", "never watched", "unwatched", "unseen",
            ] {
                working = working.replacingOccurrences(of: phrase, with: " ")
            }
        } else if working.contains(" already watched") || working.contains(" watched ") || working.contains(" seen ")
            || working.contains(" شاهدت ") || working.contains(" شفتها ")
        {
            parsed.watchedOnly = true
            parsed.matchedSummaryTokens.append("Watched")
            for phrase in ["already watched", "watched", "seen", "شاهدت", "شفتها"] {
                working = working.replacingOccurrences(of: " \(phrase) ", with: " ")
            }
        }

        // 2. Quality badges (4K / UHD / HDR / Dolby Vision)
        if matchesQuality(working, patterns: [/\b4k\b/, /\buhd\b/, /\b2160p\b/, /\bultra\s+hd\b/]) {
            parsed.fourKOnly = true
            parsed.matchedSummaryTokens.append("4K")
            working = working.replacing(/\b(?:4k|uhd|2160p|ultra\s+hd)\b/, with: " ")
        }
        if matchesQuality(working, patterns: [/\bhdr10\+?\b/, /\bhdr\b/, /\bdolby\s+vision\b/, /\bdv\b/]) {
            parsed.hdrOnly = true
            parsed.matchedSummaryTokens.append("HDR")
            working = working.replacing(/\b(?:hdr10\+?|hdr|dolby\s+vision|dv)\b/, with: " ")
        }

        // 3. Rating bounds: "over 8", "above 7.5", "rating >= 8", "8+", "اعلى من 8", "فوق 7.5"
        if let match = working.firstMatch(of: /(?:over|above|rated|rating|score|imdb|at\s+least|اعلي\s+من|أعلي\s+من|فوق|اكثر\s+من|تقييم\s+اعلي\s+من|تقييم\s+فوق)\s*(?:>|>=)?\s*(\d(?:\.\d)?|10)(?![0-9])\s*\+?(?!\s*(?:min|mins|minute|minutes|m|hr|hrs|hour|hours|دقيقه|دقائق|ساعه|ساعات))/) {
            if let value = Double(match.1), (1.0 ... 10.0).contains(value) {
                parsed.minRating = value
                parsed.matchedSummaryTokens.append(String(format: "%.1f+", value).replacingOccurrences(of: ".0+", with: "+"))
                working.replaceSubrange(match.range, with: " ")
            }
        } else if let match = working.firstMatch(of: /(?:^|\s)(\d(?:\.\d)?|10)\+(?=\s|$)/) {
            if let value = Double(match.1), (1.0 ... 10.0).contains(value) {
                parsed.minRating = value
                parsed.matchedSummaryTokens.append(String(format: "%.1f+", value).replacingOccurrences(of: ".0+", with: "+"))
                working.replaceSubrange(match.range, with: " ")
            }
        } else if working.contains("high rated") || working.contains("highest rated") || working.contains("highly rated")
            || working.contains("تقييم عالي") || working.contains("اعلي تقييم")
        {
            parsed.minRating = 7.5
            parsed.matchedSummaryTokens.append("7.5+")
            for p in ["highest rated", "highly rated", "high rated", "تقييم عالي", "اعلي تقييم"] {
                working = working.replacingOccurrences(of: p, with: " ")
            }
        }

        // 4. Runtime bounds: "under 100 min", "less than 90 minutes", "اقل من 100 دقيقه", "under 2 hours"
        if let match = working.firstMatch(of: /(?:under|below|less\s+than|shorter\s+than|max|اقل\s+من|تحت)\s*(\d{1,3})\s*(?:min|mins|minute|minutes|m|دقيقه|دقائق|د)\b/) {
            if let minutes = Int(match.1), (20 ... 400).contains(minutes) {
                parsed.maxRuntimeMinutes = minutes
                parsed.matchedSummaryTokens.append("≤ \(minutes)m")
                working.replaceSubrange(match.range, with: " ")
            }
        } else if let match = working.firstMatch(of: /(?:under|below|less\s+than|shorter\s+than|اقل\s+من|تحت)\s*(\d(?:\.\d)?)\s*(?:hr|hrs|hour|hours|ساعه|ساعات)\b/) {
            if let hours = Double(match.1), (0.5 ... 6.0).contains(hours) {
                let minutes = Int((hours * 60).rounded())
                parsed.maxRuntimeMinutes = minutes
                parsed.matchedSummaryTokens.append("≤ \(minutes)m")
                working.replaceSubrange(match.range, with: " ")
            }
        }
        if let match = working.firstMatch(of: /(?:over|longer\s+than|above|more\s+than|اكثر\s+من|اطول\s+من|فوق)\s*(\d{2,3})\s*(?:min|mins|minute|minutes|دقيقه|دقائق)\b/) {
            if let minutes = Int(match.1), (20 ... 400).contains(minutes) {
                parsed.minRuntimeMinutes = minutes
                parsed.matchedSummaryTokens.append("≥ \(minutes)m")
                working.replaceSubrange(match.range, with: " ")
            }
        }

        // 5. Year ranges & decades: "2010-2020", "between 2000 and 2010", "90s", "التسعينات", "from 2022"
        if let match = working.firstMatch(of: /\b((?:19|20)\d{2})\s*(?:-|to|–|الي|حتى)\s*((?:19|20)\d{2})\b/) {
            if let a = Int(match.1), let b = Int(match.2) {
                parsed.minYear = min(a, b)
                parsed.maxYear = max(a, b)
                parsed.matchedSummaryTokens.append("\(min(a, b))–\(max(a, b))")
                working.replaceSubrange(match.range, with: " ")
            }
        } else if let match = working.firstMatch(of: /\b(?:from|after|since|من\s+بعد|من|بعد)\s*((?:19|20)\d{2})\b/) {
            if let year = Int(match.1) {
                parsed.minYear = year
                parsed.matchedSummaryTokens.append("\(year)+")
                working.replaceSubrange(match.range, with: " ")
            }
        } else if let match = working.firstMatch(of: /\b(?:before|قبل)\s*((?:19|20)\d{2})\b/) {
            if let year = Int(match.1) {
                parsed.maxYear = year
                parsed.matchedSummaryTokens.append("≤ \(year)")
                working.replaceSubrange(match.range, with: " ")
            }
        } else {
            for decade in decadeLexicon where working.contains(" \(decade.phrase) ") {
                parsed.minYear = decade.start
                parsed.maxYear = decade.end
                parsed.matchedSummaryTokens.append(decade.label)
                working = working.replacingOccurrences(of: " \(decade.phrase) ", with: " ")
                break
            }
            if parsed.minYear == nil, let match = working.firstMatch(of: /\b((?:19|20)\d{2})\b/) {
                if let year = Int(match.1) {
                    parsed.minYear = year
                    parsed.maxYear = year
                    parsed.matchedSummaryTokens.append("\(year)")
                    working.replaceSubrange(match.range, with: " ")
                }
            }
        }

        // 6. Recent / this year hints
        let currentYear = Calendar.current.component(.year, from: Date())
        if parsed.minYear == nil, working.contains(" this year ") || working.contains(" السنه ") || working.contains(" هذه السنه ") {
            parsed.minYear = currentYear
            parsed.matchedSummaryTokens.append("\(currentYear)")
            for p in [" this year ", " هذه السنه ", " السنه "] {
                working = working.replacingOccurrences(of: p, with: " ")
            }
        }

        // 7. Genres (multi-word first)
        for entry in genrePhrases where working.contains(" \(entry.phrase) ") {
            if !parsed.genres.contains(entry.canonical) {
                parsed.genres.append(entry.canonical)
                parsed.matchedSummaryTokens.append(entry.display)
            }
            working = working.replacingOccurrences(of: " \(entry.phrase) ", with: " ")
        }

        // 8. Origin / language hints
        for entry in originLexicon where working.contains(" \(entry.phrase) ") {
            parsed.originKeyword = entry.keyword
            parsed.matchedSummaryTokens.append(entry.display)
            working = working.replacingOccurrences(of: " \(entry.phrase) ", with: " ")
            break
        }

        // 9. Remaining single tokens (media type, favorites, short/long, leftovers)
        let tokens = working
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        for token in tokens {
            if movieWords.contains(token) {
                if parsed.target == .any {
                    parsed.target = .movies
                    parsed.matchedSummaryTokens.append("Movies")
                }
            } else if seriesWords.contains(token) {
                if parsed.target == .any {
                    parsed.target = .series
                    parsed.matchedSummaryTokens.append("Series")
                }
            } else if favoriteWords.contains(token) {
                if !parsed.favoritesOnly {
                    parsed.favoritesOnly = true
                    parsed.matchedSummaryTokens.append("Favorites")
                }
            } else if shortWords.contains(token) {
                if parsed.maxRuntimeMinutes == nil {
                    parsed.maxRuntimeMinutes = 100
                    parsed.matchedSummaryTokens.append("≤ 100m")
                }
            } else if longWords.contains(token) {
                if parsed.minRuntimeMinutes == nil {
                    parsed.minRuntimeMinutes = 135
                    parsed.matchedSummaryTokens.append("≥ 135m")
                }
            } else if highRatedWords.contains(token) {
                if parsed.minRating == nil {
                    parsed.minRating = 7.5
                    parsed.matchedSummaryTokens.append("7.5+")
                }
            } else if stopWords.contains(token) || unwatchedWords.contains(token) || watchedWords.contains(token) {
                continue
            } else {
                parsed.leftoverTerms.append(token)
            }
        }

        return parsed.isActionable ? parsed : nil
    }

    // MARK: - Helpers

    private static func matchesQuality(_ text: String, patterns: [Regex<Substring>]) -> Bool {
        patterns.contains { text.contains($0) }
    }

    private static func normalizeDigits(_ input: String) -> String {
        var output = String()
        output.reserveCapacity(input.count)
        for scalar in input.unicodeScalars {
            switch scalar.value {
            case 0x0660 ... 0x0669: // Arabic-Indic ٠-٩
                output.unicodeScalars.append(Unicode.Scalar(0x0030 + (scalar.value - 0x0660))!)
            case 0x06F0 ... 0x06F9: // Extended Arabic-Indic ۰-۹
                output.unicodeScalars.append(Unicode.Scalar(0x0030 + (scalar.value - 0x06F0))!)
            default:
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}

// MARK: - Fast Off-Main Library Execution

nonisolated enum NaturalSearchExecutor {
    private static let originTerms: [String: [String]] = [
        "korean": ["korean", "korea", "كوري", "كوريه", "كوريا", "kr ", "[kr]", "(kr)"],
        "arabic": ["arabic", "arab", "عربي", "عربيه", "ar ", "ar-", "[ar]", "(ar)", "egypt", "saudi"],
        "turkish": ["turkish", "turkey", "تركي", "تركيه", "tr ", "tr-", "[tr]", "(tr)"],
        "japanese": ["japanese", "japan", "anime", "ياباني", "يابانيه", "jp ", "[jp]", "(jp)"],
        "french": ["french", "france", "فرنسي", "فرنسيه", "fr ", "fr-", "[fr]", "(fr)"],
        "spanish": ["spanish", "spain", "اسباني", "اسبانيه", "es ", "es-", "[es]", "(es)"],
        "indian": ["indian", "india", "bollywood", "hindi", "هندي", "هنديه", "in ", "[in]", "(in)"],
        "egyptian": ["egyptian", "egypt", "مصري", "مصريه", "مصر"],
        "saudi": ["saudi", "السعوديه", "سعودي", "سعوديه"],
    ]

    /// Runs a parsed natural query off the main thread and returns matching
    /// persistent identifiers (sorted best-rating first), capped at `limit`.
    static func execute(
        container: ModelContainer,
        parsed: ParsedNaturalQuery,
        scope: CatalogScope,
        excludedCategoryIDs: Set<String>,
        limit: Int = 60
    ) -> SearchHits {
        let context = ModelContext(container)
        var hits = SearchHits()

        let playlistIDs = scope.playlistIDs.map(\.uuidString)
        let restrict = !playlistIDs.isEmpty
        let prefixes = playlistIDs.map { "\($0)-" }

        if parsed.wantsMovies && !Task.isCancelled {
            let moviePrefixes = scope.isEmpty
                ? prefixes
                : scope.members(for: .movies).map { "\($0.uuidString)-" }
            if !scope.isEmpty && moviePrefixes.isEmpty {
                hits.movies = []
            } else {
                hits.movies = fetchMovies(
                    in: context, parsed: parsed, prefixes: restrict ? moviePrefixes : nil,
                    excludedCategoryIDs: excludedCategoryIDs, limit: limit
                )
            }
        }

        if parsed.wantsSeries && !Task.isCancelled {
            let seriesPrefixes = scope.isEmpty
                ? prefixes
                : scope.members(for: .series).map { "\($0.uuidString)-" }
            if !scope.isEmpty && seriesPrefixes.isEmpty {
                hits.series = []
            } else {
                hits.series = fetchSeries(
                    in: context, parsed: parsed, prefixes: restrict ? seriesPrefixes : nil,
                    excludedCategoryIDs: excludedCategoryIDs, limit: limit
                )
            }
        }

        return hits
    }

    private static func fetchMovies(
        in context: ModelContext,
        parsed: ParsedNaturalQuery,
        prefixes: [String]?,
        excludedCategoryIDs: Set<String>,
        limit: Int
    ) -> [PersistentIdentifier] {
        var descriptor = FetchDescriptor<Movie>()
        if parsed.favoritesOnly {
            descriptor.predicate = #Predicate { $0.isFavorite && $0.isCategoryGroupPrimary }
        } else if parsed.unwatchedOnly {
            descriptor.predicate = #Predicate { !$0.isWatched && $0.isCategoryGroupPrimary }
        } else if parsed.watchedOnly {
            descriptor.predicate = #Predicate { $0.isWatched && $0.isCategoryGroupPrimary }
        } else {
            descriptor.predicate = #Predicate { $0.isCategoryGroupPrimary }
        }
        descriptor.propertiesToFetch = [
            \.id, \.name, \.name, \.genre, \.rating, \.releaseDate, \.durationSecs,
            \.isWatched, \.isFavorite, \.categoryId, \.plot, \.externalRatingsData,
        ]
        // Sort by rating desc to find strongest matches first without scanning the entire array post-filter.
        descriptor.sortBy = [SortDescriptor(\.rating, order: .reverse)]
        descriptor.fetchLimit = 4_000

        guard let rows = try? context.fetch(descriptor) else { return [] }
        let excluded = excludedCategoryIDs
        var results: [(PersistentIdentifier, Double)] = []
        results.reserveCapacity(min(limit, 64))

        for movie in rows {
            if Task.isCancelled { break }
            if let prefixes, !prefixes.contains(where: { movie.id.hasPrefix($0) }) { continue }
            if let cat = movie.categoryId, excluded.contains(cat) { continue }
            if parsed.unwatchedOnly && movie.isWatched { continue }
            if parsed.watchedOnly && !movie.isWatched { continue }
            if parsed.favoritesOnly && !movie.isFavorite { continue }

            let score = effectiveRating(base: movie.rating, external: movie.externalRatingsData)
            if let minRating = parsed.minRating, score < minRating { continue }

            if !matchesGenres(movie.genre, required: parsed.genres) { continue }
            if !matchesYear(releaseDate: movie.releaseDate, name: movie.name, min: parsed.minYear, max: parsed.maxYear) { continue }
            if !matchesRuntime(seconds: movie.durationSecs, minMinutes: parsed.minRuntimeMinutes, maxMinutes: parsed.maxRuntimeMinutes) { continue }
            if parsed.fourKOnly && !is4K(movie.name) { continue }
            if parsed.hdrOnly && !isHDR(movie.name) { continue }
            if let origin = parsed.originKeyword, !matchesOrigin(origin, name: movie.name, genre: movie.genre, plot: movie.plot) { continue }
            if !parsed.leftoverTerms.isEmpty, !matchesLeftovers(parsed.leftoverTerms, searchName: movie.name, plot: movie.plot) { continue }

            results.append((movie.persistentModelID, score))
            if results.count >= limit { break }
        }
        return results.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func fetchSeries(
        in context: ModelContext,
        parsed: ParsedNaturalQuery,
        prefixes: [String]?,
        excludedCategoryIDs: Set<String>,
        limit: Int
    ) -> [PersistentIdentifier] {
        var descriptor = FetchDescriptor<Series>()
        if parsed.favoritesOnly {
            descriptor.predicate = #Predicate { $0.isFavorite && $0.isCategoryGroupPrimary }
        } else {
            descriptor.predicate = #Predicate { $0.isCategoryGroupPrimary }
        }
        descriptor.propertiesToFetch = [
            \.id, \.name, \.name, \.genre, \.rating, \.releaseDate, \.lastWatchedDate,
            \.isFavorite, \.categoryId, \.plot, \.externalRatingsData,
        ]
        descriptor.fetchLimit = 4_000

        guard let rows = try? context.fetch(descriptor) else { return [] }
        let excluded = excludedCategoryIDs
        var results: [(PersistentIdentifier, Double)] = []
        results.reserveCapacity(min(limit, 64))

        for series in rows {
            if Task.isCancelled { break }
            if let prefixes, !prefixes.contains(where: { series.id.hasPrefix($0) }) { continue }
            if let cat = series.categoryId, excluded.contains(cat) { continue }
            if parsed.unwatchedOnly && series.lastWatchedDate != nil { continue }
            if parsed.watchedOnly && series.lastWatchedDate == nil { continue }
            if parsed.favoritesOnly && !series.isFavorite { continue }

            let baseRating = series.rating.flatMap(Double.init) ?? 0
            let score = effectiveRating(base: baseRating, external: series.externalRatingsData)
            if let minRating = parsed.minRating, score < minRating { continue }

            if !matchesGenres(series.genre, required: parsed.genres) { continue }
            if !matchesYear(releaseDate: series.releaseDate, name: series.name, min: parsed.minYear, max: parsed.maxYear) { continue }
            if parsed.fourKOnly && !is4K(series.name) { continue }
            if parsed.hdrOnly && !isHDR(series.name) { continue }
            if let origin = parsed.originKeyword, !matchesOrigin(origin, name: series.name, genre: series.genre, plot: series.plot) { continue }
            if !parsed.leftoverTerms.isEmpty, !matchesLeftovers(parsed.leftoverTerms, searchName: series.name, plot: series.plot) { continue }

            results.append((series.persistentModelID, score))
            if results.count >= limit * 2 { break }
        }
        return results.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    // MARK: - Field matchers

    private static func matchesGenres(_ raw: String?, required: [String]) -> Bool {
        guard !required.isEmpty else { return true }
        guard let raw, !raw.isEmpty else { return false }
        let lower = raw.lowercased()
        let tokens = GenreParser.tokens(from: raw).map { $0.lowercased() }
        return required.allSatisfy { req in
            let r = req.lowercased()
            if tokens.contains(r) { return true }
            if r == "sci-fi" { return lower.contains("sci-fi") || lower.contains("science fiction") || lower.contains("scifi") }
            if r == "sport" { return lower.contains("sport") }
            if r == "animation" { return lower.contains("anim") }
            return lower.contains(r)
        }
    }

    private static func matchesYear(releaseDate: String?, name: String, min: Int?, max: Int?) -> Bool {
        guard min != nil || max != nil else { return true }
        guard let yearStr = DetailFormat.year(releaseDate: releaseDate, name: name), let year = Int(yearStr) else {
            return false
        }
        if let min, year < min { return false }
        if let max, year > max { return false }
        return true
    }

    private static func matchesRuntime(seconds: Int?, minMinutes: Int?, maxMinutes: Int?) -> Bool {
        guard minMinutes != nil || maxMinutes != nil else { return true }
        guard let seconds, seconds > 0 else { return false }
        let minutes = seconds / 60
        if let minMinutes, minutes < minMinutes { return false }
        if let maxMinutes, minutes > maxMinutes { return false }
        return true
    }

    private static func is4K(_ name: String) -> Bool {
        let upper = name.uppercased()
        return upper.contains("4K") || upper.contains("UHD") || upper.contains("2160P")
    }

    private static func isHDR(_ name: String) -> Bool {
        let upper = name.uppercased()
        return upper.contains("HDR") || upper.contains("HDR10") || upper.contains("DOLBY VISION")
            || upper.range(of: #"\bDV\b"#, options: .regularExpression) != nil
    }

    private static func matchesOrigin(_ origin: String, name: String, genre: String?, plot: String?) -> Bool {
        let keywords = originTerms[origin] ?? [origin]
        let haystack = SearchText.fold("\(name) \(genre ?? "") \(plot ?? "")")
        return keywords.contains { haystack.contains($0) }
    }

    private static func matchesLeftovers(_ terms: [String], searchName: String, plot: String?) -> Bool {
        let foldedPlot = plot.map { SearchText.fold($0) } ?? ""
        return terms.allSatisfy { term in
            searchName.contains(term) || foldedPlot.contains(term)
        }
    }

    private static func effectiveRating(base: Double, external: Data?) -> Double {
        if let external,
           let ratings = try? JSONDecoder().decode([ExternalRating].self, from: external),
           let imdb = ratings.first(where: { $0.source == .imdb }),
           let parsed = Double(imdb.compactValue),
           parsed > 0
        {
            return parsed
        }
        return base
    }
}
