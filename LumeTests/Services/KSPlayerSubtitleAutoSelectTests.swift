//
//  KSPlayerSubtitleAutoSelectTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct KSPlayerSubtitleAutoSelectTests {
    private typealias Track = TrackLanguageMatcher.Track

    private let tracks = [Track(languageTag: "eng", label: nil), Track(languageTag: "ger", label: nil)]

    private func options(
        _ languages: [String] = ["de"],
        enabled: Bool = true,
        isEmbedded: Bool = false,
        isLive: Bool = false
    ) -> LumeKSOptions {
        LumeKSOptions(
            languageOptions: PlayerLanguageOptions(
                preferredAudioLanguages: [],
                preferredSubtitleLanguages: enabled ? languages : []
            ),
            isEmbedded: isEmbedded,
            isLive: isLive
        )
    }

    @Test
    func `picks the preferred language once per stream`() {
        let options = options()
        #expect(options.wantedSubtitle(tracks: tracks) == 1)
        #expect(options.wantedSubtitle(tracks: tracks) == nil)
    }

    @Test
    func `an empty listing does not use up the pick`() {
        let options = options()
        #expect(options.wantedSubtitle(tracks: []) == nil)
        #expect(options.wantedSubtitle(tracks: tracks) == 1)
    }

    @Test
    func `a hand pick wins for the rest of the stream`() {
        let options = options()
        options.noteManualSubtitleSelection()
        #expect(options.wantedSubtitle(tracks: tracks) == nil)
    }

    @Test
    func `live, embedded and the toggle off pick nothing`() {
        #expect(options(isLive: true).wantedSubtitle(tracks: tracks) == nil)
        #expect(options(isEmbedded: true).wantedSubtitle(tracks: tracks) == nil)
        #expect(options(enabled: false).wantedSubtitle(tracks: tracks) == nil)
    }

    @Test
    func `no matching language leaves the selection alone`() {
        #expect(options(["fr"]).wantedSubtitle(tracks: tracks) == nil)
    }
}
