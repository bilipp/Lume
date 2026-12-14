#if !os(visionOS)
    import Foundation
    @testable import Lume
    import LumeAetherBridge
    import SwiftUI
    import Testing

    struct AetherEngineTimeshiftTests {
        /// 30 minutes kept, 4 minutes behind live.
        private static let window = LiveTimeshiftWindow(
            range: 1000 ... 2800,
            liveEdge: 2800,
            behindLive: 240,
            isAtEdge: false
        )

        private static func offered(
            _ window: LiveTimeshiftWindow?,
            isLive: Bool = true,
            isEmbedded: Bool = false,
            hasStartedPlayback: Bool = true
        ) -> LiveTimeshiftWindow? {
            AetherEngineCoordinator.timeshiftWindow(
                from: window,
                isLive: isLive,
                isEmbedded: isEmbedded,
                hasStartedPlayback: hasStartedPlayback
            )
        }

        @Test func `a full-screen live session takes the engine's window`() {
            #expect(Self.offered(Self.window) == Self.window)
        }

        @Test func `embedded and on-demand sessions offer no window`() {
            #expect(Self.offered(Self.window, isEmbedded: true) == nil)
            #expect(Self.offered(Self.window, isLive: false) == nil)
            #expect(Self.offered(nil) == nil)
        }

        @Test func `no window is offered before the new load starts playing`() {
            #expect(Self.offered(Self.window, hasStartedPlayback: false) == nil)
        }

        @Test func `controls hide during a requested pause on a live window only`() {
            func hides(playing: Bool = false, requested: Bool = true, live: Bool = true, window: Bool = true) -> Bool {
                AetherEngineCoordinator.controlsAutoHide(
                    isPlaying: playing, isPauseRequested: requested, isLive: live, hasTimeshiftWindow: window
                )
            }
            #expect(hides())
            #expect(hides(playing: true, requested: false, live: false, window: false))
            #expect(!hides(live: false))
            #expect(!hides(window: false))
            #expect(!hides(requested: false))
        }

        @Test func `skips stay inside the window`() {
            #expect(AetherEngineCoordinator.skipTarget(from: 2560, by: -10, window: Self.window) == 2550)
            #expect(AetherEngineCoordinator.skipTarget(from: 1005, by: -30, window: Self.window) == 1000)
            #expect(AetherEngineCoordinator.skipTarget(from: 2790, by: 30, window: Self.window) == 2800)
        }

        @Test func `without a window a skip only stops at the start`() {
            #expect(AetherEngineCoordinator.skipTarget(from: 5, by: -10, window: nil) == 0)
            #expect(AetherEngineCoordinator.skipTarget(from: 60, by: 30, window: nil) == 90)
        }

        @Test func `seeks are clamped to the window only when there is one`() {
            #expect(AetherEngineCoordinator.seekTarget(500, window: Self.window) == 1000)
            #expect(AetherEngineCoordinator.seekTarget(3000, window: Self.window) == 2800)
            #expect(AetherEngineCoordinator.seekTarget(1500, window: Self.window) == 1500)
            #expect(AetherEngineCoordinator.seekTarget(3000, window: nil) == 3000)
        }

        private static func channel(_ id: String, url: String) -> PlayableMedia {
            PlayableMedia(
                id: id,
                url: URL(string: url)!,
                title: "Example Channel",
                subtitle: nil,
                posterURL: nil,
                kind: .live,
                startTime: 0,
                contentRef: .live(id)
            )
        }

        @Test func `a reload of the same channel behind live returns to live`() {
            let channel = Self.channel("ch-1", url: "https://example.com/live/1.m3u8")
            #expect(AetherEngineCoordinator.returnsToLive(window: Self.window, from: channel, to: channel))
            let otherSource = Self.channel("ch-1", url: "https://example.com/live/1-backup.m3u8")
            #expect(AetherEngineCoordinator.returnsToLive(window: Self.window, from: channel, to: otherSource))
        }

        @Test func `a quality variant of the channel returns to live`() {
            let channel = Self.channel("ch-1", url: "https://example.com/live/1.m3u8")
            let variant = Self.channel("ch-1-hd", url: "https://example.com/live/1-hd.m3u8").asQualityVariant(anchoredAt: "ch-1")
            #expect(AetherEngineCoordinator.returnsToLive(window: Self.window, from: channel, to: variant))
        }

        @Test func `a zap, the live edge or no window says nothing`() {
            let channel = Self.channel("ch-1", url: "https://example.com/live/1.m3u8")
            let other = Self.channel("ch-2", url: "https://example.com/live/2.m3u8")
            let atEdge = LiveTimeshiftWindow(range: 1000 ... 2800, liveEdge: 2800, behindLive: 0, isAtEdge: true)
            #expect(!AetherEngineCoordinator.returnsToLive(window: Self.window, from: channel, to: other))
            #expect(!AetherEngineCoordinator.returnsToLive(window: atEdge, from: channel, to: channel))
            #expect(!AetherEngineCoordinator.returnsToLive(window: nil, from: channel, to: channel))
            #expect(!AetherEngineCoordinator.returnsToLive(window: Self.window, from: nil, to: channel))
        }

        @Test func `the disk lease carries the free space and the free-space floor`() throws {
            let gib: Int64 = 1 << 30
            let lease = try #require(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 1800,
                byteBudget: gib,
                availableCapacityBytes: 20 * gib,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ))
            #expect(lease.availableCapacityBytes == 20 * gib)
            #expect(lease.minimumFreeBytes == TimeshiftDiskLease.minimumFreeBytes)

            let tight = try #require(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 1800,
                byteBudget: gib,
                availableCapacityBytes: TimeshiftDiskLease.minimumFreeBytes + 100,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ))
            #expect(tight.availableCapacityBytes == TimeshiftDiskLease.minimumFreeBytes + 100)

            let full = try #require(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 1800,
                byteBudget: gib,
                availableCapacityBytes: 10,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ))
            #expect(full.availableCapacityBytes == 10)
        }

        @Test func `the lease is renewed well before it runs out`() throws {
            let lease = try #require(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 900,
                byteBudget: 2 << 30,
                availableCapacityBytes: 8 << 30,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ))
            #expect(lease.leaseSeconds == TimeshiftDiskLease.leaseSeconds)
            #expect(TimeshiftDiskLease.renewalInterval > 0)
            #expect(TimeshiftDiskLease.renewalInterval * 2 < lease.leaseSeconds)
        }

        @Test func `renewal retries soon until the session takes the lease`() {
            let soon = TimeshiftDiskLease.readinessRetryInterval
            let cadence = TimeshiftDiskLease.renewalInterval
            #expect(soon < cadence)
            #expect(TimeshiftDiskLease.nextRenewal(after: .notReady, attempts: 1, isHeld: false) == soon)
            #expect(TimeshiftDiskLease.nextRenewal(after: nil, attempts: 1, isHeld: false) == soon)
            #expect(TimeshiftDiskLease.nextRenewal(after: .taken, attempts: 1, isHeld: true) == cadence)
            #expect(TimeshiftDiskLease.nextRenewal(after: .notReady, attempts: 2, isHeld: true) == cadence)
            #expect(TimeshiftDiskLease.nextRenewal(
                after: .notReady,
                attempts: TimeshiftDiskLease.readinessRetryLimit,
                isHeld: false
            ) == cadence)
        }

        @Test func `a route that takes no lease is re-checked on the lease cadence, not retried`() {
            let cadence = TimeshiftDiskLease.renewalInterval
            #expect(TimeshiftDiskLease.nextRenewal(after: .routeDoesNotLease, attempts: 1, isHeld: false) == cadence)
            #expect(TimeshiftDiskLease.nextRenewal(after: .routeDoesNotLease, attempts: 1, isHeld: true) == cadence)
            #expect(TimeshiftDiskLease.nextRenewal(
                after: .routeDoesNotLease,
                attempts: TimeshiftDiskLease.readinessRetryLimit + 5,
                isHeld: false
            ) == cadence)
        }

        @Test func `the lease stays short while the process keeps running`() {
            let short = TimeshiftDiskLease.leaseSeconds
            #expect(TimeshiftDiskLease.leaseDuration(isSuspending: false, windowSeconds: 1800, behindLive: 240) == short)
            #expect(TimeshiftDiskLease.leaseDuration(isSuspending: false, windowSeconds: 7200, behindLive: nil) == short)
        }

        @Test func `a lease taken before a suspension outlasts the rest of the window`() {
            let short = TimeshiftDiskLease.leaseSeconds
            #expect(TimeshiftDiskLease.leaseDuration(
                isSuspending: true, windowSeconds: 1800, behindLive: 240
            ) == 1560 + short)
            #expect(TimeshiftDiskLease.leaseDuration(
                isSuspending: true, windowSeconds: 1800, behindLive: nil
            ) == 1800 + short)
            #expect(TimeshiftDiskLease.leaseDuration(
                isSuspending: true, windowSeconds: 1800, behindLive: .nan
            ) == 1800 + short)
        }

        @Test func `a pause already at the end of the window keeps the short lease across a suspension`() {
            let short = TimeshiftDiskLease.leaseSeconds
            #expect(TimeshiftDiskLease.leaseDuration(isSuspending: true, windowSeconds: 900, behindLive: 900) == short)
            #expect(TimeshiftDiskLease.leaseDuration(isSuspending: true, windowSeconds: 900, behindLive: 2000) == short)
            #expect(TimeshiftDiskLease.leaseDuration(isSuspending: true, windowSeconds: .infinity, behindLive: 0) == short)
        }

        @Test func `the suspension lease reaches the engine`() throws {
            let seconds = TimeshiftDiskLease.leaseDuration(isSuspending: true, windowSeconds: 3600, behindLive: 60)
            let lease = try #require(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 3600,
                byteBudget: 2 << 30,
                availableCapacityBytes: 8 << 30,
                leaseSeconds: seconds
            ))
            #expect(lease.leaseSeconds == seconds)
        }

        @Test func `a rebuild after the background tells a paused or behind-live viewer`() {
            let atEdge = LiveTimeshiftWindow(range: 1000 ... 2800, liveEdge: 2800, behindLive: 0, isAtEdge: true)
            #expect(AetherEngineCoordinator.foregroundRestoreReturnsToLive(isPauseRequested: true, window: nil))
            #expect(AetherEngineCoordinator.foregroundRestoreReturnsToLive(isPauseRequested: false, window: Self.window))
            #expect(!AetherEngineCoordinator.foregroundRestoreReturnsToLive(isPauseRequested: false, window: atEdge))
            #expect(!AetherEngineCoordinator.foregroundRestoreReturnsToLive(isPauseRequested: false, window: nil))
        }

        @MainActor
        @Test func `an active PiP keeps the short lease in every scene phase`() {
            for phase in [ScenePhase.active, .inactive, .background] {
                #expect(!AetherEngineCoordinator.timeshiftLeaseSuspends(phase: phase, pipActive: true))
            }
        }

        @MainActor
        @Test func `the foreground never takes the suspension lease`() {
            #expect(!AetherEngineCoordinator.timeshiftLeaseSuspends(phase: .active, pipActive: false))
        }

        @MainActor
        @Test func `the background without PiP takes the suspension lease where the app is suspended`() {
            let suspends = AetherEngineCoordinator.timeshiftLeaseSuspends(phase: .background, pipActive: false)
            #if os(macOS)
                #expect(!suspends)
            #else
                #expect(suspends)
            #endif
        }

        @MainActor
        @Test func `on iOS an inactive scene is not a suspension`() {
            #if os(iOS)
                #expect(!AetherEngineCoordinator.timeshiftLeaseSuspends(phase: .inactive, pipActive: false))
            #endif
        }

        @Test func `the spool volume reports its free space`() async throws {
            let free = try #require(await AetherEngineCoordinator.temporaryVolumeAvailableCapacity())
            #expect(free > 0)
        }

        @Test func `no window, no budget or no free-space sample renews nothing`() {
            #expect(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: nil, byteBudget: 1 << 30, availableCapacityBytes: 8 << 30,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ) == nil)
            #expect(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 1800, byteBudget: nil, availableCapacityBytes: 8 << 30,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ) == nil)
            #expect(AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: 1800, byteBudget: 1 << 30, availableCapacityBytes: nil,
                leaseSeconds: TimeshiftDiskLease.leaseSeconds
            ) == nil)
        }

        @Test func `a clamped resume reports whole minutes, at least one`() {
            #expect(LiveTimeshiftNotice.skippedMinutes(for: 0.2) == nil)
            #expect(LiveTimeshiftNotice.skippedMinutes(for: .nan) == nil)
            #expect(LiveTimeshiftNotice.skippedMinutes(for: 20) == 1)
            #expect(LiveTimeshiftNotice.skippedMinutes(for: 150) == 3)
            #expect(LiveTimeshiftNotice.skippedMinutes(for: 600) == 10)
        }

        @MainActor
        @Test func `a notice replaces the last one and clears`() {
            let state = LiveTimeshiftState()
            state.post(.returnedToLive)
            let first = state.notice
            state.post(.skipped(minutes: 3))
            #expect(state.notice?.kind == .skipped(minutes: 3))
            #expect(state.notice?.id != first?.id)
            state.post(nil)
            #expect(state.notice == nil)
        }

        @MainActor
        @Test func `the state publishes changes and resets to no window`() {
            let state = LiveTimeshiftState()
            #expect(state.window == nil)
            #expect(!state.hasWindow)
            state.update(Self.window)
            #expect(state.window == Self.window)
            #expect(state.hasWindow)
            state.update(nil)
            #expect(state.window == nil)
            #expect(!state.hasWindow)
        }
    }
#endif
