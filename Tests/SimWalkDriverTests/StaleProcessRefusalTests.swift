//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SimWalkDriver
import SimWalkTestSupport
import Testing

/// A long-lived process whose binary was replaced after it launched (SimWalk#306): an MCP server switches to the new binary once that has its runner, so the refusal names the missing pairing and the restart that is left if the switch fails.
struct StaleProcessRefusalTests {
    private static let launched = String(repeating: "17", count: 32)
    private static let replaced = String(repeating: "3a", count: 32)
    private static let executable = URL(fileURLWithPath: "/Users/x/.local/bin/simwalk")

    /// The file now holds other bytes than the process launched with, and no runner is paired with the launched ones: the refusal names both hashes and the way out.
    @Test
    func aReplacedBinaryRefusesAsAStaleProcess() throws {
        let directory = try TemporaryDirectory()
        let thrown = try #require(#expect(throws: RunnerProjectError.self) {
            try Self.resolve(in: directory, hashNow: { _ in Self.replaced })
        })

        #expect(thrown == .staleProcess(launchedHash: Self.launched, path: Self.executable.path, currentHash: Self.replaced))
        #expect(thrown.description.contains("this simwalk process is running sha256 17171717"))
        #expect(thrown.description.contains("now holds sha256 3a3a3a3a"))
        #expect(thrown.description.contains("restart the agent session"))
    }

    /// A binary has a runner when an install paired one with its hash, or one stamped for that hash is shipped beside it; what an MCP server asks before it switches to it (SimWalk#311).
    @Test
    func aBinaryHasARunnerWhenOneIsPairedOrShippedForItsHash() throws {
        let directory = try TemporaryDirectory()
        let shipped = try ShippedTreeFixture(in: directory, commit: String(repeating: "c", count: 40), stampedFor: Self.launched)
        let store = RunnerStore(directory: directory.url.appendingPathComponent("runner", isDirectory: true))

        #expect(RunnerProject.hasRunner(forBinary: Self.launched, executable: shipped.binary, store: store))
        #expect(!RunnerProject.hasRunner(forBinary: Self.replaced, executable: shipped.binary, store: store))

        try FileManager.default.createDirectory(at: store.bindingsDirectory, withIntermediateDirectories: true)
        let binding = RunnerStore.Binding(commit: "c", contentHash: "h", snapshot: "/nowhere", checkout: "/nowhere")
        try JSONEncoder().encode(binding).write(to: store.bindingsDirectory.appendingPathComponent("\(Self.replaced).json"))
        #expect(RunnerProject.hasRunner(forBinary: Self.replaced, executable: Self.executable, store: store))
    }

    /// The file still holds the launched bytes: the install-state refusal stands.
    @Test
    func anUnchangedBinaryKeepsTheNotInstalledRefusal() throws {
        let directory = try TemporaryDirectory()
        let thrown = try #require(#expect(throws: RunnerProjectError.self) {
            try Self.resolve(in: directory, hashNow: { _ in Self.launched })
        })

        guard case .notInstalled = thrown else {
            Issue.record("expected notInstalled, got \(thrown)")
            return
        }
    }

    /// The file is gone or unreadable: nothing to compare, so today's refusal stands.
    @Test
    func anUnreadableBinaryKeepsTheNotInstalledRefusal() throws {
        let directory = try TemporaryDirectory()
        let thrown = try #require(#expect(throws: RunnerProjectError.self) {
            try Self.resolve(in: directory, hashNow: { _ in nil })
        })

        guard case .notInstalled = thrown else {
            Issue.record("expected notInstalled, got \(thrown)")
            return
        }
    }

    /// A paired snapshot gone from disk is the other refusal the check covers.
    @Test
    func aMissingSnapshotForAReplacedBinaryRefusesAsAStaleProcess() throws {
        let directory = try TemporaryDirectory()
        let checkout = try GitCheckoutFixture(in: directory)
        let store = RunnerStore(directory: directory.url.appendingPathComponent("runner"))
        let installed = try store.install(checkout: checkout.url, binaryHash: Self.launched, run: Self.run)
        try FileManager.default.removeItem(atPath: installed.binding.snapshot)

        let thrown = try #require(#expect(throws: RunnerProjectError.self) {
            try Self.resolve(in: directory, store: store, hashNow: { _ in Self.replaced })
        })
        guard case .staleProcess = thrown else {
            Issue.record("expected staleProcess, got \(thrown)")
            return
        }

        let unchanged = try #require(#expect(throws: RunnerProjectError.self) {
            try Self.resolve(in: directory, store: store, hashNow: { _ in Self.launched })
        })
        guard case .snapshotMissing = unchanged else {
            Issue.record("expected snapshotMissing, got \(unchanged)")
            return
        }
    }

    /// The text classifies as a runner failure in usage telemetry.
    @Test
    func theRefusalIsClassifiedAsRunnerFailed() {
        let error = RunnerProjectError.staleProcess(launchedHash: Self.launched, path: "/p", currentHash: Self.replaced)

        #expect(error.usageFailureKind == .runnerFailed)
    }

    private static var run: (String, [String]) throws -> Shell.Result {
        { try Shell().run($0, $1) }
    }

    private static func resolve(in directory: TemporaryDirectory, store: RunnerStore? = nil, hashNow: (URL) -> String?) throws -> RunnerSource {
        let store = store ?? RunnerStore(directory: directory.url.appendingPathComponent("runner"))
        return try RunnerProject.resolve(
            environment: [:],
            executable: executable,
            binaryHash: { launched },
            checkout: URL(fileURLWithPath: "/nonexistent-checkout"),
            store: store,
            run: run,
            hashNow: hashNow
        )
    }
}
