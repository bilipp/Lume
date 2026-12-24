//
//  PlaylistDetailView+TV.swift
//  Lume
//
//  The tvOS layout for a playlist's detail pane: the connection fields, account
//  info, stream-format and sync sections, and the edit/delete actions. Split out
//  of PlaylistDetailView to keep that file within the project's line-count cap.
//

import SwiftUI

#if os(tvOS)

    extension PlaylistDetailView {
        /// Rendered *inline* inside the Settings detail pane (next to the sidebar),
        /// not pushed full-screen. A push hides the TabView's header tab bar and
        /// strands focus once the content scrolls — keeping it in the pane means
        /// the sidebar and tab bar stay one "Left"/"Up" away at all times. The
        /// enclosing pane supplies the ScrollView, background, and width framing.
        var tvBody: some View {
            VStack(alignment: .leading, spacing: 32) {
                Text(playlist.name)
                    .font(.system(size: 34, weight: .bold))
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                tvServerSection
                tvAccountSection
                tvStreamFormatSection
                tvUserAgentSection
                tvSyncSection
                tvActionsSection
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Menu while editing discards the edits, like Cancel; otherwise
            // Settings backs out to the playlist list.
            .onExitCommand(perform: isEditing ? { cancelEditing() } : nil)
            .alert("Delete Playlist", isPresented: $showDeleteConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { deletePlaylist() }
            } message: {
                Text("All synced content for this playlist will also be removed.")
            }
            .alert("Change registered identity?", isPresented: $showIdentityConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Save changes", role: .destructive) { persistChanges() }
            } message: {
                Text("Changing a registered identity or account may prevent access. Only save values already authorized by your provider. The previous session will be discarded.")
            }
            .alert("Identity could not be saved", isPresented: Binding(
                get: { identityError != nil }, set: { if !$0 { identityError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(identityError ?? "")
            }
            .fullScreenCover(isPresented: $showSync) {
                SyncActivityView(playlist: playlist)
            }
            .paywall(isPresented: $showPaywall, highlight: .multiplePlaylists)
        }

        var tvServerSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                TVSettingsSectionLabel(connectionSectionTitle)

                if isEditing {
                    tvServerEditingFields
                } else {
                    tvServerReadOnlyRows
                    if isStalker, playlist.stalkerIdentityRequired {
                        Text("Advanced values are device-local. Enter the Stalker identity in Edit on this Apple TV before connecting.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                            .padding(.top, 4)
                    }
                }
            }
        }

        private var tvServerEditingFields: some View {
            VStack(spacing: 18) {
                TVSettingsField(title: "Name", placeholder: "Name", text: $editName, contentType: .name)
                TVSettingsField(title: serverURLFieldTitle, placeholder: serverURLFieldTitle, text: $editServerURL, contentType: .URL)
                if isM3U {
                    TVSettingsField(title: "EPG URL (optional)", placeholder: "EPG URL", text: $editEPGURL, contentType: .URL)
                } else if isStalker {
                    TVSettingsField(title: "MAC Address", placeholder: "00:1A:79:xx:xx:xx", text: $editMacAddress, contentType: nil)
                    TVSettingsField(title: "Username (optional)", placeholder: "Username", text: $editUsername, contentType: .username)
                    TVSettingsField(title: "Password (optional)", placeholder: "Password", text: $editPassword, isSecure: true, contentType: .password)
                    StalkerIdentitySection(identity: $editStalkerIdentity)
                } else if isWebDAV {
                    TVSettingsField(title: "Username (optional)", placeholder: "Username", text: $editUsername, contentType: .username)
                    TVSettingsField(title: "Password (optional)", placeholder: "Password", text: $editPassword, isSecure: true, contentType: .password)
                } else if isMediaServer {
                    TVSettingsField(title: "Username", placeholder: "Username", text: $editUsername, contentType: .username)
                    TVSettingsField(title: "Password", placeholder: "Password", text: $editPassword, isSecure: true, contentType: .password)
                } else if isPlex {
                    // A Plex playlist can be credential-free, so both
                    // rows stay optional here too.
                    TVSettingsField(title: "Username (optional)", placeholder: "Username", text: $editUsername, contentType: .username)
                    TVSettingsField(title: "Password or token (optional)", placeholder: "Password", text: $editPassword, isSecure: true, contentType: .password)
                } else {
                    TVSettingsField(title: "Username", placeholder: "Username", text: $editUsername, contentType: .username)
                    TVSettingsField(title: "Password", placeholder: "Password", text: $editPassword, isSecure: true, contentType: .password)
                }
            }
        }

        private var tvServerReadOnlyRows: some View {
            VStack(spacing: 2) {
                TVSettingsValueRow("Name", value: playlist.name)
                TVSettingsValueRow(serverURLFieldTitle) {
                    Text(playlist.displayURL)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if isM3U {
                    TVSettingsValueRow("EPG URL") {
                        Text(playlist.epgURL ?? String(localized: "None"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } else if isStalker {
                    TVSettingsValueRow("MAC Address", value: playlist.macAddress ?? "")
                    if !playlist.username.isEmpty {
                        TVSettingsValueRow("Username", value: playlist.username)
                    }
                    if playlist.stalkerIdentityRequired {
                        TVSettingsValueRow(
                            "Advanced Stalker identity",
                            value: playlist.stalkerIdentityReference == nil
                                ? String(localized: "Required on this Apple TV")
                                : String(localized: "Configured on this device")
                        )
                    }
                } else if isWebDAV {
                    // A WebDAV share can be anonymous, so each credential
                    // row only appears when there is something to show.
                    if !playlist.username.isEmpty {
                        TVSettingsValueRow("Username", value: playlist.username)
                    }
                    if !playlist.password.isEmpty {
                        TVSettingsValueRow("Password") { Text("••••••••") }
                    }
                } else if isMediaServer {
                    TVSettingsValueRow("Username", value: playlist.username)
                    TVSettingsValueRow("Password") { Text("••••••••") }
                } else if isPlex {
                    if !playlist.username.isEmpty {
                        TVSettingsValueRow("Username", value: playlist.username)
                    }
                    if playlist.plexAccessToken?.isEmpty == false {
                        TVSettingsValueRow("Token") { Text("••••••••") }
                    }
                } else {
                    TVSettingsValueRow("Username", value: playlist.username)
                    TVSettingsValueRow("Password") { Text("••••••••") }
                }
                TVSettingsValueRow("Added") { Text(playlist.addedAt, style: .date) }
            }
        }

        @ViewBuilder
        var tvAccountSection: some View {
            if let status = playlist.userStatus {
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Account")

                    VStack(spacing: 2) {
                        TVSettingsValueRow("Status", value: status)
                        if let expDate = playlist.expDate {
                            TVSettingsValueRow("Expires") {
                                Text(formattedExpiry(expDate))
                                    .foregroundStyle(isExpired(expDate) ? .red : .secondary)
                            }
                        }
                        if let maxConn = playlist.maxConnections {
                            TVSettingsValueRow("Max Connections", value: maxConn)
                        }
                        if let activeConn = playlist.activeConnections {
                            TVSettingsValueRow("Active Connections", value: activeConn)
                        }
                    }
                }
            }
        }

        @ViewBuilder
        var tvStreamFormatSection: some View {
            if playlist.supportsStreamFormatChoice {
                VStack(alignment: .leading, spacing: 8) {
                    TVSettingsSectionLabel("Playback")

                    TVOptionCycleRow(
                        title: "Live Stream Format",
                        valueLabel: playlist.streamFormat.displayName
                    ) {
                        playlist.streamFormat = playlist.streamFormat.next
                    }

                    Text(streamFormatFooter)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 4)
                }
            }
        }

        @ViewBuilder
        var tvUserAgentSection: some View {
            if playlist.supportsCustomUserAgent {
                VStack(alignment: .leading, spacing: 8) {
                    // The edit field carries its own "User-Agent" title.
                    if !isEditing {
                        TVSettingsSectionLabel("User-Agent")
                    }

                    if isEditing {
                        VStack(spacing: 18) {
                            TVUserAgentField(text: $editUserAgent)
                            Button("Reset") { editUserAgent = "" }
                                .buttonStyle(TVSettingsRowButtonStyle())
                        }
                    } else {
                        TVSettingsValueRow("User-Agent") {
                            if let userAgent = playlist.userAgent {
                                Text(verbatim: userAgent)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Text("Default")
                            }
                        }
                    }

                    Text(userAgentFooter)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                        .padding(.top, 4)
                }
            }
        }

        var tvSyncSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                TVSettingsSectionLabel("Sync")

                VStack(spacing: 2) {
                    Button {
                        playlist.syncEnabled.toggle()
                    } label: {
                        HStack(spacing: 16) {
                            Text("Sync Enabled")
                            Spacer(minLength: 0)
                            Text(playlist.syncEnabled ? "On" : "Off")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(TVSettingsRowButtonStyle())

                    // Unconditional — see the iOS pane: the states worth
                    // reading were the ones that used to render as no row.
                    TVSettingsValueRow("Status") {
                        HStack(spacing: 8) {
                            if syncState == .syncing {
                                ProgressView()
                            }
                            Text(statusLabel)
                                .foregroundStyle(syncState.tint)
                        }
                    }

                    if let lastSync = syncState.lastSyncDate {
                        TVSettingsValueRow("Last Synced") {
                            Text(lastSync, style: .relative)
                        }
                    }

                    Button("Sync Now") { requestSync() }
                        .buttonStyle(TVSettingsRowButtonStyle())

                    if isStalker {
                        Button("Download Full Catalog") { requestSync(full: true) }
                            .buttonStyle(TVSettingsRowButtonStyle())
                            .disabled(playlist.syncStatus == .syncing)
                    }
                }

                if isStalker {
                    Text("""
                    Movies and series load as you browse — nothing is prefetched. \
                    Download the full catalog to make everything available offline and \
                    searchable at once; this can take a while on large portals.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                    .padding(.top, 4)
                }
            }
        }

        var tvActionsSection: some View {
            VStack(spacing: 2) {
                if isEditing {
                    Button("Done") { saveChanges() }
                        .buttonStyle(TVSettingsRowButtonStyle())
                    Button("Cancel") { cancelEditing() }
                        .buttonStyle(TVSettingsRowButtonStyle())
                } else {
                    Button("Edit Playlist") { startEditing() }
                        .buttonStyle(TVSettingsRowButtonStyle())
                    Button("Delete Playlist") { showDeleteConfirmation = true }
                        .buttonStyle(TVSettingsRowButtonStyle(isDestructive: true))
                }
            }
            .padding(.top, 12)
        }
    }

#endif
