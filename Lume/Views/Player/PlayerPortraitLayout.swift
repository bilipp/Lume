import CoreGraphics

/// What the portrait player shows in the pane below the video.
nonisolated enum PlayerCompanionContent: Hashable {
    case none
    case guide
    case episodes
    case details
}

/// Decides whether the player splits into video on top and a companion pane
/// below it, and what that pane holds.
nonisolated enum PlayerPortraitLayout {
    /// The widest the details and episodes panes run their text and rows in a
    /// regular-width window.
    static let readableWidth: CGFloat = 680

    /// - Parameters:
    ///   - fillsScreen: whether the player's window covers the whole screen.
    ///     Only consulted on iPad, where Split View, Slide Over and Stage
    ///     Manager windows keep the classic layout.
    ///   - isExpanded: the viewer expanded the video to the full window for
    ///     this session.
    static func resolve( // swiftlint:disable:this function_parameter_count
        size: CGSize,
        fillsScreen: Bool,
        isPad: Bool,
        isEnabled: Bool,
        contentRef: PlayableMedia.ContentRef?,
        isDismissing: Bool,
        isExpanded: Bool
    ) -> PlayerCompanionContent {
        guard isEnabled, !isDismissing, !isExpanded,
              size.height > size.width
        else { return .none }
        if isPad, !fillsScreen { return .none }
        switch contentRef {
        case .live: return .guide
        case .episode: return .episodes
        case .movie, .recording: return .details
        case nil: return .none
        }
    }
}
