//
//  SubtitleDelayController.swift
//  Lume
//
//  Live subtitle timing offset (±10.0 s in 0.25 s steps) shared across player
//  engines, plus a pure-Foundation SRT / WebVTT cue parser and shifter reused
//  by `MacSubtitleTranslator` and `PlayerCatchUpService`.
//

import CryptoKit
import Foundation
import OSLog

#if canImport(VLCKit)
    import VLCKit
#endif

// MARK: - Subtitle document model (SRT + WebVTT)

nonisolated enum SubtitleFormat: String, Sendable {
    case srt
    case vtt

    var fileExtension: String { rawValue }

    static func detect(url: URL, content: String) -> SubtitleFormat {
        let ext = url.pathExtension.lowercased()
        if ext == "vtt" || ext == "webvtt" {
            return .vtt
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("WEBVTT") {
            return .vtt
        }
        return .srt
    }
}

nonisolated struct SubtitleCue: Identifiable, Hashable, Sendable {
    /// Original 0-based order inside the file.
    let index: Int
    /// Optional cue identifier line (SRT sequence number or WebVTT cue id).
    var identifier: String?
    var startTime: TimeInterval
    var endTime: TimeInterval
    /// Optional WebVTT positioning/alignment settings after the end timestamp.
    var settings: String?
    /// Raw cue payload lines (preserving formatting tags when re-serializing).
    var text: String

    var id: Int { index }

    /// Plain text with SRT/WebVTT/ASS markup tags stripped — safe for translation
    /// requests and AI catch-up context.
    var plainText: String {
        Self.stripFormatting(from: text)
    }

    static func stripFormatting(from raw: String) -> String {
        var cleaned = raw
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\{[^}]+\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        cleaned = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct SubtitleDocument: Sendable {
    let format: SubtitleFormat
    /// For WebVTT files, the header block (`WEBVTT` plus any metadata/STYLE/REGION blocks).
    let header: String?
    var cues: [SubtitleCue]

    /// Maximum file size we parse in memory to keep playback smooth.
    static let maxByteCount = 4_000_000

    static func load(from url: URL) -> SubtitleDocument? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              (values.fileSize ?? 0) <= maxByteCount
        else { return nil }

        let cp1256 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)
            )
        )
        // UTF-8 first, then Windows-1256 (common for Arabic SRTs) and Latin-1 fallback.
        let text: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            text = utf8
        } else if let arabic = try? String(contentsOf: url, encoding: cp1256) {
            text = arabic
        } else if let latin1 = try? String(contentsOf: url, encoding: .isoLatin1) {
            text = latin1
        } else {
            return nil
        }
        guard text.utf8.count <= maxByteCount else { return nil }
        return parse(text, url: url)
    }

    static func parse(_ rawText: String, url: URL = URL(fileURLWithPath: "subtitle.srt")) -> SubtitleDocument? {
        var normalized = rawText
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        normalized = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let format = SubtitleFormat.detect(url: url, content: normalized)
        let blocks = normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !blocks.isEmpty else { return nil }

        var headerParts: [String] = []
        var cues: [SubtitleCue] = []

        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            if format == .vtt, cues.isEmpty {
                let first = lines.first ?? ""
                if first.hasPrefix("WEBVTT") || first.hasPrefix("NOTE")
                    || first.hasPrefix("STYLE") || first.hasPrefix("REGION")
                {
                    headerParts.append(block)
                    continue
                }
            }
            if format == .vtt, lines.first?.hasPrefix("NOTE") == true {
                continue
            }

            guard let arrowLineIndex = lines.firstIndex(where: { $0.contains("-->") }),
                  let timing = parseTimingLine(lines[arrowLineIndex])
            else { continue }

            let identifier: String? = arrowLineIndex > 0
                ? lines[0 ..< arrowLineIndex].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                : nil
            let payloadLines = lines.dropFirst(arrowLineIndex + 1)
            let payload = payloadLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            guard !payload.isEmpty else { continue }

            cues.append(
                SubtitleCue(
                    index: cues.count,
                    identifier: identifier,
                    startTime: timing.start,
                    endTime: timing.end,
                    settings: timing.settings,
                    text: payload
                )
            )
        }

        guard !cues.isEmpty else { return nil }
        let header: String? = format == .vtt
            ? (headerParts.isEmpty ? "WEBVTT" : headerParts.joined(separator: "\n\n"))
            : nil
        return SubtitleDocument(format: format, header: header, cues: cues)
    }

    /// Returns a copy with all cue timestamps shifted by `offsetSeconds`, clamped at `>= 0`.
    func shifted(by offsetSeconds: TimeInterval) -> SubtitleDocument {
        guard abs(offsetSeconds) > 0.0005 else { return self }
        let updated = cues.map { cue -> SubtitleCue in
            var copy = cue
            let duration = max(0, cue.endTime - cue.startTime)
            let newStart = max(0, cue.startTime + offsetSeconds)
            let newEnd = max(newStart, max(0, cue.endTime + offsetSeconds))
            copy.startTime = newStart
            copy.endTime = max(newEnd, newStart + (cue.startTime + offsetSeconds < 0 ? 0 : duration))
            return copy
        }
        return SubtitleDocument(format: format, header: header, cues: updated)
    }

    /// Strictly spoiler-free subset: only cues that **finished** at or before `currentTime`.
    func cuesEnded(atOrBefore currentTime: TimeInterval) -> [SubtitleCue] {
        cues.filter { $0.endTime <= currentTime }
    }

    /// Serializes back to SRT or WebVTT, preserving cue order, identifiers, and settings.
    func serialize() -> String {
        switch format {
        case .srt:
            return cues.enumerated().map { idx, cue in
                let seq = "\(idx + 1)"
                let line = "\(Self.formatTimestamp(cue.startTime, format: .srt)) --> \(Self.formatTimestamp(cue.endTime, format: .srt))"
                return "\(seq)\n\(line)\n\(cue.text)"
            }.joined(separator: "\n\n") + "\n"

        case .vtt:
            let head = header ?? "WEBVTT"
            let body = cues.map { cue in
                var parts: [String] = []
                if let id = cue.identifier, !id.isEmpty {
                    parts.append(id)
                }
                let baseLine = "\(Self.formatTimestamp(cue.startTime, format: .vtt)) --> \(Self.formatTimestamp(cue.endTime, format: .vtt))"
                if let settings = cue.settings, !settings.isEmpty {
                    parts.append("\(baseLine) \(settings)")
                } else {
                    parts.append(baseLine)
                }
                parts.append(cue.text)
                return parts.joined(separator: "\n")
            }.joined(separator: "\n\n")
            return "\(head)\n\n\(body)\n"
        }
    }

    private struct ParsedTiming {
        let start: TimeInterval
        let end: TimeInterval
        let settings: String?
    }

    private static func parseTimingLine(_ line: String) -> ParsedTiming? {
        let halves = line.components(separatedBy: "-->")
        guard halves.count == 2 else { return nil }
        let startToken = halves[0].trimmingCharacters(in: .whitespaces)
        let rightTokens = halves[1].trimmingCharacters(in: .whitespaces)
            .split(whereSeparator: \.isWhitespace)
        guard let endToken = rightTokens.first,
              let start = parseTimestamp(startToken),
              let end = parseTimestamp(String(endToken))
        else { return nil }
        let settings = rightTokens.dropFirst().joined(separator: " ")
        return ParsedTiming(start: start, end: max(start, end), settings: settings.isEmpty ? nil : settings)
    }

    static func parseTimestamp(_ token: String) -> TimeInterval? {
        let cleaned = token.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        let components = cleaned.components(separatedBy: ":")
        switch components.count {
        case 3:
            guard let h = Double(components[0]),
                  let m = Double(components[1]),
                  let s = Double(components[2])
            else { return nil }
            return h * 3600 + m * 60 + s
        case 2:
            guard let m = Double(components[0]),
                  let s = Double(components[1])
            else { return nil }
            return m * 60 + s
        default:
            return nil
        }
    }

    static func formatTimestamp(_ seconds: TimeInterval, format: SubtitleFormat) -> String {
        let totalMillis = max(0, Int((seconds * 1000.0).rounded()))
        let hours = totalMillis / 3_600_000
        let minutes = (totalMillis / 60_000) % 60
        let secs = (totalMillis / 1_000) % 60
        let millis = totalMillis % 1_000
        let sep = format == .srt ? "," : "."
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, secs, sep, millis)
    }
}

// MARK: - Live Subtitle Delay Controller

@MainActor
@Observable
final class SubtitleDelayController {
    static let range: ClosedRange<Double> = -10.0 ... 10.0
    static let step: Double = 0.25

    /// Live subtitle timing offset in seconds.
    /// Positive values delay subtitles (show later); negative values advance them (show earlier).
    private(set) var delaySeconds: Double = 0

    /// True briefly after any user adjustment so the player can display a sleek OSD badge.
    private(set) var osdVisible = false

    /// Unshifted external subtitle currently loaded (so repeated shifts never accumulate drift).
    private(set) var baseSubtitle: ExternalSubtitle?

    /// Engine hook for live offset updates (e.g. VLC `currentVideoSubTitleDelay`, MPV `sub-delay`,
    /// or custom AVPlayer/WebVTT offset).
    @ObservationIgnored var onApplyEngineDelay: ((Double) -> Void)?

    /// Hook called when a shifted sidecar SRT/WebVTT file is written for engines that lack
    /// a native live delay property (LumeEngine, AetherEngine, KSPlayer).
    @ObservationIgnored var onReloadSidecar: ((ExternalSubtitle) -> Void)?

    @ObservationIgnored private var activeMediaID: String?
    @ObservationIgnored private var osdTask: Task<Void, Never>?
    @ObservationIgnored private var shiftTask: Task<Void, Never>?

    var isZero: Bool {
        abs(delaySeconds) < 0.001
    }

    /// Always formatted with Western digits and an explicit LTR sign so Arabic RTL never flips `-`/`+`.
    var formattedDelay: String {
        if isZero { return "0.00 s" }
        let sign = delaySeconds > 0 ? "+" : "−"
        return String(format: "%@%.2f s", locale: Locale(identifier: "en_US_POSIX"), sign, abs(delaySeconds))
    }

    /// Resets delay when playback switches to a different media item.
    func bind(mediaID: String) {
        guard activeMediaID != mediaID else { return }
        activeMediaID = mediaID
        baseSubtitle = nil
        shiftTask?.cancel()
        shiftTask = nil
        delaySeconds = 0
        osdVisible = false
        onApplyEngineDelay?(0)
    }

    /// Records the unshifted sidecar subtitle so live delay adjustments can rebuild from original timestamps.
    func registerBaseSubtitle(_ subtitle: ExternalSubtitle) {
        baseSubtitle = subtitle
        if !isZero {
            scheduleSidecarShift(for: delaySeconds)
        }
    }

    func setDelay(_ rawSeconds: Double, showOSD: Bool = true) {
        let clamped = Self.clampAndSnap(rawSeconds)
        guard abs(clamped - delaySeconds) >= 0.001 || showOSD else { return }
        delaySeconds = clamped
        onApplyEngineDelay?(clamped)
        scheduleSidecarShift(for: clamped)
        if showOSD {
            revealOSD()
        }
    }

    func adjust(by delta: Double) {
        setDelay(delaySeconds + delta, showOSD: true)
    }

    func reset() {
        setDelay(0, showOSD: true)
    }

    static func clampAndSnap(_ seconds: Double) -> Double {
        let clamped = min(max(seconds, range.lowerBound), range.upperBound)
        let snapped = (clamped / step).rounded() * step
        // Avoid "-0.0"
        return abs(snapped) < 0.001 ? 0 : snapped
    }

    // MARK: - Engine helpers

    #if canImport(VLCKit)
        /// Applies the delay directly to a `VLCMediaPlayer` (libvlc expects microseconds).
        static func applyToVLC(_ mediaPlayer: VLCMediaPlayer, delaySeconds: Double) {
            let clamped = clampAndSnap(delaySeconds)
            mediaPlayer.currentVideoSubTitleDelay = Int((clamped * 1_000_000).rounded())
        }
    #endif

    /// Builds an MPV `sub-delay` command payload for future/external MPV surfaces.
    static func mpvSubDelayCommand(seconds: Double) -> [Any] {
        ["set_property", "sub-delay", clampAndSnap(seconds)]
    }

    // MARK: - Sidecar shifting

    private func scheduleSidecarShift(for seconds: Double) {
        shiftTask?.cancel()
        guard let base = baseSubtitle, onReloadSidecar != nil else { return }

        if abs(seconds) < 0.001 {
            onReloadSidecar?(base)
            return
        }

        let milliseconds = Int((seconds * 1000).rounded())
        shiftTask = Task {
            // Brief debounce while dragging the slider keeps disk I/O negligible.
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let shifted = await Task.detached(priority: .userInitiated) {
                Self.writeShiftedSidecar(from: base, milliseconds: milliseconds)
            }.value
            guard !Task.isCancelled, let shifted else { return }
            onReloadSidecar?(shifted)
        }
    }

    nonisolated static func writeShiftedSidecar(
        from base: ExternalSubtitle,
        milliseconds: Int
    ) -> ExternalSubtitle? {
        guard let doc = SubtitleDocument.load(from: base.fileURL) else { return nil }
        let shiftedDoc = doc.shifted(by: Double(milliseconds) / 1000.0)
        let output = shiftedDoc.serialize()
        let cacheDir = shiftedCacheDirectory()
        do {
            try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            let hash = SHA256.hash(data: Data("\(base.id)|\(base.fileURL.path)".utf8))
                .prefix(8)
                .map { String(format: "%02x", $0) }
                .joined()
            let ext = doc.format.fileExtension
            let dest = cacheDir.appendingPathComponent("shifted-\(hash)-\(milliseconds).\(ext)")
            try output.write(to: dest, atomically: true, encoding: .utf8)
            return ExternalSubtitle(
                id: "\(base.id)-offset-\(milliseconds)",
                label: base.label,
                fileURL: dest
            )
        } catch {
            Logger.player.error("SubtitleDelayController failed writing shifted file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    nonisolated static func shiftedCacheDirectory() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShiftedSubtitles", isDirectory: true)
    }

    private func revealOSD() {
        osdVisible = true
        osdTask?.cancel()
        osdTask = Task {
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled else { return }
            osdVisible = false
        }
    }
}
