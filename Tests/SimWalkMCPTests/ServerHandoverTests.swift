//
// Copyright © Agulhas Labs
//

import Foundation
import SimWalkCore
@testable import SimWalkMCP
import SimWalkTestSupport
import Testing

/// Where in the server's life a due hand-over fires, over real pipes: before the waiting request is read, and only when the server is idle (SimWalk#311).
struct ServerHandoverTests {
    /// The request that found the hand-over due is still whole in the pipe, for the new process to read; here the exec "fails", so this server reads and answers it.
    @Test
    func adueHandoverFiresWithTheRequestStillUnread() async throws {
        let rig = try Rig()
        try rig.send(Rig.initialize(client: "claude-code"))
        try await rig.answered(1)
        rig.state.update { $0.due = true }

        let sent = try rig.send(Rig.ping(id: 2))
        try await rig.answered(2)

        #expect(rig.state.value.attempts == [Rig.Attempt(unread: sent, client: "claude-code")])
        try await rig.close()
    }

    /// A call being answered, and a call heard behind it, each hold the hand-over off; the next request after both gets it.
    @Test(arguments: ["claude-code", "Cursor"])
    func acallInFlightHoldsItOff(client: String) async throws {
        let rig = try Rig()
        try rig.send(Rig.initialize(client: client))
        try rig.send(MCPExchange.call(id: 2, tool: "validate", arguments: ["walkbook": "book.json"]))
        _ = try await rig.state.wait("the call to start") { $0.calls == 1 ? true : nil }
        rig.state.update { $0.due = true }

        try rig.send(Rig.ping(id: 3))
        try await rig.untilRead()
        #expect(rig.state.value.attempts.isEmpty)
        rig.state.update { $0.gateOpen = true }
        try await rig.answered(3)
        #expect(rig.state.value.attempts.isEmpty)

        try await rig.pingUntilAttempted()
        try await rig.close()
    }

    /// A bounded walk goes on after its call has answered `running`, and its thread would die with the old process.
    @Test
    func aboundedWalkStillRunningHoldsItOff() async throws {
        let rig = try Rig()
        try rig.send(Rig.initialize(client: "Cursor"))
        try rig.send(MCPExchange.call(id: 2, tool: "walk", arguments: ["walkbook": "book.json", "output": "out.simwalk"]))
        try await rig.answered(2)
        rig.state.update { $0.due = true }

        try rig.send(Rig.ping(id: 3))
        try await rig.answered(3)
        #expect(rig.state.value.attempts.isEmpty)

        rig.walk.update { $0.open = Set(BoundedServerRig.Gate.allCases) }
        try await rig.pingUntilAttempted()
        try await rig.close()
    }

    /// Half a request already read would be lost with this process, so the other half does not fire it.
    @Test
    func apartialLineHoldsItOff() async throws {
        let rig = try Rig()
        let line = try Rig.line(Rig.ping(id: 1))
        try rig.send(bytes: line.prefix(10))
        try await rig.untilRead()
        rig.state.update { $0.due = true }

        try rig.send(bytes: line.dropFirst(10))
        try await rig.answered(1)
        #expect(rig.state.value.attempts.isEmpty)

        try await rig.pingUntilAttempted()
        try await rig.close()
    }
}

extension ServerHandoverTests {
    /// A server over pipes whose exec is a recorder that returns, as a refused one does.
    struct Rig {
        let state = Watched(State())
        let walk = Watched(BoundedServerRig.Events())
        private let directory: TemporaryDirectory
        private let input = Pipe()
        private let output = Pipe()

        init() throws {
            directory = try TemporaryDirectory()
            let url = directory.url
            let accumulator = FileHandleLines.Accumulator()
            output.fileHandleForReading.readabilityHandler = { [state] handle in
                let ids = accumulator.append(handle.availableData).compactMap { try? MCPExchange.decode(Data($0.utf8)).first?["id"] as? Int }
                state.update { $0.answered.formUnion(ids) }
            }
            let stdin = input.fileHandleForReading
            let launched = BinaryHandover.File(inode: 1, size: 1, modifiedSeconds: 1, modifiedNanoseconds: 0)
            let handover = BinaryHandover(
                launched: (file: launched, hash: "old"),
                // A new file each time, so the exec that returned is not what holds a later one off.
                file: { [state] in
                    let value = state.value
                    return value.due ? BinaryHandover.File(inode: UInt64(2 + value.attempts.count), size: 1, modifiedSeconds: 1, modifiedNanoseconds: 0) : launched
                },
                hash: { "new" },
                hasRunner: { _ in true },
                replaceProcess: { [state] client in
                    let unread = Self.unread(stdin)
                    state.update { $0.attempts.append(Attempt(unread: unread, client: client)) }
                    return "refused by the test"
                },
                log: { _ in }
            )
            let server = SimWalkMCPServer(
                input: stdin,
                output: output.fileHandleForWriting,
                log: { _ in },
                usage: UsageLog(directory: url, now: { Date() }),
                session: nil,
                answering: { [state, walk] tool, _, _, started in
                    guard tool != .walk else { return BoundedServerRig.FakeWalk().run(in: url, events: walk, started: started) }
                    state.update { $0.calls += 1 }
                    _ = state.block(within: BoundedServerRig.FakeWalk.gateLimit) { $0.gateOpen ? true : nil }
                    return MCPExchange.answer
                },
                handover: handover,
                // The budget is over at once, so a bounded walk answers `running` and goes on.
                sleep: { _ in }
            )
            Task { [state] in
                await server.run()
                state.update { $0.exited = true }
            }
        }

        static func initialize(client: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["clientInfo": ["name": client]]]
        }

        static func ping(id: Int) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "method": "ping"]
        }

        static func line(_ request: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: request) + Data([0x0A])
        }

        /// Writes one request in one write, answering its length.
        @discardableResult
        func send(_ request: [String: Any]) throws -> Int {
            let line = try Self.line(request)
            try send(bytes: line)
            return line.count
        }

        func send(bytes: Data) throws {
            try input.fileHandleForWriting.write(contentsOf: bytes)
        }

        func answered(_ id: Int) async throws {
            _ = try await state.wait("the answer to \(id)") { $0.answered.contains(id) ? true : nil }
        }

        /// Waits until the server has read everything sent, and so has been past the check that comes before the read.
        func untilRead(sourceLocation: SourceLocation = #_sourceLocation) async throws {
            let deadline = ContinuousClock.now + .seconds(Watched<State>.limit)
            while Self.unread(input.fileHandleForReading) > 0 {
                try #require(ContinuousClock.now < deadline, "the server did not read what was sent", sourceLocation: sourceLocation)
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        /// Pings until one finds the server idle: work ends a moment after its answer is written.
        func pingUntilAttempted(sourceLocation: SourceLocation = #_sourceLocation) async throws {
            let deadline = ContinuousClock.now + .seconds(Watched<State>.limit)
            var id = 100
            while state.value.attempts.isEmpty {
                try #require(ContinuousClock.now < deadline, "an idle server never handed over", sourceLocation: sourceLocation)
                try send(Self.ping(id: id))
                try await answered(id)
                id += 1
            }
        }

        func close() async throws {
            state.update { $0.gateOpen = true }
            try input.fileHandleForWriting.close()
            _ = try await state.wait("the server to exit") { $0.exited ? true : nil }
            output.fileHandleForReading.readabilityHandler = nil
        }

        /// `FIONREAD`: the bytes a read would find; spelled out, since Swift does not import the macro.
        static func unread(_ handle: FileHandle) -> Int {
            var count: Int32 = 0
            return ioctl(handle.fileDescriptor, 0x4004_667F, &count) == 0 ? Int(count) : -1
        }
    }
}

extension ServerHandoverTests.Rig {
    struct Attempt: Equatable {
        /// The bytes waiting in the server's stdin as the exec was called.
        let unread: Int
        let client: String?
    }

    struct State {
        var due = false
        var attempts: [Attempt] = []
        var calls = 0
        var gateOpen = false
        var answered: Set<Int> = []
        var exited = false
    }
}
