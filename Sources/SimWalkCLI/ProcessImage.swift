//
// Copyright © Agulhas Labs
//

import Darwin
import Foundation

/// `execve(2)`, with what a new image would otherwise inherit from a multithreaded process put right first.
struct ProcessImage {
    /// Runs `executable` in place of this process, under the same pid; returns only when the kernel refused it, with the reason.
    ///
    /// **The signal mask is the calling thread's, and exec keeps it.** Dispatch and Swift concurrency threads block signals, so the new process would never hear SIGTERM. It is emptied for the exec, and put back when that fails.
    ///
    /// **Only stdin, stdout and stderr go across.** Every other descriptor is marked close-on-exec: a lock file's would otherwise hold its lock for the new process's whole life. The marks stay after a failure, where they change nothing: every child here is spawned with `POSIX_SPAWN_CLOEXEC_DEFAULT`.
    static func replace(with executable: String, arguments: [String], environment: [String: String]) -> String {
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        closeDescriptorsOnExec()
        var none = sigset_t()
        sigemptyset(&none)
        var previous = sigset_t()
        pthread_sigmask(SIG_SETMASK, &none, &previous)
        execve(executable, argv, envp)
        let reason = String(cString: strerror(errno))
        pthread_sigmask(SIG_SETMASK, &previous, nil)
        return reason
    }

    private static func closeDescriptorsOnExec() {
        let open = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd")) ?? []
        for descriptor in open.compactMap(Int32.init) where descriptor > STDERR_FILENO {
            let flags = fcntl(descriptor, F_GETFD)
            if flags >= 0, flags & FD_CLOEXEC == 0 {
                _ = fcntl(descriptor, F_SETFD, flags | FD_CLOEXEC)
            }
        }
    }
}
