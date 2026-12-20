//
//  SubtitleAutoSelectTests.swift
//  LumeTests
//

import Foundation
@testable import Lume
import Testing

struct SubtitleAutoSelectTests {
    private typealias Candidate = SubtitleAutoSelect.Candidate
    private typealias Track = TrackLanguageMatcher.Track

    private func options(_ languages: [String], enabled: Bool = true) -> PlayerLanguageOptions {
        PlayerLanguageOptions(
            preferredAudioLanguages: [],
            preferredSubtitleLanguages: enabled ? languages : []
        )
    }

    private func candidate(
        _ tag: String?,
        label: String? = nil,
        forced: Bool = false,
        sdh: Bool = false,
        commentary: Bool = false
    ) -> Candidate {
        Candidate(
            track: Track(languageTag: tag, label: label),
            isForced: forced,
            isHearingImpaired: sdh,
            isCommentary: commentary
        )
    }

    private func pick(
        _ candidates: [Candidate],
        _ options: PlayerLanguageOptions,
        isEmbedded: Bool = false,
        isLive: Bool = false
    ) -> Int? {
        SubtitleAutoSelect.index(in: candidates, options: options, isEmbedded: isEmbedded, isLive: isLive)
    }

    // MARK: - Gates

    @Test
    func `the toggle off selects nothing`() {
        let tracks = [candidate("ger")]
        #expect(pick(tracks, options(["de"], enabled: false)) == nil)
    }

    @Test
    func `an empty list selects nothing`() {
        #expect(pick([candidate("ger"), candidate("eng")], options([])) == nil)
    }

    @Test
    func `embedded loads select nothing`() {
        #expect(pick([candidate("ger")], options(["de"]), isEmbedded: true) == nil)
    }

    @Test
    func `live streams select nothing`() {
        #expect(pick([candidate("ger")], options(["de"]), isLive: true) == nil)
    }

    @Test
    func `no tracks select nothing`() {
        #expect(pick([], options(["de"])) == nil)
    }

    @Test
    func `preferred languages are empty behind every gate`() {
        let enabled = options(["de", "en"])
        #expect(SubtitleAutoSelect.preferredLanguages(for: enabled, isEmbedded: false, isLive: false) == ["de", "en"])
        #expect(SubtitleAutoSelect.preferredLanguages(for: enabled, isEmbedded: true, isLive: false).isEmpty)
        #expect(SubtitleAutoSelect.preferredLanguages(for: enabled, isEmbedded: false, isLive: true).isEmpty)
        #expect(SubtitleAutoSelect.preferredLanguages(
            for: options(["de"], enabled: false), isEmbedded: false, isLive: false
        ).isEmpty)
    }

    // MARK: - Language order

    @Test
    func `no match returns nil rather than the first track`() {
        #expect(pick([candidate("eng"), candidate("fre")], options(["de"])) == nil)
    }

    @Test
    func `the first preference the stream offers wins`() {
        let tracks = [candidate("eng"), candidate("fre"), candidate("ger")]
        #expect(pick(tracks, options(["de", "en"])) == 2)
        #expect(pick(tracks, options(["it", "fr", "en"])) == 1)
    }

    @Test
    func `a free-text label matches`() {
        #expect(pick([candidate(nil, label: "Track 1"), candidate(nil, label: "Deutsch")], options(["de"])) == 1)
    }

    @Test
    func `an earlier language beats a better kind in a later one`() {
        let tracks = [candidate("eng"), candidate("ger", sdh: true)]
        #expect(pick(tracks, options(["de", "en"])) == 1)
    }

    // MARK: - Track kind

    @Test
    func `a full track beats SDH and commentary`() {
        let tracks = [
            candidate("ger", commentary: true),
            candidate("ger", sdh: true),
            candidate("ger")
        ]
        #expect(pick(tracks, options(["de"])) == 2)
    }

    @Test
    func `SDH beats commentary`() {
        let tracks = [candidate("ger", commentary: true), candidate("ger", sdh: true)]
        #expect(pick(tracks, options(["de"])) == 1)
    }

    @Test
    func `commentary is picked when it is all the language offers`() {
        #expect(pick([candidate("eng"), candidate("ger", commentary: true)], options(["de"])) == 1)
    }

    @Test
    func `a forced-only track is never picked`() {
        #expect(pick([candidate("ger", forced: true)], options(["de"])) == nil)
        let tracks = [candidate("ger", forced: true), candidate("ger", sdh: true)]
        #expect(pick(tracks, options(["de"])) == 1)
    }

    @Test
    func `a forced track does not stop a later language`() {
        let tracks = [candidate("ger", forced: true), candidate("eng")]
        #expect(pick(tracks, options(["de", "en"])) == 1)
    }

    @Test
    func `without flags the first plain match wins`() {
        let tracks = [candidate("eng"), candidate("ger"), candidate("ger")]
        #expect(pick(tracks, options(["de"])) == 1)
    }

    @Test
    func `a commentary label loses to a plain track without flags`() {
        let tracks = [candidate("ger", label: "Kommentar"), candidate("ger", label: "Deutsch")]
        #expect(pick(tracks, options(["de"])) == 1)
    }

    // MARK: - After a carried pick

    private func resolution(
        after carried: TrackCarryOver.SubtitleResolution,
        _ tracks: [Candidate],
        _ options: PlayerLanguageOptions,
        isLive: Bool = false
    ) -> TrackCarryOver.SubtitleResolution {
        SubtitleAutoSelect.resolution(after: carried, in: tracks, options: options, isEmbedded: false, isLive: isLive)
    }

    @Test
    func `a carried pick outranks the preference`() {
        let tracks = [candidate("eng"), candidate("ger")]
        #expect(resolution(after: .select(0), tracks, options(["de"])) == .select(0))
    }

    @Test
    func `a carried off outranks the preference`() {
        #expect(resolution(after: .off, [candidate("ger")], options(["de"])) == .off)
    }

    @Test
    func `nothing carried falls through to the preference`() {
        let tracks = [candidate("eng"), candidate("ger")]
        #expect(resolution(after: .keep, tracks, options(["de"])) == .select(1))
    }

    @Test
    func `nothing carried and no match keeps the engine's choice`() {
        #expect(resolution(after: .keep, [candidate("eng")], options(["de"])) == .keep)
        #expect(resolution(after: .keep, [candidate("ger")], options(["de"]), isLive: true) == .keep)
    }
}
