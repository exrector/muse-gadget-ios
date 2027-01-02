import Foundation
import Security
import CryptoKit

struct DeviceCredentials: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let username: String
    let apiURL: String
    let apiURLV2: String
    let noiseHost: String
    let savedAt: Date
    // Stored in the same Keychain item as the exact pair it describes. Replacing the
    // credentials atomically removes the journal, including on a new provisioning.
    var rotationStartedAt: Date?
    /// Local, opaque pairing generation for bounded diagnostic history. Never sent to Muse.
    var connectivityPairingID: UUID?

    func canRotate(at now: Date) -> Bool {
        guard let rotationStartedAt else { return true }
        let elapsed = now.timeIntervalSince(rotationStartedAt)
        return elapsed >= 300 || elapsed < -300
    }

    /// The VM the Muse app was connected to during setup (provision_v2's preferred_vm_id).
    /// Pairings saved before the field existed decode as empty and fall back to the default VM.
    let preferredVMID: String

    init(
        accessToken: String, refreshToken: String, username: String, apiURL: String,
        apiURLV2: String, noiseHost: String, savedAt: Date, preferredVMID: String = "",
        connectivityPairingID: UUID? = UUID()
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.username = username
        self.apiURL = apiURL
        self.apiURLV2 = apiURLV2
        self.noiseHost = noiseHost
        self.savedAt = savedAt
        self.preferredVMID = preferredVMID
        self.connectivityPairingID = connectivityPairingID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try c.decode(String.self, forKey: .accessToken)
        refreshToken = try c.decode(String.self, forKey: .refreshToken)
        username = try c.decode(String.self, forKey: .username)
        apiURL = try c.decode(String.self, forKey: .apiURL)
        apiURLV2 = try c.decode(String.self, forKey: .apiURLV2)
        noiseHost = try c.decode(String.self, forKey: .noiseHost)
        rotationStartedAt = try c.decodeIfPresent(Date.self, forKey: .rotationStartedAt)
        connectivityPairingID = try c.decodeIfPresent(UUID.self, forKey: .connectivityPairingID)
        savedAt = try c.decode(Date.self, forKey: .savedAt)
        preferredVMID = try c.decodeIfPresent(String.self, forKey: .preferredVMID) ?? ""
    }

    /// Replaces only the server-rotated token pair. Pairing metadata must survive rotation because
    /// it identifies the VM and endpoints selected during provisioning.
    func rotatingTokens(
        accessToken: String,
        refreshToken: String,
        savedAt: Date = Date()
    ) -> DeviceCredentials {
        DeviceCredentials(
            accessToken: accessToken,
            refreshToken: refreshToken,
            username: username,
            apiURL: apiURL,
            apiURLV2: apiURLV2,
            noiseHost: noiseHost,
            savedAt: savedAt,
            preferredVMID: preferredVMID,
            connectivityPairingID: connectivityPairingID
        )
    }
}

enum CredentialStoreError: Error {
    case encoding
    case keychain(OSStatus)
}

final class CredentialStore {
    private let service: String

    init(service: String = "com.exrector.MuseGadgetLegacy") {
        self.service = service
    }

    private let sdkTokenAccount = "sdk-token"
    private let deviceCredentialsAccount = "device-credentials"
    private let voiceOutboxKeyAccount = "voice-outbox-key"
    private let deviceIdentityAccount = "device-identity"

    func saveDeviceIdentityData(_ data: Data) throws {
        try save(data, account: deviceIdentityAccount)
    }

    func loadDeviceIdentityData() -> Data? {
        load(account: deviceIdentityAccount)
    }

    func saveSDKToken(_ token: String) throws {
        try save(Data(token.utf8), account: sdkTokenAccount)
    }

    func loadSDKToken() -> String? {
        load(account: sdkTokenAccount).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static let pairingLock = NSLock()

    #if DEBUG
    private let transferAccount = "phone-pair-request-v1"

    func pendingPhonePair() -> Data? { load(account: transferAccount) }

    func beginPhonePair(_ request: Data) throws {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        let status = SecItemCopyMatching(baseQuery(account: deviceCredentialsAccount) as CFDictionary, nil)
        guard status == errSecItemNotFound else { throw CredentialStoreError.keychain(status) }
        try save(request, account: transferAccount)
    }

    func acceptPhonePair(_ pair: DeviceCredentials, pending: Data) throws {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        guard pendingPhonePair() == pending else { throw CredentialStoreError.encoding }
        // Insert only. Even an unreadable or newly provisioned item must never be replaced.
        var query = baseQuery(account: deviceCredentialsAccount)
        query[kSecValueData as String] = try JSONEncoder().encode(pair)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
        SecItemDelete(baseQuery(account: transferAccount) as CFDictionary)
    }
    #endif

    func saveDeviceCredentials(_ credentials: DeviceCredentials) throws {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        try writeCredentials(credentials)
        #if DEBUG
        SecItemDelete(baseQuery(account: transferAccount) as CFDictionary)
        #endif
    }

    /// Serialize the compare and write with provisioning and forget, across store instances.
    func replaceCredentials(_ expected: DeviceCredentials, with replacement: DeviceCredentials) throws -> Bool {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        guard loadDeviceCredentials() == expected else { return false }
        try writeCredentials(replacement)
        return true
    }

    /// Resolve a queued startup against the current pairing, rather than an account name.
    /// An account may provision a new gadget while the previous startup is still queued.
    /// A rotated token for the same opaque pairing is current; a legacy request must
    /// match the complete old record, ignoring only the diagnostic migration/rotation marker.
    func credentialsForStartup(requested: DeviceCredentials) -> DeviceCredentials? {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        guard var current = loadDeviceCredentials(),
              current.username == requested.username else { return nil }
        if let requestedID = requested.connectivityPairingID {
            guard current.connectivityPairingID == requestedID else { return nil }
        } else {
            var comparable = current
            comparable.connectivityPairingID = nil
            comparable.rotationStartedAt = requested.rotationStartedAt
            guard comparable == requested else { return nil }
        }
        if current.connectivityPairingID == nil {
            var upgraded = current
            upgraded.connectivityPairingID = UUID()
            // Journal migration is optional. A storage error must not block connectivity.
            if (try? writeCredentials(upgraded)) != nil { current = upgraded }
        }
        return current
    }

    private func writeCredentials(_ credentials: DeviceCredentials) throws {
        guard let data = try? JSONEncoder().encode(credentials) else {
            throw CredentialStoreError.encoding
        }
        try save(data, account: deviceCredentialsAccount)
    }

    func loadDeviceCredentials() -> DeviceCredentials? {
        guard let data = load(account: deviceCredentialsAccount) else { return nil }
        return try? JSONDecoder().decode(DeviceCredentials.self, from: data)
    }

    #if os(macOS)
    /// Startup must distinguish a missing item from a pending/denied Keychain ACL.
    /// Call on a worker queue: Security may wait for the system's authorization dialog.
    func readStartupCredentials() throws -> DeviceCredentials? {
        guard let data = try read(account: deviceCredentialsAccount) else { return nil }
        do { return try JSONDecoder().decode(DeviceCredentials.self, from: data) }
        catch { throw CredentialStoreError.encoding }
    }

    func readStartupSDKToken() throws -> String? {
        guard let data = try read(account: sdkTokenAccount) else { return nil }
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw CredentialStoreError.encoding
        }
        return token
    }

    func readStartupIdentityData() throws -> Data? {
        try read(account: deviceIdentityAccount)
    }
    #endif

    func loadOrCreateVoiceOutboxKey() throws -> Data {
        if let key = load(account: voiceOutboxKeyAccount) {
            guard key.count == 32 else { throw CredentialStoreError.encoding }
            return key
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw CredentialStoreError.encoding
        }
        let key = Data(bytes)
        try save(key, account: voiceOutboxKeyAccount)
        return key
    }

    func clearPairing() throws {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        #if DEBUG
        SecItemDelete(baseQuery(account: transferAccount) as CFDictionary)
        #endif
        let status = SecItemDelete(baseQuery(account: deviceCredentialsAccount) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychain(status)
        }
    }

    /// Removes the SDK token and the pairing. Used when the app has been installed again.
    func clearAll() {
        Self.pairingLock.lock()
        defer { Self.pairingLock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func save(_ data: Data, account: String) throws {
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound { throw CredentialStoreError.keychain(updateStatus) }

        var insert = query
        attributes.forEach { insert[$0.key] = $0.value }
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw CredentialStoreError.keychain(addStatus) }
    }

    private func load(account: String) -> Data? {
        try? read(account: account)
    }

    private func read(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
        guard let data = result as? Data else { throw CredentialStoreError.encoding }
        return data
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

#if os(macOS)
/// Read all required startup records before creating any missing local identity or chat.
/// A failed read is not an unpaired installation. Closures allow testing without Keychain.
struct MacCredentialStartup {
    enum StartupError: Error {
        case missingIdentityForExistingPairing
    }

    let credentials: DeviceCredentials?
    let sdkToken: String?
    let identity: DeviceIdentity
    let chatID: String

    static func prepare(
        readCredentials: () throws -> DeviceCredentials?,
        readSDKToken: () throws -> String?,
        readIdentityData: () throws -> Data?,
        readChatID: () throws -> String?,
        resolveIdentity: (Data?, Bool) -> DeviceIdentity?,
        resolveChatID: (String?) -> String
    ) throws -> MacCredentialStartup {
        let credentials = try readCredentials()
        let token = try readSDKToken()
        let identityData = try readIdentityData()
        let existingChatID = try readChatID()
        guard let identity = resolveIdentity(identityData, credentials == nil) else {
            throw StartupError.missingIdentityForExistingPairing
        }
        return MacCredentialStartup(credentials: credentials, sdkToken: token,
                                    identity: identity, chatID: resolveChatID(existingChatID))
    }
}
#endif

#if os(iOS)
enum MuseVoiceOutboxStoreError: Error {
    case unavailable
    case invalidArchive
    case wrongOwner
}

/// Stores voice recordings only as authenticated ciphertext, with the key held in ThisDeviceOnly
/// Keychain storage. A send left in flight by process termination is recovered as uncertain.
final class MuseVoiceOutboxStore {
    private static let maxArchiveBytes = 12 * 1024 * 1024
    private let pairingID: String
    private let lock = NSLock()
    private var archiveURL: URL?
    private var encryptionKey: SymmetricKey?
    private var outbox: MuseVoiceOutbox?
    private var initializationError: Error?

    init(pairingID: String, credentialStore: CredentialStore, fileURL: URL? = nil, keyData: Data? = nil) {
        self.pairingID = pairingID
        do {
            let url: URL
            if let fileURL {
                url = fileURL
            } else {
                guard let supportDirectory = FileManager.default.urls(
                    for: .applicationSupportDirectory, in: .userDomainMask
                ).first else {
                    throw MuseVoiceOutboxStoreError.unavailable
                }
                url = supportDirectory
                    .appendingPathComponent("MuseVoiceOutbox", isDirectory: true)
                    .appendingPathComponent("outbox.bin", isDirectory: false)
            }
            archiveURL = url
            let rawKey: Data
            if let keyData {
                rawKey = keyData
            } else {
                rawKey = try credentialStore.loadOrCreateVoiceOutboxKey()
            }
            guard rawKey.count == 32 else { throw MuseVoiceOutboxStoreError.unavailable }
            let key = SymmetricKey(data: rawKey)
            encryptionKey = key

            if FileManager.default.fileExists(atPath: url.path) {
                let ciphertext = try Data(contentsOf: url, options: .mappedIfSafe)
                guard ciphertext.count <= Self.maxArchiveBytes,
                      let sealedBox = try? AES.GCM.SealedBox(combined: ciphertext),
                      let plaintext = try? AES.GCM.open(sealedBox, using: key),
                      var restored = try? JSONDecoder().decode(MuseVoiceOutbox.self, from: plaintext) else {
                    throw MuseVoiceOutboxStoreError.invalidArchive
                }
                guard restored.pairingID == pairingID else { throw MuseVoiceOutboxStoreError.wrongOwner }
                let recovered = restored.recoverInterruptedSends()
                outbox = restored
                if recovered { try persist(restored) }
            } else {
                outbox = MuseVoiceOutbox(pairingID: pairingID)
            }
        } catch {
            initializationError = error
        }
    }

    var isAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return outbox != nil
    }

    func snapshot() throws -> MuseVoiceOutbox {
        lock.lock()
        defer { lock.unlock() }
        guard let outbox else { throw initializationError ?? MuseVoiceOutboxStoreError.unavailable }
        return outbox
    }

    @discardableResult
    func enqueue(chatID: String, wav: Data, durationSeconds: Int) throws -> UUID {
        try update { try $0.enqueue(chatID: chatID, wav: wav, durationSeconds: durationSeconds) }
    }

    func begin(id: UUID) throws -> MuseVoiceOutbox.Entry {
        try update { try $0.begin(id: id, pairingID: pairingID) }
    }

    func finish(id: UUID, acknowledged: Bool) throws {
        try update { $0.finish(id: id, acknowledged: acknowledged) }
    }

    func remove(id: UUID) throws {
        try update { try $0.remove(id: id) }
    }

    func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        guard let archiveURL, encryptionKey != nil else {
            throw initializationError ?? MuseVoiceOutboxStoreError.unavailable
        }
        if FileManager.default.fileExists(atPath: archiveURL.path) {
            try FileManager.default.removeItem(at: archiveURL)
        }
        outbox = MuseVoiceOutbox(pairingID: pairingID)
        initializationError = nil
    }

    private func update<T>(_ body: (inout MuseVoiceOutbox) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard var updated = outbox else {
            throw initializationError ?? MuseVoiceOutboxStoreError.unavailable
        }
        let result = try body(&updated)
        try persist(updated)
        outbox = updated
        return result
    }

    private func persist(_ outbox: MuseVoiceOutbox) throws {
        guard let archiveURL, let encryptionKey else {
            throw MuseVoiceOutboxStoreError.unavailable
        }
        let plaintext = try JSONEncoder().encode(outbox)
        let sealedBox = try AES.GCM.seal(plaintext, using: encryptionKey)
        guard let ciphertext = sealedBox.combined, ciphertext.count <= Self.maxArchiveBytes else {
            throw MuseVoiceOutboxStoreError.unavailable
        }
        let directory = archiveURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        try ciphertext.write(to: archiveURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUnlessOpen],
            ofItemAtPath: archiveURL.path
        )
    }
}
#endif


/// iOS keeps Keychain items after the app is deleted, while UserDefaults and files go with it.
/// Without this, a reinstalled app would find the old SDK token and pairing, skip the first
/// setup steps and mix the old pairing with a new device identity.
enum FreshInstallReset {
    static let markerKey = "MuseGadgetLegacy.installMarker.v1"
    /// Written by every version since the first build, so its presence means an update.
    static let identityKey = "MuseGadgetLegacy.deviceIdentity.v1"

    /// Returns true when the Keychain was cleared. Must run before the device identity is created.
    @discardableResult
    static func runIfNeeded(defaults: UserDefaults = .standard, clearKeychain: () -> Void) -> Bool {
        guard !defaults.bool(forKey: markerKey) else { return false }
        defaults.set(true, forKey: markerKey)
        // An update from a version without the marker keeps everything it had.
        guard defaults.object(forKey: identityKey) == nil else { return false }
        clearKeychain()
        return true
    }
}
