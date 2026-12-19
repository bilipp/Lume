//
//  SubtitleSearchView.swift
//  Lume
//
//  In-player subtitle browser: lists the subtitle files Bazarr already has for
//  the title on screen and searches OpenSubtitles for more, fetches the one
//  the viewer picks, and hands the local file back for the active engine to
//  side-load. Each source searches on its own, so one that is slow or failing
//  never hides the other's results.
//
//  Presented from the engine views rather than from the controls overlay, since
//  the overlay is torn down when the controls auto-hide — a sheet anchored there
//  would vanish with it. See `subtitleSearch(isPresented:media:onPick:)`.
//
//  The search itself is shared, the layout is not: iOS/macOS get a `List`, while
//  tvOS gets a ten-foot layout built from the app's TV components (see
//  `SubtitleSearchView+TV.swift`). A `List` at iOS metrics is unreadable across a
//  room and sits flush against the overscan margin.
//

import SwiftData
import SwiftUI

/// What one source's block of the results area is showing. Shared by both
/// layouts so the two can't drift on which state wins, and unit-testable
/// without a view.
nonisolated enum SubtitleSearchStatus: Equatable {
    case searching
    case failed(String)
    /// The stream isn't something a subtitle source indexes (a live channel).
    case unsupported
    case empty
    case results
}

/// A source's failure, with the explanation the sheet shows for it.
protocol SubtitleSourceError: Error {
    var message: LocalizedStringResource { get }
}

extension OpenSubtitlesError: SubtitleSourceError {}
nonisolated extension BazarrError: SubtitleSourceError {}

/// One source's search: its own progress, failure and hits, so a slow or
/// failing source never hides the other's results.
nonisolated struct SubtitleSourceSearch<Item> {
    var status: SubtitleSearchStatus = .empty
    var items: [Item] = []
    /// Replaces the layout's own wording for `.empty` when the source knows why.
    var emptyMessage: LocalizedStringResource?

    init(status: SubtitleSearchStatus = .empty, emptyMessage: LocalizedStringResource? = nil) {
        self.status = status
        self.emptyMessage = emptyMessage
    }

    /// A finished search: `.results`, or `.empty` without hits.
    init(items: [Item]) {
        self.items = items
        status = items.isEmpty ? .empty : .results
    }
}

/// Re-runs a source's search when the title or the language selection changes.
private nonisolated struct SubtitleSearchKey: Hashable {
    let mediaID: String
    let languages: [String]
}

struct SubtitleSearchView: View {
    let media: PlayableMedia
    /// Handed the downloaded file; the caller loads it into its engine and the
    /// sheet dismisses itself.
    var onPick: (ExternalSubtitle) -> Void

    @Environment(\.modelContext) private var modelContext
    /// Not `private`: the tvOS layout lives in an extension in its own file.
    @Environment(\.dismiss) var dismiss

    @State var service = OpenSubtitlesService.shared
    @State var bazarr = BazarrService.shared
    @State var openSubtitles = SubtitleSourceSearch<OnlineSubtitle>()
    @State var bazarrSearch = SubtitleSourceSearch<BazarrSubtitle>()
    /// The result currently being downloaded, from either source, so its row
    /// can show progress and a second tap can't start another download.
    @State var downloadingID: String?

    var body: some View {
        Group {
            #if os(tvOS)
                tvBody
            #else
                standardBody
            #endif
        }
        // The Bazarr library is fetched once per title; a language change only
        // filters it again. Synchronous, so it lands before the search tasks start.
        .onChange(of: media.id, initial: true) { bazarr.beginSearchSession() }
        .task(id: searchKey) {
            // Resolving the ids touches SwiftData on the main actor; the
            // searches that follow are off it.
            let lookup = SubtitleLookup.resolve(for: media.contentRef, in: modelContext)
            async let openSubtitles: Void = runOpenSubtitlesSearch(lookup)
            async let bazarr: Void = runBazarrSearch(lookup)
            _ = await (openSubtitles, bazarr)
        }
    }

    // MARK: - Shared state

    private var searchKey: SubtitleSearchKey {
        SubtitleSearchKey(mediaID: media.id, languages: service.preferredLanguages)
    }

    var languageSummary: String {
        let names = service.preferredLanguages.map { TrackLanguageMatcher.displayName(for: $0) }
        return names.isEmpty ? String(localized: "Any") : names.joined(separator: ", ")
    }

    // MARK: - Actions

    /// The OpenSubtitles API filters languages server-side, so a new selection
    /// is a new search rather than a local filter.
    private func runOpenSubtitlesSearch(_ resolved: SubtitleLookup?) async {
        guard service.isConfigured else { return }
        guard let query = resolved?.openSubtitlesQuery else {
            openSubtitles = SubtitleSourceSearch(status: .unsupported)
            return
        }
        openSubtitles = SubtitleSourceSearch(status: .searching)
        let result: SubtitleSourceSearch<OnlineSubtitle>
        do {
            result = try await SubtitleSourceSearch(items: service.search(query))
        } catch let error as OpenSubtitlesError {
            result = SubtitleSourceSearch(status: .failed(String(localized: error.message)))
        } catch {
            result = SubtitleSourceSearch(status: .failed(error.localizedDescription))
        }
        guard !Task.isCancelled else { return }
        openSubtitles = result
    }

    private func runBazarrSearch(_ resolved: SubtitleLookup?) async {
        guard bazarr.isConfigured else { return }
        guard let resolved else {
            bazarrSearch = SubtitleSourceSearch(status: .unsupported)
            return
        }
        guard let lookup = resolved.bazarrLookup else {
            bazarrSearch = Self.notInBazarrLibrary
            return
        }
        let languages = service.preferredLanguages
        if let cached = bazarr.cachedSubtitles(for: lookup, languages: languages) {
            bazarrSearch = Self.search(for: cached)
            return
        }
        bazarrSearch = SubtitleSourceSearch(status: .searching)
        let result: SubtitleSourceSearch<BazarrSubtitle>
        do {
            result = try await Self.search(for: bazarr.availableSubtitles(for: lookup, languages: languages))
        } catch {
            result = SubtitleSourceSearch(status: .failed(String(localized: error.message)))
        }
        guard !Task.isCancelled else { return }
        bazarrSearch = result
    }

    private static let notInBazarrLibrary = SubtitleSourceSearch<BazarrSubtitle>(
        emptyMessage: "Not in your Bazarr library"
    )

    private static func search(for availability: BazarrAvailability) -> SubtitleSourceSearch<BazarrSubtitle> {
        switch availability {
        case .notInLibrary: notInBazarrLibrary
        case let .subtitles(subtitles): SubtitleSourceSearch(items: subtitles)
        }
    }

    func pick(_ subtitle: OnlineSubtitle) {
        load(
            id: subtitle.id,
            label: "\(subtitle.languageName) · OpenSubtitles",
            download: { try await service.download(subtitle) },
            onError: { openSubtitles.status = .failed($0) }
        )
    }

    func pick(_ subtitle: BazarrSubtitle) {
        load(
            id: Self.downloadID(for: subtitle),
            label: "\(subtitle.languageName) · Bazarr",
            download: { try await bazarr.download(subtitle) },
            onError: { bazarrSearch.status = .failed($0) }
        )
    }

    /// Bazarr ids are hashes of the server path and OpenSubtitles ids are
    /// numbers; the prefix keeps the two apart all the same.
    static func downloadID(for subtitle: BazarrSubtitle) -> String {
        "bazarr-\(subtitle.id)"
    }

    private func load(
        id: String,
        label: String,
        download: @escaping () async throws -> URL,
        onError: @escaping (String) -> Void
    ) {
        guard downloadingID == nil else { return }
        downloadingID = id
        Task {
            defer { downloadingID = nil }
            do {
                let fileURL = try await download()
                onPick(ExternalSubtitle(id: id, label: label, fileURL: fileURL))
                dismiss()
            } catch let error as any SubtitleSourceError {
                onError(String(localized: error.message))
            } catch {
                onError(error.localizedDescription)
            }
        }
    }

    // MARK: - iOS / macOS / visionOS

    #if !os(tvOS)
        private var standardBody: some View {
            NavigationStack {
                List {
                    languageSection
                    if bazarr.isConfigured {
                        bazarrSection
                    }
                    if service.isConfigured {
                        openSubtitlesSection
                        if !service.isSignedIn {
                            OpenSubtitlesSignInSection(showsHeader: false)
                        }
                    }
                }
                .platformNavigationTitle("Subtitles")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }

        private var languageSection: some View {
            Section {
                NavigationLink {
                    SubtitleLanguagePicker()
                } label: {
                    HStack {
                        Label("Languages", systemImage: "globe")
                        Spacer()
                        Text(languageSummary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } header: {
                Text(verbatim: media.title)
            }
        }

        private var bazarrSection: some View {
            Section {
                SubtitleSourceResults(
                    search: bazarrSearch,
                    emptyText: "No subtitles in your languages",
                    isDisabled: downloadingID != nil
                ) {
                    pick($0)
                } row: { subtitle in
                    BazarrSubtitleRow(
                        subtitle: subtitle,
                        isDownloading: downloadingID == Self.downloadID(for: subtitle)
                    )
                }
            } header: {
                Text(verbatim: "Bazarr")
            }
        }

        private var openSubtitlesSection: some View {
            Section {
                SubtitleSourceResults(search: openSubtitles, isDisabled: downloadingID != nil) {
                    pick($0)
                } row: { subtitle in
                    SubtitleResultRow(subtitle: subtitle, isDownloading: downloadingID == subtitle.id)
                }
            } header: {
                Text(verbatim: "OpenSubtitles")
            } footer: {
                if let remaining = service.remainingDownloads {
                    Text("\(remaining) downloads left today.")
                }
            }
        }
    #endif
}

// MARK: - Rows (iOS / macOS / visionOS)

#if !os(tvOS)
    /// One source's hits, each a button that fetches it, or its status row.
    private struct SubtitleSourceResults<Item: Identifiable, Row: View>: View {
        let search: SubtitleSourceSearch<Item>
        var emptyText: LocalizedStringResource = "No subtitles found for this title."
        let isDisabled: Bool
        let pick: (Item) -> Void
        @ViewBuilder let row: (Item) -> Row

        var body: some View {
            if search.status == .results {
                ForEach(search.items) { item in
                    Button {
                        pick(item)
                    } label: {
                        row(item)
                    }
                    // Without this the whole row inherits the tint and every
                    // line renders blue, including the release name and count.
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                }
            } else {
                SubtitleSearchStatusRow(status: search.status, emptyText: search.emptyMessage ?? emptyText)
            }
        }
    }

    /// Every state but a result list, worded the same for both sources.
    private struct SubtitleSearchStatusRow: View {
        let status: SubtitleSearchStatus
        let emptyText: LocalizedStringResource

        var body: some View {
            switch status {
            case .searching:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching…")
                        .foregroundStyle(.secondary)
                }
            case let .failed(message):
                Text(verbatim: message)
                    .foregroundStyle(.red)
            case .unsupported:
                Text("Subtitle search is only available for movies and episodes.")
                    .foregroundStyle(.secondary)
            case .empty:
                Text(emptyText)
                    .foregroundStyle(.secondary)
            case .results:
                EmptyView()
            }
        }
    }

    private struct BazarrSubtitleRow: View {
        let subtitle: BazarrSubtitle
        let isDownloading: Bool

        var body: some View {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text(verbatim: subtitle.languageName)
                        .font(.headline)
                    ForEach(subtitle.badges) { badge in
                        Image(systemName: badge.systemImage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if isDownloading {
                    ProgressView()
                }
            }
            .contentShape(Rectangle())
        }
    }

    private struct SubtitleResultRow: View {
        let subtitle: OnlineSubtitle
        let isDownloading: Bool

        var body: some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(subtitle.languageName)
                            .font(.headline)
                        ForEach(subtitle.badges) { badge in
                            Image(systemName: badge.systemImage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !subtitle.releaseName.isEmpty {
                        Text(subtitle.releaseName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Text("\(subtitle.downloadCount) downloads")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                if isDownloading {
                    ProgressView()
                }
            }
            .contentShape(Rectangle())
        }
    }
#endif

// MARK: - Row badges

/// The at-a-glance marks on a result: hearing-impaired, forced, uploader-trusted
/// and machine/AI-translated. Shared by both layouts so the two agree on which
/// glyph means what.
nonisolated struct SubtitleBadge: Identifiable {
    let id: String
    let systemImage: String
}

extension OnlineSubtitle {
    var badges: [SubtitleBadge] {
        var badges: [SubtitleBadge] = []
        if isHearingImpaired { badges.append(SubtitleBadge(id: "cc", systemImage: "captions.bubble")) }
        if isFromTrusted { badges.append(SubtitleBadge(id: "trusted", systemImage: "checkmark.seal")) }
        if isMachineTranslated { badges.append(SubtitleBadge(id: "machine", systemImage: "wand.and.stars")) }
        return badges
    }
}

extension BazarrSubtitle {
    var badges: [SubtitleBadge] {
        var badges: [SubtitleBadge] = []
        if isHearingImpaired { badges.append(SubtitleBadge(id: "cc", systemImage: "captions.bubble")) }
        if isForced { badges.append(SubtitleBadge(id: "forced", systemImage: "exclamationmark.bubble")) }
        return badges
    }
}

// MARK: - Language picker

/// Multi-select over `OpenSubtitlesService.languages()`. Writes straight through to
/// `OpenSubtitlesService.preferredLanguages`, which persists the choice and
/// re-runs the search.
struct SubtitleLanguagePicker: View {
    // Not `private`: the tvOS layout lives in an extension in its own file.
    @State var service = OpenSubtitlesService.shared
    @State var languages: [OpenSubtitlesLanguage] = []
    @State var searchText = ""

    var body: some View {
        Group {
            #if os(tvOS)
                tvBody
            #else
                standardBody
            #endif
        }
        .task {
            languages = await service.languages()
        }
    }

    var filtered: [OpenSubtitlesLanguage] {
        let trimmed = searchText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return languages }
        return languages.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    /// Keeps at least one language selected — an empty list would ask the API
    /// for every language there is.
    func toggle(_ code: String) {
        var selection = service.preferredLanguages
        if let index = selection.firstIndex(of: code) {
            guard selection.count > 1 else { return }
            selection.remove(at: index)
        } else {
            selection.append(code)
        }
        service.preferredLanguages = selection
    }

    #if !os(tvOS)
        private var standardBody: some View {
            List {
                ForEach(filtered) { language in
                    Button {
                        toggle(language.code)
                    } label: {
                        HStack {
                            Text(language.name)
                            Spacer()
                            if service.preferredLanguages.contains(language.code) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .platformNavigationTitle("Languages")
            .searchable(text: $searchText, prompt: Text("Search languages"))
        }
    #endif
}

// MARK: - Presentation

extension View {
    /// Presents the subtitle browser for `media`. Applied by the engine
    /// views (not their controls overlays) so the sheet outlives the controls
    /// auto-hiding underneath it.
    func subtitleSearch(
        isPresented: Binding<Bool>,
        media: PlayableMedia,
        onPick: @escaping (ExternalSubtitle) -> Void
    ) -> some View {
        sheet(isPresented: isPresented) {
            SubtitleSearchView(media: media, onPick: onPick)
                // The player forces dark; a sheet raised from it inherits the
                // app appearance otherwise and flashes light over the video.
                .preferredColorScheme(.dark)
            #if os(macOS)
                // A macOS sheet is sized by its content, and a `List` has no
                // ideal height to offer — without a frame the browser opened as
                // a bare toolbar with the results collapsed to nothing, which
                // reads as "no subtitles found".
                .frame(minWidth: 460, idealWidth: 540, minHeight: 480, idealHeight: 600)
            #endif
        }
    }
}
