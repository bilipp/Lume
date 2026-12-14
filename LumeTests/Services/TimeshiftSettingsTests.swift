import Foundation
@testable import Lume
import Testing

struct TimeshiftSettingsTests {
    private typealias Keys = PlayerSettings.Timeshift

    @Test func `key lives under player timeshift`() {
        #expect(Keys.windowMinutesKey == "player.timeshift.windowMinutes")
        #expect(Keys.windowMinutesOptions == [0, 15, 30, 60, 120])
    }

    @Test func `untouched defaults are Off`() {
        withIsolatedDefaults { defaults in
            #expect(Keys.windowMinutesDefault == 0)
            #expect(Keys.windowMinutes(in: defaults) == 0)
            #expect(Keys.windowSeconds(in: defaults) == nil)
        }
    }

    @Test(arguments: [0, 15, 30, 60, 120])
    func `stored values are read back`(minutes: Int) {
        withIsolatedDefaults { defaults in
            Keys.setWindowMinutes(minutes, in: defaults)
            #expect(Keys.windowMinutes(in: defaults) == minutes)
        }
    }

    @Test func `off asks for no window`() {
        withIsolatedDefaults { defaults in
            Keys.setWindowMinutes(0, in: defaults)
            #expect(Keys.windowSeconds(in: defaults) == nil)
        }
    }

    @Test(arguments: [-15, 5, 45, 240])
    func `invalid stored values fall back to the default`(minutes: Int) {
        withIsolatedDefaults { defaults in
            defaults.set(minutes, forKey: Keys.windowMinutesKey)
            #expect(Keys.windowMinutes(in: defaults) == 0)
        }
    }

    @Test func `a non-numeric stored value falls back to the default`() {
        withIsolatedDefaults { defaults in
            defaults.set("forever", forKey: Keys.windowMinutesKey)
            #expect(Keys.windowMinutes(in: defaults) == 0)
        }
    }

    @Test func `setting an invalid value keeps the stored one`() {
        withIsolatedDefaults { defaults in
            Keys.setWindowMinutes(60, in: defaults)
            Keys.setWindowMinutes(90, in: defaults)
            #expect(Keys.windowMinutes(in: defaults) == 60)
        }
    }
}
