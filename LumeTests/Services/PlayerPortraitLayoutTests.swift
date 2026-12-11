import CoreGraphics
@testable import Lume
import Testing

nonisolated struct PlayerPortraitLayoutTests {
    private static let phonePortrait = CGSize(width: 402, height: 874)
    private static let phoneLandscape = CGSize(width: 874, height: 402)
    private static let padPortrait = CGSize(width: 834, height: 1194)
    private static let padSplitViewPortrait = CGSize(width: 320, height: 1194)

    private static func resolve(
        size: CGSize = phonePortrait,
        fillsScreen: Bool = true,
        isPad: Bool = false,
        isEnabled: Bool = true,
        contentRef: PlayableMedia.ContentRef? = .live("channel-1"),
        isDismissing: Bool = false,
        isExpanded: Bool = false
    ) -> PlayerCompanionContent {
        PlayerPortraitLayout.resolve(
            size: size,
            fillsScreen: fillsScreen,
            isPad: isPad,
            isEnabled: isEnabled,
            contentRef: contentRef,
            isDismissing: isDismissing,
            isExpanded: isExpanded
        )
    }

    nonisolated struct ShapeCase: CustomTestStringConvertible {
        let name: String
        let size: CGSize
        let fillsScreen: Bool
        let isPad: Bool
        let expected: PlayerCompanionContent

        var testDescription: String {
            name
        }
    }

    @Test(arguments: [
        ShapeCase(name: "iPhone portrait", size: phonePortrait, fillsScreen: true, isPad: false, expected: .guide),
        ShapeCase(name: "iPhone landscape", size: phoneLandscape, fillsScreen: true, isPad: false, expected: .none),
        ShapeCase(
            name: "iPhone ignores fillsScreen",
            size: phonePortrait,
            fillsScreen: false,
            isPad: false,
            expected: .guide
        ),
        ShapeCase(name: "iPad full-screen portrait", size: padPortrait, fillsScreen: true, isPad: true, expected: .guide),
        ShapeCase(
            name: "iPad full-screen landscape",
            size: CGSize(width: padPortrait.height, height: padPortrait.width),
            fillsScreen: true,
            isPad: true,
            expected: .none
        ),
        ShapeCase(
            name: "iPad portrait-shaped Split View window",
            size: padSplitViewPortrait,
            fillsScreen: false,
            isPad: true,
            expected: .none
        ),
        ShapeCase(name: "square", size: CGSize(width: 500, height: 500), fillsScreen: true, isPad: false, expected: .none)
    ])
    func `window shape decides the split`(shape: ShapeCase) {
        #expect(Self.resolve(size: shape.size, fillsScreen: shape.fillsScreen, isPad: shape.isPad) == shape.expected)
    }

    nonisolated struct StateCase: CustomTestStringConvertible {
        let name: String
        let isEnabled: Bool
        let isDismissing: Bool
        let isExpanded: Bool

        var testDescription: String {
            name
        }
    }

    @Test(arguments: [
        StateCase(name: "setting off", isEnabled: false, isDismissing: false, isExpanded: false),
        StateCase(name: "dismissing", isEnabled: true, isDismissing: true, isExpanded: false),
        StateCase(name: "expanded", isEnabled: true, isDismissing: false, isExpanded: true)
    ])
    func `player state turns the pane off`(state: StateCase) {
        for isPad in [false, true] {
            let size = isPad ? Self.padPortrait : Self.phonePortrait
            #expect(Self.resolve(
                size: size,
                isPad: isPad,
                isEnabled: state.isEnabled,
                isDismissing: state.isDismissing,
                isExpanded: state.isExpanded
            ) == .none)
        }
    }

    nonisolated struct ContentCase: CustomTestStringConvertible {
        let contentRef: PlayableMedia.ContentRef?
        let expected: PlayerCompanionContent

        var testDescription: String {
            String(describing: contentRef)
        }
    }

    @Test(arguments: [
        ContentCase(contentRef: .live("channel-1"), expected: .guide),
        ContentCase(contentRef: .episode("episode-1"), expected: .episodes),
        ContentCase(contentRef: .movie("movie-1"), expected: .details),
        ContentCase(contentRef: .recording("recording-1"), expected: .details),
        ContentCase(contentRef: nil, expected: .none)
    ])
    func `content ref picks the pane`(content: ContentCase) {
        #expect(Self.resolve(contentRef: content.contentRef) == content.expected)
        #expect(Self.resolve(size: Self.padPortrait, isPad: true, contentRef: content.contentRef) == content.expected)
    }
}
