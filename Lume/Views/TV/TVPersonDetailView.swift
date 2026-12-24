//
//  TVPersonDetailView.swift
//  Lume
//
//  The tvOS person page: photo and life details, the biography, then the
//  performer's library titles only (a dimmed poster outside the library could
//  not be reached with the remote). No external links on tvOS.
//

#if os(tvOS)

    import SwiftData
    import SwiftUI

    struct TVPersonDetailView: View {
        let route: PersonRoute

        private enum FocusTarget: Hashable {
            case header
            case biography
            case retry
        }

        @Environment(\.modelContext) private var modelContext
        @Environment(\.catalogScope) private var catalogScope
        @Environment(\.contentRestriction) private var contentRestriction
        @AppStorage(LibrarySettings.groupDuplicateTitlesKey)
        private var groupDuplicateTitles = LibrarySettings.groupDuplicateTitlesDefault
        @Query private var playlists: [Playlist]

        @State private var phase = PersonPagePhase.loading
        @State private var attempt = 0
        @State private var movies: [PersonCredits.Item] = []
        @State private var series: [PersonCredits.Item] = []
        @FocusState private var focus: FocusTarget?

        var body: some View {
            Group {
                if case .loading = phase {
                    // Focusable so the Menu button keeps working while loading.
                    TVDetailLoadingView(title: route.name)
                        .focusable()
                        .transition(.opacity)
                } else {
                    content
                        .transition(.opacity)
                }
            }
            .background(Color.black)
            .ignoresSafeArea()
            // There is no hero for the tab bar to float over; it would cover the name.
            .toolbar(.hidden, for: .tabBar)
            .task(id: attempt) { await load() }
            .onChange(of: library.key) { rebuildRails() }
        }

        private var details: TMDBPersonDetails? {
            phase.details
        }

        private var biography: String? {
            details?.biography
        }

        private var hasRails: Bool {
            !movies.isEmpty || !series.isEmpty
        }

        /// The header takes focus only when nothing else on the page can, so
        /// the page always has a focused element.
        private var headerTakesFocus: Bool {
            switch phase {
            case .unavailable: true
            case .loaded: biography == nil && !hasRails
            case .loading, .failed: false
            }
        }

        /// Nil leaves focus to the first rail, the first focusable element.
        private var preferredFocus: FocusTarget? {
            if case .failed = phase { return .retry }
            if biography != nil { return .biography }
            return headerTakesFocus ? .header : nil
        }

        private var content: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: TVDetailMetrics.sectionSpacing) {
                    header

                    switch phase {
                    case .loading, .unavailable:
                        EmptyView()
                    case .failed:
                        failure
                    case .loaded:
                        biographySection
                        rails
                    }
                }
                .padding(.top, 90)
                .padding(.bottom, 100)
            }
            .scrollClipDisabled()
            .defaultFocus($focus, preferredFocus)
            .onAppear { focus = preferredFocus }
        }

        // MARK: - Header

        private var header: some View {
            HStack(alignment: .top, spacing: 56) {
                photo

                VStack(alignment: .leading, spacing: 18) {
                    Text(verbatim: details?.name ?? route.name)
                        .font(.system(size: 56, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)

                    if let department = details?.knownForDepartment {
                        PersonPageFormat.departmentText(department)
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    }

                    if !facts.isEmpty {
                        TVMetaColumn(items: facts)
                            .padding(.top, 12)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, TVDetailMetrics.horizontalInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .focusable(headerTakesFocus)
            .focused($focus, equals: .header)
            .focusSection()
        }

        private var photo: some View {
            let profilePath = details?.profilePath ?? route.profilePath
            return ProfileImage(
                path: profilePath,
                size: "h632",
                maxPixelSize: TVDetailMetrics.posterCardHeight * 1.25,
                placeholderFill: Color.white.opacity(0.08),
                iconFont: .system(size: 72),
                iconStyle: Color.white.opacity(0.5)
            )
            .frame(width: TVDetailMetrics.posterCardWidth * 1.25, height: TVDetailMetrics.posterCardHeight * 1.25)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
        }

        private var facts: [TVMetaItem] {
            guard let details else { return [] }
            return PersonPageFormat.facts(for: details).map { TVMetaItem(label: $0.label, value: $0.value) }
        }

        // MARK: - Sections

        private var biographySection: some View {
            VStack(alignment: .leading, spacing: 22) {
                TVSectionHeader(title: "person.biography")
                if let biography {
                    TVAboutText(text: biography, collapsedLineLimit: 6)
                        .focused($focus, equals: .biography)
                } else {
                    Text("person.noBiography")
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, TVDetailMetrics.horizontalInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        }

        @ViewBuilder
        private var rails: some View {
            if hasRails {
                if !movies.isEmpty {
                    rail(title: "person.movies", entries: movies)
                }
                if !series.isEmpty {
                    rail(title: "person.series", entries: series)
                }
            } else {
                Text("person.noLibraryTitles")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, TVDetailMetrics.horizontalInset)
            }
        }

        private func rail(title: LocalizedStringKey, entries: [PersonCredits.Item]) -> some View {
            TVRail(title: title, items: entries) { rail in
                if let item = rail.item {
                    TVPosterLink(
                        item: item,
                        title: rail.entry.title,
                        imageURL: TMDBClient.posterURL(rail.entry.posterPath),
                        subtitle: rail.entry.character
                    )
                }
            }
        }

        private var failure: some View {
            VStack(spacing: 28) {
                Text("person.error")
                    .font(.system(size: 30))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                Button("Retry") { attempt += 1 }
                    .focused($focus, equals: .retry)
            }
            .padding(.horizontal, TVDetailMetrics.horizontalInset)
            .frame(maxWidth: .infinity)
            .focusSection()
        }

        // MARK: - Loading

        private func load() async {
            if case .loaded = phase { return }
            withAnimation(.easeInOut(duration: 0.3)) { phase = .loading }
            guard let next = await PersonPagePhase.load(personId: route.tmdbPersonId) else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                phase = next
                rebuildRails()
            }
        }

        // MARK: - Library matching

        private var library: PersonLibraryMatching {
            PersonLibraryMatching(
                scope: catalogScope,
                restriction: contentRestriction,
                grouped: groupDuplicateTitles,
                playlists: playlists,
                libraryOnly: true
            )
        }

        private func rebuildRails() {
            guard let details else { return }
            let credits = library.credits(for: details, in: modelContext)
            movies = credits.movies
            series = credits.series
        }
    }

#endif
