//
//  AetherEngineFailure.swift
//  Lume
//
//  Why an AetherEngine stream stopped, read from the engine's stable
//  `PlaybackErrorKind` token and status code, never from its message (which
//  AVFoundation localizes). The engine only classifies; what each cause gets
//  — a fresh stream URL, a slower reconnect, the next engine — is Lume's call.
//

import Foundation

nonisolated enum AetherEngineFailure: String, EngineFailurePolicy {
    /// A dropped connection, a dead source, a pipeline that gave up mid-stream.
    /// Reconnects on the normal schedule.
    case interrupted
    /// A live channel the engine could not revive (`liveSourceReset`): a lost
    /// source, not a fault. Retuned with a fresh load.
    case sourceEnded
    /// HTTP 401 / 403: an expired token, or a connection slot still held by a
    /// previous session.
    case unauthorized
    /// HTTP 429 / 503 / 509 / 5xx: a full connection slot or an overloaded panel.
    case overloaded
    /// HTTP 404 / 410: the stream is gone, and retrying will not bring it back.
    case notFound
    /// The source is fine but this engine cannot serve it: an audio track no
    /// pipeline could carry, a format or route it refuses. Another engine may
    /// play it.
    case unsupported

    /// `kind` is `PlaybackErrorKind.rawValue`; `code` its `underlyingCode`.
    static func classify(kind: String, code: Int?) -> AetherEngineFailure {
        switch kind {
        case "sourceRefused":
            httpFailure(code) ?? .interrupted
        case "sourceRateLimited":
            .overloaded
        case "audioBridgeProducedNoOutput", "dolbyVisionRequiresHardware",
             "demuxedAudioLiveUnsupported", "hlsFormatUnsupported",
             "hlsPlaylistOnRawLivePath", "noPlayableTrackWithinBudget",
             "masterPlaylistRejected", "nativeItemFailed", "softwarePipelineFailed":
            .unsupported
        // The origin's certificate isn't trusted (self-signed, private CA,
        // expired). No retry changes a trust decision; another engine with its
        // own TLS stack may still connect.
        case "sourceCertificateRejected":
            .unsupported
        // The origin answers byte ranges with bytes from elsewhere (IPTV
        // catch-up archives). The engine only plays those with
        // `sequentialOrigin`, which Lume never sets, so a reconnect meets the
        // same origin; another engine reads it sequentially.
        case "sourceFabricatesRanges":
            .unsupported
        // The volume under the engine's segment cache is full. The engine has
        // already run its own rebuilds, and a reconnect writes to the same
        // volume; an engine without a segment cache plays the source.
        case "storageExhausted":
            .unsupported
        // An encrypted MP4 (CENC). The engine decrypts only with clear keys
        // in `LoadOptions.decryption`, which Lume never sets, so a reconnect
        // fails the same way; an engine with its own DRM path may play it.
        case "encryptedWithoutKey", "decryptionFailed":
            .unsupported
        default:
            .interrupted
        }
    }

    private static func httpFailure(_ code: Int?) -> AetherEngineFailure? {
        guard let code else { return nil }
        return switch code {
        case 401, 403: .unauthorized
        case 404, 410: .notFound
        case 429, 500 ... 599: .overloaded
        default: nil
        }
    }
}
