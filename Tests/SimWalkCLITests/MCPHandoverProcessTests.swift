//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SimWalkCLI
import SimWalkCore
import SimWalkDriver
import SimWalkTestSupport
import Testing

/// `simwalk mcp` as a real process whose file is replaced under it (SimWalk#311), entirely inside a scratch `HOME`.
///
/// **Driven as a process, deliberately.** The pid, the signal mask, the descriptors and the bytes left in the pipe are the kernel's to carry across an exec, and nothing in one process can show that they were.
struct MCPHandoverProcessTests {
    @Test
    func areinstalledBinaryAnswersTheNextCallUnderTheSamePid() async throws {
        let server = try Server()
        defer { server.kill() }
        try await server.initialize()
        let replacement = try server.replaceBinary(paired: true)

        try await server.call(id: 2)

        #expect(try server.runningInode() == replacement)
        // `tools/list` for a blocking client has no `walk_status`: the new process knows who it serves without having seen `initialize`.
        #expect(try await !server.tools(id: 3).contains("walk_status"))
        #expect(try server.descriptorsAboveStderr(ofKind: "REG").isEmpty)
        server.terminate()
        #expect(try await server.endingSignal() == SIGTERM)
    }

    @Test
    func areplacementWithoutARunnerIsNotSwitchedTo() async throws {
        let server = try Server()
        defer { server.kill() }
        try await server.initialize()
        let launched = try server.runningInode()
        let replacement = try server.replaceBinary(paired: false)

        try await server.call(id: 2)

        #expect(launched != replacement)
        #expect(try server.runningInode() == launched)
        server.terminate()
        #expect(try await server.endingSignal() == SIGTERM)
    }
}

extension MCPHandoverProcessTests {
    /// A copy of the built binary serving over pipes.
    final class Server {
        private let scratch: TemporaryDirectory
        private let binary: URL
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator

        init() throws {
            scratch = try TemporaryDirectory()
            // The kernel names a file by its real path, so the scratch directory's is used throughout.
            binary = scratch.url.resolvingSymlinksInPath().appendingPathComponent("simwalk")
            try FileManager.default.copyItem(at: UsageLogOverrideTests.binary(), to: binary)
            process.executableURL = binary
            process.arguments = ["mcp"]
            process.environment = [
                "HOME": scratch.url.path,
                "CFFIXED_USER_HOME": scratch.url.path,
                "PATH": "/usr/bin:/bin",
                UsageLog.overrideVariable: scratch.url.appendingPathComponent("usage.jsonl").path,
            ]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
            try process.run()
        }

        func initialize() async throws {
            _ = try await exchange(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["clientInfo": ["name": "claude-code"]]])
        }

        /// A tool call that is answered without a device: a walkbook that is not there.
        func call(id: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            let answer = try await exchange(["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": "validate", "arguments": ["walkbook": "/nowhere/book.json"]]], sourceLocation: sourceLocation)
            #expect(answer["id"] as? Int == id, sourceLocation: sourceLocation)
            #expect((answer["result"] as? [String: Any])?["isError"] as? Bool == true, sourceLocation: sourceLocation)
        }

        func tools(id: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws -> [String] {
            let answer = try await exchange(["jsonrpc": "2.0", "id": id, "method": "tools/list"], sourceLocation: sourceLocation)
            let tools = try #require((answer["result"] as? [String: Any])?["tools"] as? [[String: Any]], sourceLocation: sourceLocation)
            return tools.compactMap { $0["name"] as? String }
        }

        /// Installs the same program under another signature, so with another hash, the way an install does (remove, then copy); answers the new file's inode.
        func replaceBinary(paired: Bool, sourceLocation: SourceLocation = #_sourceLocation) throws -> UInt64 {
            let variant = scratch.url.appendingPathComponent("variant")
            try FileManager.default.copyItem(at: binary, to: variant)
            let signed = try Shell().run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", "variant", variant.path])
            try #require(signed.status == 0, "codesign: \(signed.standardError)", sourceLocation: sourceLocation)
            let hash = try #require(RunnerProject.hash(ofExecutableAt: variant), sourceLocation: sourceLocation)
            try #require(hash != RunnerProject.hash(ofExecutableAt: binary), sourceLocation: sourceLocation)
            if paired {
                let bindings = scratch.url.appendingPathComponent(".simwalk/runner/binaries", isDirectory: true)
                try FileManager.default.createDirectory(at: bindings, withIntermediateDirectories: true)
                let binding = RunnerStore.Binding(commit: "c", contentHash: "h", snapshot: "/nowhere", checkout: "/nowhere")
                try JSONEncoder().encode(binding).write(to: bindings.appendingPathComponent("\(hash).json"))
            }
            try FileManager.default.removeItem(at: binary)
            try FileManager.default.copyItem(at: variant, to: binary)
            return try #require(FileManager.default.attributesOfItem(atPath: binary.path)[.systemFileNumber] as? UInt64, sourceLocation: sourceLocation)
        }

        /// The inode of the program the server's pid is running now, which outlives the file's removal.
        func runningInode(sourceLocation: SourceLocation = #_sourceLocation) throws -> UInt64 {
            let fields = try lsof("txt", fields: "in")
            let inode = fields.first { $0.hasPrefix("i") }?.dropFirst()
            return try #require(inode.flatMap { UInt64($0) }, sourceLocation: sourceLocation)
        }

        /// The server's open descriptors past stderr of one `lsof` type: `REG` is a file, a lock's among them.
        func descriptorsAboveStderr(ofKind kind: String) throws -> [String] {
            try lsof("3-999", fields: "ft").filter { $0 == "t\(kind)" }
        }

        func terminate() {
            process.terminate()
        }

        /// The signal that ended the server, waiting at most ten seconds for it.
        func endingSignal(sourceLocation: SourceLocation = #_sourceLocation) async throws -> Int32 {
            for _ in 0 ..< 1000 where process.isRunning {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(!process.isRunning, "the server did not end", sourceLocation: sourceLocation)
            return process.terminationReason == .uncaughtSignal ? process.terminationStatus : 0
        }

        /// Ends the server this test started, however the test went.
        func kill() {
            if process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }

        private func exchange(_ request: [String: Any], sourceLocation: SourceLocation = #_sourceLocation) async throws -> [String: Any] {
            try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: request) + Data([0x0A]))
            let line = try #require(try await lines.next(), "the server closed its output", sourceLocation: sourceLocation)
            return try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], sourceLocation: sourceLocation)
        }

        private func lsof(_ descriptors: String, fields: String) throws -> [String] {
            try Shell().run("/usr/sbin/lsof", ["-a", "-p", "\(process.processIdentifier)", "-d", descriptors, "-F", fields]).standardOutput.components(separatedBy: "\n")
        }
    }
}
