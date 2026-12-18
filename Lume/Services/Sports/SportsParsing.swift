//
//  SportsParsing.swift
//  Lume
//
//  Field parsing shared by the sports clients.
//

import Foundation

nonisolated enum SportsParsing {
    static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }

    /// An ISO-8601 instant, with or without fractional seconds. ESPN sometimes
    /// drops the seconds altogether (`…:mmZ`).
    static func parseDate(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        if let date = isoWithSeconds.date(from: string) { return date }
        if let date = isoFractional.date(from: string) { return date }
        return isoNoSeconds.date(from: string)
    }

    private static let isoWithSeconds: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoNoSeconds: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mmXXXXX"
        return formatter
    }()
}
