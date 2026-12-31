//
//  SkipSegmentController.swift
//  Lume
//
//  Auto-skip controller for intro & recap windows with a 7-second Undo pill
//  that restores the exact pre-skip timestamp and suppresses re-skipping the
//  same segment. Also parses intro / recap / credits chapter metadata when
//  available so movies and episodes without IntroDB data still work.
//

import AVFoundation
import Foundation
import Observation
import SwiftUI

enum SkipSegmentSettings {
    static let autoSkipIntrosKey = "player.autoSkipIntros"
    static let autoSkipIntrosDefault = false

    static var isAutoSkipEnabled: Bool {
        UserDefaults.standard.bool(autoSkipIntrosKey, default: autoSkipIntrosDefault)
    }
}

@MainActor
@Observable
final class SkipSegmentController {
    enum Kind: String, Equatable, Sendable {
        case intro
        case recap

        var skipLabel: LocalizedStringKey {
            self == .recap ? "Skip Recap" : "Skip Intro"
        }

        var skippedToastLabel: LocalizedStringKey {
            self == .recap ? "Skipped Recap" : "Skipped Intro"
        }
    }

    struct SkippedNotice: Equatable, Identifiable {
        let id = UUID()
        let kind: Kind
        let segment: IntroSegments.Segment
        let preSkipTime: TimeInterval
        let segmentKey: String
        let shownAt: Date
    }

    static let undoDuration: TimeInterval = 7
    /// Guard against skipping suspiciously long segments (e.g. mis-tagged chapters).
    private static let maximumAutoSkipDuration: TimeInterval = 360

    private(set) var activeUndo: SkippedNotice?

    @ObservationIgnored private var autoSkippedKeys: Set<String> = []
    @ObservationIgnored private var suppressedKeys: Set<String> = []
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var lastMediaSignature: String = ""

    /// Clears per-episode latches whenever the active episode / segments change.
    func resetIfNeeded(for signature: String) {
        guard signature != lastMediaSignature else { return }
        lastMediaSignature = signature
        autoSkippedKeys.removeAll()
        suppressedKeys.removeAll()
        dismissUndo()
    }

    func segmentKey(kind: Kind, segment: IntroSegments.Segment) -> String {
        "\(kind.rawValue)-\(Int(segment.start.rounded()))-\(Int(segment.end.rounded()))"
    }

    func isSuppressed(kind: Kind, segment: IntroSegments.Segment) -> Bool {
        suppressedKeys.contains(segmentKey(kind: kind, segment: segment))
    }

    /// Evaluates whether an active intro or recap should be automatically skipped.
    /// Safe to invoke from the leaf overlay when the playback clock advances.
    func evaluateAutoSkip(
        kind: Kind,
        segment: IntroSegments.Segment,
        currentTime: TimeInterval,
        duration: TimeInterval,
        autoSkipEnabled: Bool,
        onSeek: (TimeInterval) -> Void
    ) {
        guard autoSkipEnabled else { return }
        let key = segmentKey(kind: kind, segment: segment)
        guard !autoSkippedKeys.contains(key),
              !suppressedKeys.contains(key),
              segment.start >= 0,
              segment.duration >= IntroSegments.minimumUsableDuration,
              segment.duration <= Self.maximumAutoSkipDuration,
              duration > segment.end
        else { return }

        autoSkippedKeys.insert(key)
        performSkip(kind: kind, segment: segment, from: currentTime, onSeek: onSeek)
    }

    /// Performs either a manual or automatic skip and raises the 7-second Undo pill.
    func performSkip(
        kind: Kind,
        segment: IntroSegments.Segment,
        from currentTime: TimeInterval,
        onSeek: (TimeInterval) -> Void
    ) {
        let key = segmentKey(kind: kind, segment: segment)
        let safePreSkip = max(0, currentTime)
        onSeek(segment.end)
        showUndo(SkippedNotice(
            kind: kind,
            segment: segment,
            preSkipTime: safePreSkip,
            segmentKey: key,
            shownAt: Date()
        ))
    }

    /// Seeks straight back to the exact pre-skip timestamp and suppresses
    /// automatic re-skipping for this segment.
    func undo(onSeek: (TimeInterval) -> Void) {
        guard let notice = activeUndo else { return }
        suppressedKeys.insert(notice.segmentKey)
        let target = notice.preSkipTime
        dismissUndo()
        onSeek(target)
    }

    func dismissUndo() {
        dismissTask?.cancel()
        dismissTask = nil
        if activeUndo != nil {
            activeUndo = nil
        }
    }

    private func showUndo(_ notice: SkippedNotice) {
        dismissTask?.cancel()
        activeUndo = notice
        let noticeID = notice.id
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoDuration))
            guard !Task.isCancelled, let self, self.activeUndo?.id == noticeID else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                self.activeUndo = nil
            }
        }
    }
}

// MARK: - Chapter Metadata Parsing

nonisolated enum ChapterSegmentParser {
    struct Chapter: Equatable, Sendable {
        let title: String
        let start: TimeInterval
        let end: TimeInterval
    }

    private static let introKeywords = [
        "intro", "opening", "opening credits", "opening theme", "title sequence",
        "main titles", "theme song", "مقدمة", "شارة البداية", "تتر البداية"
    ]
    private static let recapKeywords = [
        "recap", "previously on", "previously", "ملخص", "تذكير", "في الحلقات السابقة"
    ]
    private static let outroKeywords = [
        "outro", "credits", "end credits", "closing credits", "closing theme",
        "ending", "end titles", "النهاية", "شارة النهاية", "الاعتمادات", "تتر النهاية"
    ]

    /// Parses titled chapter markers into `IntroSegments`.
    static func segments(from chapters: [Chapter]) -> IntroSegments? {
        var intro: IntroSegments.Segment?
        var recap: IntroSegments.Segment?
        var outro: IntroSegments.Segment?

        for chapter in chapters {
            let duration = chapter.end - chapter.start
            guard duration >= IntroSegments.minimumUsableDuration else { continue }
            let normalized = chapter.title
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !normalized.isEmpty else { continue }

            let candidate = IntroSegments.Segment(start: chapter.start, end: chapter.end)
            if recap == nil, matches(normalized, keywords: recapKeywords, shortCodes: ["recap"]) {
                recap = candidate
            } else if intro == nil, matches(normalized, keywords: introKeywords, shortCodes: ["op"]) {
                intro = candidate
            } else if outro == nil, matches(normalized, keywords: outroKeywords, shortCodes: ["ed"]) {
                outro = candidate
            }
        }

        let result = IntroSegments(intro: intro, recap: recap, outro: outro)
        return result.isEmpty ? nil : result
    }

    /// Merges IntroDB segments (preferred) with chapter-derived fallback segments.
    static func merging(primary: IntroSegments?, fallback: IntroSegments?) -> IntroSegments? {
        guard let primary else { return fallback }
        guard let fallback else { return primary }
        let merged = IntroSegments(
            intro: primary.intro ?? fallback.intro,
            recap: primary.recap ?? fallback.recap,
            outro: primary.outro ?? fallback.outro
        )
        return merged.isEmpty ? nil : merged
    }

    /// Extracts chapter markers from an `AVAsset` asynchronously when available.
    static func loadChapters(from asset: AVAsset) async -> [Chapter] {
        guard let locales = try? await asset.load(.availableChapterLocales), !locales.isEmpty else {
            return []
        }
        let preferred = locales.first { $0.identifier.hasPrefix("en") } ?? locales[0]
        guard let groups = try? await asset.loadChapterMetadataGroups(
            bestMatchingPreferredLanguages: [preferred.identifier]
        ) else {
            return []
        }
        var chapters: [Chapter] = []
        chapters.reserveCapacity(groups.count)
        for group in groups {
            let start = group.timeRange.start.seconds
            let duration = group.timeRange.duration.seconds
            guard start.isFinite, duration.isFinite, duration > 0 else { continue }
            var title = ""
            for item in group.items where item.commonKey == .commonKeyTitle {
                if let value = try? await item.load(.stringValue), !value.isEmpty {
                    title = value
                    break
                }
            }
            if !title.isEmpty {
                chapters.append(Chapter(title: title, start: start, end: start + duration))
            }
        }
        return chapters
    }

    private static func matches(_ title: String, keywords: [String], shortCodes: [String]) -> Bool {
        if shortCodes.contains(title) {
            return true
        }
        return keywords.contains { title.contains($0) }
    }
}
