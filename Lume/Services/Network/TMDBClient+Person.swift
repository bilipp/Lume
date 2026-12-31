//
//  TMDBClient+Person.swift
//  Lume
//

import Foundation

nonisolated extension TMDBClient {
    /// A performer's details with their acting credits and external ids. An
    /// empty localized biography is replaced by the English one; that second
    /// request failing leaves the biography empty instead of failing the call.
    func personDetails(_ id: Int) async throws -> TMDBPersonDetails {
        let response: PersonDetailsResponse = try await get(
            "/person/\(id)?append_to_response=combined_credits,external_ids"
        )
        var details = response.normalized(requestedId: id)
        if details.biography == nil, languageCode != "en" {
            let english: PersonBiographyResponse? = try? await get("/person/\(id)", language: "en-US")
            details.biography = english?.biography.flatMap(Self.nonBlank)
        }
        return details
    }

    /// A full poster image URL from a TMDB relative path.
    static func posterURL(_ path: String?, size: String = "w342") -> URL? {
        backdropURL(path, size: size)
    }

    /// Upgrades tiny TMDB poster URLs (`w92`, `w154`, `w185`, `w342`) served by
    /// IPTV providers to at least `minWidth` (default `w500`) so posters stay
    /// sharp on Retina and 4K displays without changing non-TMDB URLs.
    static func upgradedPosterURL(_ url: URL?, minWidth: Int = 500) -> URL? {
        guard let url else { return nil }
        let raw = url.absoluteString
        guard raw.contains("image.tmdb.org/t/p/w") else { return url }
        let target = "w\(minWidth)"
        for small in ["w92", "w154", "w185", "w342"] {
            if let smallWidth = Int(small.dropFirst()), smallWidth < minWidth,
               raw.contains("/t/p/\(small)/") {
                return URL(string: raw.replacingOccurrences(of: "/t/p/\(small)/", with: "/t/p/\(target)/")) ?? url
            }
        }
        return url
    }

    fileprivate static func nonBlank(_ string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Public types

/// A TMDB date that may lack its month or day (`1964`, `1964-09`), which
/// person birthdays and credit release dates often do.
nonisolated struct TMDBPartialDate: Hashable {
    let year: Int
    let month: Int?
    let day: Int?

    init(year: Int, month: Int? = nil, day: Int? = nil) {
        self.year = year
        self.month = month
        self.day = month == nil ? nil : day
    }

    init?(_ string: String?) {
        guard let string else { return nil }
        let parts = string.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard let first = parts.first, first.count == 4, let year = Int(first), year > 0 else { return nil }
        let month = parts.count > 1 ? Int(parts[1]).flatMap { (1 ... 12).contains($0) ? $0 : nil } : nil
        let day = parts.count > 2 ? Int(parts[2]).flatMap { (1 ... 31).contains($0) ? $0 : nil } : nil
        self.init(year: year, month: month, day: day)
    }
}

/// Normalized TMDB person payload. Blank fields are nil; `credits` holds
/// acting roles only, without adult titles or unknown media types.
nonisolated struct TMDBPersonDetails: Hashable {
    let id: Int
    let name: String
    var biography: String?
    let birthday: TMDBPartialDate?
    let deathday: TMDBPartialDate?
    let placeOfBirth: String?
    let profilePath: String?
    let knownForDepartment: String?
    let imdbId: String?
    let instagramId: String?
    let credits: [TMDBPersonCredit]
}

/// One acting credit from TMDB `combined_credits`. A title with several
/// roles arrives as several credits.
nonisolated struct TMDBPersonCredit: Hashable {
    enum MediaType: String {
        case movie
        case series = "tv"
    }

    let tmdbId: Int
    let mediaType: MediaType
    let title: String
    let character: String?
    let posterPath: String?
    /// `release_date` for movies, `first_air_date` for series.
    let releaseDate: TMDBPartialDate?
    let popularity: Double
    let genreIds: [Int]
}

// MARK: - DTOs

private nonisolated struct PersonBiographyResponse: Decodable {
    let biography: String?
}

private nonisolated struct PersonDetailsResponse: Decodable {
    let id: Int?
    let name: String?
    let biography: String?
    let birthday: String?
    let deathday: String?
    let placeOfBirth: String?
    let profilePath: String?
    let knownForDepartment: String?
    let combinedCredits: CombinedCredits?
    let externalIds: PersonExternalIds?

    enum CodingKeys: String, CodingKey {
        case id, name, biography, birthday, deathday
        case placeOfBirth = "place_of_birth"
        case profilePath = "profile_path"
        case knownForDepartment = "known_for_department"
        case combinedCredits = "combined_credits"
        case externalIds = "external_ids"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.lenientInt(forKey: .id)
        name = container.lenientString(forKey: .name)
        biography = container.lenientString(forKey: .biography)
        birthday = container.lenientString(forKey: .birthday)
        deathday = container.lenientString(forKey: .deathday)
        placeOfBirth = container.lenientString(forKey: .placeOfBirth)
        profilePath = container.lenientString(forKey: .profilePath)
        knownForDepartment = container.lenientString(forKey: .knownForDepartment)
        combinedCredits = try? container.decodeIfPresent(CombinedCredits.self, forKey: .combinedCredits)
        externalIds = try? container.decodeIfPresent(PersonExternalIds.self, forKey: .externalIds)
    }
}

private nonisolated struct CombinedCredits: Decodable {
    let cast: [PersonCastCreditDTO]?
}

private nonisolated struct PersonExternalIds: Decodable {
    let imdbId: String?
    let instagramId: String?

    enum CodingKeys: String, CodingKey {
        case imdbId = "imdb_id"
        case instagramId = "instagram_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imdbId = container.lenientString(forKey: .imdbId)
        instagramId = container.lenientString(forKey: .instagramId)
    }
}

/// Never throws, so one malformed entry can't fail the whole credit list.
private nonisolated struct PersonCastCreditDTO: Decodable {
    var id: Int?
    var mediaType: String?
    var title: String?
    var name: String?
    var originalTitle: String?
    var originalName: String?
    var character: String?
    var posterPath: String?
    var releaseDate: String?
    var firstAirDate: String?
    var popularity: Double?
    var genreIds: [Int]?
    var adult: Bool?

    enum CodingKeys: String, CodingKey {
        case id, title, name, character, popularity, adult
        case mediaType = "media_type"
        case originalTitle = "original_title"
        case originalName = "original_name"
        case posterPath = "poster_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case genreIds = "genre_ids"
    }

    init(from decoder: Decoder) {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        id = container.lenientInt(forKey: .id)
        mediaType = container.lenientString(forKey: .mediaType)
        title = container.lenientString(forKey: .title)
        name = container.lenientString(forKey: .name)
        originalTitle = container.lenientString(forKey: .originalTitle)
        originalName = container.lenientString(forKey: .originalName)
        character = container.lenientString(forKey: .character)
        posterPath = container.lenientString(forKey: .posterPath)
        releaseDate = container.lenientString(forKey: .releaseDate)
        firstAirDate = container.lenientString(forKey: .firstAirDate)
        popularity = container.lenientDouble(forKey: .popularity)
        genreIds = try? container.decodeIfPresent([Int].self, forKey: .genreIds)
        adult = try? container.decodeIfPresent(Bool.self, forKey: .adult)
    }
}

nonisolated extension PersonDetailsResponse {
    func normalized(requestedId: Int) -> TMDBPersonDetails {
        let nonBlank = TMDBClient.nonBlank
        return TMDBPersonDetails(
            id: id ?? requestedId,
            name: name.flatMap(nonBlank) ?? "",
            biography: biography.flatMap(nonBlank),
            birthday: TMDBPartialDate(birthday),
            deathday: TMDBPartialDate(deathday),
            placeOfBirth: placeOfBirth.flatMap(nonBlank),
            profilePath: profilePath.flatMap(nonBlank),
            knownForDepartment: knownForDepartment.flatMap(nonBlank),
            imdbId: externalIds?.imdbId.flatMap(nonBlank),
            instagramId: externalIds?.instagramId.flatMap(nonBlank),
            credits: (combinedCredits?.cast ?? []).compactMap { $0.normalized() }
        )
    }
}

nonisolated extension PersonCastCreditDTO {
    func normalized() -> TMDBPersonCredit? {
        guard adult != true, let id, let mediaType = mediaType.flatMap(TMDBPersonCredit.MediaType.init) else {
            return nil
        }
        let nonBlank = TMDBClient.nonBlank
        let isMovie = mediaType == .movie
        let primaryTitle = (isMovie ? title : name).flatMap(nonBlank)
        guard let resolvedTitle = primaryTitle ?? (isMovie ? originalTitle : originalName).flatMap(nonBlank) else {
            return nil
        }
        return TMDBPersonCredit(
            tmdbId: id,
            mediaType: mediaType,
            title: resolvedTitle,
            character: character.flatMap(nonBlank),
            posterPath: posterPath.flatMap(nonBlank),
            releaseDate: TMDBPartialDate(isMovie ? releaseDate : firstAirDate),
            popularity: popularity ?? 0,
            genreIds: genreIds ?? []
        )
    }
}
