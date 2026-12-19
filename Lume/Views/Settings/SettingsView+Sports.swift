//
//  SettingsView+Sports.swift
//  Lume
//
//  The Sports settings page behind the root Sports row: followed teams, Hide
//  Scores and a manual refresh. Without Lume Pro, the teams and refresh rows open
//  the paywall instead. The tab switch lives in Library › Tabs. tvOS
//  reaches the equivalent controls through `TVSportsSettingsPane`
//  (SettingsView+TVComponents), so this page is iOS / macOS / visionOS only.
//

import SwiftUI

#if !os(tvOS)

    struct SportsSettingsView: View {
        @AppStorage(SportsSyncService.hideScoresKey) private var hideScores = false
        @State private var sync = SportsSyncService.shared
        @State private var showingManageTeams = false
        @State private var showPaywall = false

        private var isUnlocked: Bool {
            SportsEntitlement.allowsRequests
        }

        var body: some View {
            Form {
                teamsSection
                scoresSection
                refreshSection
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Sports")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .sheet(isPresented: $showingManageTeams) {
                    ManageTeamsSheet()
                }
                .paywall(isPresented: $showPaywall, highlight: .sportsHub)
        }

        private var teamsSection: some View {
            Section {
                Button {
                    if isUnlocked {
                        showingManageTeams = true
                    } else {
                        showPaywall = true
                    }
                } label: {
                    HStack {
                        Label("Manage Teams", systemImage: "person.2.badge.plus")
                        if !isUnlocked {
                            PremiumBadge()
                        }
                    }
                }
            } header: {
                Text("Following")
            }
        }

        private var scoresSection: some View {
            Section {
                Toggle("Hide Scores", isOn: $hideScores)
            } footer: {
                Text("Fixture cards and game details leave out scores and results, along with the match timeline and stats.")
            }
        }

        private var refreshSection: some View {
            Section {
                Button {
                    if isUnlocked {
                        sync.syncNow()
                    } else {
                        showPaywall = true
                    }
                } label: {
                    HStack {
                        Label("Refresh Now", systemImage: "arrow.triangle.2.circlepath")
                        if !isUnlocked {
                            PremiumBadge()
                        }
                        if sync.isSyncing {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(sync.isSyncing)
            } header: {
                Text("Sports Data")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fixtures, live scores and standings refresh whenever you open Home or the Sports tab, and every minute while they're on screen.")
                    Text(lastRefreshText)
                    Text("Scores and schedules provided by \(SportsSource.creditList)")
                }
            }
        }

        private var lastRefreshText: String {
            guard let last = sync.lastRefresh else {
                return String(localized: "Sports haven't refreshed yet.")
            }
            let relative = last.formatted(.relative(presentation: .named))
            return String(localized: "Last refreshed \(relative)")
        }
    }

#endif
