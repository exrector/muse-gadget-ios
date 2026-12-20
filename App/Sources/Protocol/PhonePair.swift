#if DEBUG || PAL_PAIR_HELPER
import CryptoKit
import Foundation

/// The only shared secret is the user's high-entropy Muse SDK token. The Mac never
/// reads the phone's Keychain. Each 10-minute ticket derives independent keys.
struct PhonePair {
    enum Failure: Error { case invalid, expired, busy, unavailable }
    struct Ticket: Codable {
        let id: UUID
        let identity: DeviceIdentity
        let firmware: String
        let created: Date
    }
    let ticket: Ticket
    let request: Data
    private let key: SymmetricKey
    private let started = ProcessInfo.processInfo.systemUptime

    private static func derive(_ token: String, id: UUID, purpose: String) throws -> SymmetricKey {
        guard token.range(of: #"^mgst_[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$"#,
                          options: .regularExpression) != nil else { throw Failure.invalid }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(token.utf8)),
            salt: Data(id.uuidString.utf8), info: Data("PalAgain/PhonePair/v1/\(purpose)".utf8),
            outputByteCount: 32)
    }

    static func make(_ ticket: Ticket, token: String) throws -> Data {
        let raw = try JSONEncoder().encode(ticket)
        let signing = try derive(token, id: ticket.id, purpose: "request")
        return raw + Data(HMAC<SHA256>.authenticationCode(for: raw, using: signing))
    }

    init(request: Data, token: String, id: UUID, now: Date = Date()) throws {
        guard (33...4096).contains(request.count) else { throw Failure.invalid }
        let raw = request.dropLast(32)
        let signing = try Self.derive(token, id: id, purpose: "request")
        guard HMAC<SHA256>.isValidAuthenticationCode(request.suffix(32), authenticating: raw,
                                                       using: signing) else { throw Failure.invalid }
        ticket = try JSONDecoder().decode(Ticket.self, from: raw)
        guard ticket.id == id else { throw Failure.invalid }
        self.request = request
        key = try Self.derive(token, id: id, purpose: "credentials")
        try checkTime(now)
    }

    func checkTime(_ now: Date) throws {
        #if PAL_PAIR_HELPER
        // The Mac issued a fresh random ID before launch. The phone alone checks
        // its own creation timestamp. Never compare clocks across devices.
        guard ProcessInfo.processInfo.systemUptime - started < 600 else { throw Failure.expired }
        #else
        guard (-30..<600).contains(now.timeIntervalSince(ticket.created)) else { throw Failure.expired }
        #endif
    }

    private func validate(_ pair: DeviceCredentials) throws {
        // Same exact origins as the pinned SDK linux/src/musegadget/server_hosts.py.
        let api = ["", "https://api.muse.ai", "https://hatch-api.meta.ai"]
        guard api.contains(pair.apiURL), api.contains(pair.apiURLV2),
              ["", "hatch.metaaivm.com"].contains(pair.noiseHost),
              !pair.accessToken.isEmpty, !pair.refreshToken.isEmpty, pair.rotationStartedAt == nil
        else { throw Failure.invalid }
    }

    func seal(_ pair: DeviceCredentials) throws -> Data {
        try checkTime(Date())
        try validate(pair)
        return try AES.GCM.seal(JSONEncoder().encode(pair), using: key, authenticating: request).combined!
    }

    func open(_ data: Data, for identity: DeviceIdentity) throws -> DeviceCredentials {
        try checkTime(Date())
        guard identity == ticket.identity, data.count <= 16384 else { throw Failure.invalid }
        let raw = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: request)
        let pair = try JSONDecoder().decode(DeviceCredentials.self, from: raw)
        try validate(pair)
        return pair
    }

    var receipt: Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("saved".utf8) + request, using: key))
    }
}

#if os(iOS) && DEBUG
extension PhonePair {
    // Developer-paired Mac only. No URL scheme, clipboard, LAN listener or Documents import.
    static func handleLaunch(identity: DeviceIdentity, store: CredentialStore,
                             pairing: PairingCoordinator, firmware: String) {
        let args = ProcessInfo.processInfo.arguments
        guard let flag = args.firstIndex(of: "--pal-phone-pair"), args.count == flag + 3,
              let id = UUID(uuidString: args[flag + 2]),
              let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let base = cache.appendingPathComponent("PalPair-" + id.uuidString)
        let request = base.appendingPathExtension("request")
        let response = base.appendingPathExtension("sealed")
        let receipt = base.appendingPathExtension("receipt")
        do {
            guard let token = store.loadSDKToken() else { throw Failure.unavailable }
            switch args[flag + 1] {
            case "prepare":
                let data = try make(Ticket(id: id, identity: identity, firmware: firmware, created: Date()), token: token)
                try store.beginPhonePair(data)
                try data.write(to: request, options: [.atomic, .completeFileProtection])
            case "finish":
                guard let pending = store.pendingPhonePair() else { throw Failure.invalid }
                let session = try PhonePair(request: pending, token: token, id: id)
                let pair = try session.open(Data(contentsOf: response), for: identity)
                try store.acceptPhonePair(pair, pending: pending)
                try? FileManager.default.removeItem(at: response)
                try? FileManager.default.removeItem(at: request)
                pairing.didImportPhonePair(pair)
                try session.receipt.write(to: receipt, options: [.atomic, .completeFileProtection])
            default: return
            }
        } catch {
            // Failure is deliberately visible only as a missing request/receipt to the Mac.
            // Do not log a provision payload or overwrite an existing pairing.
            return
        }
    }
}
#endif
#endif
