#if os(iOS)
    import Foundation
    import Observation
    import SwiftData

    /// The app state the CarPlay scene and its headless player read. The car
    /// scene has no SwiftUI environment, and it can connect before any window
    /// does (phone locked, app launched by CarPlay), so `LumeApp.init` hands
    /// these over directly. Observable, so the car's lists reload once a cold
    /// launch has the catalog and the profile.
    @available(iOS 27.0, *)
    @MainActor
    @Observable
    final class CarPlayEnvironment {
        static let shared = CarPlayEnvironment()

        private(set) var container: ModelContainer?
        private var profileManager: ProfileManager?

        private init() {}

        func configure(container: ModelContainer, profileManager: ProfileManager) {
            self.container = container
            self.profileManager = profileManager
        }

        /// An active profile that hasn't loaded yet counts as a child's, so a
        /// cold launch in the car never shows restricted rows.
        var isChildProfile: Bool {
            guard let profile = profileManager?.activeProfile else { return true }
            return profile.isChild
        }

        var isPremium: Bool {
            PremiumManager.shared.isPremium
        }
    }
#endif
