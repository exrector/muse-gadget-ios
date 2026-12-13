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
}
