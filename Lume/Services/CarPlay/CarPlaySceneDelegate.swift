#if os(iOS)
    import CarPlay
    import OSLog

    /// The CarPlay video scene. Video apps may use only the tab bar, list,
    /// grid, alert, action sheet and Now Playing templates (at most five deep,
    /// root included); CarPlay throws on any other.
    @available(iOS 27.0, *)
    final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
        private var interface: CarPlayInterface?

        var playback: CarPlayPlaybackController? {
            interface?.playback
        }

        func templateApplicationScene(
            _: CPTemplateApplicationScene,
            didConnect interfaceController: CPInterfaceController
        ) {
            Logger.carPlay.info("CarPlay connected")
            let interface = CarPlayInterface(interfaceController: interfaceController)
            self.interface = interface
            interface.connect()
        }

        func templateApplicationScene(
            _: CPTemplateApplicationScene,
            didDisconnectInterfaceController _: CPInterfaceController
        ) {
            Logger.carPlay.info("CarPlay disconnected")
            PlaybackOwnershipCoordinator.shared.carDisconnected()
            PlaybackOwnershipCoordinator.shared.setCarStop(nil)
            interface?.invalidate()
            interface = nil
        }
    }
#endif
