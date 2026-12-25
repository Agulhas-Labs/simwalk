//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Fieldwork
import Foundation
@testable import SimWalkCLI
import SimWalkCore
import SimWalkDriver
import SimWalkTestSupport
import Testing

/// The lines `lease acquire` prints, for a simulator and for a physical device: the token last, and alone with the UDID under `--quiet`.
struct LeaseAcquireOutputTests {
    private static var simulators: String {
        #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"SHUT-1","name":"iPhone 17","state":"Shutdown"}]}}"#
    }

    private static var phones: String {
        #"{"result":{"devices":[{"properties":{"hardware":{"reality":"physical","udid":"PHONE-1","marketingName":"iPhone 17","productType":"iPhone18,1"},"connection":{"transportType":"wired","pairingState":"paired","state":"connected"},"state":{"name":"Test Phone"},"software":{"osVersionNumber":{"stringValue":"27.0"}}}}]}}"#
    }

    /// Runs `lease acquire` with `arguments` against a scratch store, through the command's own `run`.
    private static func acquire(_ arguments: [String], holderWarning: String? = nil, heldBy holder: Int32? = nil, sessionHolder: Int32 = 500) throws -> Printed {
        let directory = try TemporaryDirectory()
        let store = LeaseStore(directory: directory.url.appendingPathComponent("leases"), isAlive: { _ in true })
        if let holder {
            for udid in ["SHUT-1", "PHONE-1"] {
                _ = try store.acquire(udid: udid, ttl: 600, holderPID: holder, now: Date())
            }
        }
        let shell = Shell { _, arguments, _ in
            Shell.Result(status: 0, standardOutput: arguments.first == "simctl" ? simulators : phones, standardError: "")
        }
        let command = try LeaseAcquireCommand.parse(arguments)
        var printed = Printed()
        do {
            try command.run(
                log: UsageLog(fileURL: directory.url.appendingPathComponent("usage.jsonl"), now: { Date() }),
                emit: { printed.stdout += $0.components(separatedBy: "\n") },
                emitError: { printed.stderr += $0.components(separatedBy: "\n") },
                body: { try command.answer(leasing: DeviceLeasing(store: store, shell: shell), holderPID: 500, now: Date(), holderWarning: holderWarning, sessionHolder: sessionHolder) }
            )
        } catch let code as ExitCode {
            printed.exitCode = code.rawValue
        }
        printed.token = store.all().first?.lease.token
        return printed
    }

    /// `| tail -1` takes the token's line: what the lease is comes first, then the UDID, then the token.
    @Test(arguments: [([String](), "SHUT-1"), (["--physical", "PHONE-1"], "PHONE-1")])
    func theTokenIsTheLastLine(arguments: [String], udid: String) throws {
        let printed = try Self.acquire(arguments)
        let token = try #require(printed.token)

        #expect(printed.stdout.suffix(2) == ["udid: \(udid)", "token: \(token)"])
        #expect(printed.stdout.dropLast(2).last?.hasPrefix("until ") == true)
        #expect(printed.exitCode == 0)
    }

    /// `--quiet` prints the bare UDID and the bare token and nothing else on either stream.
    @Test(arguments: [(["--quiet"], "SHUT-1"), (["--quiet", "--physical", "PHONE-1"], "PHONE-1")])
    func quietPrintsTheUDIDAndTheTokenAlone(arguments: [String], udid: String) throws {
        let printed = try Self.acquire(arguments)
        let token = try #require(printed.token)

        #expect(printed.stdout == [udid, token])
        #expect(printed.stderr.isEmpty)
        #expect(printed.exitCode == 0)
    }

    /// A holder warning leaves `--quiet`'s two lines as they are: it goes to stderr, and the exit code is the one it has without the flag.
    @Test(arguments: [[String](), ["--physical", "PHONE-1"]])
    func quietSendsAHolderWarningToStderr(target: [String]) throws {
        let loud = try Self.acquire(target, holderWarning: "the holder may exit")
        let quiet = try Self.acquire(target + ["--quiet"], holderWarning: "the holder may exit")

        #expect(quiet.stdout.count == 2)
        #expect(quiet.stdout.last == quiet.token)
        #expect(quiet.stderr.contains { $0.contains("the holder may exit") && $0.contains("--holder-pid") })
        #expect(loud.exitCode == AnswerVerdict.qualifiedExitCode)
        #expect(quiet.exitCode == loud.exitCode)
    }

    /// A device the caller's own session holds is refused saying so and naming the release by device; stdout stays empty.
    @Test(arguments: [(["--quiet", "--device", "SHUT-1"], "SHUT-1"), (["--physical", "PHONE-1"], "PHONE-1")])
    func aDeviceThisSessionHoldsIsRefusedNamingTheReleaseByDevice(arguments: [String], udid: String) throws {
        let own = try Self.acquire(arguments, heldBy: 500)
        let others = try Self.acquire(arguments, heldBy: 41)

        #expect(own.stdout.isEmpty)
        #expect(own.exitCode == AnswerVerdict.refusedExitCode)
        #expect(own.stderr.joined().contains("simwalk lease release --device \(udid)"))
        #expect(others.stderr.joined().contains("\(udid) is leased by pid 41"))
        #expect(!others.stderr.joined().contains("lease release --device"))
    }
}

extension LeaseAcquireOutputTests {
    /// What one run of the command put on each stream, and what it exited with.
    private struct Printed {
        var stdout: [String] = []
        var stderr: [String] = []
        var exitCode: Int32 = 0
        var token: String?
    }
}
