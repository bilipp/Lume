//
//  AetherEngineCoordinator+ForcedSubtitles.swift
//  Lume
//
//  Turns on a forced subtitle track when the audio playing is in none of the
//  viewer's preferred audio languages, as AVPlayer does in
//  `AVPlayerCoordinator+Languages`. AetherEngine never does this on its own.
//

#if !os(visionOS)

    import Foundation
    import LumeAetherBridge

    nonisolated enum AetherForcedSubtitle {
        nonisolated struct Subtitle: Equatable {
            let track: TrackLanguageMatcher.Track
            let isForced: Bool
            let isExternal: Bool
        }

        /// Index into `subtitles` to turn on, or `nil` to leave the subtitles
        /// as they are. Unreachable while the preferred-audio list is empty:
        /// nothing is foreign then.
        static func trackIndex(
            in subtitles: [Subtitle],
            audio: TrackLanguageMatcher.Track?,
            preferredAudioLanguages: [String],
            isSubtitleActive: Bool,
            carry: TrackCarryOver
        ) -> Int? {
            guard !isSubtitleActive, let audio,
                  TrackLanguageMatcher.isForeign(audio, comparedTo: preferredAudioLanguages)
            else { return nil }
            let embedded = subtitles.indices.filter { !subtitles[$0].isExternal }
            let carried = carry.resolveSubtitle(in: embedded.map {
                .init(track: subtitles[$0].track, isForced: subtitles[$0].isForced)
            })
            guard carried == .keep else { return nil }

            let forced = embedded.filter { subtitles[$0].isForced }
            let audioLanguage = (audio.languageTag ?? audio.label).flatMap(TrackLanguageMatcher.normalize)
            return audioLanguage.flatMap { language in
                TrackLanguageMatcher.bestMatchIndex(in: forced.map { subtitles[$0].track }, preferring: [language])
            }.map { forced[$0] } ?? forced.first
        }
    }

    extension AetherEngineCoordinator {
        /// Runs once per load, after the engine's own end-of-load subtitle
        /// pick and the carried pick, never after a hand pick and never on an
        /// embedded load (Multiview tiles, guide previews).
        func applyForcedSubtitle(on session: LumeAetherSession) {
            guard !isEmbedded, awaitsForcedSubtitleCheck, !hasPendingCarriedSubtitle else { return }
            let tracks = session.subtitleTracks
            let audio = session.audioTracks
            guard tracks.contains(where: { !$0.isExternal }), !audio.isEmpty else { return }
            awaitsForcedSubtitleCheck = false
            let playing = audio.first { $0.id == session.activeAudioTrackID } ?? audio.first
            guard let index = AetherForcedSubtitle.trackIndex(
                in: tracks.map { .init(track: Self.carryTrack($0), isForced: $0.isForced, isExternal: $0.isExternal) },
                audio: playing.map(Self.carryTrack),
                preferredAudioLanguages: languageOptions.preferredAudioLanguages,
                isSubtitleActive: session.activeSubtitleTrackID != nil || isExternalSubtitleSelected,
                carry: trackCarry
            ) else { return }
            session.selectSubtitleTrack(id: tracks[index].id)
        }
    }

#endif
