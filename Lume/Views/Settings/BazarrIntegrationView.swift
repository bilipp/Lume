//
//  BazarrIntegrationView.swift
//  Lume
//
//  The iOS / macOS / visionOS Bazarr screen under Settings › Player › Subtitles.
//  The address and API key stay in this device's Keychain and are never synced.
//

#if !os(tvOS)

    import SwiftUI

    struct BazarrIntegrationView: View {
        @State private var service = BazarrService.shared

        var body: some View {
            List {
                if service.isConfigured {
                    BazarrConnectedSection(service: service)
                } else {
                    BazarrConnectForm(service: service)
                }
            }
            .platformNavigationTitle("Bazarr")
        }
    }

    private struct BazarrConnectedSection: View {
        let service: BazarrService

        var body: some View {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Connected")
                        if let host = service.displayHost {
                            Text(verbatim: host)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }

                Button(role: .destructive) {
                    service.disconnect()
                } label: {
                    Label("Disconnect", systemImage: "xmark.circle")
                }
            } footer: {
                Text("Choose Search Online… in the player's subtitle menu to load subtitles Bazarr already has for the movie or episode.")
            }
        }
    }

    private struct BazarrConnectForm: View {
        let service: BazarrService

        @State private var address = ""
        @State private var apiKey = ""
        @FocusState private var focusedField: Field?

        private enum Field {
            case address, apiKey
        }

        var body: some View {
            Section {
                TextField(
                    "Server Address",
                    text: $address,
                    prompt: Text(verbatim: "192.168.1.10:\(BazarrClient.defaultPort)")
                )
                .textContentType(.URL)
                .autocorrectionDisabled()
                #if os(iOS) || os(visionOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                #endif
                    .focused($focusedField, equals: .address)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .apiKey }

                TextField("API Key", text: $apiKey)
                    .textContentType(.oneTimeCode)
                    .font(.body.monospaced())
                    .privacySensitive()
                    .autocorrectionDisabled()
                #if os(iOS) || os(visionOS)
                    .textInputAutocapitalization(.never)
                #endif
                    .focused($focusedField, equals: .apiKey)
                    .submitLabel(.go)
                    .onSubmit(connect)
            } footer: {
                Text("The address of your Bazarr server and the API key from Bazarr's Settings › General. For an http:// address without a port, Lume uses \(String(BazarrClient.defaultPort)).")
            }

            Section {
                Button(action: connect) {
                    HStack {
                        Label("Connect", systemImage: "link")
                        if service.isConnecting {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .disabled(!canConnect)
            } footer: {
                if let error = service.connectError {
                    Text(error.message)
                        .foregroundStyle(.red)
                }
            }
        }

        private var canConnect: Bool {
            !service.isConnecting && BazarrService.canConnect(address: address, apiKey: apiKey)
        }

        private func connect() {
            guard canConnect else { return }
            focusedField = nil
            Task { await service.connect(urlString: address, apiKey: apiKey) }
        }
    }

#endif
