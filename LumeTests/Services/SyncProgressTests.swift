import Foundation
@testable import Lume
import Testing

struct SyncProgressTests {
    @Test func `initial state`() {
        let progress = SyncProgress()
        #expect(progress.currentStep == nil)
        #expect(progress.completedSteps.isEmpty)
        #expect(progress.stepDetail.isEmpty)
        #expect(progress.stepFraction == 0)
    }

    @Test func `start step makes it current`() {
        let progress = SyncProgress()
        progress.start(.authenticating)
        #expect(progress.currentStep == .authenticating)
        #expect(progress.stepDetail.isEmpty)
        #expect(progress.stepFraction == 0)
    }

    @Test func `complete step marks it done`() {
        let progress = SyncProgress()
        progress.start(.movies)
        progress.complete(.movies)
        #expect(progress.completedSteps.contains(.movies))
        #expect(progress.currentStep == nil)
    }

    @Test func `complete unstarted step still marks it done`() {
        let progress = SyncProgress()
        progress.complete(.series)
        #expect(progress.completedSteps.contains(.series))
    }

    @Test func `state machine transitions`() {
        let progress = SyncProgress()

        #expect(progress.state(for: .authenticating) == .pending)

        progress.start(.authenticating)
        #expect(progress.state(for: .authenticating) == .active)

        progress.complete(.authenticating)
        #expect(progress.state(for: .authenticating) == .completed)
    }

    @Test func `update stores detail and fraction`() {
        let progress = SyncProgress()
        progress.start(.movies)
        progress.update(detail: "500 of 5000", fraction: 0.1)
        #expect(progress.stepDetail == "500 of 5000")
        #expect(progress.stepFraction == 0.1)
    }

    @Test func `overall fraction starts at zero`() {
        let progress = SyncProgress()
        #expect(progress.overallFraction == 0)
    }

    @Test func `overall fraction increases with completed steps`() {
        let progress = SyncProgress()
        let totalSteps = Double(progress.steps.count)

        progress.complete(.authenticating)
        #expect(progress.overallFraction == 1.0 / totalSteps)

        progress.complete(.movieCategories)
        #expect(progress.overallFraction == 2.0 / totalSteps)
    }

    @Test func `overall fraction all completed`() {
        let progress = SyncProgress()
        for step in SyncStep.allCases {
            progress.complete(step)
        }
        #expect(progress.overallFraction == 1.0)
    }

    @Test func `overall fraction with active step`() {
        let progress = SyncProgress()
        progress.complete(.authenticating)
        progress.complete(.movieCategories)
        progress.start(.seriesCategories)
        progress.update(detail: "", fraction: 0.5)

        let total = Double(progress.steps.count)
        let expected = (2.0 + 0.5) / total
        #expect(progress.overallFraction == expected)
    }

    @Test func `a finished step keeps what it last reported`() {
        let progress = SyncProgress()
        progress.start(.movies)
        progress.update(detail: "40 of 67", fraction: 0.6)
        #expect(progress.detail(for: .movies) == "40 of 67")
        #expect(progress.detail(for: .series).isEmpty)

        progress.update(detail: "67 of 67", fraction: 1)
        progress.complete(.movies)
        progress.start(.series)

        #expect(progress.detail(for: .movies) == "67 of 67")
        #expect(progress.detail(for: .series).isEmpty)
    }

    @Test func `a step is awaited until it completes`() {
        let progress = SyncProgress(steps: SyncStep.xtreamSteps)
        #expect(progress.isAwaiting(.movies))
        #expect(!progress.isAwaiting(.playlistImport))

        progress.start(.movies)
        #expect(progress.isAwaiting(.movies))

        progress.complete(.movies)
        #expect(!progress.isAwaiting(.movies))
    }

    @Test func `all steps have titles`() {
        for step in SyncStep.allCases {
            #expect(!String(localized: step.title).isEmpty)
        }
    }

    @Test func `all steps have system images`() {
        for step in SyncStep.allCases {
            #expect(!step.systemImage.isEmpty)
        }
    }

    @Test func `webdav steps are the directory walk and the import`() {
        #expect(SyncStep.steps(for: .webdav) == [.directoryWalk, .playlistImport])
    }

    @Test func `webdav steps ignore the full flag`() {
        #expect(SyncStep.steps(for: .webdav, full: true) == SyncStep.steps(for: .webdav, full: false))
    }

    @Test func `skipped content steps let the ring reach the end`() {
        let progress = SyncProgress(steps: SyncStep.xtreamSteps)
        progress.skipContent(of: [.vod, .series])
        #expect(progress.state(for: .movies) == .skipped)
        #expect(progress.state(for: .series) == .skipped)
        #expect(progress.detail(for: .movies) == String(localized: "Skipped"))

        for step in SyncStep.xtreamSteps where step != .movies && step != .series {
            progress.start(step)
            progress.complete(step)
        }
        #expect(progress.overallFraction == 1)
    }

    @Test func `a failed step counts as done while later steps run`() {
        let progress = SyncProgress(steps: SyncStep.xtreamSteps)
        progress.start(.movies)
        progress.fail(.movies)
        progress.start(.series)

        #expect(progress.state(for: .movies) == .failed)
        #expect(progress.state(for: .series) == .active)
        #expect(!progress.isAwaiting(.movies))
        #expect(progress.isAwaiting(.series))
    }

    @Test func `skipping content leaves steps the sync doesn't have alone`() {
        let progress = SyncProgress(steps: SyncStep.m3uSteps)
        progress.skipContent(of: [.live, .vod, .series])
        #expect(progress.skippedSteps.isEmpty)
        #expect(progress.overallFraction == 0)
    }

    @Test func `step order is correct`() {
        let ordered = SyncStep.xtreamSteps
        #expect(ordered[0] == .authenticating)
        #expect(ordered[1] == .liveCategories)
        #expect(ordered[2] == .movieCategories)
        #expect(ordered[3] == .seriesCategories)
        #expect(ordered[4] == .liveStreams)
        #expect(ordered[5] == .movies)
        #expect(ordered[6] == .series)
    }
}
