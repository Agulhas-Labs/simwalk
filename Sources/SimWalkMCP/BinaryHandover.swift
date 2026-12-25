//
// Copyright © Agulhas Labs
//

import Foundation

/// Replaces a running server with the binary installed over the one it was launched from, so an agent session need not restart to use it (SimWalk#311).
///
/// **The server asks before it reads, never after.** ``attempt(client:)`` is called when a request is waiting and the server is idle. The request stays in the pipe and the new process reads it, so nothing is carried across and the new binary can be of any version. The process keeps its pid, so a lease it holds stays held.
///
/// **It is due only when the new binary has a runner of its own.** That is what makes the hand-over worth having, and it rules out a half-copied file, which the kernel would kill: no runner is paired with the hash of half a binary. Until then the server goes on as it is, and a walk that needs a runner refuses as before.
///
/// Confined to the reader's serial queue, as `FileHandleLines.Accumulator` is.
public final class BinaryHandover: @unchecked Sendable {
    private let launched: (file: File?, hash: String?)
    private let file: @Sendable () -> File?
    private let hash: @Sendable () -> String?
    private let hasRunner: @Sendable (String) -> Bool
    private let replaceProcess: @Sendable (String?) -> String
    private let log: @Sendable (String) -> Void
    /// The last replacement hashed, so a file is hashed once however many requests it waits through.
    private var examined: (file: File, hash: String)?
    /// The file the kernel would not run, which is not tried again.
    private var refused: File?

    /// - Parameters:
    ///   - launched: the file this process was launched from and its hash, as they were then.
    ///   - file: the file at that path now.
    ///   - hash: the hash of the file at that path now.
    ///   - hasRunner: whether the binary with this hash has a runner of its own.
    ///   - replaceProcess: replaces this process, given the client's name to pass on; it returns only when it could not, with the reason.
    ///   - log: one line for stderr.
    public init(
        launched: (file: File?, hash: String?),
        file: @escaping @Sendable () -> File?,
        hash: @escaping @Sendable () -> String?,
        hasRunner: @escaping @Sendable (String) -> Bool,
        replaceProcess: @escaping @Sendable (String?) -> String,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.launched = launched
        self.file = file
        self.hash = hash
        self.hasRunner = hasRunner
        self.replaceProcess = replaceProcess
        self.log = log
    }

    /// Hands over when a replacement is due; returns when none is, or when it could not be run.
    func attempt(client: String?) {
        guard let replacement = replacementDue() else { return }
        let reason = replaceProcess(client)
        refused = replacement
        log("simwalk mcp: could not switch to the newly installed binary, still serving with the old one (\(reason))")
    }

    /// The file to hand over to, or `nil`: cheapest question first, so a request to an unreplaced server costs one `stat`.
    private func replacementDue() -> File? {
        guard let launchedHash = launched.hash,
              let current = file(), current != launched.file, current != refused,
              let currentHash = hash(of: current), currentHash != launchedHash,
              hasRunner(currentHash)
        else {
            return nil
        }
        return current
    }

    private func hash(of current: File) -> String? {
        if let examined, examined.file == current {
            return examined.hash
        }
        guard let found = hash() else { return nil }
        examined = (current, found)
        return found
    }

    /// `environment` for the new process, which never sees `initialize`: the client's name goes in the variable that already selects the mode, unless that is set.
    public static func environment(_ environment: [String: String], client: String?) -> [String: String] {
        guard let client else { return environment }
        return environment.merging([MCPClientMode.environmentKey: client]) { existing, _ in existing }
    }
}

public extension BinaryHandover {
    /// Which file is at a path, by what a replacement or a further write changes.
    struct File: Equatable, Sendable {
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int

        init(inode: UInt64, size: Int64, modifiedSeconds: Int, modifiedNanoseconds: Int) {
            self.inode = inode
            self.size = size
            self.modifiedSeconds = modifiedSeconds
            self.modifiedNanoseconds = modifiedNanoseconds
        }

        /// The file at `url` now, or `nil` when there is none.
        public init?(at url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            self.init(inode: info.st_ino, size: info.st_size, modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec)
        }
    }
}
