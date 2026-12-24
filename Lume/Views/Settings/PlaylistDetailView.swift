import SwiftData
import SwiftUI

struct PlaylistDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AutoSyncQueue.self) private var autoSyncQueue: AutoSyncQueue?
    @Environment(CloudSyncCoordinator.self) private var cloudSync: CloudSyncCoordinator?
    @Bindable var playlist: Playlist
    /// Held here rather than read inside `playlist.syncState` so changing the
    /// frequency in Settings re-renders the Status row (it decides `.overdue`).
    @AppStorage(SyncFrequency.storageKey)
    private var syncFrequencyRaw: String = SyncFrequency.defaultValue.rawValue
    /// Whether this playlist is on screen — selected, or a member of the
    /// Combined selection — decides between "Sync due" and "Syncs when
    /// selected": auto-sync only refreshes the playlists on screen.
    @Environment(\.catalogScope) private var catalogScope
    /// Every playlist, for the free plan's lock (only the oldest is unlocked).
    @Query private var playlists: [Playlist]

    /// This playlist's sync condition, shared by the Status row and the
    /// `Last Synced` line below it so the two can never disagree.
    ///
    /// Not `private`: the tvOS pane in PlaylistDetailView+TV (separate file)
    /// renders the same two rows from it.
    var syncState: PlaylistSyncState {
        PlaylistSyncState.resolve(
            syncEnabled: playlist.syncEnabled,
            status: playlist.syncStatus,
            lastSyncDate: playlist.lastSyncDate,
            isActive: catalogScope.playlistIDs.contains(playlist.id),
            frequency: SyncFrequency.resolve(syncFrequencyRaw)
        )
    }

    /// tvOS: called to leave this detail when it is shown inline in the Settings
    /// detail pane (e.g. after deleting the playlist, whose object then becomes
    /// invalid). Unused on iOS/macOS, where the view is pushed and `dismiss()`
    /// pops it.
    var onClose: (() -> Void)?

    @State var isEditing = false
    @State var editName = ""
    @State var editServerURL = ""
    @State var editUsername = ""
    @State var editPassword = ""
    @State var editEPGURL = ""
    @State var editMacAddress = ""
    @State var editStalkerIdentity = StalkerIdentity()
    @State var originalStalkerIdentity = StalkerIdentity()
    @State var showIdentityConfirmation = false
    @State var identityError: String?
    @State var identityLoaded = true
    @State var editUserAgent = ""
    @State var showDeleteConfirmation = false
    @State var showSync = false
    @State var showPaywall = false

    /// Locked by the free plan (see `[Playlist].isLocked`): a sync would fetch
    /// a catalog nothing can show, so Sync Now opens the paywall instead.
    var isLocked: Bool {
        playlists.isLocked(playlist)
    }

    /// The Status line. The plan's lock outranks every sync state — none of
    /// them can change while it holds.
    var statusLabel: LocalizedStringResource {
        isLocked
            ? LocalizedStringResource(
                "playlist.status.locked",
                defaultValue: "Requires Lume Pro",
                comment: "Status of a playlist the free plan can't use: it includes only the first playlist added."
            )
            : syncState.statusLabel
    }

    /// Sync Now and Download Full Catalog, or the paywall for a locked
    /// playlist. The sync starts behind the app; the sheet only reports it.
    func requestSync(full: Bool = false) {
        if isLocked {
            showPaywall = true
        } else {
            autoSyncQueue?.sync(playlist, full: full, context: modelContext)
            showSync = true
        }
    }

    var isM3U: Bool {
        playlist.sourceType == .m3u
    }

    var isStalker: Bool {
        playlist.sourceType == .stalker
    }

    var isWebDAV: Bool {
        playlist.sourceType == .webdav
    }

    /// Jellyfin, Emby and Silo: one login form, one stored session.
    var isMediaServer: Bool {
        MediaServerFlavor(sourceType: playlist.sourceType) != nil
    }

    var isPlex: Bool {
        playlist.sourceType == .plex
    }

    /// The localized section heading for the connection fields.
    var connectionSectionTitle: LocalizedStringKey {
        switch playlist.sourceType {
        case .xtream: "Server"
        case .m3u: "M3U Playlist"
        case .stalker: "Stalker Portal"
        case .webdav: "WebDAV Share"
        case .jellyfin: "Jellyfin Server"
        case .emby: "Emby Server"
        case .plex: "Plex Server"
        case .silo: "Silo Server"
        }
    }

    var body: some View {
        #if os(tvOS)
            tvBody
        #else
            formBody
        #endif
    }

    #if !os(tvOS)
        private var formBody: some View {
            Form {
                if isEditing {
                    editingSection
                    if isStalker {
                        StalkerIdentitySection(identity: $editStalkerIdentity)
                        Section {
                            StalkerProfileImportButton { profile in
                                editName = profile.displayName
                                editServerURL = profile.portalURL
                                editMacAddress = profile.mac
                                editUsername = ""
                                editPassword = ""
                                editStalkerIdentity = profile.identity
                            }
                        }
                    }
                } else {
                    readOnlySection
                    if isStalker, playlist.stalkerIdentityRequired {
                        Section("Advanced Stalker identity") {
                            Text("Advanced values are device-local. Enter or import the Stalker identity separately on each device before connecting.")
                        }
                    }
                }

                if let status = playlist.userStatus {
                    Section("Account") {
                        LabeledContent("Status", value: status)
                        if let expDate = playlist.expDate {
                            LabeledContent("Expires") {
                                Text(formattedExpiry(expDate))
                                    .foregroundStyle(isExpired(expDate) ? .red : .secondary)
                            }
                        }
                        if let maxConn = playlist.maxConnections {
                            LabeledContent("Max Connections", value: maxConn)
                        }
                        if let activeConn = playlist.activeConnections {
                            LabeledContent("Active Connections", value: activeConn)
                        }
                    }
                }

                if playlist.supportsStreamFormatChoice {
                    streamFormatSection
                }

                if playlist.supportsCustomUserAgent {
                    userAgentSection
                }

                syncSection

                Section {
                    Button("Delete Playlist", role: .destructive) {
                        showDeleteConfirmation = true
                    }
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle(playlist.name)
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        if isEditing {
                            Button("Done") { saveChanges() }
                        } else {
                            Button("Edit") { startEditing() }
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        if isEditing {
                            Button("Cancel") { cancelEditing() }
                        }
                    }
                }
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
                .sheet(isPresented: $showSync) {
                    SyncActivityView(playlist: playlist)
                }
                .paywall(isPresented: $showPaywall, highlight: .multiplePlaylists)
        }
    #endif

    #if !os(tvOS)

        // MARK: - Server Section (Read-only)

        private var readOnlySection: some View {
            Section(connectionSectionTitle) {
                LabeledContent("Name", value: playlist.name)
                LabeledContent(serverURLFieldTitle) {
                    Text(playlist.displayURL)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                if isM3U {
                    LabeledContent("EPG URL") {
                        Text(playlist.epgURL ?? String(localized: "None"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                } else if isStalker {
                    LabeledContent("MAC Address", value: playlist.macAddress ?? "")
                    if !playlist.username.isEmpty {
                        LabeledContent("Username", value: playlist.username)
                    }
                } else if isWebDAV {
                    // A WebDAV share can be anonymous, so each credential row
                    // only appears when there is something to show.
                    if !playlist.username.isEmpty {
                        LabeledContent("Username", value: playlist.username)
                    }
                    if !playlist.password.isEmpty {
                        LabeledContent("Password") {
                            Text("\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    LabeledContent("Username", value: playlist.username)
                    LabeledContent("Password") {
                        Text("••••••••")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Added") {
                    Text(playlist.addedAt, style: .date)
                        .foregroundStyle(.secondary)
                }
            }
        }

        // MARK: - Server Section (Editing)

        private var editingSection: some View {
            Section(connectionSectionTitle) {
                TextField("Name", text: $editName)
                TextField(serverURLFieldTitle, text: $editServerURL)
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                #endif
                    .autocorrectionDisabled()
                    .textContentType(.URL)
                if isM3U {
                    TextField("EPG URL (optional)", text: $editEPGURL)
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    #endif
                        .autocorrectionDisabled()
                        .textContentType(.URL)
                } else if isStalker {
                    TextField("MAC Address", text: $editMacAddress)
                    #if os(iOS)
                        .textInputAutocapitalization(.characters)
                    #endif
                        .autocorrectionDisabled()
                    TextField("Username (optional)", text: $editUsername)
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                        .autocorrectionDisabled()
                        .textContentType(.username)
                    SecureField("Password (optional)", text: $editPassword)
                        .textContentType(.password)
                } else if isWebDAV {
                    TextField("Username (optional)", text: $editUsername)
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                        .autocorrectionDisabled()
                        .textContentType(.username)
                    SecureField("Password (optional)", text: $editPassword)
                        .textContentType(.password)
                } else {
                    TextField("Username", text: $editUsername)
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                        .autocorrectionDisabled()
                        .textContentType(.username)
                    SecureField("Password", text: $editPassword)
                        .textContentType(.password)
                }
            }
        }

        // MARK: - Stream Format Section

        private var streamFormatSection: some View {
            Section {
                Picker("Live Stream Format", selection: $playlist.streamFormat) {
                    ForEach(PlaylistStreamFormat.allCases) { format in
                        Text(verbatim: format.displayName).tag(format)
                    }
                }
            } header: {
                Text("Playback")
            } footer: {
                Text(streamFormatFooter)
            }
        }

        // MARK: - Sync Section

        private var syncSection: some View {
            Section {
                Toggle("Sync Enabled", isOn: $playlist.syncEnabled)

                // Unconditional: "never synced" and "last sync failed" are the
                // two states most worth reading here, and both used to render
                // as no row at all.
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        if syncState == .syncing {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(statusLabel)
                            .foregroundStyle(syncState.tint)
                    }
                }

                if let lastSync = syncState.lastSyncDate {
                    LabeledContent("Last Synced") {
                        Text(lastSync, style: .relative)
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Sync Now") {
                    requestSync()
                }

                if isStalker {
                    Button("Download Full Catalog") {
                        requestSync(full: true)
                    }
                    .disabled(playlist.syncStatus == .syncing)
                }
            } header: {
                Text("Sync")
            } footer: {
                if isStalker {
                    // The portal serves ~14 items per request with no bulk
                    // endpoint, so a default sync only loads the newest titles;
                    // the full catalog is opt-in because it can take a while.
                    Text("""
                    Movies and series load as you browse — nothing is prefetched. \
                    Download the full catalog to make everything available offline and \
                    searchable at once; this can take a while on large portals.
                    """)
                }
            }
        }
    #endif

    /// Explains the stream-format choice. m3u playlists carry their own URLs, so
    /// the wording there is about rewriting them rather than picking a default.
    var streamFormatFooter: LocalizedStringKey {
        isM3U
            ? "Automatic plays channels at the URL the playlist lists. Choose HLS or MPEG-TS to request that container instead; channels served through another kind of URL are unaffected."
            : """
            Automatic requests live channels as HLS, or as MPEG-TS when the account only allows that. \
            Choose MPEG-TS if channels stutter, refuse to start, or drop out — servers often serve one \
            container more reliably than the other.
            """
    }

    /// Field label for the primary URL, shared across the iOS/macOS and tvOS
    /// layouts — its wording depends on the playlist's source type.
    var serverURLFieldTitle: LocalizedStringKey {
        switch playlist.sourceType {
        case .xtream: "Server URL"
        case .m3u: "Playlist URL"
        case .stalker: "Portal URL"
        case .webdav: "Share URL"
        case .jellyfin, .emby, .plex, .silo: "Server URL"
        }
    }
}

// MARK: - Actions

extension PlaylistDetailView {
    func cancelEditing() {
        withAnimation { isEditing = false }
    }

    func persistChanges() {
        let oldKey = isStalker ? StalkerClient.Configuration(playlist: playlist).sessionKey : nil
        let oldReference = playlist.stalkerIdentityReference
        let oldRequired = playlist.stalkerIdentityRequired
        let newReference: String?
        do {
            newReference = isStalker ? try prepareStalkerIdentity() : nil
        } catch {
            identityError = error.localizedDescription
            return
        }
        playlist.name = editName.trimmingCharacters(in: .whitespacesAndNewlines)
        playlist.serverURL = UserEnteredURL.withDefaultScheme(editServerURL)
        if isM3U {
            let epgURL = UserEnteredURL.withDefaultScheme(editEPGURL)
            playlist.epgURL = epgURL.isEmpty ? nil : epgURL
        } else if isStalker {
            playlist.macAddress = StalkerMAC.normalize(editMacAddress)
            playlist.username = editUsername
            playlist.password = editPassword
        } else if isWebDAV {
            playlist.username = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            playlist.password = editPassword
        } else if isMediaServer {
            playlist.username = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            playlist.password = editPassword
            // The stored session belongs to the previous address/credentials:
            // drop it and let the next sync log in again.
            playlist.jellyfinAccessToken = nil
            playlist.jellyfinUserId = nil
            playlist.resolvesSourcesOnDemand = nil
        } else if isPlex {
            playlist.username = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            playlist.password = editPassword
            // Same reasoning as above — and a Plex playlist may legitimately
            // have no token, so the next sync re-resolves one only if the
            // credentials it now holds call for it.
            playlist.plexAccessToken = nil
        } else {
            playlist.username = editUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            playlist.password = editPassword
        }
        if playlist.supportsCustomUserAgent {
            playlist.userAgent = Playlist.sanitizedUserAgent(editUserAgent)
        }
        playlist.lastUpdated = Date()
        // Keep the playlist's EPG source in step with its (possibly changed)
        // guide URL / credentials.
        EPGSourceReconciler.apply(playlist, in: modelContext)
        do {
            try modelContext.save()
        } catch {
            rollbackStalkerIdentitySave(newReference: newReference, oldReference: oldReference, oldRequired: oldRequired)
            identityError = String(localized: "The playlist could not be saved. Try again before leaving Edit.")
            return
        }
        finishStalkerIdentitySave(oldReference: oldReference, oldKey: oldKey)
        withAnimation { isEditing = false }
    }

    func deletePlaylist() {
        // Route through the sync engine so the deletion also clears the
        // CloudKit mirror and shadow baseline — deleting on the view context
        // alone leaves a surviving mirror that resurrects the last playlist
        // (#136). Previews have no coordinator; local-only deletion is fine.
        if let cloudSync {
            let id = playlist.id
            Task { await cloudSync.deletePlaylist(id: id) }
        } else {
            PlaylistDeletion.delete(playlist, in: modelContext)
        }
        #if os(tvOS)
            onClose?()
        #else
            dismiss()
        #endif
    }
}

// MARK: - Helpers

extension PlaylistDetailView {
    func formattedExpiry(_ raw: String) -> String {
        if let timestamp = TimeInterval(raw) {
            let date = Date(timeIntervalSince1970: timestamp)
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return raw
    }

    func isExpired(_ raw: String) -> Bool {
        guard let timestamp = TimeInterval(raw) else { return false }
        let date = Date(timeIntervalSince1970: timestamp)
        return date < Date()
    }
}

#Preview("With Account Info") {
    let container = previewContainer()
    let playlist = PreviewData.samplePlaylist
    return NavigationStack {
        PlaylistDetailView(playlist: playlist)
    }
    .modelContainer(container)
}

#Preview("No Account Info") {
    let container = previewContainer()
    let playlist = PreviewData.samplePlaylist
    playlist.userStatus = nil
    playlist.expDate = nil
    playlist.maxConnections = nil
    playlist.activeConnections = nil
    return NavigationStack {
        PlaylistDetailView(playlist: playlist)
    }
    .modelContainer(container)
}

#Preview("No Sync") {
    let container = previewContainer()
    let playlist = PreviewData.samplePlaylist
    playlist.lastSyncDate = nil
    playlist.syncEnabled = false
    return NavigationStack {
        PlaylistDetailView(playlist: playlist)
    }
    .modelContainer(container)
}
