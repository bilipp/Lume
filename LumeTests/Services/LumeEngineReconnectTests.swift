import Foundation
@testable import Lume
import Testing

// `LumeEngineFailure.init(_:)` itself isn't covered here: the test bundle
// doesn't link LumeEngine, so it can't build an `EngineError`.

/// The cases check which racer won, not how long the wait took: both racers
/// run on the main actor, which the parallel suite can keep busy for seconds,
/// so wall-clock alone can't tell a quick shutdown from an expired grace.
@MainActor
struct LumeEngineShutdownWaitTests {
    @Test func `opens right after a shutdown that finishes quickly`() async {
        let shutdown = Task<Void, Never> {}
        let timedOut = await LumeEngineCoordinator.waitForShutdown(shutdown)
        #expect(!timedOut)
    }

    @Test func `stops waiting for a shutdown that hangs once the grace period passes`() async {
        let hang = Duration.seconds(60)
        let shutdown = Task<Void, Never> { try? await Task.sleep(for: hang) }
        let start = ContinuousClock.now
        let timedOut = await LumeEngineCoordinator.waitForShutdown(shutdown)
        let waited = ContinuousClock.now - start
        shutdown.cancel()
        #expect(timedOut)
        #expect(waited >= LumeEngineCoordinator.shutdownGrace)
        #expect(waited < hang / 2)
    }

    @Test func `nothing to wait for without a previous session`() async {
        let timedOut = await LumeEngineCoordinator.waitForShutdown(nil)
        #expect(!timedOut)
    }
}

@MainActor
struct PlaybackRetryPaceTests {
    @Test func `an overloaded source waits longer before every attempt`() {
        let normal = PlaybackRetryController.Pace.normal.schedule
        let overloaded = PlaybackRetryController.Pace.overloaded.schedule
        #expect(zip(normal, overloaded).allSatisfy { $0 < $1 })
    }

    @Test func `both paces spend the same attempt budget`() {
        #expect(PlaybackRetryController.Pace.overloaded.schedule.count == PlaybackRetryController.Pace.normal.schedule.count)
    }
}
