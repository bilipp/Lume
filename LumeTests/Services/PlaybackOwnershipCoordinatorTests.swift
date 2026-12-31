import Foundation
@testable import Lume
import Testing

@MainActor
struct PlaybackOwnershipCoordinatorTests {
    private final class Recorder {
        var castActive = false
        var castEnds = 0
        var carStops = 0
        var phoneCloses: [String] = []
    }

    private func makeCoordinator(_ recorder: Recorder) -> PlaybackOwnershipCoordinator {
        let coordinator = PlaybackOwnershipCoordinator(
            isCastActive: { recorder.castActive },
            endCast: { recorder.castEnds += 1 }
        )
        coordinator.setCarStop { recorder.carStops += 1 }
        return coordinator
    }

    @Test func `car start closes every open phone player`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.phonePlayerOpened(id: "a") { recorder.phoneCloses.append("a") }
        coordinator.phonePlayerOpened(id: "b") { recorder.phoneCloses.append("b") }
        coordinator.carWillPlay()
        #expect(recorder.phoneCloses.sorted() == ["a", "b"])
        #expect(recorder.castEnds == 0)
        #expect(coordinator.owner == .car)
    }

    @Test func `car start ends an active cast`() {
        let recorder = Recorder()
        recorder.castActive = true
        let coordinator = makeCoordinator(recorder)
        coordinator.carWillPlay()
        #expect(recorder.castEnds == 1)
        #expect(recorder.phoneCloses.isEmpty)
    }

    @Test func `car start after the phone player closed closes nothing`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.phonePlayerOpened(id: "a") { recorder.phoneCloses.append("a") }
        coordinator.phonePlayerClosed(id: "a")
        coordinator.carWillPlay()
        #expect(recorder.phoneCloses.isEmpty)
    }

    @Test func `phone player opening stops the car`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.carWillPlay()
        coordinator.phonePlayerOpened(id: "a") {}
        #expect(recorder.carStops == 1)
        #expect(coordinator.owner == .phone)
    }

    @Test func `phone player opening with the car stopped stops nothing`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.carWillPlay()
        coordinator.carStopped()
        coordinator.phonePlayerOpened(id: "a") {}
        #expect(recorder.carStops == 0)
    }

    @Test func `phone player closing late keeps the car's ownership`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.phonePlayerOpened(id: "a") {}
        coordinator.carWillPlay()
        coordinator.phonePlayerClosed(id: "a")
        #expect(coordinator.owner == .car)
    }

    @Test func `one of two phone players closing keeps the phone open`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.phonePlayerOpened(id: "a") {}
        coordinator.phonePlayerOpened(id: "b") {}
        coordinator.phonePlayerClosed(id: "a")
        #expect(coordinator.owner == .phone)
        coordinator.phonePlayerClosed(id: "b")
        #expect(coordinator.owner == .none)
    }

    @Test func `disconnect stops car playback once`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.carWillPlay()
        coordinator.carDisconnected()
        coordinator.carDisconnected()
        #expect(recorder.carStops == 1)
        #expect(coordinator.owner == .none)
    }

    @Test func `disconnect with the car idle stops nothing`() {
        let recorder = Recorder()
        let coordinator = makeCoordinator(recorder)
        coordinator.phonePlayerOpened(id: "a") { recorder.phoneCloses.append("a") }
        coordinator.carDisconnected()
        #expect(recorder.carStops == 0)
        #expect(recorder.phoneCloses.isEmpty)
        #expect(coordinator.owner == .phone)
    }
}
