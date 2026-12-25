//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
@testable import SimWalkCLI
import SimWalkDriver
import SimWalkTestSupport
import Testing

/// What a walk says when the device it names is held by the caller's own session, on a simulator and on a physical device.
struct SessionHeldWalkLeaseTests {
    /// A whole second, as a lease file keeps its dates.
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A simulator walk's refusal names the release by device for the session's own lease, and not for another holder's.
    @Test
    func aSimulatorThisSessionHoldsIsRefusedSayingSo() throws {
        let directory = try TemporaryDirectory()
        let store = LeaseStore(directory: directory.url, isAlive: { _ in true })
        let lease = try store.acquire(udid: "UDID-1", ttl: 600, holderPID: 41, now: Self.start)
        let shell = Shell { _, _, _ in
            Shell.Result(status: 0, standardOutput: #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"UDID-1","name":"iPhone 17","state":"Shutdown"}]}}"#, standardError: "")
        }
        let walk = try WalkCommand.parse(["w.walkbook.json", "--output", "out.simwalk", "--device", "UDID-1"])

        #expect(throws: LeaseError.heldByThisSession(udid: "UDID-1", holderPID: 41, expiresAt: lease.expiresAt)) {
            _ = try HeldDevice.take(for: walk, shell: shell, leases: store, now: Self.start, sessionHolder: 41)
        }
        #expect(throws: LeaseError.held(udid: "UDID-1", holderPID: 41, expiresAt: lease.expiresAt)) {
            _ = try HeldDevice.take(for: walk, shell: shell, leases: store, now: Self.start, sessionHolder: 42)
        }
    }

    /// A physical device's walk refuses the same way, before any command runs on the phone.
    @Test
    func aPhoneThisSessionHoldsIsRefusedSayingSo() throws {
        let fixture = try DeviceWalkCommandTests.Fixture()
        let udid = DeviceWalkCommandTests.udid
        let lease = try fixture.leases.acquire(udid: udid, ttl: 600, holderPID: 41, now: Self.start, physicalDevice: true)
        let shell = Shell { executable, _, _ in
            Issue.record("ran \(executable) on a phone the walk does not hold")
            return Shell.Result(status: 1, standardOutput: "", standardError: "")
        }
        let walk = DeviceWalk(walkbook: fixture.walkbookPath, requestedUDID: udid, lease: nil, team: "TEAM", runnerBundleID: nil, app: nil, output: fixture.output, screens: [], settle: nil, motion: false)

        #expect(throws: LeaseError.heldByThisSession(udid: udid, holderPID: 41, expiresAt: lease.expiresAt)) {
            _ = try walk.answer(shell: shell, builds: fixture.builds, resolveRunner: fixture.source(), leases: fixture.leases, holderPID: 4242, now: Self.start, sessionHolder: 41)
        }
    }
}
