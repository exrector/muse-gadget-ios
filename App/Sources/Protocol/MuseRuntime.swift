import Foundation
import Network
import os
#if os(iOS)
import UIKit
#endif

enum MuseDocumentPath {
    static let root = "pal-again-documents"
    static let maxBytes = 1_048_576

    /// Read only user-selected regular files, keeping the existing protocol limit
    /// even when a provider supplies an inaccurate file size or the file grows.
    static func readSelectedFile(_ url: URL, maxBytes: Int) throws -> Data {
        guard maxBytes > 0, maxBytes <= 2 * 1024 * 1024,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw MuseRuntimeError.payloadTooLarge
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= maxBytes {
            let remaining = maxBytes + 1 - data.count
            guard let chunk = try handle.read(upToCount: min(remaining, 64 * 1024)), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard !data.isEmpty, data.count <= maxBytes else { throw MuseRuntimeError.payloadTooLarge }
        return data
    }

    static func remotePath(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix(root + "/") { value.removeFirst(root.count + 1) }
        guard !value.isEmpty, value.utf8.count <= 180, !value.hasPrefix("/"), !value.contains("\0") else {
            return nil
        }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }) else {
            return nil
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ ."))
        guard parts.allSatisfy({ String($0).unicodeScalars.allSatisfy(allowed.contains) }) else { return nil }
        return root + "/" + parts.joined(separator: "/")
    }

    static func localName(for remotePath: String) -> String? {
        let name = (remotePath as NSString).lastPathComponent
        return remotePath.hasPrefix(root + "/") && !name.isEmpty ? name : nil
    }
}

protocol MuseCommandDispatching: AnyObject {
    var commandSpecs: [String: Any] { get }
    func dispatchCommand(
        name: String,
        arguments: [String: Any],
        timeoutMS: Int?,
        onWorkerFinished: @escaping () -> Void,
        completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void
    )
}

extension MuseCommandDispatching {
    /// Advertising a command is an execution boundary, not just discovery metadata.
    /// Check both the session's advertised set and the currently enabled registry.
    func dispatchRegisteredCommand(
        name: String,
        advertised: Set<String>,
        arguments: [String: Any],
        timeoutMS: Int?,
        onWorkerFinished: @escaping () -> Void,
        completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void
    ) {
        guard advertised.contains(name), commandSpecs[name] != nil else {
            completion(false, ["error": "unsupported_command"])
            onWorkerFinished()
            return
        }
        dispatchCommand(name: name, arguments: arguments, timeoutMS: timeoutMS,
                        onWorkerFinished: onWorkerFinished, completion: completion)
    }
}

enum MuseAppVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Pairing's firmware field is parsed as a semantic version by the Muse app.
    /// Keep the platform name in the HTTP user agent, not in this wire value.
    static var pairingFirmware: String { current }

    static var userAgent: String { "muse-gadget-ios/\(current)" }

    /// TestFlight installs carry a sandbox receipt. Version numbers cannot hold letters, so this
    /// is how a beta tells itself apart from the App Store release.
    static var isTestFlight: Bool {
        testFlight(
            receiptName: Bundle.main.appStoreReceiptURL?.lastPathComponent,
            debugBuild: isDebugBuild
        )
    }

    static func testFlight(receiptName: String?, debugBuild: Bool) -> Bool {
        !debugBuild && receiptName == "sandboxReceipt"
    }

    private static var isDebugBuild: Bool {
#if DEBUG
        true
#else
        false
#endif
    }

    /// The version as people see it: "1.0.2 beta" for TestFlight, "1.0.1" for the App Store.
    static var display: String { isTestFlight ? "\(current) beta" : current }
}

struct MuseVM {
    let url: String
    let authorizationToken: String
    let name: String
    let identifier: String
    let isDefault: Bool
    /// The raw fetch_vms entry, kept for diagnostics (vm_state and any fields we do not parse).
    let wire: [String: Any]

    init?(wire: [String: Any]) {
        guard let url = (wire["vm_ws_url"] ?? wire["vm_url"]) as? String,
              let token = wire["vm_auth_token"] as? String else { return nil }
        self.url = url
        self.authorizationToken = token
        self.name = wire["vm_name"] as? String ?? ""
        self.identifier = wire["vm_id"] as? String ?? ""
        self.isDefault = wire["default"] as? Bool ?? false
        self.wire = wire
    }
}

enum MuseAPIError: Error {
    case invalidURL
    case invalidResponse
    case unauthorized
    case server(Int)
}

struct MuseRotatedTokens: Equatable {
    let accessToken: String
    let refreshToken: String
}

private final class RefreshRedirectGuard: NSObject, URLSessionTaskDelegate {
    static let shared = RefreshRedirectGuard()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The lookup is read-only. Fence the completion even when the transport keeps a connection
/// alive without delivering a response, and ignore any late callback after cancellation.
private final class MuseLookupCompletion {
    private let lock = NSLock()
    private var finished = false
    private let callback: (Result<[MuseVM], Error>) -> Void

    init(_ callback: @escaping (Result<[MuseVM], Error>) -> Void) { self.callback = callback }

    @discardableResult func finish(_ result: Result<[MuseVM], Error>) -> Bool {
        lock.lock()
        guard !finished else { lock.unlock(); return false }
        finished = true
        lock.unlock()
        callback(result)
        return true
    }
}

final class MuseAPIClient {
    private let session: URLSession
    private let injectedSession: URLSession?
    private let lookupDeadline: TimeInterval

    private static func boundedConfiguration(resourceTimeout: TimeInterval) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = resourceTimeout
        config.timeoutIntervalForResource = resourceTimeout
        config.waitsForConnectivity = false
        return config
    }

    init(session: URLSession? = nil, lookupDeadline: TimeInterval = 15) {
        injectedSession = session
        self.lookupDeadline = lookupDeadline
        self.session = session ?? URLSession(configuration: Self.boundedConfiguration(resourceTimeout: 20))
    }

    func fetchVMs(credentials: DeviceCredentials, completion: @escaping (Result<[MuseVM], Error>) -> Void) {
        let root = credentials.apiURLV2.isEmpty ? "https://api.muse.ai" : credentials.apiURLV2
        guard let url = URL(string: root.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/fetch_vms") else {
            completion(.failure(MuseAPIError.invalidURL)); return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("1.0.0", forHTTPHeaderField: "X-API-Version")
        request.setValue(MuseAppVersion.userAgent, forHTTPHeaderField: "User-Agent")

        // Each retry is a new read-only HTTP session rather than a poisoned pooled
        // connection. The resource timeout alone was not sufficient on a real iPhone.
        let ownedSession = injectedSession == nil ? URLSession(configuration: Self.boundedConfiguration(resourceTimeout: lookupDeadline)) : nil
        let lookupSession = injectedSession ?? ownedSession ?? session
        let gate = MuseLookupCompletion(completion)
        let task = lookupSession.dataTask(with: request) { data, response, error in
            defer { ownedSession?.finishTasksAndInvalidate() }
            if let error { gate.finish(.failure(error)); return }
            guard let http = response as? HTTPURLResponse else {
                gate.finish(.failure(MuseAPIError.invalidResponse)); return
            }
            if http.statusCode == 401 { gate.finish(.failure(MuseAPIError.unauthorized)); return }
            guard (200..<300).contains(http.statusCode), let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = object["vm_list"] as? [[String: Any]] else {
                gate.finish(.failure(MuseAPIError.server(http.statusCode))); return
            }
            gate.finish(.success(list.compactMap(MuseVM.init(wire:))))
        }
        task.resume()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + lookupDeadline) {
            if gate.finish(.failure(URLError(.timedOut))) {
                task.cancel()
                ownedSession?.invalidateAndCancel()
            }
        }
    }

    /// Ask the API to start a suspended VM (`POST /vm/wake`), as PR #715 in `muse-gadget-sdk`.
    /// A refusal (401/403) does not imply the device token was revoked — only `/fetch_vms` decides that.
    func wakeVM(
        vmID: String,
        credentials: DeviceCredentials,
        completion: @escaping (Result<HTTPURLResponse, Error>) -> Void
    ) {
        let cleanID = vmID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !credentials.accessToken.isEmpty else {
            completion(.failure(MuseAPIError.invalidResponse))
            return
        }
        let root = credentials.apiURLV2.isEmpty ? "https://api.muse.ai" : credentials.apiURLV2
        guard let url = URL(string: root.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/vm/wake") else {
            completion(.failure(MuseAPIError.invalidURL))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["vm_id": cleanID])
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1.0.0", forHTTPHeaderField: "X-API-Version")
        request.setValue(MuseAppVersion.userAgent, forHTTPHeaderField: "User-Agent")

        session.dataTask(with: request) { _, response, error in
            if let error { completion(.failure(error)); return }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(MuseAPIError.invalidResponse)); return
            }
            completion(.success(http))
        }.resume()
    }

    /// Rotates the token pair with the refresh token only; the SDK never presents the access token
    /// here because the server can answer 200 with replacements that every endpoint then rejects.
    func refreshTokens(
        credentials: DeviceCredentials,
        deviceID: String,
        sdkToken: String?,
        completion: @escaping (Result<MuseRotatedTokens, Error>) -> Void
    ) {
        let root = credentials.apiURLV2.isEmpty ? "https://api.muse.ai" : credentials.apiURLV2
        guard let url = URL(string: root.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/device_token/refresh") else {
            completion(.failure(MuseAPIError.invalidURL)); return
        }
        var body = ["device_id": deviceID]
        if let sdkToken, !sdkToken.isEmpty { body["sdk_token"] = sdkToken }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.setValue(Self.refreshAuthorization(credentials.refreshToken), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(MuseAppVersion.userAgent, forHTTPHeaderField: "User-Agent")

        let task = session.dataTask(with: request) { data, response, error in
            if let error { completion(.failure(error)); return }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(MuseAPIError.invalidResponse)); return
            }
            if http.statusCode == 401 { completion(.failure(MuseAPIError.unauthorized)); return }
            guard (200..<300).contains(http.statusCode), let data,
                  let tokens = Self.parseRotatedTokens(data) else {
                completion(.failure(MuseAPIError.server(http.statusCode))); return
            }
            completion(.success(tokens))
        }
        task.delegate = RefreshRedirectGuard.shared
        task.resume()
    }

    /// Stored refresh tokens may already carry the `hatch_refresh:` prefix; doubling it is rejected.
    static func refreshAuthorization(_ refreshToken: String) -> String {
        let raw = refreshToken.split(separator: ":", omittingEmptySubsequences: false).last.map(String.init) ?? refreshToken
        return "Bearer hatch_refresh:\(raw)"
    }

    static func parseRotatedTokens(_ data: Data) -> MuseRotatedTokens? {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let payload = object["payload"] as? [String: Any] { object = payload }
        guard let access = object["access_token"] as? String, !access.isEmpty,
              let refresh = object["refresh_token"] as? String, !refresh.isEmpty else { return nil }
        return MuseRotatedTokens(accessToken: access, refreshToken: refresh)
    }
}

enum MuseRuntimeState: Equatable {
    case idle
    case fetchingVM
    case connecting
    case handshaking
    case registering
    case registered
    case failed(String)
}

enum MuseRuntimeFailure: String {
    case noUsableVM = "no_usable_vm"
    case vmLookup = "vm_lookup"
    case deviceTokenRejected = "device_token_rejected"
    case pairingRevoked = "pairing_revoked"
    case invalidHost = "invalid_host"
    case connectTimeout = "connect_timeout"
    case handshakeStart = "handshake_start"
    case handshake
    case controlStream = "control_stream"
    case registrationEncoding = "registration_encoding"
    case connectionEnded = "connection_ended"
    case registrationRejected = "registration_rejected"
    case commandResult = "command_result"
    case webSocketSend = "websocket_send"
    case pingTimeout = "ping_timeout"
    case pingFailed = "ping_failed"
    case webSocketFailed = "websocket_failed"
    case webSocketClosed = "websocket_closed"
}

enum MuseRuntimeError: Error {
    case notConnected
    case requestTimedOut
    case requestFailed(Int)
    case connectionEnded
    case invalidResponse
    case payloadTooLarge
}

/// Camera upload contract follows the official Beken camera documentation and ESP32 PR #1038.
enum MuseCameraUploadError: Error, Equatable { case scopeChanged, busy }

enum MuseCameraUpload {
    static let maxJPEGBytes = 96 * 1024
    static let directory = "workspace/devices/camera/"
    static let timeoutSeconds: TimeInterval = 40

    static func path(gadget: String, date: Date = Date(), uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String {
        // ASCII only: a filename cannot escape its directory or inject multipart headers.
        let sanitized = gadget.utf8.prefix(80).map { byte -> UInt8 in
            switch byte {
            case 65...90, 97...122, 48...57, 45, 46: return byte
            default: return 45
            }
        }
        let name = sanitized.isEmpty ? "gadget" : String(decoding: sanitized, as: UTF8.self)
        let when: String
        if date.timeIntervalSince1970 >= 1_700_000_000 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd-HHmmss'Z'"
            when = formatter.string(from: date)
        } else {
            let milliseconds = uptime.isFinite && uptime >= 0 && uptime < Double(Int64.max) / 1_000
                ? Int64(uptime * 1_000) : 0
            when = "boot\(milliseconds)"
        }
        return directory + name + "-" + when + ".jpg"
    }

    static func multipart(path: String, jpeg: Data, boundary: String) -> Data {
        let filename = (path as NSString).lastPathComponent
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"path\"\r\n\r\n\(path)\r\n")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"overwrite\"\r\n\r\ntrue\r\n")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: image/jpeg\r\n\r\n")
        body.append(jpeg)
        append("\r\n--\(boundary)--\r\n")
        return body
    }

    static func savedPath(status: Int, response: Data, requested: String) -> Result<String, Error> {
        guard (200..<300).contains(status) else { return .failure(MuseRuntimeError.requestFailed(status)) }
        let json = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any]
        let path = json?["path"] as? String
        return .success(path.flatMap { $0.isEmpty ? nil : $0 } ?? requested)
    }

    static func failureReason(_ error: Error) -> String {
        if (error as? MuseCameraUploadError) == .busy { return "another photo is being saved" }
        switch error as? MuseRuntimeError {
        case .notConnected: return "no device session"
        case .requestTimedOut: return "no answer in time"
        case .requestFailed(let status): return "HTTP \(status)"
        case .payloadTooLarge: return "photo exceeds upload limit"
        default: return "the session ended or the VM reset the upload"
        }
    }
}

typealias MuseCameraPhotoUploader = (_ jpeg: Data, _ isCancelled: @escaping () -> Bool,
                                    _ completion: @escaping (Result<String, Error>) -> Void) -> Void

private struct MuseHTTPResult {
    let status: Int
    let headers: [String: String]
    let body: Data
}

struct MuseAgentIdentity: Equatable {
    let name: String

    /// The Gadget API exposes `muse_name`; accept the daemon's `name` for older responses.
    static func parse(_ data: Data) -> MuseAgentIdentity? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let result = root["result"] as? [String: Any] ?? root
        let name = ((result["muse_name"] as? String) ?? (result["name"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : MuseAgentIdentity(name: name)
    }
}

/// The human-readable Muse name, retained locally across link sessions and populated by Gadget API.
enum MuseAgentName {
    private static let key = "agentName"

    static var saved: String? { UserDefaults.standard.string(forKey: key) }

    /// Returns false for a name that is empty, too long for the header, or more than one line.
    @discardableResult
    static func save(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40, !name.contains(where: \.isNewline) else { return false }
        UserDefaults.standard.set(name, forKey: key)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .museAgentNameChanged, object: name)
        }
        return true
    }
}

extension Notification.Name {
    static let museAgentNameChanged = Notification.Name("MuseGadgetLegacy.agentNameChanged")
}

enum MuseVMFileError: Error {
    case status(Int)
    case tooLarge
}

private struct PendingHTTPRequest {
    var status: Int?
    var headers: [String: String] = [:]
    var body = Data()
    let maxResponseBytes: Int
    let timeout: DispatchWorkItem
    let completion: (Result<MuseHTTPResult, Error>) -> Void
}

private struct MuseOutboundMessage {
    let data: Data
    let generation: Int
    let socket: URLSessionWebSocketTask
    let completion: () -> Void
}

private final class MuseNoiseTransport {
    private let send: MuseNoiseCipherState
    private let receive: MuseNoiseCipherState
    private let frameDecoder = MuseNoiseFrameDecoder()

    init(send: MuseNoiseCipherState, receive: MuseNoiseCipherState) {
        self.send = send
        self.receive = receive
    }

    func encrypt(_ serviceRequest: Data, serviceType: Int? = nil) throws -> Data {
        let payload = try serviceType.map {
            try MuseNoiseWire.routeServiceRequest(serviceRequest, to: $0)
        } ?? serviceRequest
        return try send.encrypt(ad: Data(), plaintext: MuseNoiseWire.noiseFrame(payload: payload))
    }

    func decrypt(_ ciphertext: Data) throws -> MuseInboundServiceFrame? {
        let plainFrame = try receive.decrypt(ad: Data(), ciphertext: ciphertext)
        guard let serviceResponse = try frameDecoder.decode(plainFrame) else { return nil }
        return try MuseNoiseWire.decodeServiceFrame(serviceResponse)
    }
}

/// What a duplex stream reports back. Every handler runs on the runtime's private queue, so a
/// consumer that touches its own state or the UI dispatches from there.
struct MuseDuplexHandlers {
    var onStatus: (Int) -> Void = { _ in }
    var onData: (Data) -> Void = { _ in }
    /// Called once: nil when Muse finished the response body, an error when the stream broke.
    var onClose: (Error?) -> Void = { _ in }
}

/// A request whose body stays open while its response streams back, the way the SDK runs
/// dictation and live voice calls over the gadget's Noise connection.
final class MuseDuplexStream {
    fileprivate let streamID: Int64
    fileprivate let generation: Int
    fileprivate weak var runtime: MuseRuntime?

    fileprivate init(streamID: Int64, generation: Int, runtime: MuseRuntime) {
        self.streamID = streamID
        self.generation = generation
        self.runtime = runtime
    }

    /// Sends the next part of the request body; `end` half-closes it. Safe from any thread.
    func send(_ data: Data, end: Bool = false) {
        runtime?.sendDuplexBody(self, data: data, end: end)
    }

    /// Resets the stream without waiting for Muse to finish it.
    func cancel() {
        runtime?.cancelDuplex(self)
    }
}

/// Bounded, pairing-scoped connectivity history. Only fixed technical event codes
/// are accepted; no URLs, addresses, chat data, credentials or device identifiers.
/// Writes run off the runtime and UI queues. The owner UUID is generated locally
/// and kept with the exact Keychain pairing, never included in health replies.
final class MuseConnectivityLog {
    static let capacity = 128
    private static let maxArchiveBytes = 64 * 1024
    private static let disk = DispatchQueue(label: "MuseGadgetLegacy.connectivity-history")
    private struct Event: Codable {
        let at: Date
        let code: String
    }
    private struct Archive: Codable {
        var owner: UUID
        var events: [Event] = []
        var overwritten = 0
        var rejected = 0
    }
    private final class StorageStatus {
        private let lock = NSLock()
        private var value = "memory_only"
        func set(_ value: String) { lock.lock(); self.value = value; lock.unlock() }
        func get() -> String { lock.lock(); defer { lock.unlock() }; return value }
    }
    var onEvent: ((String) -> Void)?
    private let lock = NSLock()
    private let archiveURL: URL?
    private var archive: Archive?
    private var storage: StorageStatus?
    private var shouldPersist = false

    static func defaultArchiveURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MuseConnectivity", isDirectory: true)
            .appendingPathComponent("history-v1.json")
    }

    init(archiveURL: URL? = MuseConnectivityLog.defaultArchiveURL()) {
        self.archiveURL = archiveURL
    }

    /// Called in the runtime's serialized owner transition, before new events.
    /// An unreadable archive is never exposed and a different scope replaces it.
    func activate(owner: UUID, persistenceEnabled: Bool = true) {
        lock.lock(); defer { lock.unlock() }
        if archive?.owner == owner, shouldPersist == persistenceEnabled { return }
        let status = StorageStatus()
        self.storage = status
        shouldPersist = persistenceEnabled
        var next = Archive(owner: owner)
        if persistenceEnabled, let url = archiveURL {
            next = Self.disk.sync {
                if let restored = Self.read(url), restored.owner == owner {
                    status.set("persisted")
                    return restored
                }
                let fresh = Archive(owner: owner)
                status.set(Self.write(fresh, to: url) ? "persisted" : "write_failed")
                return fresh
            }
        }
        archive = next
    }

    /// Detach always hides the previous owner's in-memory health history.
    /// Only explicit forget/reset purges the saved archive. A shutdown preserves it.
    func deactivate(purge: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        let oldOwner = archive?.owner
        archive = nil
        storage = nil
        shouldPersist = false
        if purge, let url = archiveURL, let oldOwner {
            Self.disk.sync {
                // Do not erase a newer pairing's file if another runtime activated meanwhile.
                if Self.read(url)?.owner == oldOwner { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// Recognize the exact event vocabulary emitted by this runtime.
    /// Fail closed on any unforeseen free-form text rather than persisting it.
    private static func cleanCode(_ code: String) -> String? {
        let fixed: Set<String> = [
            "net_none", "net_wifi", "net_cellular", "net_wired", "net_other",
            "internet_unreachable", "internet_ok", "widget_state_saved", "widget_state_failed",
            "vm_fetch", "vm_lookup_start", "token_refresh", "vm_ok", "ws_upgrade_fast_retry",
            "connect_timeout", "noise_ok", "chat_subscribe", "chat_dropped", "chat_closed",
            "registered", "ping_timeout", "ws_error", "vm_wake"
        ]
        if fixed.contains(code) { return code }
        for prefix in ["widget_state_http_", "chat_http_", "ws_http_"] where code.hasPrefix(prefix) {
            let n = code.dropFirst(prefix.count)
            if n.count == 3, n.allSatisfy({ $0.isASCII && $0.isNumber }),
               let status = Int(n), (100...599).contains(status) { return code }
        }
        if code.hasPrefix("vm_lookup_"), code.hasSuffix("ms") {
            let n = code.dropFirst("vm_lookup_".count).dropLast(2)
            if !n.isEmpty, n.count <= 9, n.allSatisfy({ $0.isASCII && $0.isNumber }) { return code }
        }
        if code.hasPrefix("fail: ") {
            let parts = code.dropFirst(6).components(separatedBy: " after=")
            if (1...2).contains(parts.count), MuseRuntimeFailure(rawValue: parts[0]) != nil {
                if parts.count == 1 { return code }
                let n = parts[1].dropLast()
                if parts[1].hasSuffix("s"), !n.isEmpty, n.count <= 10,
                   n.allSatisfy({ $0.isASCII && $0.isNumber }) { return code }
            }
        }
        return nil
    }

    func ownerSnapshot() -> UUID? {
        lock.lock(); defer { lock.unlock() }; return archive?.owner
    }

    func note(_ code: String, now: Date = Date(), expectedOwner: UUID? = nil) {
        let clean = Self.cleanCode(code)
        lock.lock()
        if let expectedOwner, archive?.owner != expectedOwner { lock.unlock(); return }
        if var current = archive {
            if let clean {
                current.events.append(Event(at: now, code: clean))
                if current.events.count > Self.capacity {
                    let count = current.events.count - Self.capacity
                    current.events.removeFirst(count)
                    current.overwritten += count
                }
            } else {
                current.rejected += 1
            }
            archive = current
            if shouldPersist, let url = archiveURL, let storage {
                let snapshot = current
                Self.disk.async {
                    // A late snapshot must not overwrite a freshly activated owner.
                    guard Self.read(url)?.owner == snapshot.owner else {
                        storage.set("write_unavailable"); return
                    }
                    storage.set(Self.write(snapshot, to: url) ? "persisted" : "write_failed")
                }
            }
        }
        let event = onEvent
        lock.unlock()
        if let clean { event?(clean) }
    }

    /// Bounded health view; the owner ID and the backing path are never exported.
    func recent(_ count: Int = 40) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        let formatter = ISO8601DateFormatter()
        return (archive?.events ?? []).suffix(max(0, count)).map { ["at": formatter.string(from: $0.at), "event": $0.code] }
    }

    func summary(_ count: Int = 40) -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        let retained = archive?.events.count ?? 0
        let omitted = max(0, retained - max(0, count))
        return ["capacity": Self.capacity, "retained": retained, "overwritten": archive?.overwritten ?? 0,
                "discarded_unknown_codes": archive?.rejected ?? 0, "omitted_in_reply": omitted,
                "truncated": omitted > 0 || (archive?.overwritten ?? 0) > 0,
                "storage": storage?.get() ?? "inactive"]
    }

    private static func read(_ url: URL) -> Archive? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber,
              size.intValue <= maxArchiveBytes,
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Archive.self, from: data),
              value.events.count <= capacity, value.overwritten >= 0, value.rejected >= 0,
              value.events.allSatisfy({ cleanCode($0.code) != nil }) else { return nil }
        return value
    }

    private static func write(_ archive: Archive, to url: URL) -> Bool {
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var excluded = dir
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
            let data = try JSONEncoder().encode(archive)
            guard data.count <= maxArchiveBytes else { return false }
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: url, options: [.atomic])
            #endif
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }

    /// A deterministic barrier only for test or orderly shutdown use.
    func flush() { Self.disk.sync {} }
}

struct MuseInvocation: Equatable {
    let id: String
    let sessionEpoch: Int
    let ownerGeneration: Int
    let timeoutMS: Int?
}

enum MuseInvocationAdmission: Equatable {
    case accepted(MuseInvocation)
    case duplicate
    case busy
}

/// Tracks command ownership independently of the socket. A disconnected command cannot be
/// stopped safely once a native iOS API is running, so its slot remains occupied until its real
/// callback arrives, while its result is cancelled with the Link session that admitted it.
final class MuseInvocationBook {
    private let maxConcurrent: Int
    private static let maxCompletedHistory = 256
    private(set) var sessionEpoch = 0
    private var active: [MuseInvocationKey: MuseInvocation] = [:]
    private var delivered: Set<MuseInvocationKey> = []
    private var completedOrder: [String] = []
    private var completedSet: Set<String> = []

    private struct MuseInvocationKey: Hashable {
        let id: String
        let sessionEpoch: Int
    }

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    var activeCount: Int { active.count }

    static func timeoutMS(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite, doubleValue.rounded(.towardZero) == doubleValue else { return nil }
        let value = number.int64Value
        guard value > 0, value <= 600_000 else { return nil }
        return Int(value)
    }

    func begin(id: String, ownerGeneration: Int, timeoutMS: Int?) -> MuseInvocationAdmission {
        let key = MuseInvocationKey(id: id, sessionEpoch: sessionEpoch)
        guard active[key] == nil, !completedSet.contains(id) else { return .duplicate }
        guard active.count < maxConcurrent else { return .busy }
        let invocation = MuseInvocation(
            id: id,
            sessionEpoch: sessionEpoch,
            ownerGeneration: ownerGeneration,
            timeoutMS: timeoutMS
        )
        active[key] = invocation
        return .accepted(invocation)
    }

    func advanceSession() {
        sessionEpoch &+= 1
        completedSet.removeAll()
        completedOrder.removeAll()
    }

    /// Delivers the invocation's result at most once, without freeing the worker slot until
    /// `finishWorker` runs. Returns true if the admitting owner and Link session are still live.
    func deliverResult(_ invocation: MuseInvocation, currentOwnerGeneration: Int) -> Bool {
        let key = MuseInvocationKey(id: invocation.id, sessionEpoch: invocation.sessionEpoch)
        guard active[key] == invocation, delivered.insert(key).inserted else { return false }
        return invocation.ownerGeneration == currentOwnerGeneration
            && invocation.sessionEpoch == sessionEpoch
    }

    /// Releases the worker slot once the underlying native operation has actually finished.
    func finishWorker(_ invocation: MuseInvocation) {
        let key = MuseInvocationKey(id: invocation.id, sessionEpoch: invocation.sessionEpoch)
        guard active.removeValue(forKey: key) == invocation else { return }
        delivered.remove(key)
        if invocation.sessionEpoch == sessionEpoch, completedSet.insert(invocation.id).inserted {
            completedOrder.append(invocation.id)
            if completedOrder.count > Self.maxCompletedHistory {
                let evicted = completedOrder.removeFirst()
                completedSet.remove(evicted)
            }
        }
    }

    /// Convenience helper for single-step callers/tests that deliver result and release worker together.
    func complete(_ invocation: MuseInvocation, currentOwnerGeneration: Int) -> Bool {
        let canDeliver = deliverResult(invocation, currentOwnerGeneration: currentOwnerGeneration)
        finishWorker(invocation)
        return canDeliver
    }
}

/// A record decoded from `/chat/subscribe` may already be queued for the main thread when the
/// owner switches chats. Advancing this fence makes that queued record harmless without relying
/// on every server event carrying a usable `session_id`.
final class MuseChatDeliveryFence {
    private let lock = NSLock()
    private var generation = 0

    func advance() {
        lock.lock()
        generation &+= 1
        lock.unlock()
    }

    func capture() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func isCurrent(_ candidate: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == candidate
    }
}

/// Owned by a pairing, independent of WebSocket reconnects.
final class MuseVMWakeSchedule {
    private struct Hold {
        var until: TimeInterval = 0
        var backoff: TimeInterval = 0
        var reported: Set<Int> = []
    }
    private var holds: [String: Hold] = [:]
    private var next: TimeInterval = 0
    private var inFlight = false

    func begin(_ id: String, status: Int?, now: TimeInterval, jitter: Double = .random(in: 0...0.25)) -> Bool {
        guard !id.isEmpty, !inFlight, let status, [502, 503, 504].contains(status),
              now >= next, now >= (holds[id]?.until ?? 0) else { return false }
        inFlight = true
        next = now + 30 * (1 + jitter)
        return true
    }

    /// Returns whether the response should be logged.
    @discardableResult
    func finish(_ id: String, response: HTTPURLResponse?, now: TimeInterval,
                jitter: Double = .random(in: 0...0.25)) -> Bool {
        inFlight = false
        guard let response else { return true }
        let status = response.statusCode
        var hold = holds[id] ?? Hold()
        let retry = Self.retryAfter(response)
        var report = true
        if status == 429 || (status == 503 && retry != nil) {
            if retry == nil { hold.backoff = min(3600, max(30, hold.backoff) * 2) }
            hold.until = now + min(3600, max(30, retry ?? hold.backoff)) * (1 + jitter)
        } else if [401, 403, 404].contains(status) {
            hold.backoff = 0
            hold.until = now + 600 * (1 + jitter)
            report = hold.reported.insert(status == 404 ? 404 : 403).inserted
        } else if (200..<300).contains(status) {
            hold = Hold()
        }
        holds[id] = hold
        return report
    }

    static func retryAfter(_ response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.utf8.allSatisfy({ (48...57).contains($0) }) { return Double(value) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let date = formatter.date(from: value) else { return nil }
        let server = response.value(forHTTPHeaderField: "Date").flatMap { formatter.date(from: $0) }
        return max(0, date.timeIntervalSince(server ?? now))
    }
}

final class MuseRuntime: NSObject, MuseGadgetTransport {
    let connectivity = MuseConnectivityLog()
    private let pathMonitor = NWPathMonitor()
    private var lastPath: String?
    private var pingTimeout: DispatchWorkItem?
    private var connectTimeout: DispatchWorkItem?
    private var upgradeWatchdog: DispatchWorkItem?
    static let connectTimeoutSeconds: TimeInterval = 30
    // Healthy TLS/WebSocket upgrades on physical iPhone have taken ~1–2 s.
    // One early fresh attempt avoids a 20–30 s stall, then the normal full timeout
    // and backoff remain for slower or congested networks.
    static let firstUpgradeDeadlineSeconds: TimeInterval = 6
    static func mayFastRetryUpgrade(sameSocket: Bool, sameGeneration: Bool, sameCredentials: Bool,
                                    state: MuseRuntimeState) -> Bool {
        sameSocket && sameGeneration && sameCredentials && state == .connecting
    }
    var onStateChange: ((MuseRuntimeState) -> Void)?
    var onDiagnosticFailure: ((MuseRuntimeFailure, Bool) -> Void)?
    var onLog: ((String) -> Void)?
    var onUnpaired: (() -> Void)?
    var onChatRecord: (([String: Any]) -> Void)?
    var onNeedsApprovalChanged: ((Bool) -> Void)?
    var onAgentIdentity: ((MuseAgentIdentity) -> Void)?
    var onCommandFinished: ((String, Bool) -> Void)?
    var onCommandOutcome: ((String, Bool, String?) -> Void)?
    var onCameraDelivery: ((String) -> Void)?
    var onVMSelected: ((String, String) -> Void)?
    var onRegistered: (() -> Void)?

    private let identity: DeviceIdentity
    private let commands: MuseCommandDispatching
    private let api: MuseAPIClient
    private let credentialStore: CredentialStore
    private let logger = Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "runtime")
    private let queue = DispatchQueue(label: "MuseGadgetLegacy.runtime")
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var cameraUploadID: UUID?
    private var session: URLSession?
    private var webSocket: URLSessionWebSocketTask?
    private var credentials: DeviceCredentials?
    private var handshake: MuseNoiseXXInitiator?
    private var transport: MuseNoiseTransport?
    private var controlDecoder = MuseControlMessageDecoder()
    private var registerID = ""
    private var nativeFileRouteUnsupported = false
    private var advertisedCommands: Set<String> = []
    private var reconnect: DispatchWorkItem?
    private var ping: DispatchWorkItem?
    private var generation = 0
    private let invokes = MuseInvocationBook(maxConcurrent: 4)
    private var nextStreamID: Int64 = 2
    private var pendingRequests: [Int64: PendingHTTPRequest] = [:]
    private var duplexStreams: [Int64: MuseDuplexHandlers] = [:]
    private var chatSubscriptionID: Int64?
    private var chatSessionID: String?
    private var chatDecoder = MuseNDJSONDecoder()
    private let chatDeliveryFence = MuseChatDeliveryFence()
    private var outboundMessages: [MuseOutboundMessage] = []
    private var isSendingMessage = false
    private var reconnectFailures = 0
    private var registeredAt: Date?
    private var rotationInFlight = false
    private var lastRefreshAttempt: Date?
    private var tokenRejected = false
    #if DEBUG
    private var didRunV2RouteProbe = false
    private var didRunV2VoiceTTSProbe = false
    private var didRunV2HistoryTTSProbe = false
    private var v2VoiceProbeUserIDs: Set<String> = []
    private var v2VoiceProbePendingRecords: [[String: Any]] = []
    private var v2VoiceProbeRequestedTTS = false
    #endif

    private static let tokenRefreshAge: TimeInterval = 3 * 3600
    private static let tokenRetryInterval: TimeInterval = 300
    private static let authBackoffFloor: TimeInterval = 15
    private static let healthySession: TimeInterval = 30
    private static let maxInlineRequestBytes = 64 * 1024
    private static let maxControlMessageBytes = 256 * 1024
    #if os(macOS)
    private static let maxMediaBytes = 10 * 1024 * 1024
    #else
    private static let maxMediaBytes = 2 * 1024 * 1024
    #endif

    static let liveVoiceCallsKey = "liveVoiceCalls"

    /// Version 2.0: live voice or video calls with Muse. Read on every connection.
    static var liveVoiceCallsEnabled: Bool {
        UserDefaults.standard.bool(forKey: liveVoiceCallsKey)
            || MuseVoiceCall.usesMedia
            || ProcessInfo.processInfo.environment["PAL_NOISE_APP_ID"] == "hatch-web"
    }

    /// Reconnects with the saved credentials, for a setting that changes the connection itself.
    func restartConnection() {
        queue.async {
            guard let credentials = self.credentials else { return }
            self.generation += 1
            self.reconnectFailures = 0
            self.resetConnection()
            self.recycleSession()
            self.credentials = credentials
            self.fetchVM(generation: self.generation)
        }
    }

    /// Encrypted messages waiting for the socket, for the call diagnostics: a growing number means
    /// the device sends slower than it produces audio.
    var outboundBacklog: Int { queue.sync { outboundMessages.count } }

    /// The node ID Muse knows this gadget by, which voice calls carry as `device_id`.
    var deviceNodeID: String { identity.nodeID }

    private var currentVMID: String?
    private var wakeSchedule = MuseVMWakeSchedule()

    private(set) var state: MuseRuntimeState = .idle {
        didSet { DispatchQueue.main.async { self.onStateChange?(self.state) } }
    }

    init(
        identity: DeviceIdentity,
        commands: MuseCommandDispatching,
        credentialStore: CredentialStore,
        api: MuseAPIClient = MuseAPIClient()
    ) {
        self.identity = identity
        self.commands = commands
        self.credentialStore = credentialStore
        self.api = api
        super.init()
        queue.setSpecific(key: queueKey, value: 1)
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let kind: String
            if path.status != .satisfied { kind = "net_none" }
            else if path.usesInterfaceType(.wifi) { kind = "net_wifi" }
            else if path.usesInterfaceType(.cellular) { kind = "net_cellular" }
            else if path.usesInterfaceType(.wiredEthernet) { kind = "net_wired" }
            else { kind = "net_other" }
            guard kind != self.lastPath else { return }
            let previous = self.lastPath
            self.lastPath = kind
            self.connectivity.note(kind)
            guard previous != nil, kind != "net_none", self.credentials != nil else { return }
            switch self.state {
            case .failed:
                guard self.reconnect != nil, !self.tokenRejected else { return }
                self.reconnect?.cancel()
                self.reconnect = nil
                self.reconnectFailures = 0
                self.fetchVM(generation: self.generation)
            case .registered:
                self.ping?.cancel()
                self.sendPing()
            default:
                break
            }
        }
        pathMonitor.start(queue: queue)
    }

    /// After a silent drop, tells a dead internet connection from Muse being unreachable: a
    /// connect-only TCP probe to 1.1.1.1, then 8.8.8.8, on port 443, as the ESP32 firmware does.
    private func checkInternet(hosts: [String] = ["1.1.1.1", "8.8.8.8"]) {
        guard let host = hosts.first else { connectivity.note("internet_unreachable"); return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: 443, using: .tcp)
        let ownerGeneration = generation
        var finished = false
        let finish: (Bool) -> Void = { [weak self] reachable in
            guard let self, !finished else { return }
            finished = true
            connection.cancel()
            guard self.generation == ownerGeneration, self.credentials != nil else { return }
            if reachable { self.connectivity.note("internet_ok") }
            else { self.checkInternet(hosts: Array(hosts.dropFirst())) }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .cancelled: finish(false)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { finish(false) }
    }

    func start(credentials: DeviceCredentials) {
        queue.async {
            guard let saved = self.credentialStore.credentialsForStartup(requested: credentials) else {
                self.log("Pairing changed or unavailable at startup")
                return
            }
            let persistedOwner = saved.connectivityPairingID
            self.connectivity.activate(owner: persistedOwner ?? UUID(), persistenceEnabled: persistedOwner != nil)
            if let path = self.lastPath { self.connectivity.note(path) }
            if self.credentials != saved {
                self.wakeSchedule = MuseVMWakeSchedule()
                self.lastRefreshAttempt = nil
            }
            self.credentials = saved
            self.generation += 1
            self.reconnectFailures = 0
            self.tokenRejected = false
            self.resetConnection()
            self.fetchVM(generation: self.generation)
        }
    }

    /// Called when the app returns to the foreground: a suspended socket may be dead by now.
    func resumeIfNeeded() {
        queue.async {
            guard self.credentials != nil else { return }
            switch self.state {
            case .failed:
                guard self.reconnect != nil else { return }
                self.reconnect?.cancel()
                self.reconnect = nil
                self.reconnectFailures = 0
                self.fetchVM(generation: self.generation)
            case .registered:
                self.ping?.cancel()
                self.sendPing()
            default:
                break
            }
        }
    }

    func stop() { stop(clearConnectivity: false) }

    func stopForPairingRemoval() { stop(clearConnectivity: true) }

    private func stop(clearConnectivity: Bool) {
        queue.async {
            self.connectivity.deactivate(purge: clearConnectivity)
            self.credentials = nil
            self.wakeSchedule = MuseVMWakeSchedule()
            self.generation += 1
            self.resetConnection()
            self.recycleSession()
            self.state = .idle
        }
    }

    func sendChat(
        _ message: String,
        sessionID: String? = nil,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            completion(.failure(MuseRuntimeError.invalidResponse))
            return
        }
        postChat(["message": clean, "output_modality": "text"], sessionID: sessionID, completion: completion)
    }

    func sendReplyOption(
        _ selection: MuseReplySelection,
        sessionID: String,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        guard !sessionID.isEmpty, !selection.label.isEmpty else {
            completion(.failure(MuseRuntimeError.invalidResponse)); return
        }
        let connectivityOwner = connectivity.ownerSnapshot()
        postChat([
            "message": selection.label,
            "output_modality": "text",
            "metadata": ["message_origin": selection.messageOrigin]
        ], sessionID: sessionID) { [weak self] result in
            if case .success = result, let mutation = selection.stateMutation {
                self?.requestJSON(method: "POST", path: "/widgets/state", fields: mutation) { [weak self] stateResult in
                    guard let self, let connectivityOwner else { return }
                    switch stateResult {
                    case .success(let response) where (200..<300).contains(response.status):
                        self.connectivity.note("widget_state_saved", expectedOwner: connectivityOwner)
                    case .success(let response):
                        self.connectivity.note("widget_state_http_\(response.status)", expectedOwner: connectivityOwner)
                    case .failure:
                        self.connectivity.note("widget_state_failed", expectedOwner: connectivityOwner)
                    }
                }
            }
            completion(result)
        }
    }

    func sendImage(
        jpeg: Data,
        message: String = "",
        sessionID: String? = nil,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        postMedia(
            item: [
                "type": "image",
                "mime_type": "image/jpeg",
                "filename": "photo.jpg",
                "data_base64": jpeg.base64EncodedString()
            ],
            byteCount: jpeg.count,
            message: message,
            sessionID: sessionID,
            completion: completion
        )
    }

    /// `shortReply` adds the SDK's spoken-turn hint, `device: "mcu-wearable"`, which asks Muse
    /// for short plain sentences without Markdown. Replies still come back as text.
    func sendVoiceNote(
        wav: Data,
        message: String = "",
        sessionID: String? = nil,
        shortReply: Bool = false,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        postMedia(
            item: [
                "type": "file",
                "mime_type": "audio/wav",
                "filename": "voice_note.wav",
                "data_base64": wav.base64EncodedString()
            ],
            byteCount: wav.count,
            message: message,
            sessionID: sessionID,
            extraFields: shortReply ? Self.spokenTurnHint : [:],
            completion: completion
        )
    }

    /// The SDK's hint for dictated turns and voice notes.
    static let spokenTurnHint: [String: Any] = ["device": "mcu-wearable"]

    func sendDocument(
        data: Data,
        filename: String,
        mimeType: String,
        sessionID: String? = nil,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        sendMediaAttachment(
            data: data,
            filename: filename,
            mimeType: mimeType,
            message: "",
            sessionID: sessionID,
            completion: completion
        )
    }

    /// Официальный список MIME-типов изображений из `link_client.py` (`IMAGE_MIME_TYPES`).
    static let officialImageMIMETypes: Set<String> = [
        "image/jpeg", "image/png", "image/gif", "image/webp"
    ]

    /// Единый канал отправки любого файла в Muse по официальному протоколу SDK (`POST /chat/stream`, `items`)
    /// без какой-либо конвертации.
    func sendMediaAttachment(
        data: Data,
        filename: String,
        mimeType: String,
        message: String = "",
        sessionID: String? = nil,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        let normalizedMime = mimeType.lowercased()
        let itemType = Self.officialImageMIMETypes.contains(normalizedMime) ? "image" : "file"
        postMedia(
            item: [
                "type": itemType,
                "mime_type": normalizedMime,
                "filename": filename,
                "data_base64": data.base64EncodedString()
            ],
            byteCount: data.count,
            message: message,
            sessionID: sessionID,
            completion: completion
        )
    }

    private func postMedia(
        item: [String: Any],
        byteCount: Int,
        message: String,
        sessionID: String?,
        extraFields: [String: Any] = [:],
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        guard byteCount > 0, byteCount <= Self.maxMediaBytes else {
            completion(.failure(MuseRuntimeError.payloadTooLarge))
            return
        }
        // Muse reads only the items of a request that has any, so text goes first as its own item.
        let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: [[String: Any]] = clean.isEmpty ? [] : [["type": "text", "text": clean]]
        postChat(
            ["message": clean, "output_modality": "text", "items": text + [item]]
                .merging(extraFields) { current, _ in current },
            sessionID: sessionID,
            completion: completion
        )
    }

    /// The chat the app has open, for messages the app sends on its own, such as the avatar request.
    private(set) var openChatSessionID: String?

    func setChatSession(_ sessionID: String?) {
        let clean = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines)
        openChatSessionID = clean?.isEmpty == false ? clean : nil
        chatDeliveryFence.advance()
        queue.async {
            guard self.chatSessionID != clean else { return }
            self.chatSessionID = clean
            if let streamID = self.chatSubscriptionID {
                self.resetStream(streamID, reason: "chat changed")
                self.chatSubscriptionID = nil
                self.chatDecoder = MuseNDJSONDecoder()
            }
            self.openChatSubscription()
        }
    }

    func readVMDocument(path: String, expectedScope: MuseWakePhraseRegistrationScope? = nil,
                        completion: @escaping (Result<Data, Error>) -> Void) {
        guard let remotePath = MuseDocumentPath.remotePath(path) else {
            completion(.failure(MuseRuntimeError.invalidResponse)); return
        }
        queue.async {
            let deliver: (Result<Data, Error>) -> Void = { result in DispatchQueue.main.async { completion(result) } }
            guard self.state == .registered,
                  expectedScope == nil || self.wakePhraseRegistration() == expectedScope else {
                deliver(.failure(MuseRuntimeError.notConnected)); return
            }
            if !self.nativeFileRouteUnsupported, let route = MuseNativeGadgetAPI.filePath(remotePath) {
                self.readVMRange(path: route, received: Data(), maxBytes: MuseDocumentPath.maxBytes,
                    serviceType: MuseGadgetRoute.serviceType, generation: self.generation,
                    fallbackDocumentPath: remotePath, completion: deliver)
            } else {
                self.readVMDocumentChunk(path: remotePath, offset: 0, accumulated: Data(), completion: deliver)
            }
        }
    }

    /// `/fs/read` and `/fs/write` are enabled per server (the SDK's Linux README). Reading a file that
    /// does not exist answers 404 where the route is allowed and 403 where it is not. Nil: unknown.
    func probeFileAccess(completion: @escaping (Bool?) -> Void) {
        guard let path = MuseDocumentPath.remotePath("pal-again-access-check.txt"),
              let body = try? JSONSerialization.data(withJSONObject: ["path": path, "offset": 0, "len": 1]) else {
            completion(nil); return
        }
        queue.async { [weak self] in
            guard let self else { return }
            self.performRequest(method: "POST", path: "/fs/read", body: body,
                                headers: [MuseHTTPHeader(name: "Content-Type", value: "application/json")]) { [weak self] result in
                let allowed: Bool?
                switch result {
                case .success(let response): allowed = response.status != 403
                case .failure: allowed = nil
                }
                self?.log("File route check: \(allowed.map { $0 ? "allowed" : "refused" } ?? "unknown")")
                DispatchQueue.main.async { completion(allowed) }
            }
        }
    }

    /// Exact local registration for a short, already-authorized wake-call audio buffer.
    /// Never sent as data. Only the real current call can drain the buffer.
    /// Fences a locally confirmed wake intent to the same pairing/connection attempt.
    /// This is not authority to send audio; wakePhraseRegistration() must still succeed.
    func startupWakeGeneration() -> Int? {
        let snapshot: () -> Int? = {
            guard self.credentials != nil else { return nil }
            switch self.state {
            case .fetchingVM, .connecting, .handshaking, .registering, .registered: return self.generation
            case .idle, .failed: return nil
            }
        }
        return DispatchQueue.getSpecific(key: queueKey) != nil ? snapshot() : queue.sync(execute: snapshot)
    }

    func wakePhraseRegistration() -> MuseWakePhraseRegistrationScope? {
        let snapshot: () -> MuseWakePhraseRegistrationScope? = {
            guard self.state == .registered, let vm = self.currentVMID, !vm.isEmpty,
                  !self.registerID.isEmpty else { return nil }
            return .init(node: self.identity.nodeID, vm: vm, registration: self.registerID, generation: self.generation)
        }
        return DispatchQueue.getSpecific(key: queueKey) != nil ? snapshot() : queue.sync(execute: snapshot)
    }

    #if DEBUG && os(iOS)
    /// Internal snapshot only; never include the pairing/thread IDs in the canary payload.
    func debugPrecallRegistration() -> MusePrecallRegistrationScope? {
        let snapshot: () -> MusePrecallRegistrationScope? = {
            guard self.state == .registered, let vm = self.currentVMID, !vm.isEmpty,
                  !self.registerID.isEmpty else { return nil }
            return .init(node: self.identity.nodeID, vm: vm, registration: self.registerID, generation: self.generation)
        }
        return DispatchQueue.getSpecific(key: queueKey) != nil ? snapshot() : queue.sync(execute: snapshot)
    }
    #endif

    /// Captures the exact live registration at command admission, before camera access.
    /// A delayed camera callback cannot upload to a replacement pairing or reconnect.
    func scopedCameraPhotoUploader() -> MuseCameraPhotoUploader {
        let scope: (Int, String)? = {
            let snapshot: () -> (Int, String)? = {
                guard self.state == .registered, !self.registerID.isEmpty else { return nil }
                return (self.generation, self.registerID)
            }
            return DispatchQueue.getSpecific(key: queueKey) != nil ? snapshot() : queue.sync(execute: snapshot)
        }()
        return { [weak self] jpeg, isCancelled, completion in
            guard let self, let scope else { completion(.failure(MuseRuntimeError.notConnected)); return }
            self.queue.async {
                guard !isCancelled(), self.state == .registered,
                      self.generation == scope.0, self.registerID == scope.1 else {
                    completion(.failure(MuseCameraUploadError.scopeChanged)); return
                }
                guard !jpeg.isEmpty, jpeg.count <= MuseCameraUpload.maxJPEGBytes else {
                    completion(.failure(MuseRuntimeError.payloadTooLarge)); return
                }
                guard self.cameraUploadID == nil else {
                    completion(.failure(MuseCameraUploadError.busy)); return
                }
                let id = UUID()
                self.cameraUploadID = id
                // Use the synthetic pairing name (not the user's iPhone name) as upstream does.
                let path = MuseCameraUpload.path(gadget: self.identity.bluetoothName)
                let boundary = "muse-gadget-camera-photo-" + UUID().uuidString
                let body = MuseCameraUpload.multipart(path: path, jpeg: jpeg, boundary: boundary)
                self.performRequest(method: "POST", path: "/fs/upload", body: body,
                    headers: [MuseHTTPHeader(name: "Content-Type", value: "multipart/form-data; boundary=\(boundary)"),
                              MuseHTTPHeader(name: "Accept", value: "application/json")],
                    maxResponseBytes: 16_384, timeoutSeconds: MuseCameraUpload.timeoutSeconds) { result in
                    if self.cameraUploadID == id { self.cameraUploadID = nil }
                    guard self.generation == scope.0, self.registerID == scope.1, !isCancelled() else {
                        completion(.failure(MuseCameraUploadError.scopeChanged)); return
                    }
                    completion(result.flatMap { MuseCameraUpload.savedPath(status: $0.status, response: $0.body, requested: path) })
                }
            }
        }
    }

    func writeVMDocument(path: String, data: Data, expectedScope: MuseWakePhraseRegistrationScope? = nil,
                         completion: @escaping (Result<Void, Error>) -> Void) {
        guard let remotePath = MuseDocumentPath.remotePath(path) else {
            completion(.failure(MuseRuntimeError.invalidResponse)); return
        }
        guard !data.isEmpty, data.count <= MuseDocumentPath.maxBytes else {
            completion(.failure(MuseRuntimeError.payloadTooLarge)); return
        }
        queue.async {
            let deliver: (Result<Void, Error>) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            guard self.state == .registered,
                  expectedScope == nil || self.wakePhraseRegistration() == expectedScope,
                  let route = MuseNativeGadgetAPI.documentWritePath(remotePath) else {
                deliver(.failure(MuseRuntimeError.notConnected)); return
            }
            if self.nativeFileRouteUnsupported {
                self.writeVMDocumentChunk(path: remotePath, data: data, offset: 0, completion: deliver)
                return
            }
            let generation = self.generation
            self.performRequest(method: "PUT", path: route, body: data,
                headers: [MuseHTTPHeader(name: "Content-Type", value: "application/octet-stream")],
                serviceType: MuseGadgetRoute.serviceType, maxResponseBytes: 64 * 1024) { result in
                guard self.generation == generation else { deliver(.failure(MuseRuntimeError.connectionEnded)); return }
                switch result {
                case .failure(let error): deliver(.failure(error))
                case .success(let response):
                    if MuseNativeGadgetAPI.routeUnavailable(response.status) {
                        self.nativeFileRouteUnsupported = true
                        self.writeVMDocumentChunk(path: remotePath, data: data, offset: 0, completion: deliver)
                    } else if (200..<300).contains(response.status),
                              let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                              object["ok"] as? Bool == true {
                        deliver(.success(()))
                    } else { deliver(.failure(MuseRuntimeError.requestFailed(response.status))) }
                }
            }
        }
    }

    /// A direct text-to-voice response; never submits a conversation turn.
    /// The caller owns playback, cancellation and live-call audio arbitration.
    /// Do not silently switch to a different voice if Muse refuses a language.
    func synthesizeMuseSpeech(text: String, format: MuseSpeechFormat = .pcm16, completion: @escaping (Result<Data, Error>) -> Void) {
        guard let body = MuseNativeGadgetAPI.speechBody(text, format: format) else {
            completion(.failure(MuseRuntimeError.invalidResponse)); return
        }
        queue.async {
            let deliver: (Result<Data, Error>) -> Void = { result in DispatchQueue.main.async { completion(result) } }
            guard self.state == .registered else {
                deliver(.failure(MuseRuntimeError.notConnected)); return
            }
            let generation = self.generation
            self.performRequest(method: "POST", path: MuseNativeGadgetAPI.speak, body: body,
                headers: [MuseHTTPHeader(name: "Content-Type", value: "application/json"),
                          MuseHTTPHeader(name: "Accept", value: format.contentType)],
                serviceType: MuseGadgetRoute.serviceType, maxResponseBytes: 2 * 1024 * 1024) { result in
                guard self.generation == generation else { deliver(.failure(MuseRuntimeError.connectionEnded)); return }
                deliver(result.flatMap { response in
                    guard (200..<300).contains(response.status) else {
                        return .failure(MuseRuntimeError.requestFailed(response.status))
                    }
                    let valid = format == .pcm16
                        ? MuseNativeGadgetAPI.validSpeechPCM(contentType: response.headers["content-type"], bytes: response.body)
                        : MuseNativeGadgetAPI.validSpeechMP3(contentType: response.headers["content-type"], bytes: response.body)
                    guard valid else {
                        return .failure(MuseRuntimeError.invalidResponse)
                    }
                    return .success(response.body)
                })
            }
        }
    }

    /// A deliberately main-only history view. Never use it to populate a
    /// selected gadget side chat; richer daemon history is retained for UI.
    func fetchNativeMainHistory(limit: Int = 20, completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            guard self.state == .registered else {
                DispatchQueue.main.async { completion(.failure(MuseRuntimeError.notConnected)) }; return
            }
            let generation = self.generation
            self.performRequest(method: "GET", path: MuseNativeGadgetAPI.mainHistory(limit: limit),
                body: Data(), headers: [], serviceType: MuseGadgetRoute.serviceType) { result in
                let mapped: Result<Data, Error>
                if self.generation != generation { mapped = .failure(MuseRuntimeError.connectionEnded) }
                else { mapped = result.flatMap { response in
                    guard (200..<300).contains(response.status) else {
                        return .failure(MuseRuntimeError.requestFailed(response.status))
                    }
                    guard let root = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                          root["ok"] as? Bool == true,
                          let nested = root["result"] as? [String: Any], nested["messages"] is [[String: Any]] else {
                        return .failure(MuseRuntimeError.invalidResponse)
                    }
                    return .success(response.body)
                } }
                DispatchQueue.main.async { completion(mapped) }
            }
        }
    }


    /// Reads recent server history through the same authenticated Noise session as chat.
    /// `session_id` is not documented for this route; a late-reply check tries it for a side chat.
    func fetchChatHistory(limit: Int = 20, sessionID: String? = nil, completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            let bounded = min(max(limit, 1), 50)
            var path = "/chat/history?limit=\(bounded)"
            if let sessionID, let encoded = sessionID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                path += "&session_id=\(encoded)"
            }
            self.performRequest(
                method: "GET",
                path: path,
                body: Data(),
                headers: []
            ) { result in
                if sessionID == nil, case .success(let response) = result,
                   MuseNativeGadgetAPI.routeUnavailable(response.status) {
                    self.fetchNativeMainHistory(limit: bounded, completion: completion)
                    return
                }
                let mapped = result.flatMap { response -> Result<Data, Error> in
                    guard (200..<300).contains(response.status) else {
                        return .failure(MuseRuntimeError.requestFailed(response.status))
                    }
                    return .success(response.body)
                }
                DispatchQueue.main.async { completion(mapped) }
            }
        }
    }

    /// Opens a request whose body stays open. Completes on the main queue with nil when Muse is
    /// not connected.
    func openDuplexStream(
        method: String = "POST",
        path: String,
        contentType: String? = nil,
        accept: String? = nil,
        firstBody: Data = Data(),
        // The SDK's ESP32 session sends hatch-web on its voice streams.
        appID: String = "hatch-web",
        handlers: MuseDuplexHandlers,
        completion: @escaping (MuseDuplexStream?) -> Void
    ) {
        queue.async {
            guard self.state == .registered, self.transport != nil else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let streamID = self.allocateStreamID()
            self.duplexStreams[streamID] = handlers
            let frame = MuseNoiseWire.applicationRequest(
                streamID: streamID,
                method: method,
                path: path,
                headers: [
                    MuseHTTPHeader(name: "x-request-id", value: UUID().uuidString.lowercased()),
                    MuseHTTPHeader(name: "x-app-id", value: appID)
                ]
                + (contentType.map { [MuseHTTPHeader(name: "Content-Type", value: $0)] } ?? [])
                + (accept.map { [MuseHTTPHeader(name: "accept", value: $0)] } ?? []),
                body: firstBody,
                endBody: false
            )
            do {
                try self.sendEncrypted(frame, completion: {})
            } catch {
                self.duplexStreams.removeValue(forKey: streamID)
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let stream = MuseDuplexStream(streamID: streamID, generation: self.generation, runtime: self)
            DispatchQueue.main.async { completion(stream) }
        }
    }

    fileprivate func sendDuplexBody(_ stream: MuseDuplexStream, data: Data, end: Bool) {
        queue.async {
            guard stream.generation == self.generation, self.duplexStreams[stream.streamID] != nil else { return }
            for chunk in MuseNoiseWire.bodyChunks(streamID: stream.streamID, data: data, endBody: end) {
                try? self.sendEncrypted(chunk, completion: {})
            }
        }
    }

    fileprivate func cancelDuplex(_ stream: MuseDuplexStream) {
        queue.async {
            guard stream.generation == self.generation,
                  self.duplexStreams.removeValue(forKey: stream.streamID) != nil else { return }
            self.resetStream(stream.streamID, reason: "consumer closed")
        }
    }

    /// A one-shot JSON request over the gadget's Noise connection, such as ending a voice call.
    func postJSON(
        path: String,
        fields: [String: Any],
        completion: @escaping (Result<(status: Int, body: Data), Error>) -> Void
    ) {
        requestJSON(method: "POST", path: path, fields: fields, completion: completion)
    }

    /// A one-shot request over the gadget's Noise connection; GET sends no body.
    func requestJSON(
        method: String,
        path: String,
        fields: [String: Any]? = nil,
        completion: @escaping (Result<(status: Int, body: Data), Error>) -> Void
    ) {
        queue.async {
            let body = fields.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
            guard self.state == .registered, fields == nil || !body.isEmpty else {
                DispatchQueue.main.async { completion(.failure(MuseRuntimeError.notConnected)) }
                return
            }
            self.performRequest(
                method: method,
                path: path,
                body: body,
                headers: fields == nil ? [] : [MuseHTTPHeader(name: "Content-Type", value: "application/json")]
            ) { result in
                let mapped = result.map { (status: $0.status, body: $0.body) }
                DispatchQueue.main.async { completion(mapped) }
            }
        }
    }

    func request(_ request: MuseGadgetRequest) async throws -> MuseGadgetResponse {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MuseGadgetResponse, Error>) in
            queue.async {
                guard self.state == .registered else {
                    continuation.resume(throwing: MuseRuntimeError.notConnected)
                    return
                }
                let headers = request.headers.map { MuseHTTPHeader(name: $0.key, value: $0.value) }
                self.performRequest(
                    method: request.method,
                    path: request.path,
                    body: request.body ?? Data(),
                    headers: headers,
                    serviceType: MuseGadgetRoute.serviceType,
                    maxResponseBytes: 8 * 1024 * 1024
                ) { result in
                    continuation.resume(with: result.map {
                        MuseGadgetResponse(status: $0.status, headers: $0.headers, body: $0.body)
                    })
                }
            }
        }
    }

    private func postChat(
        _ fields: [String: Any],
        sessionID: String? = nil,
        completion: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        queue.async {
            guard self.state == .registered else {
                DispatchQueue.main.async { completion(.failure(MuseRuntimeError.notConnected)) }
                return
            }
            do {
                var request = fields
                request["device_id"] = self.identity.nodeID
                if let sessionID, !sessionID.isEmpty { request["session_id"] = sessionID }
                let body = try JSONSerialization.data(withJSONObject: request)
                self.performRequest(
                    method: "POST",
                    path: "/chat/stream",
                    body: body,
                    headers: [MuseHTTPHeader(name: "Content-Type", value: "application/json")]
                ) { result in
                    let mapped: Result<[String: Any], Error> = result.flatMap { response in
                        guard (200..<300).contains(response.status) else {
                            return .failure(MuseRuntimeError.requestFailed(response.status))
                        }
                        if response.body.isEmpty { return .success([:]) }
                        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
                            return .failure(MuseRuntimeError.invalidResponse)
                        }
                        return .success(object)
                    }
                    if case .success = mapped { self.queue.async { self.openChatSubscription() } }
                    DispatchQueue.main.async { completion(mapped) }
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func fetchVM(generation: Int) {
        guard let credentials, generation == self.generation else { return }
        guard !rotationInFlight else { return } // The rotation callback resumes the latest generation.
        state = .fetchingVM
        connectivity.note("vm_fetch")
        if Date().timeIntervalSince(credentials.savedAt) >= Self.tokenRefreshAge, refreshAllowed() {
            refreshTokens(generation: generation) { [weak self] _ in
                self?.lookUpVM(generation: generation)
            }
        } else {
            lookUpVM(generation: generation)
        }
    }

    private func refreshAllowed() -> Bool {
        guard credentials?.canRotate(at: Date()) == true else { return false }
        guard let last = lastRefreshAttempt else { return true }
        return Date().timeIntervalSince(last) >= Self.tokenRetryInterval
    }

    private func lookUpVM(generation: Int) {
        guard let credentials, generation == self.generation else { return }
        log("Fetching the paired account's Muse VM")
        connectivity.note("vm_lookup_start")
        let started = ProcessInfo.processInfo.systemUptime
        api.fetchVMs(credentials: credentials) { [weak self] result in
            self?.queue.async {
                guard let self, generation == self.generation else { return }
                let elapsed = Int(max(0, ProcessInfo.processInfo.systemUptime - started) * 1000)
                self.connectivity.note("vm_lookup_\(elapsed)ms")
                switch result {
                case .success(let vms):
                    self.tokenRejected = false
                    guard let vm = Self.selectVM(vms, preferred: credentials.preferredVMID) else {
                        self.fail(.noUsableVM, "Muse returned no usable VM", reconnect: true)
                        return
                    }
                    self.log("VMs listed: \(vms.map { self.describe($0, preferred: credentials.preferredVMID) }.joined(separator: ", ")); chose \(vm.identifier.isEmpty ? vm.name : vm.identifier); fields: \(vms.first?.wire.keys.sorted().joined(separator: ",") ?? "-")")
                    self.connect(vm: vm, credentials: credentials, generation: generation)
                case .failure(MuseAPIError.unauthorized):
                    self.handleRejectedAccessToken(generation: generation)
                case .failure(let error):
                    self.fail(.vmLookup, "VM lookup failed: \(self.safeError(error))", reconnect: true)
                }
            }
        }
    }

    /// The VM to connect to, as in the SDK since its PR 644: the VM setup named, while
    /// fetch_vms still lists it, else the account's default, else the first listed.
    private static func selectVM(_ vms: [MuseVM], preferred: String) -> MuseVM? {
        if !preferred.isEmpty,
           let vm = vms.first(where: { ($0.identifier.isEmpty ? $0.name : $0.identifier) == preferred }) {
            return vm
        }
        return vms.first(where: { $0.isDefault }) ?? vms.first
    }

    private func describe(_ vm: MuseVM, preferred: String) -> String {
        let id = vm.identifier.isEmpty ? vm.name : vm.identifier
        var tags = ""
        if id == preferred { tags += "[preferred]" }
        if vm.isDefault { tags += "[default]" }
        if let state = vm.wire["vm_state"] { tags += "[state:\(state)]" }
        return id + tags
    }

    private func handleRejectedAccessToken(generation: Int) {
        guard !rotationInFlight else { return }
        guard credentials?.canRotate(at: Date()) == true, !tokenRejected || refreshAllowed() else {
            fail(.deviceTokenRejected, "Waiting before retrying device token rotation",
                 reconnect: true, floor: Self.authBackoffFloor)
            return
        }
        log("Device token rejected by Muse; refreshing")
        connectivity.note("token_refresh")
        // Allow one immediate retry with the refreshed token; repeated rejection must back off.
        let alreadyRejected = tokenRejected
        tokenRejected = true
        refreshTokens(generation: generation) { [weak self] refreshed in
            guard let self, generation == self.generation else { return }
            if refreshed, !alreadyRejected {
                self.lookUpVM(generation: generation)
            } else {
                self.fail(.deviceTokenRejected, "Muse rejected the device token", reconnect: true, floor: Self.authBackoffFloor)
            }
        }
    }

    /// Completes on `queue`. Credentials are kept when Muse revokes them, so nothing is lost if the
    /// rejection was wrong; the user decides whether to remove the pairing and pair again.
    private func refreshTokens(generation: Int, completion: @escaping (Bool) -> Void) {
        guard let current = credentials, !rotationInFlight else { completion(false); return }
        var journal = current
        journal.rotationStartedAt = Date()
        let marked = journal
        lastRefreshAttempt = marked.rotationStartedAt
        do {
            guard try credentialStore.replaceCredentials(current, with: marked) else {
                fail(.deviceTokenRejected, "Pairing changed or unavailable before rotation", reconnect: false)
                return
            }
        } catch {
            log("Cannot journal device rotation; no request sent")
            completion(false)
            return
        }
        credentials = marked
        rotationInFlight = true
        api.refreshTokens(credentials: marked, deviceID: identity.nodeID,
                          sdkToken: credentialStore.loadSDKToken()) { [self] result in
            // Save before checking socket generation. Even stop() must not discard a rotated pair.
            let replacement: DeviceCredentials
            switch result {
            case .success(let tokens):
                replacement = marked.rotatingTokens(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken)
            case .failure(let error):
                replacement = Self.mayHaveRotated(error) ? marked : current
            }
            persistRotation(marked, replacement: replacement, attempt: 0) { saved in
                self.queue.async {
                    self.rotationInFlight = false
                    guard let active = self.credentials else { return }
                    if active == marked {
                        guard saved else {
                            self.fail(.deviceTokenRejected, "Could not safely store device rotation", reconnect: false)
                            return
                        }
                        self.credentials = replacement
                    }
                    guard generation == self.generation else {
                        self.fetchVM(generation: self.generation)
                        return
                    }
                    switch result {
                    case .success:
                        self.log("Device token rotated")
                        completion(true)
                    case .failure(MuseAPIError.unauthorized):
                        if current.rotationStartedAt != nil {
                            self.fail(.deviceTokenRejected, "Refresh rejected after interrupted rotation; pair again", reconnect: false)
                        } else {
                            self.fail(.pairingRevoked, "Muse revoked this pairing; pair the device again", reconnect: false)
                        }
                    case .failure:
                        self.log("Device token refresh failed")
                        completion(false)
                    }
                }
            }
        }
    }

    static func mayHaveRotated(_ error: Error) -> Bool {
        switch error {
        case MuseAPIError.unauthorized, MuseAPIError.invalidURL: return false
        case MuseAPIError.server(let status):
            return (200..<300).contains(status) || ((500..<600).contains(status) && status != 503)
        default: return true
        }
    }

    private func persistRotation(_ marked: DeviceCredentials, replacement: DeviceCredentials,
                                 attempt: Int, completion: @escaping (Bool) -> Void) {
        do {
            if marked == replacement {
                completion(credentialStore.loadDeviceCredentials() == marked)
            } else {
                completion(try credentialStore.replaceCredentials(marked, with: replacement))
            }
        } catch {
            guard attempt < 3 else { completion(false); return }
            queue.asyncAfter(deadline: .now() + 1) {
                self.persistRotation(marked, replacement: replacement, attempt: attempt + 1, completion: completion)
            }
        }
    }

    private func connect(vm: MuseVM, credentials: DeviceCredentials, generation: Int, fastRetryAllowed: Bool = true) {
        let rawHost = credentials.noiseHost.isEmpty ? "hatch.metaaivm.com" : credentials.noiseHost
        let host = URL(string: rawHost)?.host ?? rawHost
            .replacingOccurrences(of: "wss://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .split(separator: "/").first.map(String.init) ?? rawHost
        let vmID = vm.identifier.isEmpty ? vm.name : vm.identifier
        onVMSelected?(identity.nodeID, vmID)
        currentVMID = vm.identifier
        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        components.path = "/v1/noise"
        components.queryItems = [URLQueryItem(name: "vm_id", value: vmID)]
        // The VM takes every request's app identity from the upgrade's app_id and ignores a
        // per-request x-app-id. Live voice calls need hatch-web there, as on the SDK's ESP32
        // (muse_chat_session.cpp, ws_upgrade). With calls off the connection stays as in 1.0.
        if Self.liveVoiceCallsEnabled {
            components.queryItems?.append(URLQueryItem(name: "app_id", value: "hatch-web"))
        }
        guard let url = components.url else {
            fail(.invalidHost, "Invalid Noise host", reconnect: false)
            return
        }

        state = .connecting
        connectivity.note("vm_ok")
        log("Connecting to Muse VM")
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Bearer \(vm.authorizationToken)", forHTTPHeaderField: "Authorization")
        request.setValue(MuseAppVersion.userAgent, forHTTPHeaderField: "User-Agent")
        let task = activeSession().webSocketTask(with: request)
        task.taskDescription = String(generation)
        webSocket = task
        task.resume()
        upgradeWatchdog?.cancel()
        upgradeWatchdog = nil
        if fastRetryAllowed {
            let early = DispatchWorkItem { [weak self] in
                guard let self, Self.mayFastRetryUpgrade(sameSocket: task === self.webSocket,
                      sameGeneration: self.generation == generation, sameCredentials: self.credentials == credentials,
                      state: self.state) else { return }
                self.connectivity.note("ws_upgrade_fast_retry")
                // Cancel the unregistered socket first. The same *freshly fetched*
                // VM authorization is valid for this one immediate retry; no concurrent
                // Noise handshake/registration and no extra fetch of the same VM.
                self.resetConnection()
                self.recycleSession()
                self.connect(vm: vm, credentials: credentials, generation: generation, fastRetryAllowed: false)
            }
            upgradeWatchdog = early
            queue.asyncAfter(deadline: .now() + Self.firstUpgradeDeadlineSeconds, execute: early)
        }
        // URLRequest's timeout does not reliably end a WebSocket upgrade that never answers: on the
        // iPad (2026-11-12) the gadget sat in "connecting" for minutes. Registration must finish in
        // 30 s, or the connection is dropped and tried again.
        connectTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, task === self.webSocket else { return }
            switch self.state {
            case .connecting, .handshaking, .registering:
                self.connectivity.note("connect_timeout")
                self.recycleSession()
                self.fail(.connectTimeout, "Muse VM connection timed out", reconnect: true)
                self.checkInternet()
            default:
                break
            }
        }
        connectTimeout = timeout
        queue.asyncAfter(deadline: .now() + Self.connectTimeoutSeconds, execute: timeout)
    }

    private func beginHandshake() {
        do {
            state = .handshaking
            let handshake = MuseNoiseXXInitiator()
            try handshake.initialize()
            self.handshake = handshake
            try sendBinary(handshake.writeMessage1()) { [weak self] in
                self?.receiveHandshakeMessage2()
            }
        } catch {
            fail(.handshakeStart, "Noise handshake could not start", reconnect: true)
        }
    }

    private func receiveHandshakeMessage2() {
        receiveBinary { [weak self] result in
            guard let self else { return }
            do {
                let message2 = try result.get()
                guard let handshake = self.handshake else { throw MuseNoiseError.invalidState }
                _ = try handshake.readMessage2(message2)
                let message3 = try handshake.writeMessage3()
                let split = try handshake.split()
                self.handshake = nil
                self.transport = MuseNoiseTransport(send: split.send, receive: split.receive)
                self.log("Noise XX session established")
                self.connectivity.note("noise_ok")
                try self.sendBinary(message3) { [weak self] in self?.openControlStream() }
            } catch {
                self.fail(.handshake, "Noise handshake failed: \(self.safeError(error))", reconnect: true)
            }
        }
    }

    private func openControlStream() {
        do {
            guard transport != nil else { throw MuseNoiseError.invalidState }
            state = .registering
            receiveLoop()
            try sendEncrypted(MuseNoiseWire.startControlStream(streamID: 1)) { [weak self] in
                self?.sendRegistration()
            }
        } catch {
            fail(.controlStream, "Control stream failed: \(safeError(error))", reconnect: true)
        }
    }

    private func sendRegistration() {
        registerID = UUID().uuidString.lowercased()
        #if os(iOS)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let platformName = "ios"
        let deviceFamily = MuseDeviceDescription.deviceFamily
        let modelID = MuseDeviceDescription.modelID(isPad: isPad)
        let modelName = MuseDeviceDescription.modelName(
            machine: MuseHapticRoute.machineIdentifier, isPad: isPad
        )
        #else
        let platformName = "macos"
        let deviceFamily = "gadget"
        let modelID = "pal-again-macos"
        let modelName = "Mac"
        #endif
        let specs = commands.commandSpecs
        advertisedCommands = Set(specs.keys)
        let params: [String: Any] = [
            "node_id": identity.nodeID,
            "display_name": identity.displayName,
            "platform": platformName,
            "version": MuseAppVersion.current,
            "device_family": deviceFamily,
            "model_id": modelID,
            "metadata": ["model_name": modelName],
            "is_wakeup_supported": false,
            "commands_v2": specs
        ]
        let message: [String: Any] = [
            "type": "req",
            "id": registerID,
            "method": "link.register",
            "params": params
        ]
        do {
            let body = try MuseNoiseWire.controlMessage(message)
            try sendEncrypted(MuseNoiseWire.bodyChunk(streamID: 1, data: body)) { [weak self] in
                self?.log("Sent link.register")
                #if DEBUG && os(iOS)
                let dockTools = specs.keys.filter { $0.hasPrefix("dock.") }.sorted()
                MuseDockLog.write("registration sent dock tools=\(dockTools.joined(separator: ","))")
                #endif
            }
        } catch {
            fail(.registrationEncoding, "link.register could not be encoded", reconnect: true)
        }
    }

    private func receiveLoop() {
        receiveBinary { [weak self] result in
            guard let self else { return }
            do {
                let data = try result.get()
                if let frame = try self.transport?.decrypt(data) {
                    try self.handle(frame)
                }
                self.receiveLoop()
            } catch {
                self.fail(.connectionEnded, "Muse VM connection ended: \(self.safeError(error))", reconnect: true)
            }
        }
    }

    private func handle(_ frame: MuseInboundServiceFrame) throws {
        switch frame {
        case .response(let id, let response):
            if id == 1 {
                guard (200..<300).contains(response.status) else { throw MuseWireError.malformed }
                for message in try controlDecoder.feed(response.body) { handleControl(message) }
                if response.endBody { throw MuseRuntimeError.connectionEnded }
            } else {
                try handleHTTPResponse(streamID: id, response: response)
            }
        case .body(let id, let chunk):
            if id == 1 {
                for message in try controlDecoder.feed(chunk.data) { handleControl(message) }
                if chunk.endBody { throw MuseRuntimeError.connectionEnded }
            } else {
                try handleHTTPBody(streamID: id, chunk: chunk)
            }
        case .reset(let id, let reason):
            if id == 1 {
                log("VM reset the control stream: \(reason)")
                throw NSError(domain: "MuseLink", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            handleHTTPReset(streamID: id)
        }
    }

    private func performRequest(
        method: String,
        path: String,
        body: Data,
        headers: [MuseHTTPHeader],
        includeStandardHeaders: Bool = true,
        serviceType: Int? = nil,
        maxResponseBytes: Int = 1024 * 1024,
        timeoutSeconds: TimeInterval? = nil,
        completion: @escaping (Result<MuseHTTPResult, Error>) -> Void
    ) {
        guard transport != nil else {
            completion(.failure(MuseRuntimeError.notConnected))
            return
        }
        guard (1...8 * 1024 * 1024).contains(maxResponseBytes) else {
            completion(.failure(MuseRuntimeError.payloadTooLarge))
            return
        }
        let streamID = allocateStreamID()
        var requestHeaders = headers
        if includeStandardHeaders {
            requestHeaders.append(MuseHTTPHeader(name: "x-request-id", value: UUID().uuidString.lowercased()))
            requestHeaders.append(MuseHTTPHeader(name: "x-app-id", value: "musegadget"))
        }
        let uploadInParts = body.count > Self.maxInlineRequestBytes
        let timeout = DispatchWorkItem { [weak self] in
            self?.resetStream(streamID, reason: "request ended", serviceType: serviceType)
            self?.finishRequest(streamID: streamID, result: .failure(MuseRuntimeError.requestTimedOut))
        }
        let requestStartedAt = ProcessInfo.processInfo.systemUptime
        #if os(iOS)
        MuseCallProfiler.shared.event(
            cat: "http",
            name: "req",
            detail: "\(method) \(path) bytes=\(body.count) sid=\(streamID)"
        )
        #endif
        let wrappedCompletion: (Result<MuseHTTPResult, Error>) -> Void = { result in
            #if os(iOS)
            let durMS = Int((ProcessInfo.processInfo.systemUptime - requestStartedAt) * 1_000)
            switch result {
            case .success(let res):
                MuseCallProfiler.shared.event(
                    cat: "http",
                    name: "res",
                    detail: "\(method) \(path) status=\(res.status) bytes=\(res.body.count) dur_ms=\(durMS) sid=\(streamID)"
                )
            case .failure(let error):
                MuseCallProfiler.shared.event(
                    cat: "http",
                    name: "err",
                    detail: "\(method) \(path) err=\(MuseDiagnostics.label(error)) dur_ms=\(durMS) sid=\(streamID)"
                )
            }
            #else
            _ = requestStartedAt
            #endif
            completion(result)
        }
        pendingRequests[streamID] = PendingHTTPRequest(
            maxResponseBytes: maxResponseBytes,
            timeout: timeout,
            completion: wrappedCompletion
        )
        // The SDK's 60 s starts after the upload; slow links must not lose the reply to a long send.
        queue.asyncAfter(deadline: .now() + (timeoutSeconds ?? (uploadInParts ? 240 : 60)), execute: timeout)
        do {
            let start = MuseNoiseWire.applicationRequest(
                streamID: streamID,
                method: method,
                path: path,
                headers: requestHeaders,
                body: uploadInParts ? Data() : body,
                endBody: !uploadInParts
            )
            try sendEncrypted(start, serviceType: serviceType) { [weak self] in self?.log("Sent Muse chat request") }
            if uploadInParts {
                for chunk in MuseNoiseWire.bodyChunks(streamID: streamID, data: body, endBody: true) {
                    try sendEncrypted(chunk, serviceType: serviceType, completion: {})
                }
            }
        } catch {
            finishRequest(streamID: streamID, result: .failure(error))
        }
    }

    private func resetStream(_ streamID: Int64, reason: String, serviceType: Int? = nil) {
        guard transport != nil else { return }
        try? sendEncrypted(
            MuseNoiseWire.reset(streamID: streamID, reason: reason),
            serviceType: serviceType,
            completion: {}
        )
    }

    private func openChatSubscription() {
        guard state == .registered, chatSubscriptionID == nil else { return }
        let streamID = allocateStreamID()
        chatSubscriptionID = streamID
        chatDecoder = MuseNDJSONDecoder()
        do {
            let fields: [String: Any] = chatSessionID.map { ["session_id": $0] } ?? [:]
            let body = try JSONSerialization.data(withJSONObject: fields)
            let frame = MuseNoiseWire.applicationRequest(
                streamID: streamID,
                method: "POST",
                path: "/chat/subscribe",
                headers: [
                    MuseHTTPHeader(name: "Content-Type", value: "application/json"),
                    MuseHTTPHeader(name: "Accept", value: "application/x-ndjson"),
                    MuseHTTPHeader(name: "x-request-id", value: UUID().uuidString.lowercased()),
                    MuseHTTPHeader(name: "x-app-id", value: "musegadget")
                ],
                body: body,
                endBody: true
            )
            try sendEncrypted(frame) { [weak self] in
                self?.log("Subscribed to Muse chat")
                self?.connectivity.note("chat_subscribe")
            }
        } catch {
            chatSubscriptionID = nil
            scheduleChatSubscriptionReconnect()
        }
    }

    private func handleHTTPResponse(streamID: Int64, response: MuseApplicationResponse) throws {
        if streamID == chatSubscriptionID {
            guard (200..<300).contains(response.status) else {
                log("Muse chat subscription returned HTTP \(response.status)")
                connectivity.note("chat_http_\(response.status)")
                // 404: the gadget's own chat does not exist in Muse until its first message, so the
                // subscription waits for that message instead of asking again every 5 s.
                closeChatSubscription(streamID: streamID, reconnect: response.status != 404)
                return
            }
            handleChatData(response.body, end: response.endBody, streamID: streamID)
            if response.endBody { closeChatSubscription(streamID: streamID, reconnect: true) }
            return
        }
        if let handlers = duplexStreams[streamID] {
            handlers.onStatus(response.status)
            if !response.body.isEmpty { handlers.onData(response.body) }
            if response.endBody {
                duplexStreams.removeValue(forKey: streamID)
                handlers.onClose(nil)
            }
            return
        }
        guard var pending = pendingRequests[streamID] else { return }
        pending.status = response.status
        pending.headers = Dictionary(
            response.headers.map { ($0.name.lowercased(), $0.value) },
            uniquingKeysWith: { _, latest in latest }
        )
        try append(response.body, to: &pending)
        pendingRequests[streamID] = pending
        if response.endBody {
            finishRequest(
                streamID: streamID,
                result: .success(MuseHTTPResult(status: response.status, headers: pending.headers, body: pending.body))
            )
        }
    }

    private func readVMDocumentChunk(
        path: String,
        offset: Int,
        accumulated: Data,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        let body: Data
        do { body = try JSONSerialization.data(withJSONObject: ["path": path, "offset": offset, "len": 1024]) }
        catch { completion(.failure(error)); return }
        performRequest(method: "POST", path: "/fs/read", body: body,
                       headers: [MuseHTTPHeader(name: "Content-Type", value: "application/json")]) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let response):
                guard (200..<300).contains(response.status),
                      let root = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                      root["ok"] as? Bool != false else {
                    completion(.failure(MuseRuntimeError.requestFailed(response.status))); return
                }
                let payload = root["result"] as? [String: Any] ?? root
                let chunk: Data
                if let encoded = payload["data_base64"] as? String, let decoded = Data(base64Encoded: encoded) {
                    chunk = decoded
                } else if let text = payload["text"] as? String, let decoded = text.data(using: .utf8) {
                    chunk = decoded
                } else {
                    completion(.failure(MuseRuntimeError.invalidResponse)); return
                }
                var next = accumulated
                guard next.count + chunk.count <= MuseDocumentPath.maxBytes else {
                    completion(.failure(MuseRuntimeError.payloadTooLarge)); return
                }
                next.append(chunk)
                let eof = payload["eof"] as? Bool ?? (chunk.count < 1024)
                if eof || chunk.isEmpty { completion(.success(next)) }
                else { self.readVMDocumentChunk(path: path, offset: offset + chunk.count, accumulated: next, completion: completion) }
            }
        }
    }

    private func writeVMDocumentChunk(
        path: String,
        data: Data,
        offset: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let end = min(offset + 16 * 1024, data.count)
        let chunk = data.subdata(in: offset..<end)
        let fields: [String: Any] = [
            "path": path, "data_base64": chunk.base64EncodedString(),
            "overwrite": offset == 0, "append": offset > 0, "create_parent": true
        ]
        let body: Data
        do { body = try JSONSerialization.data(withJSONObject: fields) }
        catch { completion(.failure(error)); return }
        performRequest(method: "POST", path: "/fs/write", body: body,
                       headers: [MuseHTTPHeader(name: "Content-Type", value: "application/json")]) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let response):
                guard (200..<300).contains(response.status),
                      let root = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                      root["ok"] as? Bool != false else {
                    completion(.failure(MuseRuntimeError.requestFailed(response.status))); return
                }
                if end == data.count { completion(.success(())) }
                else { self.writeVMDocumentChunk(path: path, data: data, offset: end, completion: completion) }
            }
        }
    }

    private func handleHTTPBody(streamID: Int64, chunk: MuseBodyChunk) throws {
        if streamID == chatSubscriptionID {
            handleChatData(chunk.data, end: chunk.endBody, streamID: streamID)
            if chunk.endBody { closeChatSubscription(streamID: streamID, reconnect: true) }
            return
        }
        if let handlers = duplexStreams[streamID] {
            if !chunk.data.isEmpty { handlers.onData(chunk.data) }
            if chunk.endBody {
                duplexStreams.removeValue(forKey: streamID)
                handlers.onClose(nil)
            }
            return
        }
        guard var pending = pendingRequests[streamID] else { return }
        try append(chunk.data, to: &pending)
        pendingRequests[streamID] = pending
        if chunk.endBody {
            finishRequest(
                streamID: streamID,
                result: .success(MuseHTTPResult(status: pending.status ?? 0, headers: pending.headers, body: pending.body))
            )
        }
    }

    private func handleHTTPReset(streamID: Int64) {
        if streamID == chatSubscriptionID {
            closeChatSubscription(streamID: streamID, reconnect: true)
        } else if let handlers = duplexStreams.removeValue(forKey: streamID) {
            handlers.onClose(MuseRuntimeError.connectionEnded)
        } else {
            finishRequest(streamID: streamID, result: .failure(MuseRuntimeError.connectionEnded))
        }
    }

    private func append(_ data: Data, to request: inout PendingHTTPRequest) throws {
        guard request.body.count + data.count <= request.maxResponseBytes else { throw MuseWireError.oversized }
        request.body.append(data)
    }

    private func finishRequest(streamID: Int64, result: Result<MuseHTTPResult, Error>) {
        guard let request = pendingRequests.removeValue(forKey: streamID) else { return }
        request.timeout.cancel()
        request.completion(result)
    }

    private func handleChatData(_ data: Data, end: Bool, streamID: Int64) {
        do {
            let deliveryGeneration = chatDeliveryFence.capture()
            for record in try chatDecoder.feed(data, end: end) where record["type"] as? String == "event" {
                #if DEBUG
                captureV2VoiceProbeRecord(record)
                #endif
                DispatchQueue.main.async {
                    guard self.chatDeliveryFence.isCurrent(deliveryGeneration) else { return }
                    self.onChatRecord?(record)
                    if record["event"] as? String == "agent.status",
                       let payload = record["payload"] as? [String: Any] {
                        let code = (payload["activity_code"] as? String) ?? ""
                        self.onNeedsApprovalChanged?(code == "needs_approval")
                    }
                }
            }
        } catch {
            // An oversized chat event must not take the control stream down with it.
            log("Dropped Muse chat stream: \(safeError(error))")
            connectivity.note("chat_dropped")
            resetStream(streamID, reason: "consumer closed")
            closeChatSubscription(streamID: streamID, reconnect: true)
        }
    }

    private func closeChatSubscription(streamID: Int64, reconnect: Bool) {
        guard chatSubscriptionID == streamID else { return }
        connectivity.note("chat_closed")
        chatSubscriptionID = nil
        chatDecoder = MuseNDJSONDecoder()
        chatDeliveryFence.advance()
        DispatchQueue.main.async { [weak self] in self?.onNeedsApprovalChanged?(false) }
        if reconnect { scheduleChatSubscriptionReconnect() }
    }

    private func scheduleChatSubscriptionReconnect() {
        let reconnectGeneration = generation
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, reconnectGeneration == self.generation else { return }
            self.openChatSubscription()
        }
    }

    private func allocateStreamID() -> Int64 {
        let result = nextStreamID
        nextStreamID = nextStreamID == Int64.max ? 2 : nextStreamID + 1
        return result
    }

    private func handleControl(_ message: [String: Any]) {
        if !registerID.isEmpty, state == .registering,
           message["id"] as? String == registerID, message["method"] == nil {
            if message["error"] != nil || message["ok"] as? Bool == false {
                fail(.registrationRejected, "Muse rejected link.register", reconnect: false)
            } else {
                state = .registered
                registeredAt = Date()
                log("Registered with Muse")
                #if DEBUG && os(iOS)
                let dockTools = advertisedCommands.filter { $0.hasPrefix("dock.") }.sorted()
                MuseDockLog.write("registration accepted dock tools=\(dockTools.joined(separator: ","))")
                #endif
                connectivity.note("registered")
                schedulePing()
                openChatSubscription()
                fetchAgentIdentity()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--probe-v2-routes"),
                   !didRunV2RouteProbe {
                    didRunV2RouteProbe = true
                    probeV2Routes()
                }
                if (ProcessInfo.processInfo.arguments.contains("--probe-v2-voice-tts")
                    || ProcessInfo.processInfo.environment["PAL_V2_VOICE_TTS_PROBE"] == "1"),
                   !didRunV2VoiceTTSProbe {
                    didRunV2VoiceTTSProbe = true
                    probeV2VoiceTTS()
                }
                #if os(iOS)
                if ProcessInfo.processInfo.environment["PAL_V2_VIDEO_PROBE"] == "1" {
                    MuseVideoProbe.shared.run(runtime: self)
                }
                if ProcessInfo.processInfo.environment["PAL_V2_REALTIME_PROBE"] == "1" {
                    MuseVoiceProbe.shared.run(runtime: self)
                }
                #endif
                if ProcessInfo.processInfo.environment["PAL_V2_HISTORY_TTS_PROBE"] == "1",
                   !didRunV2HistoryTTSProbe {
                    didRunV2HistoryTTSProbe = true
                    probeLatestHistoryTTS()
                }
                #endif
                DispatchQueue.main.async { self.onRegistered?() }
            }
            return
        }
        if let event = message["event"] as? String,
           event == "link.unpaired" || event == "node.unpaired" {
            let expectedGeneration = generation
            log("Muse removed this device")
            stop()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == expectedGeneration + 1 else { return }
                self.onUnpaired?()
            }
            return
        }
        guard message["method"] as? String == "link.invoke",
              let invokeID = message["id"] as? String else { return }
        guard state == .registered else {
            sendInvokeFailure(id: invokeID, error: "not_registered")
            return
        }
        let timeoutMS = MuseInvocationBook.timeoutMS(message["timeout_ms"])
        let admission = invokes.begin(
            id: invokeID,
            ownerGeneration: generation,
            timeoutMS: timeoutMS
        )
        guard case let .accepted(invocation) = admission else {
            if case .duplicate = admission {
                sendInvokeFailure(id: invokeID, error: "duplicate invoke")
            } else {
                sendInvokeFailure(id: invokeID, error: "device busy")
            }
            return
        }
        let command = message["command"] as? String ?? ""
        let arguments = message["params"] as? [String: Any] ?? [:]
        let timedDock = command.hasPrefix("dock.") || command == "behavior.run"
        let admittedAt = ProcessInfo.processInfo.systemUptime
        if timedDock {
            log("Link invoke admitted: \(command) timeout_ms=\(timeoutMS.map(String.init) ?? "default")")
        }
        commands.dispatchRegisteredCommand(
            name: command,
            advertised: advertisedCommands,
            arguments: arguments,
            timeoutMS: timeoutMS,
            onWorkerFinished: { [weak self] in
                self?.queue.async {
                    self?.invokes.finishWorker(invocation)
                }
            }
        ) { [weak self] success, value in
            self?.queue.async {
                guard let self else { return }
                guard self.invokes.deliverResult(invocation, currentOwnerGeneration: self.generation) else {
                    self.log("Command \(command): result discarded after session ended")
                    return
                }
                let outcome = success ? "ok" : value["error"] as? String ?? "failed"
                let failureReason: String? = success ? nil : (value["error"] as? String ?? "failed")
                self.log("Command \(command): \(outcome)")
                if timedDock {
                    self.log("Link invoke completed: \(command) elapsed_ms=\(Int((ProcessInfo.processInfo.systemUptime-admittedAt)*1000))")
                }
                if success, ["camera.capture", "dock.inspect"].contains(command),
                   let format = value["format"] as? String,
                   ["jpeg", "jpeg-base64"].contains(format),
                   let bytes = value["bytes"] as? Int {
                    // Only bounded technical metadata: never log the photo, path or base64.
                    let delivery = "\(command):\(format):bytes=\(bytes)"
                    self.log("Camera delivery: \(delivery)")
                    DispatchQueue.main.async { self.onCameraDelivery?(delivery) }
                }
                DispatchQueue.main.async {
                    self.onCommandFinished?(command, success)
                    self.onCommandOutcome?(command, success, failureReason)
                }
                var response: [String: Any] = [
                    "method": "link.result",
                    "id": invokeID,
                    "ok": success
                ]
                if success { response["payload"] = value }
                else { response["error"] = value["error"] as? String ?? "command failed" }
                self.sendControl(response, command: command)
            }
        }
    }

    private func sendInvokeFailure(id: String, error: String) {
        sendControl(["method": "link.result", "id": id, "ok": false, "error": error])
    }

    private func sendControl(_ message: [String: Any], command: String? = nil) {
        do {
            var body = try MuseNoiseWire.controlMessage(message)
            if let payload = message["payload"] as? [String: Any],
               payload["schema"] as? Int == 2, let events = payload["events"] as? [[String: Any]],
               payload["evicted_before_cursor"] is Int {
                log("Dock telemetry result: \(events.count) rows, \(body.count) bytes; more=\(payload["more"] as? Bool ?? false)")
            }
            var wireOK = message["ok"] as? Bool ?? false
            if body.count > Self.maxControlMessageBytes, let id = message["id"] {
                wireOK = false
                body = try MuseNoiseWire.controlMessage([
                    "method": "link.result", "id": id, "ok": false, "error": "payload_too_large"
                ])
            }
            let chunks = MuseNoiseWire.bodyChunks(streamID: 1, data: body)
            let isDock = command.map { $0.hasPrefix("dock.") || $0 == "behavior.run" } == true
            let began = ProcessInfo.processInfo.systemUptime
            let tag = command ?? ""
            let count = body.count
            if isDock {
                log("Link result queued: \(tag) ok=\(wireOK) bytes=\(count) chunks=\(chunks.count)")
            }
            for (index, chunk) in chunks.enumerated() {
                try sendEncrypted(chunk, completion: { [weak self] in
                    if isDock, index == chunks.count - 1 {
                        let ms = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
                        self?.log("Link result transport sent: \(tag) bytes=\(count) ms=\(ms)")
                    }
                })
            }
        } catch {
            fail(.commandResult, "Could not send link.result", reconnect: true)
        }
    }

    /// Fetches the Muse name through the SDK's Gadget service, not the daemon identity route.
    private func fetchAgentIdentity() {
        performRequest(
            method: "GET",
            path: MuseGadgetRoute.me,
            body: Data(),
            headers: [],
            serviceType: MuseGadgetRoute.serviceType
        ) { [weak self] result in
            guard let self else { return }
            guard case .success(let response) = result else {
                self.log("Muse identity request failed")
                return
            }
            guard (200..<300).contains(response.status),
                  let identity = MuseAgentIdentity.parse(response.body) else {
                self.log("Muse identity unavailable, HTTP \(response.status)")
                return
            }
            DispatchQueue.main.async { self.onAgentIdentity?(identity) }
        }
    }

    #if DEBUG
    /// Non-destructive device-only check for optional routes in the current Muse VM.
    /// It deliberately logs no response body, credentials, conversation text or message IDs.
    private func probeV2Routes() {
        performRequest(
            method: "GET",
            path: "/chat/history?limit=1",
            body: Data(),
            headers: []
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let response):
                self.log("V2 probe history: HTTP \(response.status), \(response.body.count) bytes")
            case .failure(let error):
                self.log("V2 probe history failed: \(self.safeError(error))")
            }
            self.probeTTSRoute(prefix: "/api/voice/tts-stream", allowLegacyFallback: true)
        }
    }

    private func probeTTSRoute(prefix: String, allowLegacyFallback: Bool) {
        let missingMessageID = "pal-again-capability-probe-" + UUID().uuidString.lowercased()
        performRequest(
            method: "GET",
            path: prefix + "?message_id=" + missingMessageID,
            body: Data(),
            headers: [MuseHTTPHeader(name: "Accept", value: "audio/mpeg")]
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let response):
                self.log("V2 probe TTS \(prefix): HTTP \(response.status), \(response.body.count) bytes")
                if response.status == 404, allowLegacyFallback {
                    self.probeTTSRoute(prefix: "/voice/tts-stream", allowLegacyFallback: false)
                }
            case .failure(let error):
                self.log("V2 probe TTS \(prefix) failed: \(self.safeError(error))")
            }
        }
    }

    private func probeV2VoiceTTS() {
        log("V2 voice TTS probe: sending one-word text request")
        writeV2VoiceProbeResult(["stage": "request_started"])
        postChat([
            "message": "Reply with one word: ready.",
            "output_modality": "text"
        ]) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                switch result {
                case .failure(let error):
                    self.log("V2 voice TTS probe send failed: \(self.safeError(error))")
                    self.writeV2VoiceProbeResult(["stage": "send_failed"])
                case .success(let response):
                    let payload = response["result"] as? [String: Any] ?? response
                    for key in ["message_id", "reply_to_message_id"] {
                        if let value = payload[key] as? String, !value.isEmpty {
                            self.v2VoiceProbeUserIDs.insert(value)
                        }
                    }
                    self.log("V2 voice TTS probe send: acknowledged")
                    self.writeV2VoiceProbeResult(["stage": "acknowledged"])
                    let pending = self.v2VoiceProbePendingRecords
                    self.v2VoiceProbePendingRecords.removeAll()
                    for record in pending { self.captureV2VoiceProbeRecord(record) }
                }
            }
        }
    }

    /// Continues the one-shot voice probe without sending a second chat message. The most recent
    /// history item is inspected in memory; no message ID or conversation content leaves the app.
    private func probeLatestHistoryTTS() {
        writeV2VoiceProbeResult(["stage": "history_lookup_started"])
        performRequest(method: "GET", path: "/chat/history?limit=1", body: Data(), headers: []) {
            [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                self.writeV2VoiceProbeResult(["stage": "history_lookup_failed"])
            case .success(let response):
                guard (200..<300).contains(response.status),
                      let root = try? JSONSerialization.jsonObject(with: response.body),
                      let messageID = self.findAssistantMessageID(root) else {
                    self.writeV2VoiceProbeResult([
                        "stage": "history_message_not_found",
                        "http_status": response.status,
                        "bytes": response.body.count
                    ])
                    return
                }
                self.writeV2VoiceProbeResult(["stage": "history_message_found"])
                self.probeTTSMessage(messageID, prefix: "/api/voice/tts-stream", allowLegacyFallback: true)
            }
        }
    }

    private func findAssistantMessageID(_ value: Any) -> String? {
        if let object = value as? [String: Any] {
            if object["role"] as? String == "assistant" {
                for key in ["id", "message_id"] {
                    if let identifier = object[key] as? String, !identifier.isEmpty { return identifier }
                }
            }
            for key in ["messages", "history", "items", "results", "data", "result"] {
                if let child = object[key], let identifier = findAssistantMessageID(child) { return identifier }
            }
            for child in object.values {
                if let identifier = findAssistantMessageID(child) { return identifier }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let identifier = findAssistantMessageID(child) { return identifier }
            }
        }
        return nil
    }

    private func captureV2VoiceProbeRecord(_ record: [String: Any]) {
        guard didRunV2VoiceTTSProbe, !v2VoiceProbeRequestedTTS,
              let event = record["event"] as? String,
              let payload = record["payload"] as? [String: Any] else { return }
        guard !v2VoiceProbeUserIDs.isEmpty else {
            if v2VoiceProbePendingRecords.count < 64 { v2VoiceProbePendingRecords.append(record) }
            return
        }
        let parent = payload["reply_to_message_id"] as? String
            ?? payload["parent_message_id"] as? String
        guard (parent == nil || parent.map(v2VoiceProbeUserIDs.contains) == true),
              event == "delta.message_done" || event == "message.assistant",
              payload["display_text_ready"] as? Bool != false,
              let messageID = payload["message_id"] as? String
                ?? record["message_id"] as? String
                ?? payload["id"] as? String,
              !messageID.isEmpty else { return }
        v2VoiceProbeRequestedTTS = true
        probeTTSMessage(messageID, prefix: "/api/voice/tts-stream", allowLegacyFallback: true)
    }

    private func probeTTSMessage(_ messageID: String, prefix: String, allowLegacyFallback: Bool) {
        guard let encoded = messageID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            log("V2 voice TTS probe: invalid message identifier")
            writeV2VoiceProbeResult(["stage": "invalid_message_identifier"])
            return
        }
        performRequest(
            method: "GET",
            path: prefix + "?message_id=" + encoded,
            body: Data(),
            headers: [MuseHTTPHeader(name: "Accept", value: "audio/mpeg")]
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let response):
                self.log("V2 voice TTS probe \(prefix): HTTP \(response.status), \(response.body.count) bytes")
                self.writeV2VoiceProbeResult([
                    "stage": "tts_response",
                    "endpoint": prefix,
                    "http_status": response.status,
                    "bytes": response.body.count
                ])
                if !(200..<300).contains(response.status), allowLegacyFallback {
                    self.probeTTSMessage(messageID, prefix: "/voice/tts-stream", allowLegacyFallback: false)
                }
            case .failure(let error):
                self.log("V2 voice TTS probe \(prefix) failed: \(self.safeError(error))")
                self.writeV2VoiceProbeResult([
                    "stage": "tts_request_failed",
                    "endpoint": prefix
                ])
            }
        }
    }

    /// DEBUG-only, content-free result channel for physical-device capability checks.
    /// It intentionally stores no tokens, message IDs, prompts, or reply text.
    private func writeV2VoiceProbeResult(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? data.write(to: directory.appendingPathComponent("v2-voice-tts-probe.json"), options: .atomic)
    }
    #endif

    /// Reads a VM file in ranges, as the SDK's `display.draw_file` does: the daemon may send a whole
    /// reply in one frame, and a reply here is limited to 1 MiB. Completes on `queue`.
    func readVMFile(path: String, maxBytes: Int, completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            guard let encoded = path.addingPercentEncoding(withAllowedCharacters: Self.vmPathCharacters) else {
                completion(.failure(MuseVMFileError.status(0)))
                return
            }
            guard self.state == .registered, maxBytes > 0 else {
                completion(.failure(MuseRuntimeError.notConnected)); return
            }
            let legacy = "/fs/raw/\(encoded)"
            let generation = self.generation
            if !self.nativeFileRouteUnsupported, let native = MuseNativeGadgetAPI.filePath(path) {
                self.readVMRange(path: native, received: Data(), maxBytes: maxBytes,
                    serviceType: MuseGadgetRoute.serviceType, generation: generation,
                    fallbackPath: legacy, completion: completion)
            } else {
                self.readVMRange(path: legacy, received: Data(), maxBytes: maxBytes,
                    generation: generation, completion: completion)
            }
        }
    }

    private func readVMRange(
        path: String,
        received: Data,
        maxBytes: Int,
        serviceType: Int? = nil,
        generation: Int,
        fallbackPath: String? = nil,
        fallbackDocumentPath: String? = nil,
        expectedTotal: Int? = nil,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        guard self.generation == generation, state == .registered else {
            completion(.failure(MuseRuntimeError.connectionEnded)); return
        }
        let chunk = min(Self.vmFileChunkBytes, maxBytes - received.count + 1)
        guard chunk > 0 else { completion(.failure(MuseVMFileError.tooLarge)); return }
        performRequest(
            method: "GET",
            path: path,
            body: Data(),
            headers: [MuseHTTPHeader(name: "Range", value: "bytes=\(received.count)-\(received.count + chunk - 1)")],
            includeStandardHeaders: serviceType != nil,
            serviceType: serviceType
        ) { [weak self] result in
            guard let self else { return }
            guard self.generation == generation else {
                completion(.failure(MuseRuntimeError.connectionEnded)); return
            }
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let response):
                if received.isEmpty, serviceType != nil, MuseNativeGadgetAPI.routeUnavailable(response.status) {
                    self.nativeFileRouteUnsupported = true
                    if let fallbackDocumentPath {
                        self.readVMDocumentChunk(path: fallbackDocumentPath, offset: 0,
                                                 accumulated: Data(), completion: completion)
                        return
                    }
                    if let fallbackPath {
                        self.readVMRange(path: fallbackPath, received: Data(), maxBytes: maxBytes,
                                         generation: generation, completion: completion)
                        return
                    }
                }
                switch response.status {
                case 200 where received.isEmpty:
                    // The daemon ignored Range and sent the whole file.
                    completion(response.body.count <= maxBytes
                        ? .success(response.body)
                        : .failure(MuseVMFileError.tooLarge))
                case 206:
                    let total = received + response.body
                    if total.count > maxBytes {
                        completion(.failure(MuseVMFileError.tooLarge)); return
                    }
                    if serviceType != nil {
                        guard let range = MuseNativeGadgetAPI.rangeEnd(response.headers["content-range"],
                                offset: received.count, byteCount: response.body.count),
                              expectedTotal == nil || expectedTotal == range.total else {
                            completion(.failure(MuseRuntimeError.invalidResponse)); return
                        }
                        guard range.total <= maxBytes else {
                            completion(.failure(MuseVMFileError.tooLarge)); return
                        }
                        if range.end + 1 == range.total { completion(.success(total)); return }
                        self.readVMRange(path: path, received: total, maxBytes: maxBytes,
                            serviceType: serviceType, generation: generation,
                            expectedTotal: range.total, completion: completion)
                    } else if response.body.count < chunk {
                        completion(.success(total))
                    } else {
                        self.readVMRange(path: path, received: total, maxBytes: maxBytes,
                            generation: generation, completion: completion)
                    }
                case 416 where !received.isEmpty && serviceType == nil:
                    // Legacy route: file ended exactly on the last range.
                    completion(.success(received))
                default:
                    completion(.failure(MuseVMFileError.status(response.status)))
                }
            }
        }
    }

    #if os(macOS)
    private static let vmFileChunkBytes = 768 * 1024
    #else
    private static let vmFileChunkBytes = 256 * 1024
    #endif

    private static let vmPathCharacters: CharacterSet = {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~/")
        return allowed
    }()

    private func sendEncrypted(
        _ plaintext: Data,
        serviceType: Int? = nil,
        completion: @escaping () -> Void
    ) throws {
        guard let transport else { throw MuseNoiseError.invalidState }
        try sendBinary(transport.encrypt(plaintext, serviceType: serviceType), completion: completion)
    }

    private func sendBinary(_ data: Data, completion: @escaping () -> Void) throws {
        guard let webSocket else { throw MuseNoiseError.invalidState }
        outboundMessages.append(MuseOutboundMessage(
            data: data,
            generation: generation,
            socket: webSocket,
            completion: completion
        ))
        drainOutboundMessages()
    }

    private func drainOutboundMessages() {
        guard !isSendingMessage, let message = outboundMessages.first else { return }
        guard message.socket === webSocket, message.generation == generation else {
            outboundMessages.removeFirst()
            drainOutboundMessages()
            return
        }
        isSendingMessage = true
        message.socket.send(.data(message.data)) { [weak self] error in
            self?.queue.async {
                guard let self,
                      message.socket === self.webSocket,
                      message.generation == self.generation else { return }
                self.isSendingMessage = false
                if !self.outboundMessages.isEmpty { self.outboundMessages.removeFirst() }
                if let error { self.fail(.webSocketSend, "WebSocket send failed: \(self.safeError(error))", reconnect: true) }
                else {
                    message.completion()
                    self.drainOutboundMessages()
                }
            }
        }
    }

    private func receiveBinary(completion: @escaping (Result<Data, Error>) -> Void) {
        guard let webSocket else { completion(.failure(MuseNoiseError.invalidState)); return }
        let socket = webSocket
        let receiveGeneration = generation
        webSocket.receive { [weak self] result in
            self?.queue.async {
                guard let self, socket === self.webSocket, receiveGeneration == self.generation else { return }
                completion(result.flatMap { message in
                    switch message {
                    case .data(let data): return .success(data)
                    case .string: return .failure(MuseWireError.malformed)
                    @unknown default: return .failure(MuseWireError.malformed)
                    }
                })
            }
        }
    }

    private func schedulePing() {
        ping?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sendPing() }
        ping = work
        queue.asyncAfter(deadline: .now() + 20, execute: work)
    }

    /// A pong that never comes means a dead connection: URLSession does not time a ping out by
    /// itself, so without this a dropped link could hang for minutes (the ESP32's 481743f).
    private func sendPing() {
        guard let socket = webSocket else { return }
        let pingGeneration = generation
        pingTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, socket === self.webSocket, pingGeneration == self.generation else { return }
            self.connectivity.note("ping_timeout")
            self.fail(.pingTimeout, "Muse VM ping timed out", reconnect: true)
            self.checkInternet()
        }
        pingTimeout = timeout
        queue.asyncAfter(deadline: .now() + Self.pingTimeoutSeconds, execute: timeout)
        socket.sendPing { [weak self] error in
            self?.queue.async {
                guard let self, socket === self.webSocket, pingGeneration == self.generation else { return }
                self.pingTimeout?.cancel()
                self.pingTimeout = nil
                if let error {
                    self.fail(.pingFailed, "Muse VM ping failed: \(self.safeError(error))", reconnect: true)
                    self.checkInternet()
                } else { self.schedulePing() }
            }
        }
    }

    static let pingTimeoutSeconds: TimeInterval = 15

    func stopPathMonitor() { pathMonitor.cancel() }

    private func fail(
        _ reason: MuseRuntimeFailure,
        _ message: String,
        reconnect shouldReconnect: Bool,
        floor: TimeInterval = 0
    ) {
        let willRetry = shouldReconnect && credentials != nil
        DispatchQueue.main.async { [weak self] in self?.onDiagnosticFailure?(reason, willRetry) }
        log(message)
        // The reason with its error codes, and how long the session lasted after registering.
        let lasted = registeredAt.map { " after=\(Int(Date().timeIntervalSince($0)))s" } ?? ""
        connectivity.note("fail: " + reason.rawValue + lasted)
        state = .failed(message)
        if let registeredAt, Date().timeIntervalSince(registeredAt) >= Self.healthySession {
            reconnectFailures = 0
        }
        registeredAt = nil
        resetConnection()
        guard willRetry else { return }
        let generation = self.generation
        let work = DispatchWorkItem { [weak self] in self?.fetchVM(generation: generation) }
        reconnect = work
        let delay = Self.reconnectDelay(failures: reconnectFailures, floor: floor)
        reconnectFailures += 1
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 2, 4, 8 ... up to 60 seconds, matching the SDK's service loop.
    static func reconnectDelay(failures: Int, floor: TimeInterval = 0) -> TimeInterval {
        max(min(2 * pow(2, Double(min(failures, 16))), 60), floor)
    }

    private func resetConnection() {
        reconnect?.cancel()
        reconnect = nil
        ping?.cancel()
        ping = nil
        pingTimeout?.cancel()
        pingTimeout = nil
        connectTimeout?.cancel()
        connectTimeout = nil
        upgradeWatchdog?.cancel()
        upgradeWatchdog = nil
        let socket = webSocket
        webSocket = nil
        socket?.cancel(with: .goingAway, reason: nil)
        handshake = nil
        transport = nil
        registerID = ""
        nativeFileRouteUnsupported = false
        advertisedCommands.removeAll()
        controlDecoder = MuseControlMessageDecoder()
        invokes.advanceSession()
        outboundMessages.removeAll()
        isSendingMessage = false
        nextStreamID = 2
        chatSubscriptionID = nil
        chatDecoder = MuseNDJSONDecoder()
        let streams = duplexStreams
        duplexStreams.removeAll()
        for handlers in streams.values { handlers.onClose(MuseRuntimeError.connectionEnded) }
        let requests = pendingRequests
        pendingRequests.removeAll()
        for request in requests.values {
            request.timeout.cancel()
            request.completion(.failure(MuseRuntimeError.connectionEnded))
        }
    }

    private func activeSession() -> URLSession {
        if let session { return session }
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        let created = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        session = created
        return created
    }

    private func recycleSession() {
        session?.invalidateAndCancel()
        session = nil
    }

    private func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
        #if os(iOS)
        MuseCallProfiler.shared.event(cat: "runtime", name: "log", detail: message)
        #endif
        DispatchQueue.main.async { self.onLog?(message) }
    }

    /// The error's type, and for a system error its domain and code, never its message.
    private func safeError(_ error: Error) -> String {
        let ns = error as NSError
        let typeName = String(describing: type(of: error))
        guard ns.domain != typeName, !ns.domain.isEmpty else { return typeName }
        var text = "\(typeName) \(ns.domain) \(ns.code)"
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " < \(underlying.domain) \(underlying.code)"
        }
        if let socket = webSocket, socket.closeCode != .invalid {
            text += " ws_close=\(socket.closeCode.rawValue)"
        }
        return text
    }
}

extension MuseRuntime: URLSessionWebSocketDelegate {
    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        queue.async {
            guard webSocketTask === self.webSocket else { return }
            self.upgradeWatchdog?.cancel()
            self.upgradeWatchdog = nil
            self.beginHandshake()
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        queue.async {
            guard webSocketTask === self.webSocket, self.credentials != nil else { return }
            self.fail(.webSocketClosed, "Muse VM closed the connection: ws_close=\(closeCode.rawValue) reason_bytes=\(reason?.count ?? 0)", reconnect: true)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        queue.async {
            guard task === self.webSocket, self.credentials != nil else { return }
            let http = task.response as? HTTPURLResponse
            let resolution = http?.value(forHTTPHeaderField: "x-hatch-resolution-status")
            var detail = "Muse VM WebSocket failed"
            if let httpStatus = http?.statusCode { detail += " http=\(httpStatus)" }
            if let resolution {
                detail += " hatch=\(resolution)"
            }
            if let error { detail += ": \(self.safeError(error))" }
            self.connectivity.note(http.map { "ws_http_\($0.statusCode)" } ?? "ws_error")
            self.triggerVMWakeIfNeeded(httpStatus: http?.statusCode)
            self.recycleSession()
            self.fail(.webSocketFailed, detail, reconnect: true)
            self.checkInternet()
        }
    }

    private func triggerVMWakeIfNeeded(httpStatus: Int?) {
        let schedule = wakeSchedule
        guard let credentials, let vmID = currentVMID,
              schedule.begin(vmID, status: httpStatus, now: ProcessInfo.processInfo.systemUptime) else { return }
        connectivity.note("vm_wake")
        api.wakeVM(vmID: vmID, credentials: credentials) { [weak self] result in
            self?.queue.async {
                guard let self, self.wakeSchedule === schedule else { return }
                let response = try? result.get()
                guard schedule.finish(vmID, response: response, now: ProcessInfo.processInfo.systemUptime) else { return }
                if let response {
                    self.log("VM wake: HTTP \(response.statusCode)")
                } else {
                    self.log("VM wake failed")
                }
            }
        }
    }
}
