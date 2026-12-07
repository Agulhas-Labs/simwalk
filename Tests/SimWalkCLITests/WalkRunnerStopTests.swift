//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SimWalkCLI
@testable import SimWalkCore
import SimWalkTestSupport
import Testing

/// A runner that exits mid-walk with no failure and no manifest: the refusal says where it stopped and what a rerun covers (SimWalk#305).
struct WalkRunnerStopTests {
    private static let light = Walkbook.CaptureState(theme: .light)
    private static let dark = Walkbook.CaptureState(theme: .dark)
    private static let ids = ["01-home", "02-car", "03-car-lower", "04-more"]
    /// 01-home is unreachable, 02-car captured, 03-car-lower is where the runner dies, and 04-more has two states of which one is half-written.
    private static let executed = ids.map { Walkbook.Screen(id: $0, route: [], states: $0 == "04-more" ? [light, dark] : [light]) }

    private static func write(_ relativePath: String, in url: URL) throws {
        let file = CaptureBundleLayout.url(forRelativePath: relativePath, in: url)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
    }

    /// A bundle as the runner leaves it: `complete` screens with every state's artefacts, `unreached` ones with only their last-read state, and `halfWritten` states with a screenshot but no tree.
    private static func bundle(complete: [String] = [], unreached: [String] = [], halfWritten: [String] = [], in directory: TemporaryDirectory) throws -> URL {
        let url = directory.url.appendingPathComponent("Out.simwalk", isDirectory: true)
        for screen in executed where complete.contains(screen.id) {
            for state in screen.states {
                try write(CaptureBundleLayout.screenshotPath(screenID: screen.id, stateSlug: state.slug), in: url)
                try write(CaptureBundleLayout.axTreePath(screenID: screen.id, stateSlug: state.slug), in: url)
            }
        }
        for id in unreached {
            try write(CaptureBundleLayout.unreachedScreenshotPath(screenID: id), in: url)
            try write(CaptureBundleLayout.unreachedAXTreePath(screenID: id), in: url)
        }
        for id in halfWritten {
            try write(CaptureBundleLayout.screenshotPath(screenID: id, stateSlug: light.slug), in: url)
        }
        return url
    }

    private static func progress(screen: String, step: Int?, of count: Int = 0, action: String = "") -> WalkProgress {
        var progress = WalkProgress(tool: "walk", phase: .running, pid: 1, startedAt: Date(timeIntervalSince1970: 0))
        progress.beginScreens(ids)
        progress.currentStep = WalkProgress.CurrentStep(index: ids.firstIndex(of: screen).map { $0 + 1 } ?? 1, total: 4, action: "walk \(screen)", screen: screen)
        if let step {
            progress.beginRouteStep(step, of: count, action: action)
        }
        return progress
    }

    /// The walk's refusal names the screen, the step, the screens already on disk and the `--screens` list that walks the rest.
    @Test
    func theWalkRefusalNamesWhereTheRunnerStoppedAndHowToWalkTheRest() throws {
        let directory = try TemporaryDirectory()
        let url = try Self.bundle(complete: ["02-car"], unreached: ["01-home"], halfWritten: ["03-car-lower", "04-more"], in: directory)
        let stop = WalkRunnerStop(bundleURL: url, progress: Self.progress(screen: "03-car-lower", step: 2, of: 3, action: "scrollTo 'TYRES' (top)"), executed: Self.executed)

        let thrown = try #require(#expect(throws: WalkRunnerStop.self) {
            try WalkCommand.outcome(runnerFailure: nil, handback: nil, sayingWhereRunnerStopped: { stop }, readingBundle: {
                throw CaptureBundleError.manifestMissing(bundlePath: url.path, expectedPath: url.path + "/manifest.json")
            })
        })

        #expect(thrown.description == "the runner exited during screen '03-car-lower', step 2 of 3 (scrollTo 'TYRES' (top)), with no failure recorded, so the capture bundle at \(url.path) has no manifest. 1 screen was captured before it (02-car): walk the rest with --screens 01-home,03-car-lower,04-more")
        #expect(UsageFailureKind.inferred(fromErrorText: thrown.description) == .runnerFailed)
    }

    /// Where the progress file knows the screen but not the step, the sentence names the screen alone; where it knows neither, today's refusal stands.
    @Test
    func withoutAStepTheScreenAloneIsNamedAndWithoutEitherTheRefusalIsUnchanged() throws {
        let directory = try TemporaryDirectory()
        let url = try Self.bundle(in: directory)
        let screenOnly = try #require(WalkRunnerStop(bundleURL: url, progress: Self.progress(screen: "01-home", step: nil), executed: Self.executed))
        #expect(screenOnly.description.hasPrefix("the runner exited during screen '01-home', with no failure recorded"))
        #expect(screenOnly.description.hasSuffix("No screen was captured before it."))

        #expect(WalkRunnerStop(bundleURL: url, progress: nil, executed: Self.executed) == nil)
        let missing = CaptureBundleError.manifestMissing(bundlePath: url.path, expectedPath: url.path + "/manifest.json")
        let thrown = try #require(#expect(throws: CaptureBundleError.self) {
            try WalkCommand.outcome(runnerFailure: nil, handback: nil, sayingWhereRunnerStopped: { nil }, readingBundle: { throw missing })
        })
        #expect(thrown == missing)
    }

    /// A `type` step is named without its text.
    @Test
    func aTypeStepIsNamedWithoutItsText() throws {
        let directory = try TemporaryDirectory()
        let url = try Self.bundle(in: directory)
        let line = Walkbook.RouteStep.type(label: "Password", text: "hunter2", replace: false).progressLine
        let stop = try #require(WalkRunnerStop(bundleURL: url, progress: Self.progress(screen: "01-home", step: 1, of: 1, action: line), executed: Self.executed))

        #expect(stop.description.contains("type into 'Password'"))
        #expect(!stop.description.contains("hunter2"))
    }

    /// A route that is done and a capture under way is named as capturing, not as the route's last step.
    @Test
    func aRunnerThatStopsInACaptureIsNamedAsCapturing() throws {
        let directory = try TemporaryDirectory()
        let url = try Self.bundle(complete: ["01-home"], in: directory)
        var progress = Self.progress(screen: "02-car", step: 3, of: 3, action: "tap 'Car'")
        progress.beginCapturing()
        let stop = try #require(WalkRunnerStop(bundleURL: url, progress: progress, executed: Self.executed))

        #expect(stop.description.hasPrefix("the runner exited while capturing screen '02-car', with no failure recorded"))
        #expect(!stop.description.contains("step 3"))
        #expect(stop.description.hasSuffix("1 screen was captured before it (01-home): walk the rest with --screens 02-car,03-car-lower,04-more"))
    }

    /// Every screen finished: the stop is after the last screen, and the finished screen is not offered for a rerun.
    @Test
    func aRunnerThatStopsAfterTheLastScreenIsNamedAsFinishingTheBundle() throws {
        let directory = try TemporaryDirectory()
        let url = try Self.bundle(complete: ["02-car", "03-car-lower", "04-more"], unreached: ["01-home"], in: directory)
        var progress = Self.progress(screen: "04-more", step: 1, of: 1, action: "tap 'More'")
        progress.beginCapturing()
        for (position, id) in Self.ids.enumerated() {
            let record = CaptureManifest.ScreenRecord(id: id, outcome: .captured, routeTaken: [])
            progress.finishScreen(record, at: position, of: Self.ids, in: url)
        }
        let stop = try #require(WalkRunnerStop(bundleURL: url, progress: progress, executed: Self.executed))

        #expect(stop.description.hasPrefix("the runner exited after the last screen, while finishing the bundle, with no failure recorded"))
        #expect(stop.remaining == ["01-home"])
        #expect(stop.description.hasSuffix("3 screens were captured before it (02-car, 03-car-lower, 04-more): walk the rest with --screens 01-home"))
    }

    /// An id outside `[A-Za-z0-9._,-]` is single-quoted so the rerun line pastes.
    @Test
    func aRerunScreenIDWithShellCharactersIsQuoted() throws {
        let directory = try TemporaryDirectory()
        let screens = ["a b", "it's", "plain"].map { Walkbook.Screen(id: $0, route: [], states: [Self.light]) }
        let url = try Self.bundle(in: directory)
        var progress = WalkProgress(tool: "walk", phase: .running, pid: 1, startedAt: Date(timeIntervalSince1970: 0))
        progress.beginScreens(screens.map(\.id))
        try Self.write(CaptureBundleLayout.axTreePath(screenID: "plain", stateSlug: Self.light.slug), in: url)
        progress.currentStep = WalkProgress.CurrentStep(index: 1, total: 3, screen: "a b")
        let stop = try #require(WalkRunnerStop(bundleURL: url, progress: progress, executed: screens))

        #expect(stop.description.hasSuffix("--screens 'a b','it'\\''s'"))
    }
}
