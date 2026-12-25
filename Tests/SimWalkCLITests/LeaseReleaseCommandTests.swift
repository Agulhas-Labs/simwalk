//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
@testable import SimWalkCLI
import SimWalkCore
import SimWalkDriver
import SimWalkTestSupport
import Testing

/// What `lease release` says it did to the device, for each way a release can end (SimWalk#249).
struct LeaseReleaseCommandTests {
    /// A clone's release says the clone was deleted.
    @Test
    func acloneIsSaidToBeDeleted() throws {
        let answer = try Self.release(createdDevice: true)

        #expect(answer.text.contains("released DEVICE-1 and deleted the device it cloned (simctl shutdown, simctl delete)"))
    }

    /// A device the lease found shut down, and `simctl` shut down, is said to be shut down as it was found.
    @Test
    func adeviceFoundShutDownIsSaidToBeShutDown() throws {
        let answer = try Self.release(foundShutDown: true)

        #expect(answer.text.contains("released DEVICE-1 and shut the device down, as the lease found it (simctl shutdown)"))
    }

    /// A device `simctl` answered was already shut down is not said to be shut down by the release.
    @Test
    func adeviceAlreadyShutDownIsSaidToBeAlreadyShutDown() throws {
        let answer = try Self.release(foundShutDown: true, simctl: "Unable to shutdown device in current state: Shutdown")

        #expect(answer.text.contains("released DEVICE-1; the device was already shut down, as the lease found it"))
        #expect(!answer.text.contains("shut the device down"))
    }

    /// A device the lease found shut down that no longer exists is said to be gone.
    @Test
    func adeviceGoneIsSaidToBeGone() throws {
        let answer = try Self.release(foundShutDown: true, simctl: "Invalid device: DEVICE-1")

        #expect(answer.text.contains("released DEVICE-1; the device the lease found shut down no longer exists"))
    }

    /// A device the lease found booted is said to be left as it is.
    @Test
    func adeviceFoundBootedIsSaidToBeLeftAsItIs() throws {
        let answer = try Self.release()

        #expect(answer.text.contains("released DEVICE-1; the device was not the lease's to shut down and is left as it is"))
    }

    /// A session that lost its token ends its own lease by the device's UDID, on the token's path: the clone is deleted.
    @Test
    func aSessionReleasesItsOwnLeaseByDevice() throws {
        let held = try HeldLease()

        let answer = try held.release(["--device", HeldLease.udid], sessionHolder: 41)

        #expect(answer.text.contains("released \(HeldLease.udid) and deleted the device it cloned"))
        #expect(held.store.all().isEmpty)
        #expect(held.commands.values == [["simctl", "shutdown", HeldLease.udid], ["simctl", "delete", HeldLease.udid]])
    }

    /// Another holder's lease is refused naming that holder, its file unchanged and no command run.
    @Test
    func anotherSessionsLeaseIsRefusedByDeviceAndLeftUntouched() throws {
        let held = try HeldLease()
        let file = held.store.url(for: HeldLease.udid)
        let before = try Data(contentsOf: file)

        let thrown = #expect(throws: LeaseError.self) { try held.release(["--device", HeldLease.udid], sessionHolder: 42) }

        #expect(thrown?.description.contains("held by pid 41") == true)
        #expect(thrown?.description.contains(held.token) == false)
        #expect(try Data(contentsOf: file) == before)
        #expect(held.commands.values.isEmpty)
    }

    /// Every caller whose ancestors have exited has `launchd` for a holder, so pid 1 releases nothing, not even a lease it holds.
    @Test
    func pidOneIsNoSession() throws {
        let held = try HeldLease(holderPID: 1)

        #expect(throws: LeaseError.self) { try held.release(["--device", HeldLease.udid], sessionHolder: 1) }
        #expect(held.store.all().count == 1)
        #expect(held.commands.values.isEmpty)
    }

    /// Only the whole UDID names a lease: a device's name, part of its UDID and a path to its file release nothing.
    @Test(arguments: ["iPhone 17", "DEVICE", "device-1", "./DEVICE-1"])
    func anythingButTheFullUDIDIsRefused(device: String) throws {
        let held = try HeldLease()

        #expect(throws: LeaseError.noLeaseOnDevice) { try held.release(["--device=\(device)"], sessionHolder: 41) }
        #expect(held.store.all().count == 1)
        #expect(held.commands.values.isEmpty)
    }

    /// A live session on the device refuses the release naming the command that ends it: the lease file is unchanged and no command runs.
    @Test
    func aLiveSessionOnTheDeviceIsRefusedAndTheLeaseLeftUntouched() throws {
        let held = try HeldLease()
        try held.session("s1", pid: 77)
        held.processes.runner(77)
        let file = held.store.url(for: HeldLease.udid)
        let before = try Data(contentsOf: file)

        let thrown = #expect(throws: LeaseError.liveSessionOnDevice(udid: HeldLease.udid, sessionID: "s1")) {
            try held.release(["--device", HeldLease.udid], sessionHolder: 41)
        }

        #expect(thrown?.description.contains("`simwalk session end s1`") == true)
        #expect(thrown?.description.contains("nothing was released") == true)
        #expect(thrown?.usageFailureKind == .inputRefused)
        #expect(try Data(contentsOf: file) == before)
        #expect(held.commands.values.isEmpty)
    }

    /// A session whose runner has exited left only its record, which refuses nothing.
    @Test
    func aDeadSessionsRecordDoesNotBlockTheRelease() throws {
        let held = try HeldLease()
        try held.session("s1", pid: 77)

        let answer = try held.release(["--device", HeldLease.udid], sessionHolder: 41)

        #expect(answer.text.contains("released \(HeldLease.udid)"))
        #expect(held.store.all().isEmpty)
    }

    /// A pid another process took well after the record was written is not the session's runner.
    @Test
    func aReusedPidDoesNotBlockTheRelease() throws {
        let held = try HeldLease()
        try held.session("s1", pid: 77)
        held.processes.runner(77)
        held.processes.startTimes[77] = HeldLease.sessionStart.addingTimeInterval(3600)

        let answer = try held.release(["--device", HeldLease.udid], sessionHolder: 41)

        #expect(answer.text.contains("released \(HeldLease.udid)"))
        #expect(held.store.all().isEmpty)
    }

    /// A live session on another device has nothing to do with this one's lease.
    @Test
    func aLiveSessionOnAnotherDeviceDoesNotBlockTheRelease() throws {
        let held = try HeldLease()
        try held.session("s1", pid: 77, udid: "DEVICE-2")
        held.processes.runner(77)

        let answer = try held.release(["--device", HeldLease.udid], sessionHolder: 41)

        #expect(answer.text.contains("released \(HeldLease.udid)"))
        #expect(held.store.all().isEmpty)
    }

    /// A token passed to `--device` by mistake is neither printed nor written to the usage log.
    @Test
    func aTokenPassedAsTheDeviceIsNeitherPrintedNorLogged() throws {
        let held = try HeldLease()
        let directory = try TemporaryDirectory()
        let log = UsageLog(directory: directory.url, now: { Date(timeIntervalSince1970: 0) })
        let arguments = ["--device=\(held.token)"]
        var printed = ""

        #expect(throws: (any Error).self) {
            try LeaseReleaseCommand.parse(arguments).run(log: log, emit: { printed += $0 }, emitError: { printed += $0 }, body: {
                try held.release(arguments, sessionHolder: 41)
            })
        }

        let logged = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(printed.contains("no lease is on a device with that UDID"))
        #expect(!printed.contains(held.token))
        #expect(logged.contains("no lease is on a device with that UDID"))
        #expect(!logged.contains(held.token))
        #expect(held.store.all().count == 1)
    }

    /// Exactly one of the token and `--device`.
    @Test
    func bothOrNeitherOfTokenAndDeviceIsRefused() {
        #expect(throws: (any Error).self) { try LeaseReleaseCommand.parse([]) }
        #expect(throws: (any Error).self) { try LeaseReleaseCommand.parse(["TOKEN", "--device", HeldLease.udid]) }
    }

    /// Releases a lease on `DEVICE-1` through the command, `simctl` answering every call with success, or failing with `simctl` on stderr.
    private static func release(createdDevice: Bool = false, foundShutDown: Bool = false, simctl failure: String? = nil, sourceLocation: SourceLocation = #_sourceLocation) throws -> Answer {
        let directory = try TemporaryDirectory()
        let store = LeaseStore(directory: directory.url, isAlive: { _ in true })
        let lease = try store.acquire(udid: "DEVICE-1", ttl: 60, holderPID: 41, now: Date(), createdDevice: createdDevice, foundShutDown: foundShutDown)
        let shell = Shell { _, _, _ in
            Shell.Result(status: failure == nil ? 0 : 1, standardOutput: "", standardError: failure.map { "An error was encountered processing the command (code=405):\n\($0)\n" } ?? "")
        }
        let sessions = try TemporaryDirectory()
        let answer = try LeaseReleaseCommand.parse([lease.token]).answer(
            leasing: DeviceLeasing(store: store, shell: shell),
            sessions: LiveSessionStore(directory: sessions.url),
            processes: FakeSessionProcesses()
        )
        #expect(store.all().isEmpty, sourceLocation: sourceLocation)
        return answer
    }
}

extension LeaseReleaseCommandTests {
    /// A lease on a cloned device in a scratch store, with every command a release of it runs recorded, and a scratch session store with no session until ``session(_:pid:udid:)`` writes one.
    private struct HeldLease {
        static var udid: String {
            "DEVICE-1"
        }

        /// When every session ``session(_:pid:udid:)`` writes was started.
        static var sessionStart: Date {
            Date(timeIntervalSince1970: 0)
        }

        let directory: TemporaryDirectory
        let store: LeaseStore
        let token: String
        let commands = Recorder()
        let sessionsDirectory: TemporaryDirectory
        let sessions: LiveSessionStore
        let processes = FakeSessionProcesses()

        init(holderPID: Int32 = 41) throws {
            directory = try TemporaryDirectory()
            store = LeaseStore(directory: directory.url, isAlive: { _ in true })
            token = try store.acquire(udid: Self.udid, ttl: 60, holderPID: holderPID, now: Date(), createdDevice: true).token
            sessionsDirectory = try TemporaryDirectory()
            sessions = LiveSessionStore(directory: sessionsDirectory.url)
        }

        /// Writes the record of a session on `udid` whose runner is `pid`, which runs only once `processes` says so.
        func session(_ id: String, pid: Int32, udid: String = Self.udid) throws {
            _ = try sessions.create(id: id)
            try sessions.write(LiveSessionRecord(id: id, pid: pid, udid: udid, app: "com.example.app", startedAt: Self.sessionStart, foundAppearance: .light))
        }

        func release(_ arguments: [String], sessionHolder: Int32) throws -> Answer {
            let shell = Shell { [commands] _, arguments, _ in
                commands.values.append(arguments)
                return Shell.Result(status: 0, standardOutput: "", standardError: "")
            }
            return try LeaseReleaseCommand.parse(arguments).answer(leasing: DeviceLeasing(store: store, shell: shell), sessionHolder: sessionHolder, sessions: sessions, processes: processes)
        }
    }

    /// The argument lists a scripted shell was given, in order; a release runs them on one thread.
    private final class Recorder: @unchecked Sendable {
        var values: [[String]] = []
    }
}
