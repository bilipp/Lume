//
//  PlayerAudioSession.swift
//  Lume
//
//  The app-wide audio session bracket around a playback session, shared by
//  the full-screen player and the CarPlay player.
//

import AVFoundation
import OSLog

enum PlayerAudioSession {
    /// The player that activated the session last. The phone player and the
    /// CarPlay player hand the stream to each other, and the one leaving must
    /// not deactivate the session under the one taking over. A player that
    /// adopted a running session never activated it, so with no holder any
    /// release deactivates.
    private static var holder: AnyHashable?

    static func activateForPlayback(for owner: AnyObject) {
        activateForPlayback(key: ObjectIdentifier(owner))
    }

    static func release(for owner: AnyObject) {
        release(key: ObjectIdentifier(owner))
    }

    /// `appliesChannelPreference` off is Multi-View's: only one tile is
    /// audible, and an HDMI surround layout for a muted grid would negotiate
    /// a wider route than anything there can fill.
    static func activateForPlayback(key: AnyHashable, appliesChannelPreference: Bool = true) {
        holder = key
        // tvOS needs this as much as iOS: LumeEngine renders PCM through
        // AVSampleBufferAudioRenderer and sizes its downmix to the session's
        // *negotiated* output channels — without an active .playback session
        // and a matching channel preference, multichannel audio has no path.
        // (KSPlayer/VLC configure their own session; LumeEngine by design
        // does not touch global audio state, so it is the app's job.)
        #if os(iOS) || os(tvOS)
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback, options: [])
            try? session.setActive(true, options: [])
            guard appliesChannelPreference else { return }
            // Start at stereo, clearing whatever an earlier session asked
            // for. The engine widens it once it knows the audio track
            // (`PlayerAudioChannelPreference`); asking for the route's full
            // width here sent stereo channels to a receiver as 5.1.
            PlayerAudioChannelPreference.apply(sourceChannels: nil)
            let maxChannels = session.maximumOutputNumberOfChannels
            let route = session.currentRoute.outputs
                .map { "\($0.portType.rawValue)(\($0.channels?.count ?? 0)ch)" }
                .joined(separator: "+")
            Logger.player.info("""
            Audio session active: route=\(route, privacy: .public) \
            outputChannels=\(session.outputNumberOfChannels) \
            maxChannels=\(maxChannels) sampleRate=\(session.sampleRate)
            """)
        #endif
    }

    static func release(key: AnyHashable) {
        guard PlaybackOwnership.releases(heldBy: holder, releaser: key) else { return }
        holder = nil
        #if os(iOS) || os(tvOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
