//
//  PlayerAspectMenu.swift
//  Lume
//
//  The in-player Aspect Ratio menu shared by the KSPlayer, VLCKit, AVPlayer
//  and LumeEngine / AetherEngine overlays on iOS, macOS and visionOS. It
//  writes the player session's mode (`\.playerAspectMode`), never the stored
//  default.
//

import SwiftUI

struct PlayerAspectMenu: View {
    var onResetHideTimer: () -> Void

    @Environment(\.playerAspectMode) private var aspectMode
    @Environment(\.playerIsCompactFrame) private var isCompactFrame

    var body: some View {
        if !isCompactFrame {
            let current = aspectMode.wrappedValue
            let glyph = current.menuGlyph
            Menu {
                Group {
                    PlayerAspectModeItems(onResetHideTimer: onResetHideTimer)
                }
                .holdsPlayerControls()
            } label: {
                Image(systemName: glyph)
                    .symbolReplaceTransition(value: glyph)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("Aspect Ratio")
            .accessibilityValue(Text(current.playerMenuTitle))
            .help("Aspect Ratio")
        }
    }
}

/// One button per mode for an Aspect Ratio menu, writing the session's mode.
struct PlayerAspectModeItems: View {
    var onResetHideTimer: () -> Void

    @Environment(\.playerAspectMode) private var aspectMode

    var body: some View {
        let current = aspectMode.wrappedValue
        ForEach(PlayerAspectMode.allCases) { mode in
            Button {
                aspectMode.wrappedValue = mode
                onResetHideTimer()
            } label: {
                playerCheckmarkLabel(verbatim: String(localized: mode.playerMenuTitle), checked: mode == current)
            }
            .accessibilityAddTraits(mode == current ? .isSelected : [])
        }
    }
}

nonisolated extension PlayerAspectMode {
    /// The menu's symbol: outlined for fit, filled for any other mode.
    var menuGlyph: String {
        self == .fit ? "aspectratio" : "aspectratio.fill"
    }

    /// The mode's name in the player. Fit is "Original" here, while the
    /// Settings default calls it "Off".
    var playerMenuTitle: LocalizedStringResource {
        switch self {
        case .fit: "player.aspect.original"
        case .fill: "Fill"
        case .smartZoom: "Smart Zoom"
        case .zoom125: "125%"
        case .zoom150: "150%"
        case .stretch: "Stretch"
        case .ratio16x9: "16:9"
        case .ratio4x3: "4:3"
        }
    }
}
