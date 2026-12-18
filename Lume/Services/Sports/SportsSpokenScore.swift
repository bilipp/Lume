//
//  SportsSpokenScore.swift
//  Lume
//
//  The parts of a card's spoken summary the iOS and tvOS fixture cards share:
//  whether there is a score to read, and the kickoff.
//

import Foundation

nonisolated extension SportsFixture {
    /// Whether either side has a score to read out. When neither has,
    /// `displayScore` is a dash on both sides, which says nothing when spoken.
    var hasSpokenScore: Bool {
        [home, away].contains { side in
            guard let side else { return false }
            if let sets = side.sets { return !sets.isEmpty }
            return side.score != nil || side.scoreText != nil
        }
    }

    func spokenKickoff(showsDate: Bool) -> String {
        guard startTimeIsTentative == true else {
            return headlineDate.formatted(date: showsDate ? .abbreviated : .omitted, time: .shortened)
        }
        let undecided = String(localized: "Time to be decided")
        return showsDate ? headlineDate.formatted(date: .abbreviated, time: .omitted) + ", " + undecided : undecided
    }
}
