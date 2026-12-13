import Foundation
import Security

struct DeviceIdentity: Codable, Equatable {
    let mac: String
    /// Immutable once created. Older installations did not persist this field and keep their
    /// historical homelink- identity when the record is migrated.
    fileprivate let storedNodeID: String?

    init(mac: String, nodeID: String? = nil) {
        self.mac = mac
        storedNodeID = nodeID
    }

    var suffix: String {
        String(mac.replacingOccurrences(of: ":", with: "").suffix(6))
    }

    var nodeID: String { storedNodeID ?? "homelink-\(suffix)" }
    var deviceID: String { "hatch-link:\(mac)" }
    var bluetoothName: String { "MuseGadget\(suffix.uppercased())" }

    /// The name Muse shows. Since iOS 16 an app is told little more than "iPhone" or "iPad", so two
    /// such devices would look the same without something of their own added.
    func displayName(deviceName: String, model: String) -> String {
        guard deviceName == model || deviceName.hasPrefix(model + " (") else { return deviceName }
        return "\(deviceName) \(suffix.suffix(4).uppercased())"
    }
}

final class DeviceIdentityStore {
    private let defaults: UserDefaults
    private let key = "MuseGadgetLegacy.deviceIdentity.v1"
    private let backupFileURL: URL?
    private let loadKeychainData: () -> Data?
    private let saveKeychainData: (Data) throws -> Void

    static func defaultBackupURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("MuseDeviceIdentity", isDirectory: true)
            .appendingPathComponent("identity.json", isDirectory: false)
    }

    init(
        defaults: UserDefaults = .standard,
        backupFileURL: URL? = nil,
        loadKeychainData: (() -> Data?)? = nil,
        saveKeychainData: ((Data) throws -> Void)? = nil
    ) {
        self.defaults = defaults
        self.backupFileURL = backupFileURL
        self.loadKeychainData = loadKeychainData ?? { nil }
        self.saveKeychainData = saveKeychainData ?? { _ in }
    }

    convenience init(
        defaults: UserDefaults = .standard,
        credentialStore: CredentialStore,
        backupFileURL: URL? = DeviceIdentityStore.defaultBackupURL()
    ) {
        self.init(
            defaults: defaults,
            backupFileURL: backupFileURL,
            loadKeychainData: { credentialStore.loadDeviceIdentityData() },
            saveKeychainData: { try credentialStore.saveDeviceIdentityData($0) }
        )
    }

    func loadOrCreate() -> DeviceIdentity {
        if let identity = decodeValid(defaults.data(forKey: key)) {
            let normalized = normalizeLegacyIfNeeded(identity)
            if normalized != identity, let encoded = try? JSONEncoder().encode(normalized) {
                defaults.set(encoded, forKey: key)
            }
            syncBackups(normalized)
            return normalized
        }

        if let identity = decodeValid(loadKeychainData()) {
            let normalized = normalizeLegacyIfNeeded(identity)
            persistAll(normalized)
            return normalized
        }

        if let backupFileURL,
           let fileData = try? Data(contentsOf: backupFileURL),
           let identity = decodeValid(fileData) {
            let normalized = normalizeLegacyIfNeeded(identity)
            persistAll(normalized)
            return normalized
        }

        var bytes = [UInt8](repeating: 0, count: 6)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        bytes[0] = (bytes[0] & 0xFC) | 0x02
        let mac = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
        let suffix = String(mac.replacingOccurrences(of: ":", with: "").suffix(6))
        let identity = DeviceIdentity(mac: mac, nodeID: "gadget-\(suffix)")
        persistAll(identity)
        return identity
    }

    private func decodeValid(_ data: Data?) -> DeviceIdentity? {
        guard let data,
              let identity = try? JSONDecoder().decode(DeviceIdentity.self, from: data),
              Self.isValid(identity: identity) else {
            return nil
        }
        return identity
    }

    private func normalizeLegacyIfNeeded(_ identity: DeviceIdentity) -> DeviceIdentity {
        // Freeze the implicit legacy prefix before any future pairing can change it.
        guard identity.storedNodeID == nil else { return identity }
        return DeviceIdentity(mac: identity.mac, nodeID: identity.nodeID)
    }

    private func persistAll(_ identity: DeviceIdentity) {
        guard let data = try? JSONEncoder().encode(identity) else { return }
        defaults.set(data, forKey: key)
        try? saveKeychainData(data)
        writeBackupFile(data)
    }

    private func syncBackups(_ identity: DeviceIdentity) {
        guard let data = try? JSONEncoder().encode(identity) else { return }
        if decodeValid(loadKeychainData()) != identity {
            try? saveKeychainData(data)
        }
        if let backupFileURL {
            let existing = (try? Data(contentsOf: backupFileURL)).flatMap(decodeValid)
            if existing != identity {
                writeBackupFile(data)
            }
        }
    }

    private func writeBackupFile(_ data: Data) {
        guard let backupFileURL else { return }
        let directory = backupFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: backupFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func isValid(identity: DeviceIdentity) -> Bool {
        guard identity.mac.range(
            of: #"^[0-9a-f]{2}(:[0-9a-f]{2}){5}$"#,
            options: .regularExpression
        ) != nil else { return false }
        let suffix = identity.suffix
        return identity.storedNodeID.map { $0 == "homelink-\(suffix)" || $0 == "gadget-\(suffix)" } ?? true
    }
}

