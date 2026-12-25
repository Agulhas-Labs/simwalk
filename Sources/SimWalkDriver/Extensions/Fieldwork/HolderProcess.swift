//
// Copyright © Agulhas Labs
//

import Fieldwork

public extension HolderProcess {
    /// Whether a lease held by `holder` was taken by the session `session` names (``sessionHolder()``).
    ///
    /// Never for pid 1 or below: a caller whose ancestors have exited is a child of `launchd`, and so is every other such caller, so that pid names no one session.
    static func isSession(_ session: Int32, holding holder: Int32) -> Bool {
        session > 1 && session == holder
    }
}
