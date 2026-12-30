internal import AetherEngine
import AVFoundation

public extension LumeAetherSession {
    /// How the picture fills the view. Presentation only: the engine applies
    /// it to the live layer and to the next route without a reload.
    var videoGravity: AVLayerVideoGravity {
        get { engine.videoGravity }
        set { engine.videoGravity = newValue }
    }
}
