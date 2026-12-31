//
//  AetherEngineCoordinator+LoadContext.swift
//  Lume
//
//  The per-media facts `AetherLoadPlan` turns into a load request.
//

#if !os(visionOS)

    import Foundation
    import LumeAetherBridge

    extension AetherEngineCoordinator {
        func loadContext(for media: PlayableMedia) -> AetherLoadContext {
            AetherLoadContext(
                isLive: media.isLive,
                isHLSSource: AetherLoadContext.isHLS(media.url),
                httpHeaders: media.httpHeaders,
                userAgent: media.userAgent,
                preferredAudioLanguages: trackCarry.audioLanguages(over: languageOptions.preferredAudioLanguages),
                preferredSubtitleLanguages: trackCarry.subtitle == nil
                    ? SubtitleAutoSelect.preferredLanguages(for: languageOptions, isEmbedded: isEmbedded, isLive: media.isLive)
                    : [],
                isEmbedded: isEmbedded,
                isHeadless: isHeadless
            )
        }
    }

#endif
