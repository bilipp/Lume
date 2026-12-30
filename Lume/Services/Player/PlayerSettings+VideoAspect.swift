import Foundation

// MARK: - Aspect Ratio

extension PlayerSettings {
    /// The aspect mode every new player session starts in. Device-local,
    /// never synced, one setting for every profile.
    nonisolated enum VideoAspect {
        static let defaultModeKey = "player.aspect.defaultMode"

        /// Off: the picture fits, as it always has.
        static let defaultMode = PlayerAspectMode.fit

        /// The stored mode, or the default when nothing valid is stored.
        static func read(in defaults: UserDefaults = .standard) -> PlayerAspectMode {
            mode(fromRaw: defaults.string(forKey: defaultModeKey))
        }

        /// The mode a stored raw value names, or the default for a stale or
        /// unknown one.
        static func mode(fromRaw raw: String?) -> PlayerAspectMode {
            raw.flatMap(PlayerAspectMode.init(rawValue:)) ?? defaultMode
        }
    }
}

nonisolated extension PlayerAspectMode {
    /// The mode's name in Settings, where fit is "Off".
    var settingsName: String {
        self == .fit ? String(localized: "Off") : String(localized: playerMenuTitle)
    }
}
