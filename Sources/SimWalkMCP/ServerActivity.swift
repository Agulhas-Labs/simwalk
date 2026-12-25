//
// Copyright © Agulhas Labs
//

import Foundation

/// What a server has taken on and not finished, and the client it serves: read on the reader's queue, where the actor's own state cannot be.
///
/// One count covers every kind of work: a line from when it is heard until it is handled, a bounded call until it has answered, and a walk until its thread is done. Each piece begins before the one that started it ends, so the count never touches zero in between.
final class ServerActivity: @unchecked Sendable {
    private let lock = NSLock()
    private var unfinished = 0
    private var name: String?

    /// Whether nothing is unfinished.
    var isIdle: Bool {
        lock.withLock { unfinished == 0 }
    }

    /// The client's name from `initialize`, which decides the mode unless `SIMWALK_MCP_CLIENT` does.
    var clientName: String? {
        get { lock.withLock { name } }
        set { lock.withLock { name = newValue } }
    }

    func begin() {
        lock.withLock { unfinished += 1 }
    }

    func end() {
        lock.withLock { unfinished -= 1 }
    }
}
