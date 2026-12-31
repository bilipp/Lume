//
//  FullScreenPlayerView+AudioSession.swift
//  Lume
//
//  The player's global audio-session handling (`PlayerAudioSession`).
//
//  Only LumeEngine needs this: KSPlayer and VLCKit configure `AVAudioSession`
//  themselves, so these two calls are no-ops from their point of view but must
//  still bracket every session, since the engine in use can change mid-player
//  through a fallback.
//

extension FullScreenPlayerView {
    func configureAudioSessionForPlayback() {
        PlayerAudioSession.activateForPlayback(for: clock)
    }

    func releaseAudioSession() {
        PlayerAudioSession.release(for: clock)
    }
}
