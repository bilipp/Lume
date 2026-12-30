//
//  CategoryLanguageSelectionModel.swift
//  Lume
//
//  Drives "Select by Language" in Categories & Channels: the languages a
//  playlist's categories are in, the viewer's pick, and the preview of what
//  applying it shows and hides. Works on value snapshots, so nothing here
//  writes to SwiftData; the screen applies `visibilityPlan()` through
//  `ContentOrganizer.applyVisibility`.
//

import Foundation
import Observation

/// A category as the language selection sees it.
nonisolated struct CategoryLanguageCandidate: Identifiable {
    let id: String
    let name: String
    let type: CategoryType
    let isHidden: Bool
}

nonisolated extension CategoryLanguageCandidate {
    /// Sample categories for the Select by Language previews.
    static let previewSamples: [Self] = [
        ("DE • Sport • Austria", CategoryType.live),
        ("DE • News", .live),
        ("UK | Entertainment", .live),
        ("FR | Cinéma", .vod),
        ("Filme Deutsch", .vod),
        ("EN • Kids Series", .series),
        ("PPV • Events • Boxing • UFC", .live),
        ("24/7 • Movies • Series", .live)
    ].enumerated().map { index, entry in
        Self(id: "\(index)", name: entry.0, type: entry.1, isHidden: false)
    }
}

/// The preview groups. Membership follows the detected or suggested language
/// and the selection only, never a manual toggle, so rows stay put.
enum CategoryLanguageGroup {
    /// In a selected language: shown unless toggled off.
    case matching
    /// No language read or suggested: keeps its current visibility until the
    /// group is hidden or shown at once, or a row is toggled.
    case unrecognized
    /// Only in languages that were not selected: hidden unless toggled on.
    case otherLanguages
}

/// What applying does to the `unrecognized` group, apart from single toggles.
enum CategoryLanguageUnrecognizedVisibility {
    case keepAsIs
    case hideAll
    case showAll
}

/// A language found in the playlist and how many categories are in it.
struct CategoryLanguageCount: Equatable, Identifiable {
    let code: String
    let count: Int

    var id: String {
        code
    }
}

@MainActor
@Observable
final class CategoryLanguageSelectionModel {
    let candidates: [CategoryLanguageCandidate]
    /// True until the parser's result is published.
    private(set) var isClassifying = true
    /// True while the on-device model is still working through names. Set
    /// before `isClassifying` clears, so no empty state shows in between.
    private(set) var isSuggesting = false
    /// Found languages, most categories first, then by name.
    private(set) var languages: [CategoryLanguageCount] = []
    var selectedLanguages: Set<String> = [] {
        didSet { rebuildGroups() }
    }

    private(set) var unrecognizedVisibility = CategoryLanguageUnrecognizedVisibility.keepAsIs
    private(set) var shownCount = 0
    private var unrecognizedShownCount = 0

    private var detected: [String: Set<String>] = [:]
    private var suggested: [String: String] = [:]
    private var groups: [String: CategoryLanguageGroup] = [:]
    private var matching: [CategoryLanguageCandidate] = []
    private var unrecognized: [CategoryLanguageCandidate] = []
    private var otherLanguages: [CategoryLanguageCandidate] = []
    /// One observable per category, so a toggle re-renders only its own row.
    @ObservationIgnored private let overrides: [String: CategoryVisibilityOverride]
    @ObservationIgnored private var languageCounts: [String: Int] = [:]
    @ObservationIgnored private var languageDisplayNames: [String: String] = [:]
    @ObservationIgnored private let hiddenBefore: Set<String>
    @ObservationIgnored private let suggester: (any CategoryLanguageSuggesting)?
    @ObservationIgnored private var suggestionTask: Task<Void, Never>?
    @ObservationIgnored private var hasLoaded = false

    init(candidates: [CategoryLanguageCandidate], suggester: (any CategoryLanguageSuggesting)?) {
        self.candidates = candidates
        hiddenBefore = Set(candidates.lazy.filter(\.isHidden).map(\.id))
        overrides = Dictionary(
            candidates.map { ($0.id, CategoryVisibilityOverride()) },
            uniquingKeysWith: { first, _ in first }
        )
        self.suggester = suggester
        rebuildGroups()
    }

    // MARK: - Loading

    /// Reads every name off the main actor, publishes the result, then waits
    /// for suggestions on the names the parser left empty. Cancelling the
    /// caller's task (the view's `.task`) cancels the suggestions too.
    func load() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        let names = candidates.map(\.name)
        let codes = await CategoryLanguageClassifier.classify(names)
        guard !Task.isCancelled else { return }
        var detected: [String: Set<String>] = [:]
        for (candidate, found) in zip(candidates, codes) where !found.isEmpty {
            detected[candidate.id] = found
        }
        self.detected = detected
        for codes in detected.values {
            for code in codes {
                languageCounts[code, default: 0] += 1
            }
        }
        rebuildGroups()
        publishLanguages()

        let unresolved = candidates.filter { detected[$0.id] == nil }
        guard let suggester, !unresolved.isEmpty else {
            isClassifying = false
            return
        }
        isSuggesting = true
        isClassifying = false
        let task = Task { [weak self] in
            guard let self else { return }
            await consumeSuggestions(from: suggester, for: unresolved)
        }
        suggestionTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Stops any suggestions still running and keeps what is on screen.
    func stopSuggestions() {
        suggestionTask?.cancel()
        suggestionTask = nil
        isSuggesting = false
    }

    private func consumeSuggestions(
        from suggester: any CategoryLanguageSuggesting,
        for unresolved: [CategoryLanguageCandidate]
    ) async {
        let stream = suggester.suggestions(for: unresolved.map(\.name), allowedCodes: CategoryLanguage.providerLanguages)
        for await batch in stream {
            guard !Task.isCancelled else { break }
            var changed = false
            for (index, code) in batch.codes where unresolved.indices.contains(index) {
                let id = unresolved[index].id
                guard detected[id] == nil, suggested[id] == nil else { continue }
                suggested[id] = code
                groups[id] = computedGroup(of: id)
                languageCounts[code, default: 0] += 1
                changed = true
            }
            if changed {
                rebuildBuckets()
                publishLanguages()
            }
        }
        isSuggesting = false
    }

    private func publishLanguages() {
        for code in languageCounts.keys where languageDisplayNames[code] == nil {
            languageDisplayNames[code] = TrackLanguageMatcher.displayName(for: code)
        }
        let names = languageDisplayNames
        languages = languageCounts
            .map { CategoryLanguageCount(code: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                let order = (names[lhs.code] ?? lhs.code).localizedStandardCompare(names[rhs.code] ?? rhs.code)
                return order == .orderedSame ? lhs.code < rhs.code : order == .orderedAscending
            }
    }

    private func computedGroup(of id: String) -> CategoryLanguageGroup {
        if let found = detected[id] {
            return found.isDisjoint(with: selectedLanguages) ? .otherLanguages : .matching
        }
        if let code = suggested[id] {
            return selectedLanguages.contains(code) ? .matching : .otherLanguages
        }
        return .unrecognized
    }

    private func rebuildGroups() {
        var groups: [String: CategoryLanguageGroup] = [:]
        groups.reserveCapacity(candidates.count)
        for candidate in candidates {
            groups[candidate.id] = computedGroup(of: candidate.id)
        }
        self.groups = groups
        rebuildBuckets()
    }

    private func rebuildBuckets() {
        var matching: [CategoryLanguageCandidate] = []
        var unrecognized: [CategoryLanguageCandidate] = []
        var otherLanguages: [CategoryLanguageCandidate] = []
        for candidate in candidates {
            switch group(of: candidate.id) {
            case .matching: matching.append(candidate)
            case .unrecognized: unrecognized.append(candidate)
            case .otherLanguages: otherLanguages.append(candidate)
            }
        }
        self.matching = matching
        self.unrecognized = unrecognized
        self.otherLanguages = otherLanguages
        recountShown()
    }

    private func recountShown() {
        shownCount = candidates.count(where: { isVisible($0.id) })
        unrecognizedShownCount = unrecognized.count(where: { isVisible($0.id) })
    }

    // MARK: - Per category

    /// Detected languages, or the suggested one when the parser found none.
    func languages(of id: String) -> Set<String> {
        if let found = detected[id] { return found }
        if let code = suggested[id] { return [code] }
        return []
    }

    /// Display names of the category's languages, sorted.
    func languageNames(of id: String) -> [String] {
        languages(of: id)
            .map(TrackLanguageMatcher.displayName(for:))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Whether the category's language comes from the on-device model only.
    func isSuggested(_ id: String) -> Bool {
        detected[id] == nil && suggested[id] != nil
    }

    func toggleLanguage(_ code: String) {
        if selectedLanguages.contains(code) {
            selectedLanguages.remove(code)
        } else {
            selectedLanguages.insert(code)
        }
    }

    func group(of id: String) -> CategoryLanguageGroup {
        groups[id] ?? .unrecognized
    }

    func isVisible(_ id: String) -> Bool {
        if let override = overrides[id]?.isVisible { return override }
        switch group(of: id) {
        case .matching: return true
        case .otherLanguages: return false
        case .unrecognized:
            switch unrecognizedVisibility {
            case .keepAsIs: return !hiddenBefore.contains(id)
            case .hideAll: return false
            case .showAll: return true
            }
        }
    }

    func setVisible(_ visible: Bool, for id: String) {
        guard let override = overrides[id] else { return }
        let wasVisible = isVisible(id)
        override.isVisible = visible
        guard wasVisible != visible else { return }
        let delta = visible ? 1 : -1
        shownCount += delta
        if group(of: id) == .unrecognized { unrecognizedShownCount += delta }
    }

    /// Hides or shows every category without a language, dropping the single
    /// changes made in that group.
    func setUnrecognizedVisible(_ visible: Bool) {
        unrecognizedVisibility = visible ? .showAll : .hideAll
        for candidate in unrecognized {
            guard let override = overrides[candidate.id], override.isVisible != nil else { continue }
            override.isVisible = nil
        }
        recountShown()
    }

    /// Whether any category without a language is shown, which decides if
    /// the group's control offers Hide All or Show All.
    var isAnyUnrecognizedVisible: Bool {
        unrecognizedShownCount > 0
    }

    // MARK: - Preview

    /// The group's categories in snapshot order.
    func candidates(in group: CategoryLanguageGroup) -> [CategoryLanguageCandidate] {
        switch group {
        case .matching: matching
        case .unrecognized: unrecognized
        case .otherLanguages: otherLanguages
        }
    }

    var hiddenCount: Int {
        candidates.count - shownCount
    }

    /// What applying writes. Ends the suggestions first, so the plan is what
    /// the preview shows.
    func visibilityPlan() -> (show: Set<String>, hide: Set<String>) {
        stopSuggestions()
        let shown = Set(candidates.lazy.filter { self.isVisible($0.id) }.map(\.id))
        return (shown, Set(candidates.map(\.id)).subtracting(shown))
    }
}

@MainActor
@Observable
private final class CategoryVisibilityOverride {
    var isVisible: Bool?
}

/// The parser over a whole playlist, off the main actor.
nonisolated enum CategoryLanguageClassifier {
    @concurrent
    static func classify(_ names: [String]) async -> [Set<String>] {
        names.map(CategoryLanguage.codes(in:))
    }
}
