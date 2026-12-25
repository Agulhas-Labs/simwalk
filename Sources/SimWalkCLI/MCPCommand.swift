//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Fieldwork
import Foundation
import SimWalkCore
import SimWalkDriver
import SimWalkMCP

/// `simwalk mcp` — the MCP stdio server, for a coding agent rather than a person.
///
/// Nothing is printed here. The server owns stdout for the length of the session, and this command's only job is to hand it the three things it cannot find for itself: the streams, the log to record into, and the session the calls belong to.
struct MCPCommand: AsyncParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "mcp",
            abstract: "Run the MCP stdio server (JSON-RPC on stdin/stdout; diagnostics on stderr).",
            discussion: """
            Serves walk, validate, inspect, audit, diff, oracle, session and mirror as MCP tools (and walk_status to a bounded client), each answering exactly what the \
            matching CLI verb prints. Register it with `simwalk install-hook`, or by hand with \
            `claude mcp add --transport stdio --scope user simwalk -- <path to simwalk> mcp`.
            """
        )
    }

    func run() async {
        // Before anything else: this process may outlive the file it was launched from, and a walk it serves
        // hours later has to build the runner installed with *this* binary, not with whatever replaced it.
        LaunchedBinary.capture()
        let server = SimWalkMCPServer(
            input: FileHandle.standardInput,
            output: FileHandle.standardOutput,
            log: StandardStreams.emitError,
            usage: .standard(),
            // Claude Code puts the session id in the server's environment, which is what lets the status
            // line price this session's calls and nobody else's. Absent when the server is run by hand,
            // and a call recorded with no session is simply a call no status line claims.
            session: ProcessInfo.processInfo.environment["CLAUDE_CODE_SESSION_ID"],
            answering: { try MCPToolRunner.answer(tool: $0, arguments: $1, cancellation: $2, started: $3) },
            environment: ProcessInfo.processInfo.environment,
            guidePaths: Self.guidePaths(environment: ProcessInfo.processInfo.environment),
            handover: Self.handover()
        )
        await server.run()
    }

    /// The hand-over to a binary installed over this one (SimWalk#311): same path, arguments and pid.
    private static func handover() -> BinaryHandover? {
        guard let url = LaunchedBinary.url else { return nil }
        return BinaryHandover(
            launched: (file: LaunchedBinary.launched.file, hash: LaunchedBinary.hash),
            file: { BinaryHandover.File(at: url) },
            hash: { LaunchedBinary.hashNow(url) },
            hasRunner: { RunnerProject.hasRunner(forBinary: $0, executable: url) },
            replaceProcess: { client in
                ProcessImage.replace(
                    with: url.path,
                    arguments: CommandLine.arguments,
                    environment: BinaryHandover.environment(ProcessInfo.processInfo.environment, client: client)
                )
            },
            log: StandardStreams.emitError
        )
    }

    /// Where the guide and `Docs/Reference.md` are for this process, resolved once: the installed rule, then the tree beside a packaged binary or the checkout a development build was compiled from.
    private static func guidePaths(environment: [String: String]) -> MCPGuidePaths {
        MCPGuidePaths.resolve(
            rule: AgentPaths.claudeRule(named: FieldworkTool.simwalk.installedRuleName, environment: environment),
            shippedDirectory: ShippedRunner.directory(besideExecutable: URL(fileURLWithPath: ExecutablePath.current)),
            checkout: RunnerProject.compiledCheckout,
            isReadable: { FileManager.default.isReadableFile(atPath: $0) }
        )
    }
}
