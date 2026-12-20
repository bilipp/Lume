//
//  LiveTVGuideSettings.swift
//  Lume
//
//  Settings › TV Guide › Guide History: how far back the TV guide grid
//  reaches. The provider's per-channel archive depth still decides what can
//  be replayed. Device-local UserDefaults, never synced.
//

import Foundation

nonisolated enum LiveTVGuideSettings {
    static let historyHoursKey = "lume.liveTV.guideHistoryHours"
    static let historyHoursDefault = GuideHistoryWindow.twelveHours.rawValue

    /// The stored window in hours, snapped to one of the offered choices.
    static func historyHours(_ defaults: UserDefaults = .standard) -> Int {
        historyHours(raw: defaults.integer(forKey: historyHoursKey))
    }

    /// `raw` snapped to one of the offered choices.
    static func historyHours(raw: Int) -> Int {
        GuideHistoryWindow(snapping: raw).rawValue
    }
}

nonisolated enum GuideHistoryWindow: Int, CaseIterable, Identifiable {
    case twelveHours = 12
    case oneDay = 24
    case twoDays = 48
    case threeDays = 72

    init(snapping raw: Int) {
        self = GuideHistoryWindow(rawValue: raw) ?? .twelveHours
    }

    var id: Int {
        rawValue
    }

    var displayName: LocalizedStringResource {
        switch self {
        case .twelveHours: "12 Hours"
        case .oneDay: "1 Day"
        case .twoDays: "2 Days"
        case .threeDays: "3 Days"
        }
    }
}
