//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
@testable import SimWalkCLI
import SimWalkTestSupport
import Testing

/// What `lease list` says of a lease the caller's own session holds.
struct LeaseListCommandTests {
    /// The session's own lease is marked `this session`, another's is not, and neither token is printed.
    @Test
    func anOwnLeaseIsMarkedAndNoTokenIsPrinted() throws {
        let directory = try TemporaryDirectory()
        let store = LeaseStore(directory: directory.url, isAlive: { _ in true })
        let own = try store.acquire(udid: "DEVICE-1", ttl: 60, holderPID: 500, now: Date())
        let other = try store.acquire(udid: "DEVICE-2", ttl: 60, holderPID: 41, now: Date())

        let answer = LeaseListCommand.answer(store: store, now: Date(), sessionHolder: 500)

        #expect(answer.residue.count == 2)
        #expect(answer.residue.first { $0.hasPrefix("DEVICE-1") }?.contains("this session") == true)
        #expect(answer.residue.first { $0.hasPrefix("DEVICE-2") }?.contains("this session") == false)
        #expect(!answer.text.contains(own.token))
        #expect(!answer.text.contains(other.token))
    }
}
