//
//  PersonAge.swift
//  Lume
//

import Foundation

nonisolated enum PersonAge {
    /// Completed years on `now`, or at death when there is a death date. A
    /// 29 February birthday counts as reached on 1 March in other years.
    /// Nil without a full, valid birth date, before birth, or when the death
    /// date is not a full, valid date (the age would be a guess).
    static func years(
        birthday: TMDBPartialDate?,
        deathday: TMDBPartialDate?,
        now: Date = .now,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> Int? {
        guard let birth = birthday.flatMap(fullDate) else { return nil }
        let end: (year: Int, month: Int, day: Int)
        if let deathday {
            guard let death = fullDate(deathday) else { return nil }
            end = death
        } else {
            let today = calendar.dateComponents([.year, .month, .day], from: now)
            guard let year = today.year, let month = today.month, let day = today.day else { return nil }
            end = (year, month, day)
        }
        var age = end.year - birth.year
        if (end.month, end.day) < (birth.month, birth.day) { age -= 1 }
        return age >= 0 ? age : nil
    }

    private static func fullDate(_ date: TMDBPartialDate) -> (year: Int, month: Int, day: Int)? {
        guard let month = date.month, let day = date.day else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = DateComponents(year: date.year, month: month, day: day)
        guard components.isValidDate(in: calendar) else { return nil }
        return (date.year, month, day)
    }
}
