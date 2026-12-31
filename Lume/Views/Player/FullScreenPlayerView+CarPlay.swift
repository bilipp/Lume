//
//  FullScreenPlayerView+CarPlay.swift
//  Lume
//
//  The player's half of `PlaybackOwnership`: many providers allow a single
//  connection, so opening this player stops CarPlay playback, and CarPlay
//  starting a stream closes this player. Kept out of the main file, which is
//  at its length cap.
//

import SwiftUI

extension FullScreenPlayerView {
    /// CarPlay took the stream over. The player closes with its progress
    /// written, its Picture in Picture with it. A cast it shows keeps its
    /// surface until the receiver ends, but no longer acts on that end, which
    /// would bring the stream back to a local engine.
    func closeForCarPlay() {
        castSession.onEnd = nil
        persistProgressDetached(force: true)
        closePlayer()
    }
}

/// Registers the player with `PlaybackOwnershipCoordinator` for as long as
/// it is open. A modifier so its token lives in view state the player's own
/// file doesn't have to carry.
struct PlayerCarPlayHandoff: ViewModifier {
    let host: FullScreenPlayerView

    @State private var ownerID = "phone-player-\(UUID().uuidString)"

    func body(content: Content) -> some View {
        content
            .onAppear {
                PlaybackOwnershipCoordinator.shared.phonePlayerOpened(id: ownerID) { host.closeForCarPlay() }
            }
            .onDisappear {
                PlaybackOwnershipCoordinator.shared.phonePlayerClosed(id: ownerID)
            }
    }
}
