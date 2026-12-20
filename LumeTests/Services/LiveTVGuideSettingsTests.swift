import Foundation
@testable import Lume
import Testing

struct LiveTVGuideSettingsTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "LiveTVGuideSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }

    @Test func `unset value reads as twelve hours`() {
        withDefaults { defaults in
            #expect(LiveTVGuideSettings.historyHours(defaults) == 12)
            #expect(LiveTVGuideSettings.historyHoursDefault == 12)
        }
    }

    @Test(arguments: [12, 24, 48, 72])
    func `offered windows read back unchanged`(hours: Int) {
        withDefaults { defaults in
            defaults.set(hours, forKey: LiveTVGuideSettings.historyHoursKey)
            #expect(LiveTVGuideSettings.historyHours(defaults) == hours)
        }
    }

    @Test(arguments: [0, -24, 6, 36, 96, 168])
    func `unknown values snap to twelve hours`(hours: Int) {
        withDefaults { defaults in
            defaults.set(hours, forKey: LiveTVGuideSettings.historyHoursKey)
            #expect(LiveTVGuideSettings.historyHours(defaults) == 12)
        }
    }

    @Test func `windows cover twelve hours to three days`() {
        #expect(GuideHistoryWindow.allCases.map(\.rawValue) == [12, 24, 48, 72])
        #expect(GuideHistoryWindow.allCases.map(\.id) == [12, 24, 48, 72])
    }
}
