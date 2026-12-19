//
//  SyncProgress.swift
//  Lume
//
//  Observable progress tracker for ContentSyncManager. The sync actor publishes
//  step transitions and batch counts into this object; the sync activity
//  surfaces render the current state.
//

import Foundation
import Observation
import SwiftUI

// MARK: - Sync Steps

enum SyncStep: Int, CaseIterable, Identifiable {
    case authenticating
    case liveCategories
    case movieCategories
    case seriesCategories
    case liveStreams
    case movies
    case series
    // m3u-only steps
    case playlistDownload
    case playlistImport
    /// WebDAV-only: the recursive PROPFIND walk of the share.
    case directoryWalk

    var id: Int {
        rawValue
    }

    /// The steps an Xtream sync walks through, in order. Live TV comes
    /// before the far larger movie and series lists, so it is there early.
    static let xtreamSteps: [SyncStep] = [
        .authenticating, .liveCategories, .movieCategories, .seriesCategories,
        .liveStreams, .movies, .series
    ]

    /// The steps an m3u sync walks through, in order.
    static let m3uSteps: [SyncStep] = [.playlistDownload, .playlistImport]

    /// A default Stalker sync fetches only the category lists and live
    /// channels; movie/series *content* is loaded per-category on demand, so
    /// those steps are omitted. A full-catalog download uses `xtreamSteps`.
    static let stalkerDynamicSteps: [SyncStep] = [
        .authenticating, .liveCategories, .movieCategories, .seriesCategories, .liveStreams
    ]

    /// The steps a WebDAV sync walks through, in order. The recursive PROPFIND
    /// walk replaces the single m3u download phase.
    static let webdavSteps: [SyncStep] = [.directoryWalk, .playlistImport]

    /// The steps a media-server sync walks through, in order: login, then the
    /// two library kinds. There are no live channels and no categories to
    /// fetch — a category per library is created inline. Shared by Jellyfin,
    /// Emby and Plex, whose pipelines have the same shape.
    static let mediaServerSteps: [SyncStep] = [.authenticating, .movies, .series]

    static func steps(for sourceType: PlaylistSourceType, full: Bool = false) -> [SyncStep] {
        switch sourceType {
        case .xtream: xtreamSteps
        case .m3u: m3uSteps
        // Stalker maps onto the same catalog kinds as Xtream, but its default
        // sync skips the movie/series content walk (loaded on demand); only a
        // full-catalog download walks everything.
        case .stalker: full ? xtreamSteps : stalkerDynamicSteps
        case .webdav: webdavSteps
        case .jellyfin, .emby, .plex, .silo: mediaServerSteps
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .authenticating: "Authenticating"
        case .movieCategories: "Movie categories"
        case .seriesCategories: "Series categories"
        case .liveCategories: "Live TV categories"
        case .movies: "Movies"
        case .series: "Series"
        case .liveStreams: "Live TV channels"
        case .playlistDownload: "Downloading playlist"
        case .playlistImport: "Importing content"
        case .directoryWalk: "Scanning folders"
        }
    }

    var systemImage: String {
        switch self {
        case .authenticating: "person.badge.key"
        case .movieCategories: "folder"
        case .seriesCategories: "folder"
        case .liveCategories: "folder"
        case .movies: "film.stack"
        case .series: "tv"
        case .liveStreams: "antenna.radiowaves.left.and.right"
        case .playlistDownload: "arrow.down.circle"
        case .playlistImport: "square.and.arrow.down.on.square"
        case .directoryWalk: "folder.badge.gearshape"
        }
    }
}

extension SyncStep {
    /// The bulk step that imports `kind`'s rows.
    init(kind: CategoryType) {
        switch kind {
        case .live: self = .liveStreams
        case .vod: self = .movies
        case .series: self = .series
        }
    }
}

// MARK: - Step state

enum SyncStepState {
    case pending
    case active
    case completed
    /// Left out on purpose: its tab is hidden for this playlist.
    case skipped
    /// Failed while the rest of the sync carried on.
    case failed

    /// The step row's status glyph; nil while active, which shows a spinner.
    var statusSymbol: String? {
        switch self {
        case .pending: "circle"
        case .active: nil
        case .completed: "checkmark.circle.fill"
        case .skipped: "minus.circle"
        case .failed: "exclamationmark.circle.fill"
        }
    }

    var statusTint: AnyShapeStyle {
        switch self {
        case .pending: AnyShapeStyle(.tertiary)
        case .active, .skipped: AnyShapeStyle(.secondary)
        case .completed: AnyShapeStyle(.green)
        case .failed: AnyShapeStyle(.orange)
        }
    }

    /// Whether the step row's title is drawn secondary.
    var isDimmed: Bool {
        self == .pending || self == .skipped
    }
}

// MARK: - Progress tracker

/// MainActor-isolated by default per project config. The actor uses `await` to
/// publish updates, which hops onto MainActor — SwiftUI then reacts via
/// @Observable.
@Observable
final class SyncProgress {
    /// The ordered steps this sync walks through — Xtream and m3u playlists
    /// have different pipelines, so the progress view renders this list.
    let steps: [SyncStep]

    init(steps: [SyncStep] = SyncStep.xtreamSteps) {
        self.steps = steps
    }

    private(set) var currentStep: SyncStep?
    private(set) var completedSteps: Set<SyncStep> = []
    private(set) var stepDetail: String = ""
    /// 0...1 inside the active step. 0 means indeterminate / not applicable.
    private(set) var stepFraction: Double = 0
    /// What each finished step last reported, e.g. "1200 of 1200".
    private(set) var completedDetails: [SyncStep: String] = [:]
    /// Steps this sync leaves out (a hidden tab). They count as done.
    private(set) var skippedSteps: Set<SyncStep> = []
    /// Steps that failed while the sync carried on. They count as done too,
    /// so the ring still reaches the end.
    private(set) var failedSteps: Set<SyncStep> = []

    func start(_ step: SyncStep) {
        currentStep = step
        stepDetail = ""
        stepFraction = 0
    }

    func complete(_ step: SyncStep) {
        completedSteps.insert(step)
        if currentStep == step {
            if !stepDetail.isEmpty { completedDetails[step] = stepDetail }
            currentStep = nil
        }
    }

    func skip(_ step: SyncStep) {
        skippedSteps.insert(step)
        if currentStep == step { currentStep = nil }
    }

    /// Marks the content steps of `kinds` skipped before the sync starts, so
    /// the ring and a first import's tab placeholders never wait for them.
    /// Steps this sync doesn't have are left alone.
    func skipContent(of kinds: Set<CategoryType>) {
        for kind in kinds {
            let step = SyncStep(kind: kind)
            if steps.contains(step) { skip(step) }
        }
    }

    func fail(_ step: SyncStep) {
        failedSteps.insert(step)
        if currentStep == step { currentStep = nil }
    }

    /// Written only when changed: every write re-renders whatever is showing
    /// the sync, and an import reports the same numbers more than once.
    func update(detail: String, fraction: Double = 0) {
        if stepDetail != detail { stepDetail = detail }
        if stepFraction != fraction { stepFraction = fraction }
    }

    /// The detail to show beside `step`: live while it runs, its last report
    /// once it is done.
    func detail(for step: SyncStep) -> String {
        if skippedSteps.contains(step) { return String(localized: "Skipped") }
        if failedSteps.contains(step) { return String(localized: "Failed") }
        return currentStep == step ? stepDetail : completedDetails[step] ?? ""
    }

    func state(for step: SyncStep) -> SyncStepState {
        if skippedSteps.contains(step) { return .skipped }
        if failedSteps.contains(step) { return .failed }
        if completedSteps.contains(step) { return .completed }
        if currentStep == step { return .active }
        return .pending
    }

    /// Whether this sync has `step` and hasn't finished it.
    func isAwaiting(_ step: SyncStep) -> Bool {
        steps.contains(step) && !isDone(step)
    }

    private func isDone(_ step: SyncStep) -> Bool {
        completedSteps.contains(step) || skippedSteps.contains(step) || failedSteps.contains(step)
    }

    /// Overall fraction across all steps, useful for a top-level bar.
    var overallFraction: Double {
        let total = Double(steps.count)
        let done = Double(steps.count(where: isDone))
        let active = currentStep != nil ? stepFraction : 0
        return min(1, (done + active) / total)
    }
}
