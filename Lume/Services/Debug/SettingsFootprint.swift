//
//  SettingsFootprint.swift
//  Lume
//
//  Keeps the app's `UserDefaults` domain far below the size tvOS allows.
//
//  tvOS ends an app whose defaults domain is over 1 MB, and the limit is on the
//  whole domain, not on the value being written: the preferences daemon reports
//  the domain's size with every write that grows it, and CoreFoundation aborts
//  the process on that reply (`__CFPREFERENCES_HAS_DETECTED_THIS_APP_TRYING_TO_
//  STORE_TOO_MUCH_DATA__`). A write that replaces a value with one of the same
//  size, or removes one, passes. So an oversized domain doesn't stop the app
//  from launching; it kills it at the first *new* key. During playback that is
//  the watch-progress sample 30 seconds in (`WatchProgressBuffer`), which is
//  what "plays for 30 seconds, then the app closes" on Apple TV was.
//
//  The only thing Lume ever kept there that grows without bound was the sync
//  baseline (`CloudSyncShadow`). It moved to a file in 3.5.2, but only for the
//  backend in use, so a device that had ever synced with the other one kept
//  that baseline in its defaults.
//

import Foundation
import OSLog

nonisolated enum SettingsFootprint {
    /// Where tvOS posts its own warning. The app is terminated at twice this.
    static let warningBytes = 512 * 1024

    struct Group: Equatable {
        let name: String
        let bytes: Int
        let keys: Int
    }

    struct Measurement: Equatable {
        let bytes: Int
        /// The largest key groups, biggest first.
        let largest: [Group]

        /// One line for the log and the diagnostic report. Group names are the
        /// fixed part of a key, never an id (see `groupName(for:)`).
        var summary: String {
            let groups = largest.map { "\($0.name) \(Self.kilobytes($0.bytes))" }.joined(separator: ", ")
            return groups.isEmpty ? Self.kilobytes(bytes) : "\(Self.kilobytes(bytes)) (\(groups))"
        }

        private static func kilobytes(_ bytes: Int) -> String {
            "\(Int((Double(bytes) / 1024).rounded(.up))) KB"
        }
    }

    /// What the domain held once `reclaimAtLaunch` was through, for the
    /// diagnostic report.
    private(set) nonisolated(unsafe) static var atLaunch: Measurement?
    /// What it held before, when that was over the budget.
    private(set) nonisolated(unsafe) static var overBudgetAtLaunch: Measurement?
    #if !os(macOS)
        private nonisolated(unsafe) static var limitObserver: NSObjectProtocol?
    #endif

    /// Call first thing at launch, before anything writes a new key.
    ///
    /// Every step only removes keys or leaves them alone, which the system
    /// allows even in a domain that is already over the limit. It logs nothing,
    /// so it can run ahead of the session's launch marker; `logLaunchState()`
    /// reports what it found.
    @discardableResult
    static func reclaimAtLaunch(
        defaults: UserDefaults = .standard,
        domain: String? = Bundle.main.bundleIdentifier
    ) -> Measurement {
        CloudSyncShadow.migrateLegacyBaselines(defaults: defaults)
        var measurement = measure(defaults, domain: domain)
        if measurement.bytes > warningBytes {
            overBudgetAtLaunch = measurement
            // Still too large, so whatever can be rebuilt goes. A baseline whose
            // file couldn't be written is one of those: without it the next
            // reconcile is a one-time union merge.
            CloudSyncShadow.discardLegacyBaselines(defaults: defaults)
            for key in defaults.dictionaryRepresentation().keys where isDisposable(key) {
                defaults.removeObject(forKey: key)
            }
            measurement = measure(defaults, domain: domain)
        }
        atLaunch = measurement
        return measurement
    }

    /// Report what `reclaimAtLaunch` found, and from here on every size warning
    /// the system posts (tvOS, at half its limit).
    static func logLaunchState() {
        if let before = overBudgetAtLaunch {
            Logger.app.error("Settings store was over its budget: \(before.summary, privacy: .public)")
        }
        if let atLaunch {
            Logger.app.notice("Settings store: \(atLaunch.summary, privacy: .public)")
        }
        #if !os(macOS)
            guard limitObserver == nil else { return }
            limitObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.sizeLimitExceededNotification, object: nil, queue: nil
            ) { _ in
                Logger.app.error("System warned about the settings store's size: \(measure().summary, privacy: .public)")
            }
        #endif
    }

    /// The size of what `defaults` persists for `domain`, as the binary property
    /// list the system stores it in.
    static func measure(
        _ defaults: UserDefaults = .standard,
        domain: String? = Bundle.main.bundleIdentifier,
        groupLimit: Int = 5
    ) -> Measurement {
        guard let domain, let stored = defaults.persistentDomain(forName: domain) else {
            return Measurement(bytes: 0, largest: [])
        }
        var total = 0
        var groups: [String: (bytes: Int, keys: Int)] = [:]
        for (key, value) in stored {
            let size = key.utf8.count + encodedSize(of: value)
            total += size
            let name = groupName(for: key)
            groups[name, default: (0, 0)].bytes += size
            groups[name, default: (0, 0)].keys += 1
        }
        let largest = groups
            .map { Group(name: $0.key, bytes: $0.value.bytes, keys: $0.value.keys) }
            .sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }
            .prefix(groupLimit)
        return Measurement(bytes: total, largest: Array(largest))
    }

    /// The fixed part of a key: its leading dot-separated components, up to the
    /// first that carries an id. `watchProgress.movie:<id>` is `watchProgress`,
    /// `recommendations.cache.v1.<profile>` is `recommendations.cache.v1`.
    static func groupName(for key: String) -> String {
        var parts: [Substring] = []
        for part in key.split(separator: ".").prefix(3) {
            guard part.count <= 32, !part.contains(":"), !part.contains("-"), !part.contains(" ") else { break }
            parts.append(part)
        }
        return parts.isEmpty ? "other" : parts.joined(separator: ".")
    }

    /// Derived values the app recomputes when they are missing.
    private static func isDisposable(_ key: String) -> Bool {
        key.hasPrefix("recommendations.cache.")
    }

    private static func encodedSize(of value: Any) -> Int {
        let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        return data?.count ?? 0
    }
}
