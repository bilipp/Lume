import Foundation
@testable import Lume
import Testing

struct PlaybackOwnershipTests {
    // MARK: Requests

    @Test func `car starting alone requests nothing`() {
        var ownership = PlaybackOwnership()
        #expect(ownership.carWillPlay(castActive: false).isEmpty)
        #expect(ownership.owner == .car)
    }

    @Test func `car starting closes phone player and cast`() {
        var ownership = PlaybackOwnership()
        _ = ownership.phonePlayerOpened()
        let requests = ownership.carWillPlay(castActive: true)
        #expect(requests == [.closePhonePlayer, .endCast])
        #expect(ownership.owner == .car)
    }

    @Test func `cast without phone player is still ended`() {
        var ownership = PlaybackOwnership()
        #expect(ownership.carWillPlay(castActive: true) == [.endCast])
    }

    @Test func `phone opening stops car`() {
        var ownership = PlaybackOwnership()
        _ = ownership.carWillPlay(castActive: false)
        #expect(ownership.phonePlayerOpened() == [.stopCar])
        #expect(ownership.owner == .phone)
    }

    @Test func `phone opening with car idle requests nothing`() {
        var ownership = PlaybackOwnership()
        #expect(ownership.phonePlayerOpened().isEmpty)
        #expect(ownership.owner == .phone)
    }

    @Test func `disconnect stops car playback`() {
        var ownership = PlaybackOwnership()
        _ = ownership.carWillPlay(castActive: false)
        #expect(ownership.carDisconnected() == [.stopCar])
        #expect(ownership.owner == .none)
        #expect(!ownership.isCarPlaying)
    }

    @Test func `disconnect with car idle leaves phone alone`() {
        var ownership = PlaybackOwnership()
        _ = ownership.phonePlayerOpened()
        #expect(ownership.carDisconnected().isEmpty)
        #expect(ownership.owner == .phone)
    }

    // MARK: Owner across teardown orders

    @Test func `car taking over keeps owner when phone closes later`() {
        var ownership = PlaybackOwnership()
        _ = ownership.phonePlayerOpened()
        _ = ownership.carWillPlay(castActive: false)
        ownership.phonePlayerClosed()
        #expect(ownership.owner == .car)
    }

    @Test func `phone taking over keeps owner when car stops later`() {
        var ownership = PlaybackOwnership()
        _ = ownership.carWillPlay(castActive: false)
        _ = ownership.phonePlayerOpened()
        ownership.carStopped()
        #expect(ownership.owner == .phone)
    }

    @Test func `each side stopping alone leaves no owner`() {
        var ownership = PlaybackOwnership()
        _ = ownership.phonePlayerOpened()
        ownership.phonePlayerClosed()
        #expect(ownership.owner == .none)
        _ = ownership.carWillPlay(castActive: false)
        ownership.carStopped()
        #expect(ownership.owner == .none)
    }

    // MARK: Shared system state

    /// The Now Playing session and the audio-session holder, driven by the
    /// same rules `NowPlayingService` and `PlayerAudioSession` apply.
    private struct SystemState {
        var publisher = PlaybackOwnership.Owner.none
        var clock: ObjectIdentifier?
        var audioHolder: ObjectIdentifier?

        mutating func start(_ owner: PlaybackOwnership.Owner, clock: ObjectIdentifier) {
            publisher = owner
            self.clock = clock
            audioHolder = clock
        }

        mutating func tearDown(clock ending: ObjectIdentifier) {
            if PlaybackOwnership.endsNowPlaying(.session(ending), publishedBy: publisher, clock: clock) {
                publisher = .none
                clock = nil
            }
            if PlaybackOwnership.releases(heldBy: audioHolder, releaser: ending) {
                audioHolder = nil
            }
        }
    }

    private final class Token {}

    /// Kept alive for the suite instance, so the identifiers stay distinct.
    private let phoneToken = Token()
    private let carToken = Token()
    private let adopterToken = Token()

    @Test(arguments: [true, false])
    func `car takeover survives phone teardown`(phoneTearsDownFirst: Bool) {
        let phone = ObjectIdentifier(phoneToken)
        let car = ObjectIdentifier(carToken)
        var system = SystemState()
        system.start(.phone, clock: phone)
        if phoneTearsDownFirst {
            system.tearDown(clock: phone)
            system.start(.car, clock: car)
        } else {
            system.start(.car, clock: car)
            system.tearDown(clock: phone)
        }
        #expect(system.publisher == .car)
        #expect(system.clock == car)
        #expect(system.audioHolder == car)
    }

    @Test(arguments: [true, false])
    func `phone takeover survives car teardown`(carTearsDownFirst: Bool) {
        let phone = ObjectIdentifier(phoneToken)
        let car = ObjectIdentifier(carToken)
        var system = SystemState()
        system.start(.car, clock: car)
        if carTearsDownFirst {
            system.tearDown(clock: car)
            system.start(.phone, clock: phone)
        } else {
            system.start(.phone, clock: phone)
            system.tearDown(clock: car)
        }
        #expect(system.publisher == .phone)
        #expect(system.clock == phone)
        #expect(system.audioHolder == phone)
    }

    @Test func `own session teardown clears everything`() {
        let car = ObjectIdentifier(carToken)
        var system = SystemState()
        system.start(.car, clock: car)
        system.tearDown(clock: car)
        #expect(system.publisher == .none)
        #expect(system.clock == nil)
        #expect(system.audioHolder == nil)
    }

    @Test func `adopted session releases only an unheld audio session`() {
        let car = ObjectIdentifier(carToken)
        let adopter = ObjectIdentifier(adopterToken)
        #expect(!PlaybackOwnership.releases(heldBy: car, releaser: adopter))
        #expect(PlaybackOwnership.releases(heldBy: nil, releaser: adopter))
    }

    // MARK: Now Playing end check

    @Test func `now playing ends only for its own clock`() {
        let phone = ObjectIdentifier(phoneToken)
        let car = ObjectIdentifier(carToken)
        #expect(PlaybackOwnership.endsNowPlaying(.session(car), publishedBy: .car, clock: car))
        #expect(!PlaybackOwnership.endsNowPlaying(.session(phone), publishedBy: .car, clock: car))
    }

    @Test func `now playing ends for the side that published`() {
        let car = ObjectIdentifier(carToken)
        #expect(!PlaybackOwnership.endsNowPlaying(.anySession(publishedBy: .phone), publishedBy: .car, clock: car))
        #expect(PlaybackOwnership.endsNowPlaying(.anySession(publishedBy: .phone), publishedBy: .phone, clock: car))
    }

    @Test func `nothing published nothing ends`() {
        let phone = ObjectIdentifier(phoneToken)
        #expect(!PlaybackOwnership.endsNowPlaying(.session(phone), publishedBy: .none, clock: nil))
        #expect(!PlaybackOwnership.endsNowPlaying(.anySession(publishedBy: .phone), publishedBy: .none, clock: nil))
    }
}
