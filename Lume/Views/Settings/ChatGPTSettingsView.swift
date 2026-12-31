//
//  ChatGPTSettingsView.swift
//  Lume
//
//  Settings screen for connecting a ChatGPT account via OAuth, checking
//  connection health, viewing privacy guarantees, and signing out.
//

#if !os(tvOS)

    import SwiftUI

    struct ChatGPTSettingsView: View {
        @State private var auth = ChatGPTAuth.shared
        @State private var activeTask: Task<Void, Never>?
        @State private var showSignOutConfirmation = false

        var body: some View {
            Form {
                accountSection
                privacySection
                usageSection
            }
            .formStyle(.grouped)
            .platformNavigationTitle("ChatGPT")
            .onAppear { auth.loadFromKeychain() }
            .onDisappear { activeTask?.cancel() }
            .confirmationDialog(
                "Sign out of ChatGPT?",
                isPresented: $showSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) {
                    run { try await auth.signOut() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes your ChatGPT session from this Mac's Keychain.")
            }
        }

        // MARK: - Account Section

        private var accountSection: some View {
            Section {
                statusRow

                if auth.isSignedIn {
                    connectedActions
                } else {
                    signInActions
                }

                if let testMessage = auth.lastTestMessage {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: auth.lastTestSucceeded == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(auth.lastTestSucceeded == true ? .green : .orange)
                        Text(testMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = auth.lastError, !error.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
            } header: {
                Text("Account")
            } footer: {
                if !auth.isSignedIn {
                    Text("Sign in with an eligible ChatGPT plan in your browser. Connecting your account never uploads your library.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private var statusRow: some View {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(statusColor.opacity(0.16))
                        .frame(width: 36, height: 36)
                    Image(systemName: statusSymbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(statusColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.headline)
                    if let subtitle = statusSubtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if auth.isBusy || auth.isTestingConnection {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 2)
        }

        @ViewBuilder
        private var signInActions: some View {
            HStack(spacing: 10) {
                Button {
                    run { try await auth.signIn() }
                } label: {
                    Label("Sign In with ChatGPT", systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
                .disabled(auth.isBusy)

                if auth.isBusy {
                    Button("Cancel") {
                        auth.cancelSignIn()
                        activeTask?.cancel()
                    }
                }
            }
        }

        @ViewBuilder
        private var connectedActions: some View {
            Button {
                run { _ = await auth.testConnection() }
            } label: {
                Label("Test Connection", systemImage: "bolt.horizontal.circle")
            }
            .disabled(auth.isBusy || auth.isTestingConnection)

            Button {
                run { try await auth.signIn() }
            } label: {
                Label("Reconnect Account", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(auth.isBusy || auth.isTestingConnection)

            if auth.isBusy {
                Button("Cancel") {
                    auth.cancelSignIn()
                    activeTask?.cancel()
                }
            }

            Button(role: .destructive) {
                showSignOutConfirmation = true
            } label: {
                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .disabled(auth.isBusy || auth.isTestingConnection)
        }

        // MARK: - Privacy Section

        private var privacySection: some View {
            Section {
                privacyRow(
                    icon: "lock.shield",
                    title: "Your library stays private",
                    detail: "Playlists, stream URLs, server addresses, and logins are never sent to ChatGPT."
                )
                privacyRow(
                    icon: "hand.tap",
                    title: "Only when you ask",
                    detail: "Requests run only when you tap an AI button in search, details, or the player."
                )
                privacyRow(
                    icon: "key",
                    title: "Stored in Keychain",
                    detail: "Session tokens are stored locally in your macOS Keychain for this app only."
                )
            } header: {
                Text("Privacy")
            }
        }

        private func privacyRow(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
        }

        // MARK: - Usage Section

        private var usageSection: some View {
            Section {
                Link(destination: ChatGPTAuth.manageUsageURL) {
                    HStack {
                        Label("Manage ChatGPT Usage", systemImage: "arrow.up.right.square")
                        Spacer()
                    }
                }
            } header: {
                Text("Plan & Usage")
            } footer: {
                Text("ChatGPT features use your own ChatGPT plan allowance. Standard plan limits apply.")
            }
        }

        // MARK: - Status Helpers

        private var statusColor: Color {
            switch auth.status {
            case .connected: .green
            case .signingIn: .accentColor
            case .needsAttention: .orange
            case .signedOut: .secondary
            }
        }

        private var statusSymbol: String {
            switch auth.status {
            case .connected: "checkmark.circle.fill"
            case .signingIn: "arrow.triangle.2.circlepath"
            case .needsAttention: "exclamationmark.triangle.fill"
            case .signedOut: "sparkles"
            }
        }

        private var statusTitle: LocalizedStringKey {
            switch auth.status {
            case .connected: "Connected"
            case .signingIn: "Waiting for browser sign-in…"
            case .needsAttention: "Needs Attention"
            case .signedOut: "Not Connected"
            }
        }

        private var statusSubtitle: String? {
            if let email = auth.accountEmail, !email.isEmpty {
                return email
            }
            if let name = auth.accountDisplayName, !name.isEmpty {
                return name
            }
            if auth.isSignedIn {
                return String(localized: "Using your ChatGPT plan")
            }
            return nil
        }

        private func run(_ operation: @escaping @MainActor () async throws -> Void) {
            activeTask?.cancel()
            activeTask = Task { @MainActor in
                defer { activeTask = nil }
                do {
                    try await operation()
                } catch ChatGPTError.cancelled {
                    // Handled inline by auth.lastError when appropriate.
                } catch {
                    // Error state is already recorded on `ChatGPTAuth`.
                }
            }
        }
    }

#endif
