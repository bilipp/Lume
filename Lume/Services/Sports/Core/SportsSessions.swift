//
//  SportsSessions.swift
//  Lume
//

import Foundation

/// A weekend session for a race sport (F1): FP1/FP2/FP3/Qual/Race and its time.
/// A race weekend's sessions, keyed by ESPN's competition type abbreviations.
/// Sprint weekends replace FP2/FP3 with `SS` (sprint qualifying) and `SR`
/// (the sprint itself).
nonisolated enum SportsSessionKind: String, Codable, Hashable {
    case fp1 = "FP1"
    case fp2 = "FP2"
    case fp3 = "FP3"
    case sprintQualifying = "SS"
    case sprint = "SR"
    case qualifying = "Qual"
    case race = "Race"

    var displayName: LocalizedStringResource {
        switch self {
        case .fp1: "Free Practice 1"
        case .fp2: "Free Practice 2"
        case .fp3: "Free Practice 3"
        case .sprintQualifying: "Sprint Qualifying"
        case .sprint: "Sprint"
        case .qualifying: "Qualifying"
        case .race: "Race"
        }
    }
}

nonisolated struct SportsSession: Codable, Hashable {
    let kind: SportsSessionKind
    let date: Date
    /// The session's own state as the provider reported it — the only status
    /// that describes one session, since the weekend's covers all of them.
    /// `nil` when the provider sent none and in snapshots written before the
    /// field existed.
    let state: SportsFixtureState?

    init(kind: SportsSessionKind, date: Date, state: SportsFixtureState? = nil) {
        self.kind = kind
        self.date = date
        self.state = state
    }
}
