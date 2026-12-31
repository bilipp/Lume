#if os(iOS)
    import CarPlay
    @testable import Lume
    import Testing
    import UIKit

    /// Reads the raw Info.plist, not `infoDictionary`: the scene manifest is
    /// written into the built file by `Scripts/add-carplay-scene.sh`.
    @Suite("CarPlay scene role")
    @MainActor
    struct CarPlaySceneRoleTests {
        private func sceneManifest() throws -> NSDictionary {
            let url = try #require(Bundle.main.url(forResource: "Info", withExtension: "plist"))
            let plist = try #require(NSDictionary(contentsOf: url))
            return try #require(plist["UIApplicationSceneManifest"] as? NSDictionary)
        }

        private func configurations() throws -> NSDictionary {
            try #require(sceneManifest()["UISceneConfigurations"] as? NSDictionary)
        }

        @Test
        @available(iOS 27.0, *)
        func `carPlay role declares the CarPlay scene delegate`() throws {
            let role = UISceneSession.Role.carTemplateApplication.rawValue
            let entries = try #require(configurations()[role] as? [NSDictionary])
            try #require(entries.count == 1)

            let delegateName = try #require(entries[0]["UISceneDelegateClassName"] as? String)
            let delegateClass: AnyClass = try #require(NSClassFromString(delegateName))
            #expect(ObjectIdentifier(delegateClass) == ObjectIdentifier(CarPlaySceneDelegate.self))
            #expect(delegateClass.conforms(to: CPTemplateApplicationSceneDelegate.self))

            let sceneName = try #require(entries[0]["UISceneClassName"] as? String)
            #expect(sceneName == NSStringFromClass(CPTemplateApplicationScene.self))
        }

        @Test
        func `multiple scenes stay supported`() throws {
            #expect(try sceneManifest()["UIApplicationSupportsMultipleScenes"] as? Bool == true)
        }

        @Test
        func `window role is left to SwiftUI`() throws {
            #expect(try configurations()[UISceneSession.Role.windowApplication.rawValue] == nil)
        }
    }
#endif
