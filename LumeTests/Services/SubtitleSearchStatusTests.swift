//
//  SubtitleSearchStatusTests.swift
//  LumeTests
//
//  Each source's block of the results area shows one of five states, and both
//  layouts (the iOS `List` and the tvOS ten-foot column) switch on the same
//  value.
//

@testable import Lume
import Testing

struct SubtitleSearchStatusTests {
    private var sample: OnlineSubtitle {
        OnlineSubtitle(
            id: "1",
            fileID: 2,
            languageCode: "en",
            releaseName: "Some.Release",
            downloadCount: 10,
            isHearingImpaired: false,
            isMachineTranslated: false,
            isFromTrusted: false,
            rating: 0
        )
    }

    @Test func `a finished search with no hits is empty`() {
        #expect(SubtitleSourceSearch<OnlineSubtitle>(items: []).status == .empty)
    }

    @Test func `a finished search with hits shows results`() {
        #expect(SubtitleSourceSearch(items: [sample]).status == .results)
    }

    // MARK: - Badges

    @Test func `badges surface only the flags that are set`() {
        var subtitle = sample
        #expect(subtitle.badges.isEmpty)

        subtitle = OnlineSubtitle(
            id: "1", fileID: 2, languageCode: "en", releaseName: "", downloadCount: 0,
            isHearingImpaired: true, isMachineTranslated: true, isFromTrusted: true, rating: 0
        )
        #expect(subtitle.badges.map(\.id) == ["cc", "trusted", "machine"])
    }
}
