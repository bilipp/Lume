//
//  PersonDetailView.swift
//  Lume
//
//  A performer's page: photo, details, biography and their acting roles,
//  library titles first. Details come from TMDB when the page opens and are
//  cached for the session; library matches follow the active scope and
//  profile and are recomputed when either changes.
//

import SwiftData
import SwiftUI

struct PersonDetailView: View {
    let route: PersonRoute

    var body: some View {
        #if os(tvOS)
            TVPersonDetailView(route: route)
        #else
            PersonPage(route: route)
        #endif
    }
}

#if !os(tvOS)
    private struct PersonPage: View {
        let route: PersonRoute

        @Environment(\.modelContext) private var modelContext
        @Environment(\.catalogScope) private var catalogScope
        @Environment(\.contentRestriction) private var contentRestriction
        /// Optional so previews (which don't inject it) don't crash.
        @Environment(ProfileManager.self) private var profileManager: ProfileManager?
        @AppStorage(LibrarySettings.groupDuplicateTitlesKey)
        private var groupDuplicateTitles = LibrarySettings.groupDuplicateTitlesDefault
        @Query private var playlists: [Playlist]

        @State private var phase = PersonPagePhase.loading
        @State private var attempt = 0
        @State private var credits: PersonCredits?

        var body: some View {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: DetailMetrics.sectionSpacing) {
                        PersonHeaderView(
                            name: details?.name ?? route.name,
                            profilePath: details?.profilePath ?? route.profilePath,
                            details: details,
                            showsLinks: !isRestricted
                        )
                        .padding(.horizontal, DetailMetrics.contentPadding)

                        content
                    }
                    .frame(width: proxy.size.width, alignment: .leading)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .background(Color.detailBackground)
            .personPageChrome()
            .task(id: attempt) { await load() }
            .onChange(of: library.key) { rebuildCredits() }
        }

        /// Read from the profile, not `contentRestriction.isActive`: two
        /// restrictions that exclude the same categories compare equal, so a
        /// switch to a child profile with none restricted wouldn't update an
        /// open page.
        private var isRestricted: Bool {
            profileManager?.activeProfileIsChild ?? contentRestriction.isActive
        }

        private var details: TMDBPersonDetails? {
            phase.details
        }

        @ViewBuilder
        private var content: some View {
            switch phase {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            case .unavailable:
                EmptyView()
            case .failed:
                failure
            case let .loaded(details):
                biography(details.biography)
                    .padding(.horizontal, DetailMetrics.contentPadding)
                creditRows
            }
        }

        private var failure: some View {
            VStack(spacing: 12) {
                Text("person.error")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Retry") { attempt += 1 }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, DetailMetrics.contentPadding)
            .padding(.top, 24)
        }

        private func biography(_ text: String?) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                DetailSectionHeader(title: "person.biography")
                if let text {
                    ExpandableText(text: text, collapsedLineLimit: 6)
                } else {
                    Text("person.noBiography")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }

        @ViewBuilder
        private var creditRows: some View {
            if let credits {
                if credits.isEmpty {
                    Text("person.noCredits")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DetailMetrics.contentPadding)
                } else {
                    section(title: "person.movies", credits: credits.movies)
                    section(title: "person.series", credits: credits.series)
                }
            }
        }

        @ViewBuilder
        private func section(title: LocalizedStringKey, credits: [PersonCredits.Item]) -> some View {
            if !credits.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    DetailSectionHeader(title: title)
                        .padding(.horizontal, DetailMetrics.contentPadding)
                    PersonCreditsRow(credits: credits)
                }
            }
        }

        // MARK: - Loading

        private func load() async {
            if case .loaded = phase { return }
            phase = .loading
            guard let next = await PersonPagePhase.load(personId: route.tmdbPersonId) else { return }
            phase = next
            rebuildCredits()
        }

        // MARK: - Library matching

        private var library: PersonLibraryMatching {
            PersonLibraryMatching(
                scope: catalogScope,
                restriction: contentRestriction,
                grouped: groupDuplicateTitles,
                playlists: playlists,
                libraryOnly: isRestricted
            )
        }

        private func rebuildCredits() {
            guard let details else { return }
            credits = library.credits(for: details, in: modelContext)
        }
    }

    private extension View {
        /// The detail page it was pushed from hides the tab bar too.
        func personPageChrome() -> some View {
            #if os(iOS)
                toolbar(.hidden, for: .tabBar)
                    .navigationBarTitleDisplayMode(.inline)
            #else
                self
            #endif
        }
    }
#endif
