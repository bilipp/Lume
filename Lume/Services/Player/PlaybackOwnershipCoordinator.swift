import Foundation

/// Carries out `PlaybackOwnership` for the app: the phone players (the
/// full-screen player, Multi-View) and the CarPlay player register here, and
/// whichever starts last closes or stops the other.
@MainActor
final class PlaybackOwnershipCoordinator {
    static let shared = PlaybackOwnershipCoordinator()

    private var state = PlaybackOwnership()
    /// One close per open phone player: iPadOS and macOS can show several.
    private var phonePlayers: [String: () -> Void] = [:]
    private var stopCar: (() -> Void)?
    private let isCastActive: @MainActor () -> Bool
    private let endCast: @MainActor () -> Void

    /// Without arguments, the cast is `CastService`'s Chromecast session.
    init(isCastActive: (@MainActor () -> Bool)? = nil, endCast: (@MainActor () -> Void)? = nil) {
        // Resolved here, not as default arguments, which Swift evaluates
        // outside the main actor.
        self.isCastActive = isCastActive ?? { CastService.shared.isChromecastActive }
        self.endCast = endCast ?? { CastService.shared.endSession(stopReceiver: true) }
    }

    var owner: PlaybackOwnership.Owner {
        state.owner
    }

    // MARK: Phone

    /// A phone player opened. `close` dismisses it; its teardown writes the
    /// progress and stops its Picture in Picture.
    func phonePlayerOpened(id: String, close: @escaping () -> Void) {
        phonePlayers[id] = close
        perform(state.phonePlayerOpened())
    }

    func phonePlayerClosed(id: String) {
        guard phonePlayers.removeValue(forKey: id) != nil, phonePlayers.isEmpty else { return }
        state.phonePlayerClosed()
    }

    // MARK: Car

    /// The car player's stop, which writes the progress and releases the
    /// audio session. Nil once CarPlay is gone.
    func setCarStop(_ stop: (() -> Void)?) {
        stopCar = stop
    }

    /// The car is about to play. Picture in Picture lives inside the open
    /// phone player, so closing that player ends it too.
    func carWillPlay() {
        perform(state.carWillPlay(castActive: isCastActive()))
    }

    func carStopped() {
        state.carStopped()
    }

    func carDisconnected() {
        perform(state.carDisconnected())
    }

    // MARK: Requests

    private func perform(_ requests: [PlaybackOwnership.Request]) {
        for request in requests {
            switch request {
            case .closePhonePlayer:
                for close in phonePlayers.values {
                    close()
                }
            case .endCast:
                endCast()
            case .stopCar:
                stopCar?()
            }
        }
    }
}
