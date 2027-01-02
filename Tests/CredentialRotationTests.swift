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
        XCTAssertNotNil(current.connectivityPairingID)
        XCTAssertEqual(rotated.connectivityPairingID, current.connectivityPairingID)
    }

    func testQueuedStartupCannotAdoptNewPairingWithSameAccount() throws {
        let store = CredentialStore(service: "test.startup." + UUID().uuidString)
        defer { try? store.clearPairing() }
        let old = DeviceCredentials(accessToken: "a", refreshToken: "r", username: "same",
                                    apiURL: "", apiURLV2: "", noiseHost: "", savedAt: Date())
        try store.saveDeviceCredentials(old)
        let rotated = old.rotatingTokens(accessToken: "b", refreshToken: "s")
        try store.saveDeviceCredentials(rotated)
        XCTAssertEqual(store.credentialsForStartup(requested: old), rotated)
        let new = DeviceCredentials(accessToken: "c", refreshToken: "t", username: "same",
                                    apiURL: "", apiURLV2: "", noiseHost: "", savedAt: Date())
        try store.saveDeviceCredentials(new)
        XCTAssertNil(store.credentialsForStartup(requested: old))
        XCTAssertEqual(store.credentialsForStartup(requested: new), new)
        try store.clearPairing()
        XCTAssertNil(store.credentialsForStartup(requested: new))
    }

    func testLegacyStartupMigrationIsStableAndRejectsDifferentCredentials() throws {
        let store = CredentialStore(service: "test.startup.legacy." + UUID().uuidString)
        defer { try? store.clearPairing() }
        let legacy = DeviceCredentials(accessToken: "a", refreshToken: "r", username: "same",
                                       apiURL: "", apiURLV2: "", noiseHost: "", savedAt: Date(),
                                       connectivityPairingID: nil)
        try store.saveDeviceCredentials(legacy)
        let migrated = try XCTUnwrap(store.credentialsForStartup(requested: legacy))
        XCTAssertNotNil(migrated.connectivityPairingID)
        XCTAssertEqual(store.credentialsForStartup(requested: legacy), migrated)
        let rotated = migrated.rotatingTokens(accessToken: "b", refreshToken: "s")
        try store.saveDeviceCredentials(rotated)
        XCTAssertNil(store.credentialsForStartup(requested: legacy))
        XCTAssertEqual(store.credentialsForStartup(requested: migrated), rotated)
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

final class ConnectivityHistoryTests: XCTestCase {
    private func testURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("history.json")
    }

    func testPersistAcrossRestartAndKeepOnlyBoundedRecentCodes() throws {
        let path = try testURL()
        let owner = UUID()
        let log = MuseConnectivityLog(archiveURL: path)
        log.activate(owner: owner)
        for i in 0..<135 { log.note("vm_lookup_\(i)ms") }
        log.note("secret https://example.invalid/private")
        log.flush()
        XCTAssertEqual(log.summary()["retained"] as? Int, 128)
        XCTAssertEqual(log.summary()["overwritten"] as? Int, 7)
        XCTAssertEqual(log.summary()["discarded_unknown_codes"] as? Int, 1)
        XCTAssertEqual(log.summary()["omitted_in_reply"] as? Int, 88)
        XCTAssertEqual(log.summary()["truncated"] as? Bool, true)
        XCTAssertEqual(log.recent(-1).count, 0)
        log.deactivate()
        XCTAssertTrue(log.recent().isEmpty)
        let restored = MuseConnectivityLog(archiveURL: path)
        restored.activate(owner: owner)
        XCTAssertEqual(restored.recent(128).first?["event"] as? String, "vm_lookup_7ms")
        XCTAssertEqual(restored.recent().last?["event"] as? String, "vm_lookup_134ms")
        XCTAssertEqual(restored.summary()["overwritten"] as? Int, 7)
        XCTAssertFalse(String(data: try Data(contentsOf: path), encoding: .utf8)!.contains("secret"))
        XCTAssertNil(restored.summary()["owner"])
        restored.deactivate(purge: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testNewOwnerAndLateSnapshotCannotLeakOldHistory() throws {
        let path = try testURL()
        let previous = UUID(), new = UUID()
        let old = MuseConnectivityLog(archiveURL: path)
        old.activate(owner: previous)
        old.note("registered")
        let current = MuseConnectivityLog(archiveURL: path)
        current.activate(owner: new)
        XCTAssertTrue(current.recent().isEmpty)
        old.note("token_refresh")
        old.flush()
        current.note("ping_timeout", expectedOwner: previous)
        current.note("vm_ok")
        current.flush()
        old.deactivate(purge: true)
        let restored = MuseConnectivityLog(archiveURL: path)
        restored.activate(owner: new)
        XCTAssertEqual(restored.recent().compactMap { $0["event"] as? String }, ["vm_ok"])
    }

    func testCorruptArchiveAndLegacyPairingAreSafe() throws {
        let path = try testURL()
        try Data("bad JSON".utf8).write(to: path)
        let log = MuseConnectivityLog(archiveURL: path)
        let owner = UUID()
        log.activate(owner: owner)
        XCTAssertTrue(log.recent().isEmpty)
        log.note("net_wifi")
        log.flush()
        let restored = MuseConnectivityLog(archiveURL: path)
        restored.activate(owner: owner)
        XCTAssertEqual(restored.recent().count, 1)
        let legacy = DeviceCredentials(accessToken: "a", refreshToken: "b", username: "name",
                                       apiURL: "", apiURLV2: "", noiseHost: "", savedAt: Date(),
                                       connectivityPairingID: nil)
        let decoded = try JSONDecoder().decode(DeviceCredentials.self, from: JSONEncoder().encode(legacy))
        XCTAssertNil(decoded.connectivityPairingID)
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

final class SelectedDocumentReadTests: XCTestCase {
    func testBoundedRegularFileReads() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("selected.bin")
        let bytes = Data(repeating: 0x42, count: 65537)
        try bytes.write(to: file)
        XCTAssertEqual(try MuseDocumentPath.readSelectedFile(file, maxBytes: bytes.count), bytes)
        XCTAssertThrowsError(try MuseDocumentPath.readSelectedFile(file, maxBytes: bytes.count - 1))
        XCTAssertThrowsError(try MuseDocumentPath.readSelectedFile(directory, maxBytes: bytes.count))
        try Data().write(to: file)
        XCTAssertThrowsError(try MuseDocumentPath.readSelectedFile(file, maxBytes: bytes.count))
    }
}
