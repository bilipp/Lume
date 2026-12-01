//
//  AetherForcedSubtitleTests.swift
//  LumeTests
//
//  Covers when AetherEngine playback turns on a forced subtitle track for audio
//  outside the viewer's preferred audio languages, mirroring AVPlayer's
//  `enableForcedSubtitles`. The critical invariant is that anything the viewer
//  or the engine already chose stays as it is.
//

#if !os(visionOS)
    @testable import Lume
    import Testing

    struct AetherForcedSubtitleTests {
        private typealias Track = TrackLanguageMatcher.Track
        private typealias Subtitle = AetherForcedSubtitle.Subtitle

        private let germanAudio = Track(languageTag: "ger")

        private let tracks = [
            Subtitle(track: Track(languageTag: "ger"), isForced: false, isExternal: false),
            Subtitle(track: Track(languageTag: "fre"), isForced: true, isExternal: false),
            Subtitle(track: Track(languageTag: "eng"), isForced: true, isExternal: false)
        ]

        private func pick(
            _ subtitles: [Subtitle]? = nil,
            audio: Track? = Track(languageTag: "eng"),
            preferring languages: [String] = ["de"],
            isSubtitleActive: Bool = false,
            carried: TrackCarryOver.Subtitle? = nil
        ) -> Int? {
            var carry = TrackCarryOver()
            carry.subtitle = carried
            return AetherForcedSubtitle.trackIndex(
                in: subtitles ?? tracks,
                audio: audio,
                preferredAudioLanguages: languages,
                isSubtitleActive: isSubtitleActive,
                carry: carry
            )
        }

        @Test func `foreign audio turns on the forced track in the audio's language`() {
            #expect(pick() == 2)
        }

        @Test func `without one in the audio's language the first forced track wins`() {
            #expect(pick(audio: Track(languageTag: "spa")) == 1)
        }

        @Test func `audio in a preferred language turns nothing on`() {
            #expect(pick(audio: germanAudio) == nil)
        }

        @Test func `an empty preferred-audio list turns nothing on`() {
            #expect(pick(preferring: []) == nil)
        }

        @Test func `audio without a language is not foreign`() {
            #expect(pick(audio: Track()) == nil)
        }

        @Test func `no audio track turns nothing on`() {
            #expect(pick(audio: nil) == nil)
        }

        @Test func `a subtitle already showing is left alone`() {
            #expect(pick(isSubtitleActive: true) == nil)
        }

        @Test func `a carried Off keeps subtitles off`() {
            #expect(pick(carried: .off) == nil)
        }

        @Test func `a carried pick the stream offers wins`() {
            #expect(pick(carried: .track(Track(languageTag: "ger"), isForced: false)) == nil)
        }

        @Test func `a carried pick the stream lacks leaves the forced track to turn on`() {
            #expect(pick(carried: .track(Track(languageTag: "ita"), isForced: false)) == 2)
        }

        @Test func `a stream without forced tracks turns nothing on`() {
            let full = [Subtitle(track: Track(languageTag: "eng"), isForced: false, isExternal: false)]
            #expect(pick(full) == nil)
        }

        @Test func `an external forced track is never picked`() {
            let subtitles = [
                Subtitle(track: Track(languageTag: "eng"), isForced: true, isExternal: true),
                Subtitle(track: Track(languageTag: "fre"), isForced: true, isExternal: false)
            ]
            #expect(pick(subtitles) == 1)
        }

        @Test func `the audio's language is read from its label when untagged`() {
            #expect(pick(audio: Track(label: "English")) == 2)
        }
    }
#endif
