//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SimWalkMCP
import Testing

/// When a server hands over to the binary installed over its own (SimWalk#311): one test per condition that must stop it.
struct BinaryHandoverTests {
    @Test
    func areplacementWithItsOwnRunnerIsHandedOverTo() {
        let machine = Machine()
        machine.handover().attempt(client: "claude-code")

        #expect(machine.state.value.clients == ["claude-code"])
    }

    @Test
    func anunchangedFileIsNeitherHashedNorHandedOverTo() {
        let machine = Machine()
        machine.state.update { $0.file = Machine.launched }
        machine.handover().attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)
        #expect(machine.state.value.hashes == 0)
    }

    @Test
    func amissingFileStopsIt() {
        let machine = Machine()
        machine.state.update { $0.file = nil }
        machine.handover().attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)
    }

    @Test
    func anunreadableFileStopsIt() {
        let machine = Machine()
        machine.state.update { $0.hash = nil }
        machine.handover().attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)
    }

    /// The same binary copied in again is another file with the same bytes.
    @Test
    func thesameBytesInANewFileStopIt() {
        let machine = Machine()
        machine.state.update { $0.hash = "old" }
        machine.handover().attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)
    }

    @Test
    func anunknownLaunchedHashStopsIt() {
        let machine = Machine()
        machine.handover(launchedHash: nil).attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)
    }

    /// Copied in without its runner, then installed: the pairing alone makes it due, and the file is hashed once.
    @Test
    func abinaryWithoutARunnerStopsItUntilOneIsPaired() {
        let machine = Machine()
        machine.state.update { $0.paired = [] }
        let handover = machine.handover()
        handover.attempt(client: nil)
        handover.attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)

        machine.state.update { $0.paired = ["new"] }
        handover.attempt(client: nil)
        #expect(machine.state.value.clients.count == 1)
        #expect(machine.state.value.hashes == 1)
    }

    /// A file still being copied changes under one inode, so each state of it is hashed afresh.
    @Test
    func afileThatGrewIsHashedAgain() {
        let machine = Machine()
        machine.state.update { $0.hash = "half" }
        let handover = machine.handover()
        handover.attempt(client: nil)

        #expect(machine.state.value.clients.isEmpty)

        machine.state.update {
            $0.file = BinaryHandover.File(inode: 2, size: 20, modifiedSeconds: 2, modifiedNanoseconds: 0)
            $0.hash = "new"
        }
        handover.attempt(client: nil)
        #expect(machine.state.value.clients.count == 1)
    }

    @Test
    func afileTheKernelRefusedIsLoggedOnceAndNotTriedAgain() {
        let machine = Machine()
        let handover = machine.handover()
        handover.attempt(client: nil)
        handover.attempt(client: nil)

        #expect(machine.state.value.clients.count == 1)
        #expect(machine.state.value.logged == ["simwalk mcp: could not switch to the newly installed binary, still serving with the old one (refused by the test)"])

        machine.state.update { $0.file = BinaryHandover.File(inode: 3, size: 10, modifiedSeconds: 3, modifiedNanoseconds: 0) }
        handover.attempt(client: nil)
        #expect(machine.state.value.clients.count == 2)
    }

    @Test
    func theclientsNameGoesOnInTheEnvironmentUnlessOneIsSet() {
        #expect(BinaryHandover.environment(["A": "1"], client: "claude-code") == ["A": "1", "SIMWALK_MCP_CLIENT": "claude-code"])
        #expect(BinaryHandover.environment(["SIMWALK_MCP_CLIENT": "Cursor"], client: "claude-code") == ["SIMWALK_MCP_CLIENT": "Cursor"])
        #expect(BinaryHandover.environment(["A": "1"], client: nil) == ["A": "1"])
    }
}

extension BinaryHandoverTests {
    /// A machine on which a hand-over is due, and what was asked of it.
    struct Machine {
        static let launched = BinaryHandover.File(inode: 1, size: 10, modifiedSeconds: 1, modifiedNanoseconds: 0)
        let state = Watched(State())

        func handover(launchedHash: String? = "old") -> BinaryHandover {
            BinaryHandover(
                launched: (file: Self.launched, hash: launchedHash),
                file: { [state] in state.value.file },
                hash: { [state] in
                    state.update {
                        $0.hashes += 1
                        return $0.hash
                    }
                },
                hasRunner: { [state] in state.value.paired.contains($0) },
                replaceProcess: { [state] client in
                    state.update { $0.clients.append(client) }
                    return "refused by the test"
                },
                log: { [state] line in state.update { $0.logged.append(line) } }
            )
        }
    }
}

extension BinaryHandoverTests.Machine {
    struct State {
        var file: BinaryHandover.File? = BinaryHandover.File(inode: 2, size: 10, modifiedSeconds: 2, modifiedNanoseconds: 0)
        var hash: String? = "new"
        var paired: Set<String> = ["old", "new"]
        var hashes = 0
        var clients: [String?] = []
        var logged: [String] = []
    }
}
