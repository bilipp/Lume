#if !os(visionOS)
    @testable import Lume
    import LumeAetherBridge
    import Testing

    struct AetherEngineLiveRecoveryTests {
        private func isUnrequested(
            isLive: Bool = true,
            hasStartedPlayback: Bool = true,
            isPauseRequested: Bool = false,
            isPipActive: Bool = false,
            hasReportedFailure: Bool = false
        ) -> Bool {
            AetherEngineCoordinator.isUnrequestedLivePause(
                isLive: isLive,
                hasStartedPlayback: hasStartedPlayback,
                isPauseRequested: isPauseRequested,
                isPipActive: isPipActive,
                hasReportedFailure: hasReportedFailure
            )
        }

        @Test func `a live channel the engine paused on its own is a stall`() {
            #expect(isUnrequested())
        }

        @Test func `a pause the viewer asked for stays a pause`() {
            #expect(!isUnrequested(isPauseRequested: true))
        }

        @Test func `video on demand keeps the engine's pause`() {
            #expect(!isUnrequested(isLive: false))
        }

        @Test func `a pause before the first frame is part of the startup`() {
            #expect(!isUnrequested(hasStartedPlayback: false))
        }

        @Test func `picture in picture owns its own pause`() {
            #expect(!isUnrequested(isPipActive: true))
        }

        @Test func `a load already reported as failed is left to the reconnect path`() {
            #expect(!isUnrequested(hasReportedFailure: true))
        }

        @Test func `a requested pause on a live channel with a window is not a stall`() {
            #expect(!isUnrequested(isLive: true, hasStartedPlayback: true, isPauseRequested: true))
            #expect(!AetherEngineCoordinator.countsAsStall(
                hasStartedPlayback: true, isPauseRequested: true, isWindowSeekPending: false
            ))
        }

        @Test func `a refill after a seek inside the window is not a stall`() {
            #expect(!AetherEngineCoordinator.countsAsStall(
                hasStartedPlayback: true, isPauseRequested: false, isWindowSeekPending: true
            ))
            #expect(AetherEngineCoordinator.countsAsStall(
                hasStartedPlayback: true, isPauseRequested: false, isWindowSeekPending: false
            ))
            #expect(!AetherEngineCoordinator.countsAsStall(
                hasStartedPlayback: false, isPauseRequested: false, isWindowSeekPending: false
            ))
        }
    }

    struct AetherEngineLiveSourceRecoveryTests {
        private let start = ContinuousClock.Instant.now

        @Test func `retries back off and run out after three`() {
            var budget = LiveSourceRecoveryBudget()
            #expect(budget.admit(at: start) == .seconds(1))
            #expect(budget.admit(at: start + .seconds(10)) == .seconds(2))
            #expect(budget.admit(at: start + .seconds(20)) == .seconds(4))
            #expect(budget.admit(at: start + .seconds(30)) == nil)
            #expect(budget.attempts == 3)
        }

        @Test func `a source that stays up longer than the window starts afresh`() {
            var budget = LiveSourceRecoveryBudget()
            _ = budget.admit(at: start)
            _ = budget.admit(at: start + .seconds(10))
            _ = budget.admit(at: start + .seconds(20))
            #expect(budget.admit(at: start + .seconds(81)) == .seconds(1))
            #expect(budget.attempts == 1)
        }

        @Test func `a reset within the window of the last retry still counts`() {
            var budget = LiveSourceRecoveryBudget()
            _ = budget.admit(at: start)
            _ = budget.admit(at: start + .seconds(55))
            _ = budget.admit(at: start + .seconds(110))
            #expect(budget.admit(at: start + .seconds(165)) == nil)
        }

        @Test func `reset clears the budget`() {
            var budget = LiveSourceRecoveryBudget()
            for offset in 0 ..< 3 {
                _ = budget.admit(at: start + .seconds(offset))
            }
            budget.reset()
            #expect(budget == LiveSourceRecoveryBudget())
            #expect(budget.admit(at: start + .seconds(4)) == .seconds(1))
        }

        private func verdict(
            _ phase: LumeAetherPhase,
            moved: Double,
            isPauseRequested: Bool = false,
            hasWindow: Bool = false
        ) -> LiveSourceRecoveryVerdict {
            AetherEngineCoordinator.liveSourceRecoveryVerdict(
                phase: phase,
                isPauseRequested: isPauseRequested,
                hasWindow: hasWindow,
                positionAtRetry: 100,
                positionNow: 100 + moved
            )
        }

        @Test func `recovery needs a moving picture, not just the playing phase`() {
            #expect(verdict(.playing, moved: 15) == .recovered)
            #expect(verdict(.playing, moved: 0.5) == .frozen)
            #expect(verdict(.paused, moved: 15) == .frozen)
        }

        @Test func `a source still down is frozen, one that came back is refilling`() {
            #expect(verdict(.stalled(reconnecting: true), moved: 0) == .frozen)
            #expect(verdict(.stalled(reconnecting: false), moved: 0) == .frozen)
            #expect(verdict(.rebuffering, moved: 0) == .refilling)
            #expect(verdict(.loading, moved: 0) == .refilling)
        }

        @Test func `a session the viewer paused is never judged frozen`() {
            #expect(verdict(.paused, moved: 0, isPauseRequested: true) == .pausedByViewer)
            #expect(verdict(.stalled(reconnecting: true), moved: 0, isPauseRequested: true) == .pausedByViewer)
        }

        @Test func `a rewind inside the window counts as a moving picture`() {
            #expect(verdict(.playing, moved: -60, hasWindow: true) == .recovered)
            #expect(verdict(.playing, moved: -0.5, hasWindow: true) == .frozen)
        }

        @Test func `without a window only forward movement counts`() {
            #expect(verdict(.playing, moved: -60) == .frozen)
            #expect(verdict(.playing, moved: 15) == .recovered)
        }
    }
#endif
