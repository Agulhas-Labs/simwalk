//
// Copyright © Agulhas Labs
//

import Foundation
import SimWalkCore

/// Why the walk runner's project could not be located.
public enum RunnerProjectError: Error, Equatable, CustomStringConvertible {
    case overrideMissing(variable: String, path: String)
    /// No snapshot was paired with this binary; the payload names its hash, what the latest install did pair, if anything, and why the tree shipped beside the binary was not usable.
    ///
    /// `packaged` is a build with no checkout, whose runner ships in `<prefix>/share/simwalk` beside the binary: the advice differs, since there is no checkout to run `install-hook` from.
    case notInstalled(binaryHash: String, latest: RunnerStore.Binding?, variable: String, shipped: String? = nil, packaged: Bool = false)
    /// The binding names a snapshot that is no longer on disk; `packaged` as for `notInstalled`, since the snapshot is then taken again from the shipped tree rather than a checkout.
    case snapshotMissing(path: String, commit: String, packaged: Bool = false)
    /// The file at the binary's path now holds other bytes than this process launched with, and no runner is paired with the launched ones (SimWalk#306): an install replaced the binary under a long-lived process such as an MCP server.
    case staleProcess(launchedHash: String, path: String, currentHash: String)
    /// The running binary could not be read to hash, so which snapshot it goes with cannot be told.
    case binaryUnreadable(variable: String)

    public var description: String {
        switch self {
        case let .overrideMissing(variable, path):
            "\(variable) points at \(path), which is not there — a walk builds the runner from source, so that path must be a SimWalkRunner.xcodeproj"
        case let .notInstalled(binaryHash, latest, variable, shipped, packaged):
            ([
                "no walk runner is installed for this simwalk binary (sha256 \(ShortHash.of(binaryHash))) — the runner and the binary are two halves of one contract, so a walk builds only the runner snapshotted beside it, never whatever a checkout holds.",
                shipped.map { "Looked for a shipped runner too: \($0)." },
                latest.map { "The latest install paired runner \(ShortHash.of($0.commit)) with a different binary; this one was copied in without it, or predates it." },
                packaged
                    ? "This build has no checkout: its runner ships in `<prefix>/share/simwalk` beside the binary, so reinstall the package (or run `simwalk install-hook` once that tree is restored), or set \(variable) to a SimWalkRunner.xcodeproj to walk with that one."
                    : "Run `simwalk install-hook` from the checkout this binary was built from, or set \(variable) to a SimWalkRunner.xcodeproj to walk with that one.",
            ].compactMap(\.self)).joined(separator: " ")
        case let .snapshotMissing(path, commit, packaged):
            packaged
                ? "the walk runner snapshot for commit \(ShortHash.of(commit)) is not at \(path) any more — run `simwalk install-hook`: it takes the snapshot again from the runner shipped beside this binary in `<prefix>/share/simwalk`, and if that tree is gone too, reinstall the package"
                : "the walk runner snapshot for commit \(ShortHash.of(commit)) is not at \(path) any more — run `simwalk install-hook` from the checkout this binary was built from: it takes the snapshot again while that checkout still holds \(ShortHash.of(commit)), and if the checkout has moved on, `simwalk install-hook --repoint-runner` pairs this binary with what it holds now"
        case let .staleProcess(launchedHash, path, currentHash):
            "this simwalk process is running sha256 \(ShortHash.of(launchedHash)), but \(path) now holds sha256 \(ShortHash.of(currentHash)), installed after it started — an MCP server switches to the new binary at its next call once that one has its runner, so if it was copied in without it, run `simwalk install-hook` from the checkout it was built from; then make the call again. If this refusal comes back, restart the agent session, or run the same request with the CLI (`simwalk …`), which starts the installed binary."
        case let .binaryUnreadable(variable):
            "cannot read this simwalk binary to tell which runner it was installed with — set \(variable) to a SimWalkRunner.xcodeproj to walk with that one"
        }
    }
}

extension RunnerProjectError: UsageFailureClassifiable {
    /// Every case is the runner's own install state — an override that does not point at a project, no snapshot paired with this binary, a paired snapshot gone from disk, or a binary this process cannot even hash — not a value the caller of `walk` supplied.
    public var usageFailureKind: UsageFailureKind {
        .runnerFailed
    }
}
