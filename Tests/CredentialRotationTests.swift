import XCTest
@testable import MuseGadgetLegacy

final class CredentialRotationTests: XCTestCase {
    func testForgetStopsRuntimeAndClearsOutboxBeforeCredentials() throws {
        var events: [String] = []
        let lifecycle = PairingLifecycleCoordinator(
            stopRuntime: { events.append("stop") },
            clearOutbox: { events.append("outbox") },
            removeCredentials: { events.append("credentials") }
        )
        try lifecycle.forget()
        XCTAssertEqual(events, ["stop", "outbox", "credentials"])
    }

    func testOutboxFailurePreservesCredentialsForRetry() {
        var removed = false
        let lifecycle = PairingLifecycleCoordinator(
            stopRuntime: {},
            clearOutbox: { throw NSError(domain: "Test", code: 1) },
            removeCredentials: { removed = true }
        )
        XCTAssertThrowsError(try lifecycle.forget())
        XCTAssertFalse(removed)
    }

    func testTokenRotationPreservesProvisioningMetadata() {
        let originalSavedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let rotatedSavedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let current = DeviceCredentials(
            accessToken: "old-access",
            refreshToken: "old-refresh",
            username: "paired-user",
            apiURL: "https://legacy.example.test",
            apiURLV2: "https://api.example.test",
            noiseHost: "noise.example.test",
            savedAt: originalSavedAt,
            preferredVMID: "vm-selected-during-pairing"
        )

        let rotated = current.rotatingTokens(
            accessToken: "new-access",
            refreshToken: "new-refresh",
            savedAt: rotatedSavedAt
        )

        XCTAssertEqual(rotated.accessToken, "new-access")
        XCTAssertEqual(rotated.refreshToken, "new-refresh")
        XCTAssertEqual(rotated.savedAt, rotatedSavedAt)
        XCTAssertEqual(rotated.username, current.username)
        XCTAssertEqual(rotated.apiURL, current.apiURL)
        XCTAssertEqual(rotated.apiURLV2, current.apiURLV2)
        XCTAssertEqual(rotated.noiseHost, current.noiseHost)
        XCTAssertEqual(rotated.preferredVMID, current.preferredVMID)
    }

    func testInterruptedRotationSurvivesReloadAndNewPairClearsMarker() throws {
        let now = Date()
        var pair = DeviceCredentials(accessToken: "a", refreshToken: "r", username: "test",
                                     apiURL: "", apiURLV2: "", noiseHost: "", savedAt: now)
        let legacy = try JSONEncoder().encode(pair)
        XCTAssertNil(try JSONDecoder().decode(DeviceCredentials.self, from: legacy).rotationStartedAt)
        pair.rotationStartedAt = now
        let loaded = try JSONDecoder().decode(DeviceCredentials.self, from: JSONEncoder().encode(pair))
        XCTAssertEqual(pair, loaded)
        XCTAssertFalse(loaded.canRotate(at: now.addingTimeInterval(299)))
        XCTAssertTrue(loaded.canRotate(at: now.addingTimeInterval(300)))
        XCTAssertNil(loaded.rotatingTokens(accessToken: "b", refreshToken: "s").rotationStartedAt)
    }

    func testAmbiguousRefreshIncludesTruncatedSuccessAndLostResponse() {
        for status in [200, 204, 500, 502, 504] {
            XCTAssertTrue(MuseRuntime.mayHaveRotated(MuseAPIError.server(status)))
        }
        XCTAssertTrue(MuseRuntime.mayHaveRotated(URLError(.networkConnectionLost)))
        XCTAssertFalse(MuseRuntime.mayHaveRotated(MuseAPIError.server(503)))
        XCTAssertFalse(MuseRuntime.mayHaveRotated(MuseAPIError.unauthorized))
    }

    func testLateRotationCannotReplaceNewPairingOrUndoForget() throws {
        let store = CredentialStore(service: "test.rotation." + UUID().uuidString)
        defer { try? store.clearPairing() }
        let old = DeviceCredentials(accessToken: "a", refreshToken: "r", username: "test",
                                    apiURL: "", apiURLV2: "", noiseHost: "", savedAt: Date())
        try store.saveDeviceCredentials(old)
        var marked = old
        marked.rotationStartedAt = Date()
        XCTAssertTrue(try store.replaceCredentials(old, with: marked))
        XCTAssertFalse(try store.replaceCredentials(old, with: marked))
        let rotated = old.rotatingTokens(accessToken: "b", refreshToken: "s")
        let new = old.rotatingTokens(accessToken: "c", refreshToken: "t")
        try store.saveDeviceCredentials(new)
        XCTAssertFalse(try store.replaceCredentials(marked, with: rotated))
        XCTAssertTrue(store.loadDeviceCredentials() == new)
        try store.clearPairing()
        XCTAssertFalse(try store.replaceCredentials(marked, with: rotated))
        XCTAssertNil(store.loadDeviceCredentials())
    }
}

#if DEBUG
final class PhonePairTests: XCTestCase {
    private let token = "mgst_" + String(repeating: "A", count: 43)
    private let identity = DeviceIdentity(mac: "02:11:22:aa:bb:cc", nodeID: "gadget-aabbcc")
    private let pair = DeviceCredentials(accessToken: "demo", refreshToken: "test", username: "stub",
        apiURL: "", apiURLV2: "https://api.muse.ai", noiseHost: "hatch.metaaivm.com", savedAt: Date(),
        preferredVMID: "test-vm")

    func testTicketAndAuthenticatedReturn() throws {
        let ticket = PhonePair.Ticket(id: UUID(), identity: identity, firmware: "2.2", created: Date())
        let data = try PhonePair.make(ticket, token: token)
        let session = try PhonePair(request: data, token: token, id: ticket.id)
        XCTAssertThrowsError(try PhonePair(request: data, token: token, id: UUID()))
        XCTAssertThrowsError(try PhonePair(request: data, token: String(token.dropLast()) + "E", id: ticket.id))
        XCTAssertThrowsError(try PhonePair(request: data, token: token, id: ticket.id,
                                           now: ticket.created.addingTimeInterval(601)))
        var sealed = try session.seal(pair)
        XCTAssertTrue(try session.open(sealed, for: identity) == pair)
        XCTAssertThrowsError(try session.open(sealed, for: DeviceIdentity(mac: "02:11:22:dd:ee:ff")))
        sealed[sealed.startIndex] ^= 1
        XCTAssertThrowsError(try session.open(sealed, for: identity))
        let bad = DeviceCredentials(accessToken: "demo", refreshToken: "test", username: "",
            apiURL: "", apiURLV2: "https://api.muse.ai.invalid", noiseHost: "", savedAt: Date())
        XCTAssertThrowsError(try session.seal(bad))
    }

    func testOneUseAndRefuseReplacement() throws {
        let store = CredentialStore(service: "test.transfer." + UUID().uuidString)
        defer { store.clearAll() }
        let a = Data("first".utf8), b = Data("next".utf8)
        try store.beginPhonePair(a)
        try store.beginPhonePair(b)
        XCTAssertThrowsError(try store.acceptPhonePair(pair, pending: a))
        try store.acceptPhonePair(pair, pending: b)
        XCTAssertTrue(store.loadDeviceCredentials() == pair)
        XCTAssertNil(store.pendingPhonePair())
        XCTAssertThrowsError(try store.beginPhonePair(a))
        XCTAssertThrowsError(try store.acceptPhonePair(pair, pending: b))
        try store.clearPairing()
        XCTAssertThrowsError(try store.acceptPhonePair(pair, pending: b))
        try store.beginPhonePair(a)
        try store.saveDeviceCredentials(pair)
        XCTAssertThrowsError(try store.acceptPhonePair(pair, pending: a))
        XCTAssertTrue(store.loadDeviceCredentials() == pair)
    }
}
#endif
