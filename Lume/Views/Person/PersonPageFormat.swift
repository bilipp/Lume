//
//  PersonPageFormat.swift
//  Lume
//

import SwiftUI

nonisolated enum PersonPageFormat {
    /// The `person.department.*` key for a TMDB `known_for_department`, which
    /// TMDB sends in English whatever the request language. Nil for a
    /// department it doesn't list, shown as sent.
    static func departmentKey(_ department: String) -> String? {
        departmentKeys[department]
    }

    /// The localized department, or the department as sent when it has no key.
    static func departmentText(_ department: String) -> Text {
        if let key = departmentKey(department) {
            return Text(LocalizedStringKey(key))
        }
        return Text(verbatim: department)
    }

    /// The born / birthplace / died / age rows, as string-catalog label keys
    /// and display values.
    static func facts(for details: TMDBPersonDetails) -> [(label: String, value: String)] {
        var facts: [(label: String, value: String)] = []
        if let birthday = details.birthday {
            facts.append(("person.born", date(birthday)))
        }
        if let place = details.placeOfBirth {
            facts.append(("person.birthplace", place))
        }
        if let deathday = details.deathday {
            facts.append(("person.died", date(deathday)))
        }
        if let age = PersonAge.years(birthday: details.birthday, deathday: details.deathday) {
            facts.append((details.deathday == nil ? "person.age" : "person.ageAtDeath", age.formatted()))
        }
        return facts
    }

    private static let departmentKeys = [
        "Acting": "person.department.acting",
        "Directing": "person.department.directing",
        "Writing": "person.department.writing",
        "Production": "person.department.production",
        "Creator": "person.department.creator",
        "Sound": "person.department.sound",
        "Camera": "person.department.camera",
        "Editing": "person.department.editing",
        "Art": "person.department.art",
        "Costume & Make-Up": "person.department.costume",
        "Visual Effects": "person.department.visualEffects",
        "Lighting": "person.department.lighting",
        "Crew": "person.department.crew"
    ]

    /// A TMDB date at the precision it has: "12 May 1950", "May 1950" or "1950".
    static func date(_ date: TMDBPartialDate, locale: Locale = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = DateComponents(year: date.year, month: date.month ?? 1, day: date.day ?? 1)
        guard let value = calendar.date(from: components) else { return String(date.year) }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).year()
        if date.month != nil { style = style.month(.wide) }
        if date.day != nil { style = style.day() }
        return value.formatted(style)
    }

    /// IMDb ids are `nm` and digits; anything else isn't put in a URL.
    static func imdbURL(_ id: String?) -> URL? {
        guard let id, id.wholeMatch(of: /nm\d+/) != nil else { return nil }
        return URL(string: "https://www.imdb.com/name/\(id)/")
    }

    /// Instagram handles are letters, digits, `.` and `_`.
    static func instagramURL(_ handle: String?) -> URL? {
        guard let handle, handle.wholeMatch(of: /[A-Za-z0-9._]{1,30}/) != nil else { return nil }
        return URL(string: "https://www.instagram.com/\(handle)/")
    }
}
