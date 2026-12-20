internal import AetherEngine
import Foundation

/// What became of one renewal of the live rewind window's disk lease.
@frozen public nonisolated enum LumeAetherLeaseResult: Sendable, Equatable {
    /// A ready native loopback session took the lease.
    case taken
    /// The session is not ready yet, or has no video route so far.
    case notReady
    /// The active route takes no lease: the software route, the remote HLS
    /// bypass, audio only, or a load that kept no window.
    case routeDoesNotLease
}

extension LumeAetherSession {
    /// Records the window a load asked for (nil: none, or no load).
    func setLoadedDVR(for request: LumeAetherLoadRequest?) {
        loadedDVR = if let request, request.isLive, let window = request.dvrWindowSeconds,
                       let budget = request.liveDVRByteBudget
        {
            (window, budget)
        } else {
            nil
        }
        #if os(iOS)
            // A viewer who pauses live TV and leaves the app comes back to the
            // rewind history; the engine otherwise releases a paused pipeline
            // in the background, and its DVR with it.
            engine.retainsVideoPipelineWhenBackgrounded = loadedDVR != nil
        #endif
    }
}

public extension LumeAetherSession {
    /// The current load asked for a live rewind window.
    var hasLiveDVRWindow: Bool {
        loadedDVR != nil
    }

    /// The engine released this session's video while the app was in the
    /// background, so it shows nothing until `restoreVideoAfterForeground`
    /// rebuilds it. Read once the app is active again.
    var needsForegroundVideoRestore: Bool {
        engine.needsForegroundVideoRestore
    }

    /// Rebuilds a session the engine released in the background, paused or
    /// playing as `paused` says. A live session comes back at the live edge
    /// with a new, empty rewind window: the engine keeps neither the old
    /// window nor the position behind live. Returns false when the session
    /// cannot be rebuilt in place (a forward-only live source), which the
    /// host answers with a fresh load. Throws `CancellationError` when a
    /// newer load or a `stop()` superseded the rebuild, else a
    /// `LumeAetherFailure`.
    func restoreVideoAfterForeground(paused: Bool) async throws -> Bool {
        guard engine.needsForegroundVideoRestore else { return true }
        do {
            try await engine.reloadAtCurrentPosition { $0.autoplay = !paused }
            return true
        } catch AetherEngineError.sessionNotReloadable {
            return false
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw failure(for: error)
        }
    }

    /// Holds the native route's live rewind window to the load's
    /// `liveDVRByteBudget` and `minimumFreeBytes` of free space, measured
    /// against `availableCapacityBytes` (the temporary volume, sampled just
    /// now), for `leaseSeconds`. Once a lease lapses unrenewed the engine
    /// withdraws the rewind history and frees its disk; the host renews
    /// before that and owns the schedule.
    ///
    /// The software route takes no lease: Lume never asks for the engine's
    /// strict software retention, so its ring is capped only by
    /// `liveDVRByteBudget` from the load, which the engine clamps to a
    /// quarter of the free space.
    @discardableResult
    func renewLiveDVRLimits(
        availableCapacityBytes: Int64?,
        minimumFreeBytes: Int64,
        leaseSeconds: Double
    ) -> LumeAetherLeaseResult {
        guard let loadedDVR, leaseSeconds.isFinite, leaseSeconds > 0 else { return .routeDoesNotLease }
        switch engine.videoRoute {
        case .loopback:
            let limits = LiveDVRLimits(
                windowSeconds: loadedDVR.windowSeconds,
                maximumBytes: loadedDVR.byteBudget,
                minimumFreeBytes: minimumFreeBytes,
                capacityValidUntil: ProcessInfo.processInfo.systemUptime + leaseSeconds
            )
            return engine.setNativeLiveDVRLimits(limits, availableCapacityBytes: availableCapacityBytes)
                ? .taken : .notReady
        case .none:
            return .notReady
        case .software, .remoteBypass, .audio:
            return .routeDoesNotLease
        }
    }
}
