import Foundation
@testable import Lume
import SwiftData
import Testing

func makeTestContainer() throws -> ModelContainer {
    let schema = Schema([
        Playlist.self,
        Lume.Category.self,
        LiveStream.self,
        Movie.self,
        Series.self,
        Episode.self,
        CastMember.self,
        EPGListing.self,
        EPGSource.self
    ])
    // `cloudKitDatabase: .none` is required: the catalog uses `@Attribute(.unique)`,
    // which CloudKit forbids. The default `.automatic` mirrors to CloudKit on a
    // signed/entitled test host and fails the load with `loadIssueModelContainer`.
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: schema, configurations: [config])
}

/// The in-memory iCloud `CloudUserData` mirror, `extraModels` added to its
/// schema. `cloudKitDatabase: .none` for the same reason as the catalog.
func makeICloudMirrorTestContainer(extraModels: [any PersistentModel.Type] = []) throws -> ModelContainer {
    let schema = Schema(LumeApp.cloudMirrorModels + extraModels)
    let config = ModelConfiguration(
        ContentSyncManager.cloudMirrorConfigurationName,
        schema: schema,
        isStoredInMemoryOnly: true,
        cloudKitDatabase: .none
    )
    return try ModelContainer(for: schema, configurations: config)
}

/// A fresh UUID-named `UserDefaults` suite, removed again once `body` returns.
func withIsolatedDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let suiteName = UUID().uuidString
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    try body(defaults)
}

/// The repo root, walked up from a test file's own path: neither the JSON
/// fixtures nor the string catalog are copied into the test bundle.
func repoRootURL(filePath: String = #filePath) -> URL {
    var url = URL(fileURLWithPath: filePath)
    while url.lastPathComponent != "LumeTests", url.lastPathComponent != "LumeUITests", url.pathComponents.count > 1 {
        url.deleteLastPathComponent()
    }
    url.deleteLastPathComponent()
    return url
}

func exampleDataURL(_ filename: String, filePath: String = #filePath) -> URL {
    repoRootURL(filePath: filePath).appendingPathComponent("ExampleData/\(filename)")
}

/// A committed Dispatcharr fixture, read from disk (not the test bundle, which
/// flattens resources).
func dispatcharrFixture(_ name: String, filePath: String = #filePath) throws -> String {
    let url = repoRootURL(filePath: filePath).appendingPathComponent("LumeTests/Fixtures/Dispatcharr/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

/// A committed Bazarr fixture, read from disk (not the test bundle, which
/// flattens resources).
func bazarrFixture(_ name: String, filePath: String = #filePath) throws -> String {
    let url = repoRootURL(filePath: filePath).appendingPathComponent("LumeTests/Fixtures/Bazarr/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

func loadExampleJSON<T: Decodable>(_ filename: String, filePath: String = #filePath) throws -> T {
    let url = exampleDataURL(filename, filePath: filePath)
    let data = try Data(contentsOf: url)
    let decoder = JSONDecoder()
    return try decoder.decode(T.self, from: data)
}

/// Two-configuration in-memory container: the local catalog plus the CloudKit
/// mirror's models, matching the app's split containers.
///
/// Both configurations pin `cloudKitDatabase: .none`: the catalog uses
/// `@Attribute(.unique)`, which CloudKit forbids, so the default `.automatic`
/// fails the load with `loadIssueModelContainer` on an entitled simulator host.
func makeProfileTestContainer() throws -> ModelContainer {
    let catalogModels: [any PersistentModel.Type] = [
        Playlist.self, Lume.Category.self, LiveStream.self, Movie.self,
        Series.self, Episode.self, CastMember.self, EPGListing.self, EPGSource.self
    ]
    let cloudModels: [any PersistentModel.Type] = [
        SyncedPlaylist.self, UserContentState.self, UserProfile.self, SyncedEPGSource.self,
        SyncedParentalPIN.self, SyncedCategoryRestriction.self, SyncedSportsFollow.self,
        SyncedRecordingServer.self, SyncedLiveTVPreferences.self
    ]
    let localConfig = ModelConfiguration(
        "local",
        schema: Schema(catalogModels),
        isStoredInMemoryOnly: true,
        cloudKitDatabase: .none
    )
    let cloudConfig = ModelConfiguration(
        "cloud",
        schema: Schema(cloudModels),
        isStoredInMemoryOnly: true,
        cloudKitDatabase: .none
    )
    return try ModelContainer(
        for: Schema(catalogModels + cloudModels),
        configurations: localConfig, cloudConfig
    )
}

/// Minimal reader for `Lume/Localizable.xcstrings`. The catalog is asserted
/// directly because runtime resolution can't tell a translated key from an
/// English one that resolves to itself.
struct StringCatalog {
    let sourceLanguage: String
    private let strings: [String: Any]

    /// The catalog entry for `key`, so an extension can read fields that
    /// `localizations(for:)` deliberately flattens away.
    private func rawEntry(for key: String) -> [String: Any]? {
        strings[key] as? [String: Any]
    }

    static func localizable(filePath: String = #filePath) throws -> Self {
        try table("Localizable", filePath: filePath)
    }

    /// One of the app's String Catalogs, by table name.
    static func table(_ name: String, filePath: String = #filePath) throws -> Self {
        let url = repoRootURL(filePath: filePath).appendingPathComponent("Lume/\(name).xcstrings")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return Self(
            sourceLanguage: root?["sourceLanguage"] as? String ?? "en",
            strings: root?["strings"] as? [String: Any] ?? [:]
        )
    }

    /// Every non-source-language translation of `key`, or `nil` when the key is
    /// absent from the catalog entirely.
    func localizations(for key: String) -> [String: String]? {
        guard let entry = strings[key] as? [String: Any] else { return nil }
        let localizations = entry["localizations"] as? [String: Any] ?? [:]
        var resolved: [String: String] = [:]
        for (language, value) in localizations where language != sourceLanguage {
            let localization = value as? [String: Any]
            let unit = localization?["stringUnit"] as? [String: Any]
                ?? Self.pluralUnits(in: localization)?["other"]
            resolved[language] = unit?["value"] as? String ?? ""
        }
        return resolved
    }

    /// The plural forms of a localization keyed by CLDR category, or `nil`
    /// when it has no plural variations.
    fileprivate static func pluralUnits(in localization: [String: Any]?) -> [String: [String: Any]]? {
        let variations = localization?["variations"] as? [String: Any]
        guard let plural = variations?["plural"] as? [String: Any] else { return nil }
        return plural.compactMapValues { ($0 as? [String: Any])?["stringUnit"] as? [String: Any] }
    }
}

/// The locales Lume ships. `en` is the catalog's source language and carries no
/// `stringUnit` of its own for all but a handful of entries, so its value is the
/// key itself.
let shippingLocales: Set<String> = ["ar", "en", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "ru", "tr", "zh-Hans"]

extension StringCatalog {
    /// Every key in the catalog.
    var keys: [String] {
        Array(strings.keys)
    }

    /// The English text of `key`: its own `en` unit where one exists, otherwise
    /// the key itself.
    func sourceValue(for key: String) -> String {
        let localizations = rawEntry(for: key)?["localizations"] as? [String: Any]
        let unit = (localizations?[sourceLanguage] as? [String: Any])?["stringUnit"] as? [String: Any]
        return unit?["value"] as? String ?? key
    }

    /// The languages whose translation of `key` is present, non-empty *and* in
    /// the `translated` state, plus the source language when the key exists at
    /// all. State is part of the answer: a `new` or `needs_review` unit still
    /// reaches the user as English, so a value alone does not mean translated.
    ///
    /// Returns `nil` when the key is absent from the catalog entirely.
    func translatedLanguages(for key: String) -> Set<String>? {
        guard let entry = rawEntry(for: key) else { return nil }
        let localizations = entry["localizations"] as? [String: Any] ?? [:]
        var languages: Set<String> = [sourceLanguage]
        for (language, value) in localizations {
            let localization = value as? [String: Any]
            let units = (localization?["stringUnit"] as? [String: Any]).map { [$0] }
                ?? Self.pluralUnits(in: localization).map { Array($0.values) }
                ?? []
            guard !units.isEmpty,
                  units.allSatisfy({ unit in
                      unit["state"] as? String == "translated" && (unit["value"] as? String)?.isEmpty == false
                  })
            else { continue }
            languages.insert(language)
        }
        return languages
    }

    /// The plural forms `key` carries in `language`, by CLDR category (`one`,
    /// `few`, …), or `nil` when that localization has no plural variations.
    func pluralForms(for key: String, in language: String) -> [String: String]? {
        let localizations = rawEntry(for: key)?["localizations"] as? [String: Any]
        return Self.pluralUnits(in: localizations?[language] as? [String: Any])?
            .compactMapValues { $0["value"] as? String }
    }
}

/// Asserts `key` ships a usable value in every locale in `shippingLocales`.
func expectTranslatedEverywhere(
    _ key: String,
    in catalog: StringCatalog,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    guard let languages = catalog.translatedLanguages(for: key) else {
        Issue.record("\(key) is not in the string catalog", sourceLocation: sourceLocation)
        return
    }
    let missing = shippingLocales.subtracting(languages).sorted()
    #expect(missing.isEmpty, "\(key) is untranslated in \(missing)", sourceLocation: sourceLocation)
}

/// Clears every `sync.m3uDigest.*` key from the test host's defaults.
///
/// The m3u skip-if-unchanged fingerprint is device-local `UserDefaults` state,
/// so a suite that drives `syncPlaylist` leaves one key behind per playlist it
/// creates. The ids are fresh UUIDs, so a leftover can never make a *later*
/// test skip — but they accumulate in the host for the life of the simulator,
/// and a suite that wants the real import path has to start from a known-clean
/// slate. Call it from a suite's `init()`.
///
/// The sweep runs **once per test process**, not per call. Swift Testing runs
/// tests (and suites) in parallel, so a per-test wipe deleted the digest a
/// concurrently running test had just written and was about to skip on —
/// `M3UDigestSkipTests` then re-imported and failed. Leftovers from earlier
/// runs can't make a test skip (fresh UUIDs), so one sweep before the first
/// digest-driven test is all the clean slate needs.
func clearM3UDigests() {
    _ = staleM3UDigestSweep
}

/// Clears every `sync.webdavDigest.*` key from the test host's defaults, for
/// the same reason `clearM3UDigests()` exists: the WebDAV listing fingerprint
/// is device-local `UserDefaults` state that outlives a test, and a suite that
/// wants the real import path has to start from a known-clean slate. Once per
/// test process, for the same parallel-test reason.
func clearWebDAVDigests() {
    _ = staleWebDAVDigestSweep
}

/// Global `let`s initialize lazily and exactly once, thread-safely: the first
/// caller sweeps, concurrent callers wait for it, later ones return at once.
private let staleM3UDigestSweep: Void = removeDefaults(withPrefix: "sync.m3uDigest.")
private let staleWebDAVDigestSweep: Void = removeDefaults(withPrefix: "sync.webdavDigest.")

private func removeDefaults(withPrefix prefix: String) {
    let defaults = UserDefaults.standard
    for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
        defaults.removeObject(forKey: key)
    }
}

/// Gives every test of a suite its own active profile (`ActiveProfileStore.Scope`),
/// starting unset, instead of the process-wide `UserDefaults` key.
///
/// Suites run in parallel: one that switches the profile moved it under every
/// other suite reading it, and a Lume Cloud reconcile then scoped this device's
/// favourites to someone else's profile. Apply it to any suite that writes the
/// active profile or depends on it staying put.
nonisolated struct IsolatedActiveProfile: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool {
        true
    }

    func provideScope(
        for _: Test,
        testCase _: Test.Case?,
        performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        try await ActiveProfileStore.$scope.withValue(ActiveProfileStore.Scope(), operation: function)
    }
}

extension Trait where Self == IsolatedActiveProfile {
    static var isolatedActiveProfile: Self {
        Self()
    }
}
