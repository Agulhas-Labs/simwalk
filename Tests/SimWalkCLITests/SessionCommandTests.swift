//
// Copyright © Agulhas Labs
//

import ArgumentParser
import CoreGraphics
import Fieldwork
import Foundation
import ImageIO
@testable import SimWalkCLI
import SimWalkCore
import SimWalkDriver
import SimWalkMCP
import SimWalkTestSupport
import Testing

/// `simwalk session …` against a fake runner process and a scripted device: no simulator, no `xcodebuild`.
struct SessionCommandTests {
    /// A ready runner: the session test is spawned with the session's directory, the app and state go in `launch.json`, and the answer names the id.
    @Test
    func startSpawnsTheSessionRunnerAndPrintsTheIdOnceReady() throws {
        let fixture = try Fixture()
        fixture.processes.onSpawn = { _ in try? fixture.channel("s1").markReady(Self.ready) }

        let answer = try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])

        let command = try #require(fixture.processes.spawned.first)

        #expect(command.arguments.contains("-only-testing:SimWalkRunner/WalkRunner/testSession"))
        #expect(command.environment["TEST_RUNNER_SIMWALK_SESSION"] == fixture.store.layout(id: "s1").directory.path)
        #expect(try fixture.channel("s1").launch() == LiveSessionLaunch(appBundleID: "com.example.live", state: Walkbook.CaptureState(theme: .dark)))
        #expect(fixture.store.record(id: "s1")?.pid == fixture.processes.nextPID)
        #expect(answer.residue.first == "id: s1")
        #expect(answer.verdict == .unqualified("session s1 ready"))
    }

    /// `perform` passes `note` to the simulator build: an empty build directory is told as a cold build (SimWalk#98, #118).
    @Test
    func startOverAnEmptyBuildDirectoryTellsTheCallerItIsAColdBuild() throws {
        let fixture = try Fixture()
        fixture.processes.onSpawn = { _ in try? fixture.channel("s1").markReady(Self.ready) }
        var notes: [String] = []

        _ = try fixture.start(["--device", "UDID-1", "--app", "com.example.live"], note: { notes.append($0) })

        #expect(notes == ["building the runner (c0ffee) — a first build takes several minutes"])
    }

    /// A device whose session is alive is refused before anything is spawned.
    @Test
    func startRefusesADeviceWithALiveSession() throws {
        let fixture = try Fixture()
        _ = try fixture.store.create(id: "old")
        try fixture.store.write(LiveSessionRecord(id: "old", pid: 99, udid: "UDID-1", app: "com.example.live", startedAt: Date(timeIntervalSince1970: 0), foundAppearance: nil))
        fixture.processes.runner(99)

        #expect(throws: LiveSessionHostError.alreadyRunning(udid: "UDID-1", id: "old", pid: 99)) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live"])
        }

        #expect(fixture.processes.spawned.isEmpty)
    }

    /// A runner that never becomes ready is stopped, the device handed back, its diagnosis read, and its directory removed.
    @Test
    func startCleansUpARunnerThatNeverBecomesReady() throws {
        let fixture = try Fixture()

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live"])
        }

        guard case let .neverReady(reason, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }

        #expect(reason == "no ready.json within 180 s")
        #expect(fixture.processes.signalled.map(\.group) == [fixture.processes.nextPID])
        #expect(lines.contains { $0.contains("the runner wrote no result bundle") })
        #expect(fixture.script.calls.contains { $0.arguments == AccessibilityPreference.enableArguments(udid: "UDID-1")[0] })
        #expect(fixture.store.all().isEmpty)
    }

    /// `--device` with `--lease`, and neither, are refused at parse time.
    @Test
    func startTakesExactlyOneOfDeviceAndLease() {
        let both = ["--app", "a", "--device", "U", "--lease", "T"]

        #expect(throws: (any Error).self) { try SessionStartCommand.parse(both) }
        #expect(throws: (any Error).self) { try SessionStartCommand.parse(["--app", "a"]) }
    }

    /// A `--state` missing its theme is refused naming the key, in the words a walkbook's refusal uses rather than Foundation's dump of its decoding context (SimWalk#223).
    @Test
    func aStateWithoutAThemeIsRefusedNamingTheMissingKey() {
        let reason = "missing key 'theme'. " + Self.stateShape

        #expect(throws: LiveSessionHostError.unreadableState(reason: reason)) {
            try SessionStartCommand.captureState(#"{"orientation":"landscape"}"#)
        }
    }

    /// One refusal names every unknown key, every missing one and the shape a state takes, so a bad `--state` is fixed in one go (SimWalk#310).
    @Test
    func aBadStateIsRefusedNamingEverythingWrongWithIt() throws {
        let error = try #require(throws: LiveSessionHostError.self) {
            try SessionStartCommand.captureState(#"{"id":"light","launchArguments":["-x"]}"#)
        }
        let text = "\(error)"

        #expect(text.contains("unknown key 'id'"))
        #expect(text.contains("unknown key 'launchArguments' (did you mean 'arguments'?)"))
        #expect(text.contains("missing key 'theme'"))
        #expect(text.components(separatedBy: Self.stateShape).count == 2)
    }

    /// A value the decode stops at is named after the keys found before it.
    @Test
    func aStateWithAWrongValueNamesItBesideItsUnknownKeys() throws {
        let error = try #require(throws: LiveSessionHostError.self) {
            try SessionStartCommand.captureState(#"{"id":"x","theme":"purple"}"#)
        }
        let text = "\(error)"

        #expect(text.contains("unknown key 'id'"))
        #expect(text.contains("invalid String value purple at theme"))
        #expect(text.hasSuffix(Self.stateShape))
    }

    private static var stateShape: String {
        #"A state takes theme (required: "light" or "dark") and, optionally, dynamicTypeSize, locale, arguments, environment, layoutDirection, location, resetPermissions, orientation"#
    }

    /// A warm read renders exactly what `inspect` renders for the same screen, `--match` included.
    @Test
    func readRendersWhatInspectRendersForTheSameScreen() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        fixture.onPause = {
            let channel = fixture.channel("s1")
            if let request = try? channel.request(1), (try? channel.response(to: 1)) == nil {
                try? channel.respond(LiveSessionResponse(n: request.n, action: .read, screen: Self.screen))
            }
        }
        let command = try SessionReadCommand.parse(["s1", "--match", "welcome"])

        let answer = try command.perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)

        let inspected = try InspectCommand.outcome(runnerFailure: nil, handback: nil, readingScreen: { Self.screen }, match: "welcome")

        #expect(answer == inspected)
        #expect(answer.text.contains("Welcome to Health"))
    }

    /// A read with `--screenshot` sends the flag, fits the response's PNG into the session's `screenshots/read-<n>.png` and prints the line right after the screen's hash.
    @Test
    func readWithAScreenshotWritesItIntoTheSessionAndPrintsTheLine() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        var sent: LiveSessionRequest?
        let png = try Self.png(width: 804, height: 1748)
        fixture.onPause = {
            let channel = fixture.channel("s1")
            if let request = try? channel.request(1), (try? channel.response(to: 1)) == nil {
                sent = request
                try? channel.respond(LiveSessionResponse(n: request.n, action: .read, screen: Self.screen, screenshot: png))
            }
        }
        let command = try SessionReadCommand.parse(["s1", "--screenshot-scale", "2"])

        let answer = try command.perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)

        let file = fixture.store.layout(id: "s1").screenshot(read: 1)

        #expect(sent?.screenshot == true)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(answer.residue[1] == "screenshot: \(file.path) (804×1748 px, 2× point scale, about 1,874 tokens to view)")
    }

    /// An image that did not arrive is the line saying why, the runner's reason first; the read itself still answers.
    @Test
    func readWithAScreenshotThatDidNotArriveSaysWhy() throws {
        for (refusal, expected) in [("past the reply cap", "past the reply cap"), (nil, "the runner sent no image")] {
            let fixture = try Fixture()
            try fixture.session("s1", pid: 77)
            fixture.processes.runner(77)
            fixture.onPause = {
                let channel = fixture.channel("s1")
                if let request = try? channel.request(1), (try? channel.response(to: 1)) == nil {
                    try? channel.respond(LiveSessionResponse(n: request.n, action: .read, screen: Self.screen, screenshotRefusal: refusal))
                }
            }
            let command = try SessionReadCommand.parse(["s1", "--screenshot"])

            let answer = try command.perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)

            #expect(answer.residue[1] == "screenshot: not written — \(expected)")
            #expect(!FileManager.default.fileExists(atPath: fixture.store.layout(id: "s1").screenshots.path))
        }
    }

    @Test
    func aScreenshotScaleOutsideOneToThreeIsAUsageErrorNamingIt() {
        #expect(throws: (any Error).self) { try SessionReadCommand.parse(["s1", "--screenshot-scale", "4"]) }
        #expect(throws: (any Error).self) { try InspectCommand.parse(["--app", "x", "--screenshot-scale", "4"]) }
        #expect(throws: Never.self) { try InspectCommand.parse(["--app", "x", "--screenshot-of", "-Done"]) }
    }

    /// A 2× PNG of the fixture screen, matching its 402×874 frame in shape.
    static func png(width: Int, height: Int, sourceLocation: SourceLocation = #_sourceLocation) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB), sourceLocation: sourceLocation)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), sourceLocation: sourceLocation)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage(), sourceLocation: sourceLocation)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil), sourceLocation: sourceLocation)
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination), sourceLocation: sourceLocation)
        return data as Data
    }

    /// `step` sends the walkbook step and its guard as the next request and prints the runner's answer: the landed step, the screen's hash and the delta.
    @Test
    func stepSendsTheStepWithItsGuardAndPrintsTheLandedStep() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        var sent: LiveSessionRequest?
        let tree = try #require(Self.screen.tree)
        fixture.onPause = {
            let channel = fixture.channel("s1")
            if let request = try? channel.request(1), (try? channel.response(to: 1)) == nil {
                sent = request
                let delta = ScreenDelta(from: tree, to: tree)
                try? channel.respond(LiveSessionResponse(n: 1, action: .step, screen: Self.screen, step: .landed(.tap(label: "Steps"), delta: delta)))
            }
        }

        let answer = try SessionStepCommand.parse(["s1", #"{"tap":{"label":"Steps"}}"#, "--guard", "1a2b3c4d"])
            .perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)

        #expect(sent == LiveSessionRequest(n: 1, action: .step, step: .tap(label: "Steps"), guardHash: "1a2b3c4d"))
        #expect(answer.verdict == .unqualified("landed tap 'Steps' — now on root (no identifier — no container in the content carries one)"))
        #expect(answer.residue.prefix(3) == [#"step: {"tap":{"label":"Steps"}}"#, "screen \(ScreenHash.of(tree))", "delta: nothing appeared or disappeared"])
    }

    /// SimWalk#253: a step's usage line carries the step as sent and the verdict the caller saw, so an answer lost to `| tail` can be reconstructed.
    @Test
    func stepLogsTheStepAsSentAndTheVerdictLine() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        let tree = try #require(Self.screen.tree)
        fixture.onPause = {
            let channel = fixture.channel("s1")
            if (try? channel.request(1)) != nil, (try? channel.response(to: 1)) == nil {
                try? channel.respond(LiveSessionResponse(n: 1, action: .step, screen: Self.screen, step: .landed(.tap(label: "Steps"), delta: ScreenDelta(from: tree, to: tree))))
            }
        }
        let directory = try TemporaryDirectory()
        let log = UsageLog(directory: directory.url, now: { Date(timeIntervalSince1970: 0) })
        let json = #"{"tap":{"label":"Steps"}}"#
        let command = try SessionStepCommand.parse(["s1", json])
        var printed = ""

        try command.run(
            log: log,
            emit: { printed += $0 },
            perform: { try command.perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now) }
        )

        let entry = try #require(try Self.entries(of: log).first)
        #expect(entry.tool == "session step")
        #expect(entry.step == json)
        #expect(entry.verdict?.hasPrefix("ok — landed tap 'Steps'") == true)
        try #expect(printed.contains(#require(entry.verdict)))
    }

    private static func entries(of log: UsageLog) throws -> [UsageLog.Entry] {
        try String(contentsOf: log.fileURL, encoding: .utf8).split(separator: "\n").map {
            try JSONDecoder().decode(UsageLog.Entry.self, from: Data($0.utf8))
        }
    }

    /// SimWalk#75: a session whose pid another process has since taken has no runner to answer — `read` and `step` say so at once rather than waiting out their timeout on a live stranger.
    @Test(arguments: ["read", "step"])
    func readAndStepOnAReusedPidSayTheRunnerStopped(_ verb: String) throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        fixture.processes.startTimes[77] = Date(timeIntervalSince1970: 3600)

        #expect(throws: LiveSessionError.runnerExited(number: 1, exit: nil, step: verb == "step" ? "tap 'Steps'" : nil)) {
            if verb == "read" {
                _ = try SessionReadCommand.parse(["s1"]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
            } else {
                _ = try SessionStepCommand.parse(["s1", #"{"tap":{"label":"Steps"}}"#]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
            }
        }
    }

    /// SimWalk#240: `read` and `step` on a runner killed mid-session say how it ended, not only that it stopped.
    ///
    /// It leaves no exit record, so they say it from what it left in the session's directory: the result bundle's failure, and the last of `xcodebuild`'s output without its `[MT]` diagnostics.
    @Test(arguments: ["read", "step"])
    func readAndStepOnAKilledRunnerSayHowItEnded(_ verb: String) throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        let layout = fixture.store.layout(id: "s1")
        try FileManager.default.createDirectory(at: layout.resultBundle, withIntermediateDirectories: true)
        try """
        Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.
        2026-10-23 23:20:49.729 xcodebuild[34662:121953085] [MT] IDESchemeActionSDKRecord: operatingSystemBuild = <DVTBuildVersion 24A94232>
        Failing tests:
        \tWalkRunner.testSession()

        ** TEST EXECUTE FAILED **

        """.write(to: layout.runnerLog, atomically: true, encoding: .utf8)
        let summary = #"{"testFailures":[{"failureText":"Test crashed with signal kill.","testName":"testSession()"}]}"#
        let shell = Shell(script: { _, arguments, _ in
            Shell.Result(status: 0, standardOutput: arguments.contains("summary") ? summary : "", standardError: "")
        })

        let refusal = try #require(throws: LiveSessionError.self) {
            if verb == "read" {
                _ = try SessionReadCommand.parse(["s1"]).perform(store: fixture.store, processes: fixture.processes, shell: shell, pause: fixture.pause, now: fixture.now)
            } else {
                _ = try SessionStepCommand.parse(["s1", #"{"tap":{"label":"Steps"}}"#]).perform(store: fixture.store, processes: fixture.processes, shell: shell, pause: fixture.pause, now: fixture.now)
            }
        }

        #expect(refusal.description.components(separatedBy: "\n") == [
            "the session's runner stopped before answering request 1\(verb == "step" ? " (tap 'Steps')" : ""), leaving no exit record",
            "result bundle: \(layout.resultBundle.path)",
            "failure: Test crashed with signal kill. (testSession())",
            "the last of xcodebuild's output (\(layout.runnerLog.path)):",
            "  Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.",
            "  Failing tests:",
            "  WalkRunner.testSession()",
            "  ** TEST EXECUTE FAILED **",
        ])
    }

    /// A step that is not a walkbook route step is refused before anything is sent.
    @Test
    func stepRefusesJSONThatIsNotARouteStep() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)

        #expect(throws: (any Error).self) {
            try SessionStepCommand.parse(["s1", #"{"poke":{}}"#]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        }
        #expect(fixture.store.layout(id: "s1").requestNumbers().isEmpty)
    }

    /// SimWalk#293: an unknown step kind is the caller's argument refused, so it logs as `input-refused`, in the problem's own words with no `DecodingError` wrapper.
    @Test(arguments: [
        #"{"hold":{"label":"For grown-ups","seconds":3.5}}"#,
        #"{"longPress":{"label":"Row","seconds":600}}"#,
    ])
    func aRefusedStepLogsAsInputRefused(json: String) throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        let directory = try TemporaryDirectory()
        let log = UsageLog(directory: directory.url, now: { Date(timeIntervalSince1970: 0) })
        let command = try SessionStepCommand.parse(["s1", json])

        #expect(throws: (any Error).self) {
            try command.run(
                log: log,
                emit: { _ in },
                perform: { try command.perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now) }
            )
        }

        let entry = try #require(try Self.entries(of: log).first)
        #expect(entry.kind == .inputRefused)
        #expect(entry.error?.contains("DecodingError") == false)
        #expect(entry.error?.contains("Debug description") == false)
    }

    /// A step `validate` would refuse is refused by name before anything is sent, so a session cannot save a walkbook `validate` rejects (SimWalk#198).
    @Test(arguments: [
        (#"{"longPress":{"label":"Row","seconds":600}}"#, "long-presses for 600 s"),
        (#"{"swipe":{"direction":"sideways"}}"#, "swipes 'sideways'"),
    ])
    func stepRefusesAStepValidateWouldRefuse(json: String, named: String) throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)

        #expect {
            try SessionStepCommand.parse(["s1", json]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        } throws: { error in
            "\(error)".contains(named)
        }
        #expect(fixture.store.layout(id: "s1").requestNumbers().isEmpty)
    }

    /// `launch` is a walkbook's step and never a session's, which is already past launch (SimWalk#314).
    @Test
    func stepRefusesLaunchBeforeSendingAnything() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)

        #expect {
            try SessionStepCommand.parse(["s1", #"{"launch":{}}"#]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        } throws: { error in
            "\(error)".contains("already past launch")
        }
        #expect(fixture.store.layout(id: "s1").requestNumbers().isEmpty)
    }

    /// A session has no screen and no step index, so its refusal names neither (SimWalk#214).
    @Test
    func aRefusedStepIsWordedAsASessionsNotAScreens() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)

        let thrown = #expect(throws: (any Error).self) {
            try SessionStepCommand.parse(["s1", #"{"swipe":{"direction":"sideways"}}"#]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        }

        let message = try "\(#require(thrown))"

        #expect(message.contains("the step swipes 'sideways'"))
        #expect(!message.contains("screen 'session step'"))
        #expect(!message.contains("route step 0"))
    }

    /// An unknown id is refused by name.
    @Test
    func readAndEndRefuseAnUnknownSession() throws {
        let fixture = try Fixture()

        #expect(throws: LiveSessionHostError.unknownSession(id: "nope")) {
            try SessionReadCommand.parse(["nope"]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        }
        #expect(throws: LiveSessionHostError.unknownSession(id: "nope")) {
            try SessionEndCommand.parse(["nope"]).perform(store: fixture.store, processes: fixture.processes, shell: Shell(script: fixture.script.run), pause: fixture.pause, now: fixture.now)
        }
    }

    /// A stale record whose pid another process has since taken is not running: `list` says the pid is not the session's runner, and `start` on its device is not refused for it.
    @Test
    func aReusedPidIsNeitherListedAsRunningNorRefusesAStart() throws {
        let fixture = try Fixture()
        try fixture.session("stale", pid: 12)
        fixture.processes.runner(12)
        fixture.processes.startTimes[12] = Date(timeIntervalSince1970: 3600)
        fixture.processes.onSpawn = { _ in try? fixture.channel("s1").markReady(Self.ready) }

        let listed = SessionListCommand.answer(store: fixture.store, processes: fixture.processes, leases: fixture.leases, shell: Shell(script: fixture.script.run), pause: fixture.pause, now: fixture.now)

        #expect(listed.verdict == .unqualified("1 session, 0 running"))
        #expect(listed.residue.count == 2)
        #expect(listed.residue.first == "stale · com.example.live · UDID-1 · exited: pid 12 is running but is not this session's runner: it started 3600 s after this session's record was written — `simwalk session end stale` cleans it up")
        #expect(listed.residue.last == "stale · accessibility: the runner stopped without `end`, its teardown switched \(AccessibilityPreference.domain) \(AccessibilityPreference.key) off, and `session list` switched it back on for UDID-1 and saw it hold")
        #expect(LiveSessionStart(store: fixture.store, processes: fixture.processes).liveSession(on: "UDID-1") == nil)
        _ = try fixture.start(["--device", "UDID-1", "--app", "com.example.live"])
        #expect(fixture.store.record(id: "s1") != nil)
    }

    /// A session whose runner is gone is listed as exited, with the command that cleans it up — and `end` does.
    @Test
    func listReportsADeadPidAndEndCleansItUp() throws {
        let fixture = try Fixture()
        try fixture.session("alive", pid: 10)
        try fixture.session("dead", pid: 11)
        fixture.processes.runner(10)

        let listed = SessionListCommand.answer(store: fixture.store, processes: fixture.processes, leases: fixture.leases, shell: Shell(script: fixture.script.run), pause: fixture.pause, now: fixture.now)

        #expect(listed.verdict == .unqualified("2 sessions, 1 running"))
        #expect(listed.residue.contains("dead · com.example.live · UDID-1 · exited: pid 11 is gone — `simwalk session end dead` cleans it up"))
        #expect(listed.residue.contains("alive · com.example.live · UDID-1 · running (pid 10)"))
        #expect(listed.residue.count == 2)
        #expect(!fixture.script.calls.contains { $0.arguments == AccessibilityPreference.enableArguments(udid: "UDID-1")[0] })

        let ended = try SessionEndCommand.parse(["dead"]).perform(store: fixture.store, processes: fixture.processes, shell: Shell(script: fixture.script.run), pause: fixture.pause, now: fixture.now)

        #expect(ended.residue.first == "the runner (pid 11) had already exited")
        // `alive`'s runner holds UDID-1, so the handback is deferred and `dead` kept for the `end` that makes it (SimWalk#128).
        #expect(ended.residue.contains { $0.hasPrefix("did not hand UDID-1 back: another session's runner holds it") })
        #expect(fixture.store.all().map(\.id) == ["alive", "dead"])
    }

    /// A session whose runner stopped without `end` — the idle timeout here — has its device's accessibility switched back on by the next `list`, once, and every `list` says so: the XCUITest teardown switched it off after the runner's last line, when nothing on the host was running.
    @Test
    func listSwitchesAccessibilityBackOnOnceAfterAnIdleExit() throws {
        let fixture = try Fixture()
        try fixture.session("idle", pid: 11)
        try fixture.channel("idle").markExit(.idle(after: 900, served: 3, stoppedAt: Date(timeIntervalSince1970: 60)))
        let enable = AccessibilityPreference.enableArguments(udid: "UDID-1")[0]
        let list = { SessionListCommand.answer(store: fixture.store, processes: fixture.processes, leases: fixture.leases, shell: Shell(script: fixture.script.run), pause: fixture.pause, now: fixture.now) }

        let first = list()
        let writes = fixture.script.calls.count { $0.arguments == enable }
        let second = list()

        #expect(writes == 1)
        #expect(fixture.script.calls.count { $0.arguments == enable } == 1)
        #expect(first.verdict == .unqualified("1 session, 0 running"))
        #expect(first.residue.last == "idle · accessibility: the runner stopped without `end`, its teardown switched \(AccessibilityPreference.domain) \(AccessibilityPreference.key) off, and `session list` switched it back on for UDID-1 and saw it hold")
        #expect(first.residue.count == 2)
        #expect(second.residue == first.residue)
    }

    /// SimWalk#219: `session start` has no `--app-path` and boots nothing, so its check reads the installed bundle; deleting the call lets an iPhone-only app start a session on an iPad.
    @Test
    func startRefusesAnInstalledIPhoneOnlyAppOnAnIPad() throws {
        let directory = try TemporaryDirectory()
        let app = directory.url.appendingPathComponent("PhoneOnly.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["UIDeviceFamily": [1]], format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        let fixture = try Fixture(appPath: app.path, deviceType: "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5")

        let thrown = try #require(#expect(throws: SimulatorError.self) {
            _ = try fixture.start(["--device", "UDID-1", "--app", "com.example.live"])
        })

        guard case .iPhoneOnlyAppOnIPad = thrown else {
            Issue.record("expected the iPhone-only refusal, got \(String(describing: thrown))")
            return
        }
        #expect(!fixture.script.calls.contains { $0.arguments.contains("build-for-testing") })
        #expect(fixture.processes.spawned.isEmpty)
    }

    /// A state whose theme the device is not in reboots the device into it before the runner is spawned — the cure for an appearance a simulator reports and does not draw — and the runner is still told what the device was found in, which is what it puts back.
    @Test
    func startSettlesTheDeviceWhenTheStateThemeDiffers() throws {
        let fixture = try Fixture(appearance: "light")
        var callsAtSpawn = 0
        fixture.processes.onSpawn = { _ in
            callsAtSpawn = fixture.script.calls.count
            try? fixture.channel("s1").markReady(Self.ready)
        }

        let answer = try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])

        let beforeSpawn = fixture.script.calls.prefix(callsAtSpawn).map(\.arguments)

        #expect(beforeSpawn.contains(["simctl", "ui", "UDID-1", "appearance", "dark"]))
        #expect(beforeSpawn.contains(["simctl", "shutdown", "UDID-1"]))
        #expect(beforeSpawn.contains(["simctl", "bootstatus", "UDID-1", "-b"]))
        #expect(fixture.processes.spawned.first?.environment["TEST_RUNNER_SIMWALK_DEVICE_APPEARANCE"] == "light")
        #expect(fixture.store.record(id: "s1")?.foundAppearance == .light)
        #expect(answer.residue.last == "settled: UDID-1 was light and the state is dark, so it was rebooted dark first; `session end` puts it back to light")
    }

    /// A state in the appearance the device is already in reboots nothing.
    @Test
    func startDoesNotSettleWhenTheStateThemeMatches() throws {
        let fixture = try Fixture(appearance: "dark")
        fixture.processes.onSpawn = { _ in try? fixture.channel("s1").markReady(Self.ready) }

        let answer = try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])

        #expect(!fixture.script.calls.contains { $0.arguments.starts(with: ["simctl", "shutdown"]) })
        #expect(fixture.processes.spawned.first?.environment["TEST_RUNNER_SIMWALK_DEVICE_APPEARANCE"] == "dark")
        #expect(!answer.residue.contains { $0.hasPrefix("settled:") })
    }

    /// A settle that fails starts nothing, and the refusal names the settle to run by hand.
    @Test
    func startRefusesWhenTheSettleFails() throws {
        let fixture = try Fixture(appearance: "light", failing: ["shutdown"])

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        #expect(error == .settleFailed(
            udid: "UDID-1",
            theme: .dark,
            step: "shutting it down",
            reason: "An error was encountered processing the command (code=164)",
            command: "xcrun simctl ui UDID-1 appearance dark && xcrun simctl shutdown UDID-1 && xcrun simctl boot UDID-1 && xcrun simctl bootstatus UDID-1 -b"
        ))
        #expect(fixture.processes.spawned.isEmpty)
        #expect(fixture.store.all().isEmpty)
    }

    /// A second start on a device whose claim a live start holds is refused before it builds or settles anything.
    @Test
    func startRefusesADeviceAnotherStartHasClaimed() throws {
        let fixture = try Fixture(appearance: "light")
        fixture.processes.alive.insert(777)
        let held = try LiveSessionStart(store: fixture.store, processes: fixture.processes).claim(udid: "UDID-1", holder: 777)

        #expect(throws: LiveSessionHostError.startInProgress(udid: "UDID-1", holder: 777)) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        #expect(!fixture.script.calls.contains { $0.arguments.contains("build-for-testing") || $0.arguments.starts(with: ["simctl", "ui"]) || $0.arguments.starts(with: ["simctl", "shutdown"]) })
        #expect(fixture.processes.spawned.isEmpty)
        #expect(FileManager.default.fileExists(atPath: held.file.path))
    }

    /// A start under `--lease T` records T, so the handback can tell its own caller's lease from a stranger's; a start by UDID records none.
    @Test
    func startUnderALeaseRecordsItsToken() throws {
        let fixture = try Fixture()
        _ = try fixture.leases.acquire(udid: "UDID-1", ttl: 1800, holderPID: getpid(), now: Date(timeIntervalSince1970: 0), token: "LEASE-1")
        fixture.processes.onSpawn = { _ in try? fixture.channel("s1").markReady(Self.ready) }

        _ = try fixture.start(["--lease", "LEASE-1", "--app", "com.example.live"])

        #expect(fixture.store.record(id: "s1")?.leaseToken == "LEASE-1")
    }

    /// A claim whose claimant has died is taken over, and a start releases its claim once its record is written.
    @Test
    func startReclaimsADeadClaimantsClaimAndReleasesItsOwn() throws {
        let fixture = try Fixture()
        let stale = try LiveSessionStart(store: fixture.store, processes: fixture.processes).claim(udid: "UDID-1", holder: 778)
        fixture.processes.onSpawn = { _ in try? fixture.channel("s1").markReady(Self.ready) }

        _ = try fixture.start(["--device", "UDID-1", "--app", "com.example.live"])

        #expect(fixture.store.record(id: "s1") != nil)
        #expect(!FileManager.default.fileExists(atPath: stale.file.path))
    }

    /// A start's claim is released once its record is written, before it waits for the runner: an `end` while the runner is still launching would otherwise take the session's own start for another holder of the device (SimWalk#128).
    @Test
    func startReleasesItsClaimBeforeWaitingForTheRunner() throws {
        let fixture = try Fixture()
        var claimedWhileWaiting: Bool?
        fixture.onPause = {
            guard claimedWhileWaiting == nil else { return }
            claimedWhileWaiting = FileManager.default.fileExists(atPath: fixture.store.claim(udid: "UDID-1").path)
            try? fixture.channel("s1").markReady(Self.ready)
        }

        _ = try fixture.start(["--device", "UDID-1", "--app", "com.example.live"])

        #expect(claimedWhileWaiting == false)
    }

    /// A start that fails after its settle puts the device back in the appearance it found, which nothing else would.
    @Test
    func startThatFailsAfterASettleHandsTheAppearanceBack() throws {
        let fixture = try Fixture(appearance: "light")
        fixture.processes.spawnError = RunnerError.walkFailed(reason: "could not start xcrun")

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        let calls = fixture.script.calls.map(\.arguments)
        let rebooted = try #require(calls.lastIndex(of: ["simctl", "shutdown", "UDID-1"]))

        #expect(calls.suffix(from: rebooted).contains(["simctl", "ui", "UDID-1", "appearance", "light"]))
        #expect(error.description.contains("could not start xcrun"))
        #expect(fixture.store.all().isEmpty)
    }

    /// SimWalk#159: the appearance line of a start that could not put the device back names the session, not a walk.
    @Test
    func startThatCannotPutTheAppearanceBackNamesTheSession() throws {
        let fixture = try Fixture(appearance: "light")
        let write = DeviceAppearance.setArguments(.light, udid: "UDID-1")
        fixture.processes.spawnError = RunnerError.walkFailed(reason: "could not start xcrun")

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#], refusing: write)
        }

        guard case let .neverReady(_, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }
        let line = try #require(lines.first { $0.hasPrefix("⚠ appearance:") })

        #expect(line.contains("UDID-1 was light before this session started and could not be put back"))
        #expect(!line.contains("walk"))
    }

    /// A runner that never becomes ready after a settle is refused with the settle's reboot named, since its launch of the app came straight after it (SimWalk#69), and the stop puts the found appearance back.
    @Test
    func startWhoseRunnerNeverBecomesReadyAfterASettleNamesTheReboot() throws {
        let fixture = try Fixture(appearance: "light")

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        guard case let .neverReady(reason, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }
        let calls = fixture.script.calls.map(\.arguments)
        let rebooted = try #require(calls.lastIndex(of: ["simctl", "shutdown", "UDID-1"]))

        #expect(reason == "no ready.json within 180 s")
        #expect(lines.last == "settled: UDID-1 was rebooted dark just before this runner was started, so its launch of the app came straight after that reboot — a walk's runner has failed its launch there before (SimWalk#68), for a cause not yet established")
        #expect(calls.suffix(from: rebooted).contains(["simctl", "ui", "UDID-1", "appearance", "light"]))
        #expect(fixture.store.all().isEmpty)
    }

    /// A runner that never becomes ready on a device no settle rebooted is refused without a settle line: the line says what happened, and nothing did.
    @Test
    func startWhoseRunnerNeverBecomesReadyWithoutASettleNamesNoReboot() throws {
        let fixture = try Fixture(appearance: "dark")

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        guard case let .neverReady(_, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }

        #expect(!fixture.script.calls.contains { $0.arguments.starts(with: ["simctl", "shutdown"]) })
        #expect(!lines.contains { $0.hasPrefix("settled:") })
    }

    /// A start whose runner never becomes ready, on a device a second start claims during the ready wait, leaves the device alone (SimWalk#128).
    @Test
    func neverReadyStartLeavesADeviceASecondStartClaimedAlone() throws {
        let fixture = try Fixture(appearance: "dark")
        let secondStart: Int32 = 9999
        fixture.processes.alive.insert(secondStart)
        var plantedAt: Int?
        var claim: LiveSessionClaim?
        fixture.onPause = {
            guard plantedAt == nil else { return }
            plantedAt = fixture.script.calls.count
            claim = try? LiveSessionClaim.take(udid: "UDID-1", in: fixture.store, holder: secondStart, isAlive: fixture.processes.isAlive)
        }

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        guard case let .neverReady(_, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }

        #expect(claim != nil)
        #expect(lines.contains { $0.hasPrefix("did not hand UDID-1 back") })
        #expect(try fixture.script.calls.count == #require(plantedAt))
    }

    /// A never-ready start under its own lease hands the device back: the lease it holds is its own, not another holder's (SimWalk#128).
    @Test
    func neverReadyStartUnderItsOwnLeaseStillHandsTheDeviceBack() throws {
        let fixture = try Fixture()
        _ = try fixture.leases.acquire(udid: "UDID-1", ttl: 1800, holderPID: getpid(), now: Date(timeIntervalSince1970: 0), token: "LEASE-1")

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--lease", "LEASE-1", "--app", "com.example.live"])
        }

        guard case let .neverReady(_, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }

        #expect(!lines.contains { $0.hasPrefix("did not hand UDID-1 back") })
        #expect(fixture.script.calls.contains { $0.arguments == AccessibilityPreference.enableArguments(udid: "UDID-1")[0] })
    }

    /// A start whose record cannot be written still hands the device back: its own claim, still held, is not another holder (SimWalk#128).
    @Test
    func neverReadyStartWhoseRecordCannotBeWrittenStillHandsTheDeviceBack() throws {
        let fixture = try Fixture(appearance: "dark")
        fixture.processes.alive.insert(getpid())
        // A directory where the record goes, so writing it fails after the spawn.
        fixture.processes.onSpawn = { _ in
            try? FileManager.default.createDirectory(at: fixture.store.layout(id: "s1").record, withIntermediateDirectories: true)
        }

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        guard case let .neverReady(reason, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }

        #expect(!reason.hasPrefix("no ready.json"))
        #expect(!lines.contains { $0.hasPrefix("did not hand UDID-1 back") })
        #expect(!fixture.script.calls.isEmpty)
    }

    /// A never-ready start on a device a walk holds, whose record could not be written, removes its directory rather than keeping it with a deferral: no `session end` could find a session without its record (SimWalk#128 review).
    ///
    /// The holder is named as `end` names it.
    @Test
    func neverReadyStartWithoutARecordOnABusyDeviceLeavesNoDirectory() throws {
        let fixture = try Fixture(appearance: "dark")
        fixture.processes.alive.insert(getpid())
        fixture.processes.alive.insert(9999)
        fixture.processes.onSpawn = { _ in
            try? FileManager.default.createDirectory(at: fixture.store.layout(id: "s1").record, withIntermediateDirectories: true)
            _ = try? WalkClaim.take(udid: "UDID-1", in: fixture.leases, holder: 9999, isAlive: fixture.processes.isAlive)
        }

        let error = try #require(throws: LiveSessionHostError.self) {
            try fixture.start(["--device", "UDID-1", "--app", "com.example.live", "--state", #"{"theme":"dark"}"#])
        }

        guard case let .neverReady(_, lines) = error else {
            Issue.record("expected neverReady, got \(error)")
            return
        }

        #expect(lines.contains { $0.hasPrefix("did not hand UDID-1 back: a walk holds it") })
        #expect(!lines.contains { $0.contains("the handback is deferred") })
        #expect(lines.contains { $0.hasPrefix("removed ") && $0.hasSuffix(": no session record was written, so no later `end` could find it to complete the handback") })
        #expect(!FileManager.default.fileExists(atPath: fixture.store.layout(id: "s1").directory.path))
    }

    /// `end` puts back the appearance `start` found, whatever the session left the device in.
    @Test
    func endPutsTheFoundAppearanceBack() throws {
        let fixture = try Fixture(appearance: "dark")
        try fixture.session("s1", pid: 11)

        let ended = try SessionEndCommand.parse(["s1"]).perform(store: fixture.store, processes: fixture.processes, shell: Shell(script: fixture.script.run), pause: fixture.pause, now: fixture.now)

        #expect(fixture.script.calls.map(\.arguments).contains(["simctl", "ui", "UDID-1", "appearance", "light"]))
        #expect(ended.verdict == .reporting(qualifications: [], detail: "ended session s1"))
    }

    /// The MCP `session` tool answers `read` and `step` word for word as the CLI does, through the same commands.
    @Test
    func theMCPSessionToolAnswersWhatTheCLIAnswersForReadAndStep() throws {
        let fixture = try Fixture()
        try fixture.session("s1", pid: 77)
        fixture.processes.runner(77)
        let tree = try #require(Self.screen.tree)
        fixture.onPause = {
            let channel = fixture.channel("s1")
            for number in channel.layout.requestNumbers() where (try? channel.response(to: number)) == nil {
                guard let request = try? channel.request(number) else { continue }
                let step = request.action == .step ? LiveSessionStepAnswer.landed(.tap(label: "Steps"), delta: ScreenDelta(from: tree, to: tree)) : nil
                try? channel.respond(LiveSessionResponse(n: number, action: request.action, screen: Self.screen, step: step))
            }
        }
        let serve: ([String: Any]) throws -> Answer = { arguments in
            let invocation = try MCPToolInvocation(tool: "session", arguments: arguments)
            return try MCPToolRunner.sessionAnswer(invocation.argumentVector, store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        }

        let servedRead = try serve(["action": "read", "id": "s1", "match": "welcome"])
        let printedRead = try SessionReadCommand.parse(["s1", "--match", "welcome"]).perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)
        let servedStep = try serve(["action": "step", "id": "s1", "step": ["tap": ["label": "Steps"]], "guard": ScreenHash.of(tree)])
        let printedStep = try SessionStepCommand.parse(["s1", #"{"tap":{"label":"Steps"}}"#, "--guard", ScreenHash.of(tree)])
            .perform(store: fixture.store, processes: fixture.processes, pause: fixture.pause, now: fixture.now)

        #expect(servedRead.text == printedRead.text)
        #expect(servedStep.text == printedStep.text)
        #expect(servedStep.residue.first == #"step: {"tap":{"label":"Steps"}}"#)
        #expect(try fixture.channel("s1").request(3)?.guardHash == ScreenHash.of(tree))
    }
}

extension SessionCommandTests {
    static let ready = LiveSessionReady(device: CaptureManifest.Device(name: "iPhone 17 Pro", udid: "UDID-1", osVersion: "26.5"), runnerCommit: nil, readyAt: Date(timeIntervalSince1970: 0))

    static let screen = LiveScreen(
        appBundleID: "com.example.live",
        device: CaptureManifest.Device(name: "iPhone 17 Pro", udid: "UDID-1", osVersion: "26.5"),
        runnerCommit: "c0ffee0000000000000000000000000000000000",
        readAt: Date(timeIntervalSince1970: 1_790_000_000),
        nonce: "session",
        appState: .foreground,
        tree: AXNode(type: "Application", frame: AXNode.Frame(x: 0, y: 0, width: 402, height: 874), label: "Live", children: [
            AXNode(type: "StaticText", frame: AXNode.Frame(x: 16, y: 100, width: 370, height: 40), label: "Welcome to Health"),
            AXNode(type: "StaticText", frame: AXNode.Frame(x: 16, y: 200, width: 370, height: 40), label: "Steps"),
        ]),
        settled: true,
        screenPixels: LiveScreen.Pixels(width: 1206, height: 2622)
    )

    /// A scratch store, leases and builds; a fake runner; a scripted device; and a clock that moves only when a command pauses.
    final class Fixture {
        let directory: TemporaryDirectory
        let store: LiveSessionStore
        let processes = FakeSessionProcesses()
        let script: WalkCommandTests.WalkScript
        var onPause: () -> Void = {}
        private var elapsed: TimeInterval = 0

        /// `appearance` is the device's as `start` finds it; `failing` names `simctl` subcommands the device refuses.
        init(appearance: String = "light", failing: [String] = [], appPath: String? = nil, deviceType: String? = nil) throws {
            directory = try TemporaryDirectory()
            store = LiveSessionStore(directory: directory.url.appendingPathComponent("sessions", isDirectory: true))
            script = WalkCommandTests.WalkScript(appPath: appPath ?? directory.url.path, runnerStatus: 0, appearance: appearance, failing: failing, deviceType: deviceType)
        }

        var pause: (TimeInterval) -> Void {
            { [self] seconds in
                elapsed += seconds
                onPause()
            }
        }

        var now: () -> Date {
            { [self] in Date(timeIntervalSince1970: elapsed) }
        }

        /// The fixture's own leases, so no test reads or writes the machine's `~/.simwalk/leases`.
        var leases: LeaseStore {
            LeaseStore(directory: directory.url.appendingPathComponent("leases", isDirectory: true))
        }

        func channel(_ id: String) -> LiveSessionChannel {
            LiveSessionChannel(layout: store.layout(id: id))
        }

        func session(_ id: String, pid: Int32) throws {
            _ = try store.create(id: id)
            try store.write(LiveSessionRecord(id: id, pid: pid, udid: "UDID-1", app: "com.example.live", startedAt: Date(timeIntervalSince1970: 0), foundAppearance: .light))
        }

        /// `refusing` is a `simctl` command the device refuses once the settle has rebooted it, as a device that will not take the put-back does; `environment` replaces the fixture's own, which names a usage log of its own.
        func start(_ arguments: [String], refusing: [String]? = nil, environment: [String: String]? = nil, animationsLibrary: WalkCommand.AnimationsLibrary? = nil, note: (String) -> Void = { _ in }) throws -> Answer {
            try SessionStartCommand.parse(arguments).perform(
                shell: Shell(script: { [script] executable, arguments, environment in
                    if let refusing, arguments == refusing, script.calls.contains(where: { $0.arguments.starts(with: ["simctl", "shutdown"]) }) {
                        return Shell.Result(status: 1, standardOutput: "", standardError: "refused\n")
                    }
                    return try script.run(executable, arguments, environment)
                }),
                pause: pause,
                now: now,
                id: { "s1" },
                runner: { RunnerSource(projectPath: "/runner/SimWalkRunner.xcodeproj", commit: "c0ffee", origin: .installed) },
                builds: RunnerBuilds(directory: directory.url.appendingPathComponent("runner-builds", isDirectory: true)),
                leases: leases,
                store: store,
                processes: processes,
                environment: environment ?? [UsageLog.overrideVariable: directory.url.appendingPathComponent("usage.jsonl").path],
                animationsLibrary: animationsLibrary,
                note: note
            )
        }
    }
}
