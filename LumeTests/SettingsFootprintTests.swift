//
//  SettingsFootprintTests.swift
//  LumeTests
//
//  tvOS ends an app whose `UserDefaults` domain is over 1 MB at the next key it
//  adds, so nothing that grows may stay there. These cover the launch pass that
//  moves every backend's sync baseline out and measures what is left.
//

import Foundation
@testable import Lume
import Testing

struct SettingsFootprintTests {
    /// A scratch suite and its name, which is also its persistent domain.
    private func makeSuite() -> (defaults: UserDefaults, domain: String) {
        let domain = "settings.footprint.tests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: domain)!, domain)
    }

    private func legacyPIN(_ hash: String) throws -> Data {
        try JSONEncoder().encode(ParentalPINValues(hash: hash))
    }

    @Test func `launch moves the baselines of both backends out of the defaults`() throws {
        let (defaults, domain) = makeSuite()
        defer { defaults.removePersistentDomain(forName: domain) }
        try defaults.set(legacyPIN("icloud-hash"), forKey: "cloudsync.shadow.parentalpin.v1")
        try defaults.set(legacyPIN("lumecloud-hash"), forKey: "cloudsync.lumecloud.shadow.parentalpin.v1")
        defaults.set(Data(count: 4096), forKey: "cloudsync.lumecloud.shadow.content.v1")

        SettingsFootprint.reclaimAtLaunch(defaults: defaults, domain: domain)

        let left = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("cloudsync.") && $0.hasSuffix(".v1") }
        #expect(left.isEmpty)
        #expect(CloudSyncShadow(defaults: defaults, namespace: .icloud).parentalPINShadow()
            == ParentalPINValues(hash: "icloud-hash"))
        #expect(CloudSyncShadow(defaults: defaults, namespace: .lumecloud).parentalPINShadow()
            == ParentalPINValues(hash: "lumecloud-hash"))
    }

    @Test func `a baseline already in its file is not replaced by a leftover key`() throws {
        let (defaults, domain) = makeSuite()
        defer { defaults.removePersistentDomain(forName: domain) }
        let shadow = CloudSyncShadow(defaults: defaults, namespace: .lumecloud)
        shadow.setParentalPINShadow(ParentalPINValues(hash: "file-hash"))
        shadow.persist()
        try defaults.set(legacyPIN("stale-hash"), forKey: "cloudsync.lumecloud.shadow.parentalpin.v1")

        CloudSyncShadow.migrateLegacyBaselines(defaults: defaults)

        #expect(defaults.object(forKey: "cloudsync.lumecloud.shadow.parentalpin.v1") == nil)
        #expect(CloudSyncShadow(defaults: defaults, namespace: .lumecloud).parentalPINShadow()
            == ParentalPINValues(hash: "file-hash"))
    }

    @Test func `an oversized domain gives up what can be rebuilt and keeps the settings`() {
        let (defaults, domain) = makeSuite()
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(Data(count: SettingsFootprint.warningBytes + 1024), forKey: "recommendations.cache.v1.default")
        defaults.set("guide", forKey: "liveTV.layout")

        let before = SettingsFootprint.measure(defaults, domain: domain)
        #expect(before.bytes > SettingsFootprint.warningBytes)
        #expect(before.largest.first?.name == "recommendations.cache.v1")

        let after = SettingsFootprint.reclaimAtLaunch(defaults: defaults, domain: domain)

        #expect(after.bytes < 4096)
        #expect(defaults.object(forKey: "recommendations.cache.v1.default") == nil)
        #expect(defaults.string(forKey: "liveTV.layout") == "guide")
    }

    @Test func `a domain within budget is left alone`() {
        let (defaults, domain) = makeSuite()
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(Data(count: 2048), forKey: "recommendations.cache.v1.default")

        let measured = SettingsFootprint.reclaimAtLaunch(defaults: defaults, domain: domain)

        #expect(defaults.data(forKey: "recommendations.cache.v1.default")?.count == 2048)
        #expect(measured.bytes >= 2048)
    }

    @Test func `group names never carry an id`() {
        #expect(SettingsFootprint.groupName(for: "watchProgress.movie:0B1C-77") == "watchProgress")
        #expect(SettingsFootprint.groupName(for: "cloudsync.shadow.content.v1") == "cloudsync.shadow.content")
        #expect(SettingsFootprint.groupName(
            for: "recommendations.cache.v1.6F9619FF-8B86-D011-B42D-00C04FC964FF"
        ) == "recommendations.cache.v1")
        #expect(SettingsFootprint.groupName(
            for: "recordingProgress.6F9619FF-8B86-D011-B42D-00C04FC964FF"
        ) == "recordingProgress")
        #expect(SettingsFootprint.groupName(for: "6F9619FF-8B86-D011-B42D-00C04FC964FF") == "other")
    }
}
