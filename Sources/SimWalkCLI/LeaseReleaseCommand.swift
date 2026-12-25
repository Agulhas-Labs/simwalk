//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Fieldwork
import Foundation
import SimWalkCore
import SimWalkDriver

/// `simwalk lease release <token>`, or `--device <udid>` for a lease this session took — gives a lease back, shutting down and deleting the device when the lease created it, shutting it down when the lease found it shut down, and otherwise leaving it as it is.
struct LeaseReleaseCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "release",
        abstract: "Release a lease; a device the lease cloned is deleted, one it found shut down is shut down again."
    )

    @Argument(help: "The token `simwalk lease acquire` printed.")
    var token: String?

    @Option(name: .long, help: "Instead of the token: the full UDID of a device whose lease this session took. Another session's lease is refused, and so is a device a live session is on (`simwalk session end <id>`).")
    var device: String?

    func validate() throws {
        guard (token == nil) != (device == nil) else {
            throw ValidationError("pass the lease's token or --device <udid>, one of the two — --device releases a lease this session took")
        }
    }

    func run() throws {
        try run(log: .standard(), emit: StandardStreams.emit, emitError: StandardStreams.emitError, isStdoutPiped: StandardStreams.isStdoutPiped) {
            try answer(leasing: DeviceLeasing(store: .standard()))
        }
    }

    /// The same run with its three effects and the answer injectable.
    func run(log: UsageLog, emit: (String) -> Void, emitError: (String) -> Void, isStdoutPiped: () -> Bool = { false }, body: () throws -> Answer) throws {
        try TimedCall.run(tool: "lease release", target: nil, log: log, emit: emit, emitError: emitError, defaultFailureKind: .runnerFailed, isStdoutPiped: isStdoutPiped, body: body)
    }

    /// `sessionHolder` is the caller's session, the only holder whose lease `--device` releases; `sessions` and `processes` say whether a live session is on that device, which refuses it.
    func answer(
        leasing: DeviceLeasing,
        sessionHolder: Int32 = HolderProcess.sessionHolder(),
        sessions: LiveSessionStore = .standard(),
        processes: any LiveSessionProcesses = LiveSessionSystemProcesses()
    ) throws -> Answer {
        let released = if let device {
            try leasing.release(device: device, sessionHolder: sessionHolder, sessions: sessions, processes: processes)
        } else {
            try leasing.release(token: token ?? "")
        }
        let change = switch released.device {
        case .deleted: " and deleted the device it cloned (simctl shutdown, simctl delete)"
        case .shutDown: " and shut the device down, as the lease found it (simctl shutdown)"
        case .alreadyShutDown: "; the device was already shut down, as the lease found it"
        case .gone: "; the device the lease found shut down no longer exists"
        case .leftAsItIs: "; the device was not the lease's to shut down and is left as it is"
        }
        return Answer(
            header: "leases: \(leasing.store.directory.path.tildedPath)",
            verdict: .unqualified("released \(released.entry.udid)\(change)")
        )
    }
}
