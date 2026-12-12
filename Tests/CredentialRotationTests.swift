import XCTest
@testable import MuseGadgetLegacy

final class CredentialRotationTests: XCTestCase {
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
