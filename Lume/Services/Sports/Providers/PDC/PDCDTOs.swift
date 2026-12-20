//
//  PDCDTOs.swift
//  Lume
//
//  Decodable mirrors of the PDC website's JSON:API services: fixtures, a
//  fixture's timeline, rankings and participants. Every field is optional, ids
//  arrive as strings and scores may be null, so a missing or reshaped key
//  degrades to nil instead of failing a whole month. Only the fields Lume reads
//  are declared; the payload also carries a fixture's `name` ("N/A vs N/A"
//  before the draw), nicknames, legs per set and more timeline stats. All types
//  are `nonisolated` so `PDCClient` decodes them off the main actor; the client
//  maps them into the provider-neutral `Sports*` value types.
//

import Foundation

/// An array element that decodes to `nil` instead of failing its whole list.
nonisolated struct PDCLossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// A scalar the API sends as a string in one place and a number in another
/// (ids, ranking values, scores).
nonisolated struct PDCFlexible: Decodable, Hashable {
    let stringValue: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            stringValue = nil
        } else if let string = try? container.decode(String.self) {
            stringValue = string
        } else if let int = try? container.decode(Int.self) {
            stringValue = String(int)
        } else if let double = try? container.decode(Double.self) {
            stringValue = String(double)
        } else {
            stringValue = nil
        }
    }

    var intValue: Int? {
        stringValue.flatMap { Int($0) ?? Double($0).map { Int($0) } }
    }

    var doubleValue: Double? {
        stringValue.flatMap { Double($0) }
    }
}

// MARK: - JSON:API envelopes

/// `{data: [{type, id, attributes}], meta: {totalCount}, links: {next}}`.
nonisolated struct PDCListResponse<Attributes: Decodable>: Decodable {
    let data: [PDCLossy<PDCResource<Attributes>>]?
    let meta: PDCMeta?
    let links: PDCLinks?
}

/// `{data: {type, id, attributes}}`: one fixture, its timeline or one ranking.
nonisolated struct PDCSingleResponse<Attributes: Decodable>: Decodable {
    let data: PDCResource<Attributes>?
}

nonisolated struct PDCResource<Attributes: Decodable>: Decodable {
    let id: PDCFlexible?
    let attributes: Attributes?
}

nonisolated struct PDCMeta: Decodable {
    let totalCount: Int?
}

nonisolated struct PDCLinks: Decodable {
    let next: String?
}

// MARK: - Fixtures

nonisolated struct PDCFixture: Decodable {
    /// "Fixture", "Live", "Result", "Postponed" or "Abandoned".
    let status: String?
    /// "YYYY-MM-DD", the UK date.
    let startDate: String?
    /// "HH:mm:ss" UK local time without a zone: an estimate before play, the
    /// actual start after it.
    let startTime: String?
    let participant1ID: PDCFlexible?
    let participant2ID: PDCFlexible?
    /// Sets in a sets-format event, legs otherwise; null or 0 before play.
    let participant1Score: PDCFlexible?
    let participant2Score: PDCFlexible?
    let winnerParticipantID: PDCFlexible?
    let participant1: PDCParticipant?
    let participant2: PDCParticipant?
    let stage: PDCStage?
    let tournament: PDCTournament?
    let type: PDCTournamentType?
    /// Only on `/v2/{id}`.
    let tournamentStage: PDCTournamentStage?
}

nonisolated struct PDCParticipant: Decodable {
    let participantID: PDCFlexible?
    let firstName: String?
    let lastName: String?
    /// ISO 3166 ("NL", "AU") or a UK subdivision ("GB-ENG", "GB-WLS").
    let countryCode: String?
    let media: PDCMediaList?
}

/// `media` is one object in fixture lists and an array elsewhere.
nonisolated struct PDCMediaList: Decodable {
    let items: [PDCMedia]

    init(from decoder: Decoder) throws {
        if let list = try? [PDCLossy<PDCMedia>](from: decoder) {
            items = list.compactMap(\.value)
        } else if let single = try? PDCMedia(from: decoder) {
            items = [single]
        } else {
            items = []
        }
    }

    /// The file name of the player's portrait.
    var image: String? {
        (items.first { $0.type == "profile" } ?? items.first)?.image.flatMap(SportsParsing.nonEmpty)
    }
}

nonisolated struct PDCMedia: Decodable {
    let image: String?
    let type: String?
}

nonisolated struct PDCStage: Decodable {
    let name: String?
    let numberOfSets: Int?
}

nonisolated struct PDCTournamentStage: Decodable {
    let numberOfSets: Int?
}

nonisolated struct PDCTournament: Decodable {
    let name: String?
    let venue: String?
    let city: String?
    let tournamentTypeID: PDCFlexible?
    let tournamentLogo: String?
}

nonisolated struct PDCTournamentType: Decodable {
    let tournamentTypeID: PDCFlexible?
}

// MARK: - Timeline

/// `/v2/{id}/timeline`. `fixtureMeta` is null and `legs` empty until the match
/// is over.
nonisolated struct PDCTimeline: Decodable {
    /// "sets" or "legs".
    let resultMetric: String?
    let summary: PDCTimelineSummary?
    let fixtureMeta: PDCFixtureMeta?
}

nonisolated struct PDCTimelineSummary: Decodable {
    let setScores: [PDCLossy<PDCSetScore>]?
}

nonisolated struct PDCSetScore: Decodable {
    let setNumber: Int?
    let participant1Legs: Int?
    let participant2Legs: Int?
}

nonisolated struct PDCFixtureMeta: Decodable {
    let participant1Data: PDCPlayerMatchStats?
    let participant2Data: PDCPlayerMatchStats?
}

nonisolated struct PDCPlayerMatchStats: Decodable {
    let threeDartAverage: PDCFlexible?
    let score180: PDCFlexible?
    let checkoutPercentage: PDCFlexible?
    let highestCheckout: PDCFlexible?
}

// MARK: - Rankings

/// `/v2/2YEAR` (the Order of Merit) or `/v2/PL-{year}` (the Premier League table).
nonisolated struct PDCRanking: Decodable {
    let positions: [PDCLossy<PDCRankingPosition>]?
}

nonisolated struct PDCRankingPosition: Decodable {
    let position: Int?
    /// Prize money in pounds ("2947500") or league points.
    let value: PDCFlexible?
    let participant: PDCParticipant?
}

// MARK: - Participants

/// One player of the participants list; the resource id is the participant id.
nonisolated struct PDCPlayer: Decodable {
    let firstName: String?
    let lastName: String?
    let countryCode: String?
    let ranking: Int?
    let media: PDCMediaList?
}
