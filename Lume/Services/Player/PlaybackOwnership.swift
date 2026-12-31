import Foundation

/// Who plays the one stream the app may hold: many providers allow a single
/// connection, so the phone player and the CarPlay player never play at once
/// and the last one to start wins. Each event returns what the other side
/// has to do; the caller carries it out and reports back when it is done.
nonisolated struct PlaybackOwnership: Equatable {
    enum Owner: Equatable {
        case none
        case phone
        case car
    }

    enum Request: Equatable {
        /// Dismiss the phone player; its teardown persists the progress.
        case closePhonePlayer
        /// End the Chromecast session, the receiver's playback included.
        case endCast
        /// Stop car playback. The stop persists the progress and releases
        /// the audio session.
        case stopCar
    }

    private(set) var owner = Owner.none
    private(set) var isPhonePlayerOpen = false
    private(set) var isCarPlaying = false

    /// The car is about to play a stream.
    mutating func carWillPlay(castActive: Bool) -> [Request] {
        var requests: [Request] = []
        if isPhonePlayerOpen { requests.append(.closePhonePlayer) }
        if castActive { requests.append(.endCast) }
        isCarPlaying = true
        owner = .car
        return requests
    }

    /// A phone player opened: any full-screen player entry point, or Multi-View.
    mutating func phonePlayerOpened() -> [Request] {
        let requests: [Request] = isCarPlaying ? [.stopCar] : []
        isPhonePlayerOpen = true
        owner = .phone
        return requests
    }

    mutating func phonePlayerClosed() {
        isPhonePlayerOpen = false
        if owner == .phone { owner = .none }
    }

    mutating func carStopped() {
        isCarPlaying = false
        if owner == .car { owner = .none }
    }

    /// CarPlay disconnected: car playback stops. The phone player is left
    /// alone.
    mutating func carDisconnected() -> [Request] {
        guard isCarPlaying else { return [] }
        carStopped()
        return [.stopCar]
    }

    // MARK: Shared system state

    /// Whether a release by `releaser` may give up a resource `holder` took
    /// (the audio session, Now Playing). A side that never took it, because
    /// it adopted a running one, releases only when nobody holds it.
    static func releases<Key: Equatable>(heldBy holder: Key?, releaser: Key) -> Bool {
        holder == nil || holder == releaser
    }

    /// What a Now Playing teardown names: the exact session (its clock), or
    /// whatever session one side published.
    enum NowPlayingEnd: Equatable {
        case session(ObjectIdentifier)
        case anySession(publishedBy: Owner)
    }

    /// Whether `end` clears the published Now Playing session, so the side
    /// tearing down never clears the session the other side has taken over.
    static func endsNowPlaying(
        _ end: NowPlayingEnd,
        publishedBy publisher: Owner,
        clock: ObjectIdentifier?
    ) -> Bool {
        guard let clock else { return false }
        switch end {
        case let .session(ending): return ending == clock
        case let .anySession(owner): return owner == publisher
        }
    }
}
