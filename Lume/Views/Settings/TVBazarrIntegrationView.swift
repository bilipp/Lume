//
//  TVBazarrIntegrationView.swift
//  Lume
//
//  The tvOS Bazarr pane, drilled into from Settings › Player › Subtitles.
//  The address and API key stay in this device's Keychain and are never synced.
//

#if os(tvOS)

    import SwiftUI

    struct TVBazarrIntegrationView: View {
        @State private var service = BazarrService.shared
        @State private var address = ""
        @State private var apiKey = ""
        @FocusState private var focus: Field?

        private enum Field: Hashable {
            case address
            case apiKey
            case connect
            case disconnect
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                TVSettingsSectionLabel(verbatim: "Bazarr")

                if service.isConfigured {
                    connected
                } else {
                    connectForm
                }
            }
        }

        // MARK: - Connected

        private var connected: some View {
            VStack(alignment: .leading, spacing: 16) {
                TVSettingsValueRow("Connected", value: service.displayHost ?? "—")

                Text("Choose Search Online… in the player's subtitle menu to load subtitles Bazarr already has for the movie or episode.")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, TVSettingsMetrics.rowHPadding)

                TVSettingsActionRow("Disconnect", systemImage: "xmark.circle", isDestructive: true) {
                    service.disconnect()
                    apiKey = ""
                    handOff(to: .address)
                }
                .focused($focus, equals: .disconnect)
            }
        }

        // MARK: - Connect

        private var connectForm: some View {
            VStack(alignment: .leading, spacing: 16) {
                Group {
                    TVSettingsField(title: "Server Address", placeholder: "Address", text: $address, contentType: .URL)
                        .keyboardType(.URL)
                        .focused($focus, equals: .address)
                        .onSubmit { handOff(to: .apiKey) }

                    // Not a password: keeps the system from offering to save it.
                    TVSettingsField(
                        title: "API Key",
                        placeholder: "API Key",
                        text: $apiKey,
                        isSecure: true,
                        contentType: .oneTimeCode
                    )
                    .focused($focus, equals: .apiKey)
                    .onSubmit(submitLastField)

                    Text("The address of your Bazarr server and the API key from Bazarr's Settings › General. For an http:// address without a port, Lume uses \(String(BazarrClient.defaultPort)).")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                }
                .disabled(service.isConnecting)

                // Not disabled while connecting: focus would have to leave the
                // row mid-connect, and a failure leaves it on Connect.
                TVSettingsActionRow("Connect", systemImage: "link", isBusy: service.isConnecting, action: connect)
                    .focused($focus, equals: .connect)
                    .disabled(!hasInput)

                if let error = service.connectError {
                    Text(error.message)
                        .font(.system(size: 22))
                        .foregroundStyle(.red)
                        .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                }
            }
        }

        private var hasInput: Bool {
            BazarrService.canConnect(address: address, apiKey: apiKey)
        }

        // MARK: - Actions

        private func handOff(to target: Field) {
            afterTVKeyboardDismiss { focus = target }
        }

        /// Connects only once focus is on Connect: connecting disables the
        /// fields, and a field disabled while the keyboard dismisses keeps focus.
        private func submitLastField() {
            guard hasInput else { return }
            afterTVKeyboardDismiss {
                focus = .connect
                connect()
            }
        }

        /// The Connect row leaves the pane on success, so focus moves to the
        /// Disconnect row that replaces it.
        private func connect() {
            guard hasInput, !service.isConnecting else { return }
            Task { @MainActor in
                if await service.connect(urlString: address, apiKey: apiKey) {
                    apiKey = ""
                    Task { @MainActor in focus = .disconnect }
                }
            }
        }
    }

#endif
