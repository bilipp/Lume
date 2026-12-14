import Foundation

// MARK: - Pause Live TV

extension PlayerSettings {
    /// How far back a live channel can be rewound. Device-local, never synced,
    /// one setting for every profile.
    nonisolated enum Timeshift {
        static let windowMinutesKey = "player.timeshift.windowMinutes"

        /// 0 is Off.
        static let windowMinutesOptions = [0, 15, 30, 60, 120]
        /// Off until the viewer picks a length in Settings.
        static let windowMinutesDefault = 0

        /// The stored length, or the default when nothing valid is stored.
        static func windowMinutes(in defaults: UserDefaults = .standard) -> Int {
            guard let stored = defaults.object(forKey: windowMinutesKey) as? Int,
                  windowMinutesOptions.contains(stored)
            else { return windowMinutesDefault }
            return stored
        }

        static func setWindowMinutes(_ minutes: Int, in defaults: UserDefaults = .standard) {
            guard windowMinutesOptions.contains(minutes) else { return }
            defaults.set(minutes, forKey: windowMinutesKey)
        }

        /// "Off", "15 min", "1 hr" — the settings pickers' option labels.
        static func displayName(forMinutes minutes: Int) -> String {
            guard minutes > 0 else { return String(localized: "Off") }
            return Duration.seconds(minutes * 60)
                .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        }

        /// The window a load asks for; nil while Off.
        static func windowSeconds(in defaults: UserDefaults = .standard) -> Double? {
            let minutes = windowMinutes(in: defaults)
            return minutes > 0 ? Double(minutes * 60) : nil
        }
    }
}
