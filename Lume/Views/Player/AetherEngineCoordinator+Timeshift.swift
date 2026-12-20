//
//  AetherEngineCoordinator+Timeshift.swift
//  Lume
//
//  Pause, rewind and fast-forward on live TV, from the engine's own live
//  recording. A load that asked for a window reports it through
//  `onLiveWindow`; seeks and skips stay inside it. Every fresh load (zap,
//  retune, fallback, quality or source switch) and teardown drops the window;
//  only the in-place live-source retry keeps it, since it never reloads.
//

#if !os(visionOS)

    import Foundation
    import LumeAetherBridge
    import OSLog
    import SwiftUI

    extension AetherEngineCoordinator {
        /// Always the state, so overlay leaves see a window as soon as the
        /// engine reports one.
        var timeshiftWindow: LiveTimeshiftState? {
            timeshiftState
        }

        /// Inside the live window when there is one.
        func skip(by seconds: Double) {
            guard let session else { return }
            let target = Self.skipTarget(from: session.currentTime, by: seconds, window: timeshiftState.window)
            noteWindowSeek()
            Task { await session.seek(to: target) }
        }

        func seek(to seconds: TimeInterval) {
            let session = session
            let target = Self.seekTarget(seconds, window: timeshiftState.window)
            noteWindowSeek()
            Task { await session?.seek(to: target) }
        }

        /// Back to the newest moment of the broadcast.
        func seekToLive() {
            let session = session
            noteWindowSeek()
            Task { await session?.seekToLiveEdge() }
        }

        func noteWindowSeek() {
            if timeshiftState.window != nil {
                isWindowSeekPending = true
                PlaybackQoE.shared.noteTimeshiftSeek()
            }
        }

        func liveResumeWasClamped(skippedSeconds: Double) {
            guard let minutes = LiveTimeshiftNotice.skippedMinutes(for: skippedSeconds) else { return }
            Logger.player.info("AetherEngine resumed past a pause that outlived the window (\(minutes) min skipped)")
            timeshiftState.post(.skipped(minutes: minutes))
        }

        func reloadReturnsToLive(_ next: PlayableMedia) -> Bool {
            Self.returnsToLive(window: timeshiftState.window, from: currentMedia, to: next)
        }

        var rebufferCountsAsStall: Bool {
            Self.countsAsStall(
                hasStartedPlayback: hasStartedPlayback,
                isPauseRequested: isPauseRequested,
                isWindowSeekPending: isWindowSeekPending
            )
        }

        /// A fresh load of the same channel (retune, quality or source switch)
        /// while the viewer was behind live lands at the live edge, which the
        /// viewer is told about. A zap to another channel drops the window
        /// silently.
        nonisolated static func returnsToLive(
            window: LiveTimeshiftWindow?,
            from previous: PlayableMedia?,
            to next: PlayableMedia
        ) -> Bool {
            guard let window, !window.isAtEdge, let previous, next.isLive else { return false }
            return previous.historyRef == next.historyRef
        }

        /// A refill the viewer caused, by pausing or by seeking inside the
        /// window, is not a stall.
        nonisolated static func countsAsStall(
            hasStartedPlayback: Bool,
            isPauseRequested: Bool,
            isWindowSeekPending: Bool
        ) -> Bool {
            hasStartedPlayback && !isPauseRequested && !isWindowSeekPending
        }

        /// The tvOS controls hide during a pause the viewer asked for on a
        /// live window, so the hidden-controls skip map is one press away.
        /// Any other pause keeps them up.
        nonisolated static func controlsAutoHide(
            isPlaying: Bool,
            isPauseRequested: Bool,
            isLive: Bool,
            hasTimeshiftWindow: Bool
        ) -> Bool {
            isPlaying || (isLive && hasTimeshiftWindow && isPauseRequested)
        }

        func liveWindowDidChange(_ window: LumeAetherLiveWindow?) {
            timeshiftState.update(Self.timeshiftWindow(
                from: window.flatMap(LiveTimeshiftWindow.init),
                isLive: currentMedia?.isLive == true,
                isEmbedded: isEmbedded,
                hasStartedPlayback: hasStartedPlayback
            ))
        }

        /// The window the overlay may offer: a full-screen live session that
        /// has started playing. Until then the engine can still report the
        /// window of the channel the viewer zapped away from.
        nonisolated static func timeshiftWindow(
            from window: LiveTimeshiftWindow?,
            isLive: Bool,
            isEmbedded: Bool,
            hasStartedPlayback: Bool
        ) -> LiveTimeshiftWindow? {
            guard isLive, !isEmbedded, hasStartedPlayback else { return nil }
            return window
        }

        /// Where a skip lands: inside the window when there is one, otherwise
        /// never before the start.
        nonisolated static func skipTarget(
            from time: Double,
            by seconds: Double,
            window: LiveTimeshiftWindow?
        ) -> Double {
            if let window {
                return window.clamp(seek: time + seconds)
            }
            return max(0, time + seconds)
        }

        nonisolated static func seekTarget(_ seconds: Double, window: LiveTimeshiftWindow?) -> Double {
            window?.clamp(seek: seconds) ?? seconds
        }

        func startTimeshiftDiskLease(for plan: AetherLoadPlan, on session: LumeAetherSession) {
            timeshiftDiskLease.start(for: plan, on: session) { [weak self] in
                self?.timeshiftState.window?.behindLive
            }
        }

        func timeshiftSceneDidChange(to phase: ScenePhase) {
            timeshiftScenePhase = phase
            updateTimeshiftSuspension()
            #if os(iOS)
                if phase == .active {
                    restoreVideoAfterForegroundIfNeeded()
                }
            #endif
        }

        /// Re-decided on every scene phase change and every PiP start or
        /// stop: automatic PiP can start after `.background` was reported.
        func updateTimeshiftSuspension() {
            timeshiftDiskLease.setSuspending(
                Self.timeshiftLeaseSuspends(phase: timeshiftScenePhase, pipActive: isPipActive)
            )
        }

        /// Whether the process is about to be suspended: the host's
        /// background-pause verdict, since only PiP keeps a backgrounded
        /// player running. A macOS app keeps running in the background.
        static func timeshiftLeaseSuspends(phase: ScenePhase, pipActive: Bool) -> Bool {
            #if os(macOS)
                false
            #else
                PlayerBackgrounding.shouldPause(for: phase, pipActive: pipActive)
            #endif
        }

        #if os(iOS)
            /// A windowed live session the engine kept through the background
            /// can still come back with its video released. The rebuild lands at
            /// the live edge with a new window, paused if the viewer had paused.
            /// Only iOS asks the engine to keep a paused windowed live pipeline
            /// through the background (`LumeAetherSession.setLoadedDVR`).
            private func restoreVideoAfterForegroundIfNeeded() {
                guard let session, session.needsForegroundVideoRestore, session.hasLiveDVRWindow else { return }
                let returnsToLive = Self.foregroundRestoreReturnsToLive(
                    isPauseRequested: isPauseRequested,
                    window: timeshiftState.window
                )
                let paused = isPauseRequested
                let generation = loadGeneration
                isWindowSeekPending = true
                Logger.player.info("AetherEngine rebuilding the live video released in the background")
                Task {
                    do {
                        let restored = try await session.restoreVideoAfterForeground(paused: paused)
                        guard generation == loadGeneration else { return }
                        if restored {
                            timeshiftDiskLease.sessionWasRebuilt()
                        } else {
                            Logger.player.warning("AetherEngine can't rebuild the live source in place → retune")
                            reload()
                        }
                        if returnsToLive {
                            timeshiftState.post(.returnedToLive)
                        }
                    } catch is CancellationError {
                        return
                    } catch {
                        guard generation == loadGeneration else { return }
                        isWindowSeekPending = false
                        engineFailed(error as? LumeAetherFailure)
                    }
                }
            }
        #endif

        /// The rebuild lands at the live edge. A viewer who had paused, or
        /// was watching behind live, is told.
        nonisolated static func foregroundRestoreReturnsToLive(
            isPauseRequested: Bool,
            window: LiveTimeshiftWindow?
        ) -> Bool {
            isPauseRequested || window?.isAtEdge == false
        }

        func wireTimeshift(on session: LumeAetherSession) {
            session.onLiveWindow = { [weak self] window in
                self?.liveWindowDidChange(window)
            }
            session.onLiveResumeClamped = { [weak self] skipped, _ in
                self?.liveResumeWasClamped(skippedSeconds: skipped)
            }
        }

        /// Free space on the volume that holds the engine's spool.
        @concurrent
        nonisolated static func temporaryVolumeAvailableCapacity() async -> Int64? {
            let directory = FileManager.default.temporaryDirectory
            #if os(tvOS)
                let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
                return values?.volumeAvailableCapacity.map(Int64.init)
            #else
                let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                return values?.volumeAvailableCapacityForImportantUsage
            #endif
        }

        /// The next renewal of the lease that holds the window to its disk
        /// budget. nil when the load kept no window, and when free space
        /// could not be sampled: the engine reads a missing sample as no
        /// space and drops the window at once, where an unrenewed lease
        /// keeps it until the lease runs out.
        nonisolated static func timeshiftDiskLease(
            windowSeconds: Double?,
            byteBudget: Int64?,
            availableCapacityBytes: Int64?,
            leaseSeconds: Double
        ) -> TimeshiftDiskLease? {
            guard let windowSeconds, windowSeconds > 0, let byteBudget, byteBudget > 0,
                  let availableCapacityBytes
            else { return nil }
            let free = max(0, availableCapacityBytes)
            return TimeshiftDiskLease(
                availableCapacityBytes: free,
                minimumFreeBytes: TimeshiftDiskLease.minimumFreeBytes,
                leaseSeconds: leaseSeconds
            )
        }
    }

    /// Renews the engine's disk lease on a live window for as long as one
    /// load runs. The load's byte budget caps the software route's ring,
    /// which takes no lease; the lease holds the native route to it.
    final class TimeshiftDiskLeaseRenewer {
        private struct Load {
            let windowSeconds: Double
            let byteBudget: Int64
            weak var session: LumeAetherSession?
            let behindLive: () -> Double?
        }

        private var renewal: Task<Void, Never>?
        private var load: Load?
        private var attempts = 0
        private var isHeld = false
        private var lastAvailableCapacityBytes: Int64?
        /// The app is on its way to being suspended; see
        /// `TimeshiftDiskLease.leaseDuration`.
        private var isSuspending = false

        func start(for plan: AetherLoadPlan, on session: LumeAetherSession, behindLive: @escaping () -> Double?) {
            cancel()
            guard plan.isLive, let windowSeconds = plan.dvrWindowSeconds, let byteBudget = plan.liveDVRByteBudget
            else { return }
            load = Load(windowSeconds: windowSeconds, byteBudget: byteBudget, session: session, behindLive: behindLive)
            run()
        }

        /// A suspended process cannot renew, and the engine checks the lease
        /// against an uptime clock that keeps counting meanwhile, the moment
        /// the process runs again. So the lease is stretched before the
        /// suspension, from the last free-space sample (there may be no time
        /// left for a fresh one), and shortened again right after it.
        func setSuspending(_ suspending: Bool) {
            guard suspending != isSuspending else { return }
            isSuspending = suspending
            guard load != nil else { return }
            if suspending, let lastAvailableCapacityBytes {
                renew(availableCapacityBytes: lastAvailableCapacityBytes)
            }
            run()
        }

        /// The session was rebuilt in place, so its new route has to take
        /// the lease again.
        func sessionWasRebuilt() {
            guard load != nil else { return }
            attempts = 0
            isHeld = false
            run()
        }

        func cancel() {
            renewal?.cancel()
            renewal = nil
            load = nil
            attempts = 0
            isHeld = false
            lastAvailableCapacityBytes = nil
        }

        private func run() {
            renewal?.cancel()
            renewal = Task { [weak self] in
                while !Task.isCancelled {
                    let free = await AetherEngineCoordinator.temporaryVolumeAvailableCapacity()
                    guard !Task.isCancelled, let delay = self?.renew(availableCapacityBytes: free) else { return }
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }

        /// Seconds until the next renewal; nil once the load's session is gone.
        @discardableResult
        private func renew(availableCapacityBytes free: Int64?) -> Double? {
            guard let load, let session = load.session else { return nil }
            if let free {
                lastAvailableCapacityBytes = free
            }
            let leaseSeconds = TimeshiftDiskLease.leaseDuration(
                isSuspending: isSuspending,
                windowSeconds: load.windowSeconds,
                behindLive: load.behindLive()
            )
            let result = AetherEngineCoordinator.timeshiftDiskLease(
                windowSeconds: load.windowSeconds,
                byteBudget: load.byteBudget,
                availableCapacityBytes: free,
                leaseSeconds: leaseSeconds
            ).map { lease in
                session.renewLiveDVRLimits(
                    availableCapacityBytes: lease.availableCapacityBytes,
                    minimumFreeBytes: lease.minimumFreeBytes,
                    leaseSeconds: lease.leaseSeconds
                )
            }
            isHeld = isHeld || result == .taken
            attempts += 1
            return TimeshiftDiskLease.nextRenewal(after: result, attempts: attempts, isHeld: isHeld)
        }
    }

    /// One renewal of the engine's disk lease for the live window.
    nonisolated struct TimeshiftDiskLease: Equatable {
        static let leaseSeconds: Double = 60
        static let minimumFreeBytes: Int64 = 256 << 20
        /// Two renewals may fail before the lease runs out.
        static let renewalInterval: Double = leaseSeconds / 3
        /// The engine takes no lease before its session is ready.
        static let readinessRetryInterval: Double = 1
        static let readinessRetryLimit = 30

        /// Seconds until the next renewal: soon while the session is not
        /// ready to take a lease (or no free-space sample was taken), then on
        /// the lease's cadence. A route that takes no lease is re-checked on
        /// that cadence, so a later switch to the native route is picked up.
        static func nextRenewal(after result: LumeAetherLeaseResult?, attempts: Int, isHeld: Bool) -> Double {
            switch result {
            case .taken, .routeDoesNotLease:
                renewalInterval
            case .notReady, nil:
                isHeld || attempts >= readinessRetryLimit ? renewalInterval : readinessRetryInterval
            }
        }

        /// How long a lease lasts. While the process runs, the short lease,
        /// so a lapse soon withdraws a window it can no longer keep to its
        /// budget. Just before a suspension (which writes nothing, so the
        /// spool cannot grow), long enough to outlast it while the paused
        /// position is still inside the window, plus one short lease for
        /// the renewal after the return to land.
        static func leaseDuration(isSuspending: Bool, windowSeconds: Double, behindLive: Double?) -> Double {
            guard isSuspending, windowSeconds.isFinite else { return leaseSeconds }
            let behind = behindLive.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 0
            return max(0, windowSeconds - behind) + leaseSeconds
        }

        let availableCapacityBytes: Int64
        let minimumFreeBytes: Int64
        let leaseSeconds: Double
    }

#endif
