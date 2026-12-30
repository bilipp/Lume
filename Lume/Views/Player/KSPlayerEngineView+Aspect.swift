//
//  KSPlayerEngineView+Aspect.swift
//  Lume
//
//  Applies the session's aspect mode to the KSPlayer surface. Presentation
//  only: never through `prepareToPlay()` or a reload.
//

import KSPlayer
import SwiftUI

@available(iOS 16.0, macOS 13.0, tvOS 16.0, *)
extension KSPlayerEngineView {
    var effectiveAspectMode: PlayerAspectMode {
        #if os(iOS)
            aspectMode.wrappedValue.forcingFit(isPipActive || isSystemPipActive)
        #else
            aspectMode.wrappedValue.forcingFit(isPipActive)
        #endif
    }

    /// `KSPlayerLayer` resets the player to aspect-fit whenever it builds or
    /// swaps a player, and every such change reports a state, so the state
    /// callbacks call this as well as a mode change.
    func applyAspectMode(_ mode: PlayerAspectMode) {
        guard let player = coordinator.playerLayer?.player else { return }
        let contentMode = mode.contentMode
        if player.contentMode != contentMode {
            player.contentMode = contentMode
        }
    }
}
