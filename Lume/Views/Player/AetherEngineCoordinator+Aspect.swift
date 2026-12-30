#if !os(visionOS)

    import AVFoundation
    import LumeAetherBridge

    extension AetherEngineCoordinator {
        /// Presentation only: the engine moves its live layer, no reload.
        func applyVideoGravity() {
            session?.videoGravity = isEmbedded ? .resizeAspect : aspectMode.videoGravity
        }
    }

#endif
