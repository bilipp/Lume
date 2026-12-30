//
//  TVPlayerControlsOverlay+AspectRatio.swift
//  Lume
//
//  The tvOS player's Aspect Ratio menu, in the trailing row between Subtitles
//  and Sources. It writes the player session's mode (`\.playerAspectMode`),
//  never the stored default.
//

#if os(tvOS)

    import SwiftUI

    extension TVPlayerControlsOverlay {
        var aspectRatioMenu: some View {
            TVPlayerAspectRatioMenu(focus: $focus, onResetHideTimer: onResetHideTimer)
        }
    }

    private struct TVPlayerAspectRatioMenu: View {
        var focus: FocusState<TVPlayerFocus?>.Binding
        var onResetHideTimer: () -> Void

        @Environment(\.playerAspectMode) private var aspectMode

        var body: some View {
            let current = aspectMode.wrappedValue
            Menu {
                PlayerAspectModeItems(onResetHideTimer: onResetHideTimer)
            } label: {
                Image(systemName: current.menuGlyph)
            }
            .menuIndicator(.hidden)
            .buttonStyle(TVPlayerCircleButtonStyle())
            .focused(focus, equals: .aspectRatio)
            .accessibilityLabel("Aspect Ratio")
            .accessibilityValue(Text(current.playerMenuTitle))
        }
    }

#endif
