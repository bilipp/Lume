//
//  BazarrCredentialStore.swift
//  Lume
//
//  The Bazarr server address and API key, in the device-local keychain.
//  Never synced: no SwiftData, CloudKit or Lume Cloud record carries them, and
//  nothing about them goes into UserDefaults.
//

import Foundation

nonisolated struct BazarrCredentials: Codable, Hashable {
    /// The normalised base URL, including any reverse-proxy base path.
    var baseURL: String
    var apiKey: String
}

/// The address and the key are secrets of the user's LAN.
nonisolated extension BazarrCredentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "BazarrCredentials(redacted)"
    }

    var debugDescription: String {
        description
    }

    var customMirror: Mirror {
        Mirror(self, children: [:])
    }
}

nonisolated struct BazarrCredentialStore {
    static let defaultService = "bilipp.Lume.bazarr"

    var service: String

    init(service: String = Self.defaultService) {
        self.service = service
    }

    private var item: KeychainCodableItem<BazarrCredentials> {
        KeychainCodableItem(service: service, account: "server")
    }

    /// The stored server, or nil on any keychain or decode miss.
    func load() -> BazarrCredentials? {
        item.load()
    }

    @discardableResult
    func save(_ credentials: BazarrCredentials) -> Bool {
        item.save(credentials)
    }

    /// A missing item counts as success.
    @discardableResult
    func clear() -> Bool {
        item.clear()
    }
}
