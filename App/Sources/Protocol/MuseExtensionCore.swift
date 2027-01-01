import Foundation
import CoreFoundation

enum MuseExtensionError: Error, Equatable {
    case invalid, unsupported, limit, stale, disabled, uncertain
}

/// An extension must be locally enabled AND have a verified adapter before exposure to Muse.
enum MuseExtension: String, CaseIterable, Codable, Hashable {
    case gadgetAPI, replyOptions, nativeApps, wasmApps, wakeWord, duplexAudio
    case proxy, bleRelay, offlineVoice, mirror, commandGuard, avatarSync, newNodeID
    case capabilityDiscovery, networkRecovery, audioRoute, feedbackPush
}
struct MuseExtensionGate {
    private let enabled: Set<MuseExtension>
    private let supported: Set<MuseExtension>
    init(enabled: Set<MuseExtension> = [], supported: Set<MuseExtension> = []) {
        self.enabled = enabled
        self.supported = supported
    }
    func allows(_ feature: MuseExtension) -> Bool {
        enabled.contains(feature) && supported.contains(feature)
    }
}

/// Identifiers of an established pairing are immutable; only a genuinely new pairing may opt in.
enum MuseNodeIdentity {
    static func resolve(mac: String, stored: String?, hasCredentials: Bool, newPrefix: Bool) throws -> String {
        guard mac.range(of: #"^[0-9a-f]{2}(:[0-9a-f]{2}){5}$"#, options: .regularExpression) != nil else {
            throw MuseExtensionError.invalid
        }
        let suffix = String(mac.replacingOccurrences(of: ":", with: "").suffix(6))
        let old = "homelink-" + suffix
        let new = "gadget-" + suffix
        if let stored {
            guard stored == old || stored == new else { throw MuseExtensionError.invalid }
            return stored
        }
        return hasCredentials || !newPrefix ? old : new
    }
}

/// API routes are not arbitrary external URLs. The caller must use the Gadget service, not the
/// daemon service, and must bind responses to the active pairing generation.
enum MuseGadgetRoute {
    static let serviceType = 6
    static let control = "/api/gadget/control"
    static let identity = "/api/gadget/identity"
    static let me = "/api/gadget/me"
    static func avatar(_ path: String) -> Bool {
        guard path.utf8.count <= 511,
              path.hasPrefix("/api/gadget/identity/avatar?"),
              let url = URLComponents(string: path),
              url.scheme == nil, url.host == nil, url.user == nil, url.password == nil,
              url.fragment == nil, url.percentEncodedPath == "/api/gadget/identity/avatar",
              let query = url.percentEncodedQuery, !query.isEmpty,
              !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return true
    }
}

/// The verified Gadget API is main-chat scoped and home-relative. Keep the
/// richer daemon sessions for side chats, widgets, approvals and video.
enum MuseSpeechFormat: String {
    case pcm16, mp3
    var contentType: String {
        switch self {
        case .pcm16: return "audio/L16;rate=24000;channels=1"
        case .mp3: return "audio/mpeg"
        }
    }
}

enum MuseNativeGadgetAPI {
    static let mainEvents = "/api/gadget/chat/events"
    static let speak = "/api/gadget/voice/speak"
    static func mainHistory(limit: Int) -> String {
        "/api/gadget/chat/history?limit=\(min(max(limit, 1), 50))"
    }

    /// Only home-relative paths. Do not reinterpret absolute legacy paths,
    /// hidden directories, traversal, or external URLs as a Gadget API path.
    static func filePath(_ path: String) -> String? {
        guard !path.isEmpty, path.utf8.count <= 1024, !path.hasPrefix("/"),
              !path.contains("\\"), !path.contains("://"),
              path.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~/"))
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return "/api/gadget/files?path=" + encoded
    }

    static func documentWritePath(_ path: String) -> String? {
        guard path.hasPrefix("pal-again-documents/"), let result = filePath(path) else { return nil }
        return result + "&overwrite=true&create_parent=true"
    }

    /// Retry the old API only for an explicit unsupported-method response.
    /// Never replay a write on a timeout or a denial, or treat a missing file
    /// (404) as proof that the entire endpoint is unavailable.
    static func routeUnavailable(_ status: Int) -> Bool { status == 405 || status == 501 }

    static func speechBody(_ text: String, format: MuseSpeechFormat = .pcm16) -> Data? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 1000,
              clean.unicodeScalars.allSatisfy({ $0.value >= 32 || $0 == "\n" || $0 == "\t" }) else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["text": clean, "format": format.rawValue, "stream": true])
    }

    /// An API success is not necessarily playable audio.
    static func validSpeechPCM(contentType: String?, bytes: Data) -> Bool {
        guard let contentType else { return false }
        let fields = contentType.lowercased().split(separator: ";").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return fields.first == "audio/l16" && fields.contains("rate=24000") &&
            fields.contains("channels=1") && !bytes.isEmpty && bytes.count % 2 == 0 &&
            bytes.count <= 2 * 1024 * 1024
    }

    /// Prefer the self-describing MPEG stream for playback. The SDK's raw PCM
    /// stream has no WAV container; do not guess its byte order on iOS.
    static func validSpeechMP3(contentType: String?, bytes: Data) -> Bool {
        guard contentType?.lowercased().split(separator: ";").first?
            .trimmingCharacters(in: .whitespaces) == "audio/mpeg",
            bytes.count >= 3, bytes.count <= 2 * 1024 * 1024 else { return false }
        let prefix = Array(bytes.prefix(3))
        return prefix == [0x49, 0x44, 0x33] || (prefix[0] == 0xff && (prefix[1] & 0xe0) == 0xe0)
    }

    /// Accept a coherent range only. A changed/truncated file is not a
    /// successfully downloaded asset. The caller checks its total size budget.
    static func rangeEnd(_ value: String?, offset: Int, byteCount: Int) -> (end: Int, total: Int)? {
        guard let value, value.hasPrefix("bytes "), offset >= 0, byteCount > 0 else { return nil }
        let pair = value.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard pair.count == 2, let total = Int(pair[1]), total > 0 else { return nil }
        let bounds = pair[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let start = Int(bounds[0]), let end = Int(bounds[1]),
              start == offset, end >= start, end < total,
              end - start == byteCount - 1 else { return nil }
        return (end, total)
    }
}

enum MuseAvatarAnimationName {
    static func canonical(_ value: String) -> String? {
        let name = value.lowercased()
        switch name {
        case "working": return "thinking"
        case "talking": return "speaking"
        default: break
        }
        return name.range(of: "^[a-z0-9_-]{1,32}$", options: .regularExpression) == nil ? nil : name
    }
}

struct MuseGadgetRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data?
    init(method: String, path: String, headers: [String: String] = [:], body: Data? = nil) throws {
        let valid = (method == "GET" && ([MuseGadgetRoute.identity, MuseGadgetRoute.me].contains(path) || MuseGadgetRoute.avatar(path)))
            || (method == "POST" && path == MuseGadgetRoute.control)
        guard valid, (body?.count ?? 0) <= 64 * 1024 else { throw MuseExtensionError.invalid }
        self.method = method; self.path = path; self.headers = headers; self.body = body
    }
}
struct MuseGadgetResponse {
    let status: Int
    let headers: [String: String]
    let body: Data
}
protocol MuseGadgetTransport {
    // The implementation binds requests to the active pairing and owns Noise stream framing.
    func request(_ request: MuseGadgetRequest) async throws -> MuseGadgetResponse
}

struct MuseAvatarReference: Equatable {
    let path: String
    let revision: String?
    let etag: String?
    init(path: String, revision: String?, etag: String?) throws {
        guard MuseGadgetRoute.avatar(path) else { throw MuseExtensionError.invalid }
        self.path = path
        self.revision = revision
        self.etag = Self.strongETag(etag)
    }

    static func strongETag(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 256, value.hasPrefix("\""), value.hasSuffix("\""),
              value.count >= 2, !value.dropFirst().dropLast().contains("\""),
              value.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value != 127 }) else { return nil }
        return value
    }
    func conditionalHeaders(for nextPath: String) -> [String: String] {
        guard path == nextPath, let etag else { return [:] }
        return ["If-None-Match": etag]
    }
    func acceptsRange(etag candidate: String?) -> Bool {
        guard let etag else { return false }
        return Self.strongETag(candidate) == etag
    }
    static func retryDelay(_ header: String?) -> TimeInterval {
        let seconds = header.flatMap(Double.init) ?? 5
        return seconds.isFinite ? min(60, max(2, seconds)) : 5
    }
    static func rendition(for pixels: Int, sizes: [Int]) -> Int? {
        let available = sizes.filter { (1...4096).contains($0) }.sorted()
        return available.first(where: { $0 >= pixels }) ?? available.last
    }
}

struct MuseGadgetAvatarIdentity: Equatable {
    let revision: String?
    let stillPath: String?
    let animationPaths: [String: String]

    static func parse(_ data: Data, preferDark: Bool = false) -> MuseGadgetAvatarIdentity? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["ok"] as? Bool == true,
              let result = root["result"] as? [String: Any] else { return nil }
        let revision = (result["updated_ms"] as? NSNumber).flatMap { number -> String? in
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let value = number.doubleValue
            guard value >= 0, value < 9_007_199_254_740_992, value.rounded() == value else { return nil }
            return String(format: "%.0f", value)
        }

        var stillPath: String?
        if let avatar = result["avatar"] as? [String: Any],
           let image = avatar["image"] as? [String: Any] {
            let candidate = preferDark
                ? (image["dark"] as? String).flatMap(validAvatarPath) ?? (image["light"] as? String).flatMap(validAvatarPath)
                : (image["light"] as? String).flatMap(validAvatarPath) ?? (image["dark"] as? String).flatMap(validAvatarPath)
            if let candidate {
                #if os(iOS)
                // Both layouts share a cache. Modern needs the full image even after a mode switch.
                stillPath = candidate
                #else
                stillPath = stillRenditionPath(candidate, avatar: avatar)
                #endif
            }
        }

        var animationPaths: [String: String] = [:]
        if let avatar = result["avatar"] as? [String: Any],
           let variants = avatar["video_variants"] as? [String: Any] {
            for (rawName, value) in variants {
                guard let name = MuseAvatarAnimationName.canonical(rawName),
                      let appearances = value as? [String: Any] else { continue }
                let path = preferDark
                    ? (appearances["dark"] as? String).flatMap(validAvatarPath) ?? (appearances["light"] as? String).flatMap(validAvatarPath)
                    : (appearances["light"] as? String).flatMap(validAvatarPath) ?? (appearances["dark"] as? String).flatMap(validAvatarPath)
                if let path { animationPaths[name] = path }
            }
        }
        return MuseGadgetAvatarIdentity(
            revision: revision,
            stillPath: stillPath,
            animationPaths: animationPaths
        )
    }

    private static func validAvatarPath(_ path: String) -> String? {
        MuseGadgetRoute.avatar(path) ? path : nil
    }

    private static func stillRenditionPath(_ path: String, avatar: [String: Any]) -> String {
        guard let renditions = avatar["still_renditions"] as? [String: Any],
              let formats = renditions["formats"] as? [String],
              formats.contains("webp"),
              let sizes = renditions["sizes"] as? [Int],
              let size = MuseAvatarReference.rendition(for: 512, sizes: sizes) else { return path }
        let candidate = "\(path)&size=\(size)&format=webp"
        return candidate.utf8.count <= 511 && MuseGadgetRoute.avatar(candidate) ? candidate : path
    }
}

enum MuseRedirectPolicy {
    static func allows(from: URL, to: URL, method: String, status: Int, hops: Int) -> Bool {
        func origin(_ url: URL) -> String? {
            guard let scheme = url.scheme?.lowercased(), ["https", "wss"].contains(scheme),
                  let host = url.host?.lowercased(), url.user == nil, url.password == nil else { return nil }
            return "\(scheme)://\(host):\(url.port ?? 443)"
        }
        guard hops >= 0, hops < 5, let a = origin(from), a == origin(to),
              [301, 302, 303, 307, 308].contains(status) else { return false }
        return ["GET", "HEAD"].contains(method.uppercased()) || [307, 308].contains(status)
    }
}
enum MuseProxyKind: String, Codable { case httpConnect, socks5 }
struct MuseProxyProfile: Codable, Equatable {
    let kind: MuseProxyKind
    let host: String
    let port: Int
    let credentialReference: UUID?
    init(kind: MuseProxyKind, host: String, port: Int, credentialReference: UUID? = nil) throws {
        guard !host.isEmpty, host.utf8.count <= 253, (1...65535).contains(port),
              host.range(of: #"^[A-Za-z0-9.:\-]+$"#, options: .regularExpression) != nil else {
            throw MuseExtensionError.invalid
        }
        self.kind = kind; self.host = host; self.port = port; self.credentialReference = credentialReference
    }
}
enum MuseNetworkRoute: Equatable { case directLAN, directCloud, proxy(MuseProxyProfile) }
enum MuseNetworkPolicy {
    // LAN must be explicitly classified by the caller, not guessed from a server-supplied URL.
    static func route(isLAN: Bool, proxy: MuseProxyProfile?) -> MuseNetworkRoute {
        if isLAN { return .directLAN }
        return proxy.map(MuseNetworkRoute.proxy) ?? .directCloud
    }
}

/// Preserves original labels and associates each question with the exact chat/message/widget.
struct MuseReplyQuestion: Equatable {
    let chatID: String
    let messageID: String
    // Only local matching uses the bare ID. Echo the widget host exactly as received.
    let serverMessageID: String
    let widgetID: String
    let title: String
    let choices: [String]
    var baseVersion: Int?
    private(set) var selectedText: String?
    private(set) var hasSelection: Bool
    init(chatID: String, messageID: String, widget: [String: Any], fallbackTitle: String) throws {
        func object(_ value: Any?) -> [String: Any]? {
            if let dict = value as? [String: Any] { return dict }
            guard let raw = value as? String, raw.utf8.count <= 8192,
                  let data = raw.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            return dict
        }
        func version(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let raw = number.doubleValue
            guard raw >= 0, raw <= 9_007_199_254_740_991, raw.rounded() == raw else { return nil }
            return number.intValue
        }
        guard widget["kind"] as? String == "option",
              let id = (widget["id"] ?? widget["widget_id"]) as? String,
              !chatID.isEmpty, !messageID.isEmpty, !id.isEmpty,
              [chatID, messageID, id].allSatisfy({ $0.utf8.count <= 256 }),
              let data = object(widget["data"]), let choices = data["options"] as? [String],
              (1...8).contains(choices.count),
              choices.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 191 }) else {
            throw MuseExtensionError.invalid
        }
        let title = (widget["title"] as? String) ?? (data["title"] as? String) ?? ""
        let state = object(widget["state"])
        let stateData = object(state?["data"]) ?? state ?? [:]
        let selected = stateData["selectedText"] as? String
        guard let key = MuseReplyText.id(messageID) else { throw MuseExtensionError.invalid }
        self.chatID = chatID
        self.messageID = key
        self.serverMessageID = messageID
        self.widgetID = id
        self.title = String((title.isEmpty ? fallbackTitle : title).prefix(2048))
        self.choices = choices
        self.baseVersion = version(widget["state_version"]) ?? version(widget["version"])
            ?? version(state?["version"])
        self.selectedText = selected.flatMap { choices.contains($0) ? $0 : nil }
        self.hasSelection = selected?.isEmpty == false
    }

    mutating func updateState(_ state: [String: Any]) {
        let data = (state["data"] as? [String: Any]) ?? state
        if let number = state["version"] as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue >= 0, number.doubleValue <= 9_007_199_254_740_991,
           number.doubleValue.rounded() == number.doubleValue {
            baseVersion = number.intValue
        }
        if let selected = data["selectedText"] as? String, !selected.isEmpty {
            hasSelection = true
            selectedText = choices.contains(selected) ? selected : nil
        }
    }

    mutating func preserveState(from previous: MuseReplyQuestion) {
        guard previous.hasSelection else { return }
        hasSelection = true
        selectedText = previous.selectedText
        if let version = previous.baseVersion, version > (baseVersion ?? -1) { baseVersion = version }
    }
}
struct MuseReplySelection {
    let label: String
    let messageOrigin: [String: Any]
    let stateMutation: [String: Any]?
}
struct MuseReplySelectionGate {
    private(set) var question: MuseReplyQuestion
    private(set) var submitted = false
    init(question: MuseReplyQuestion) { self.question = question }
    mutating func select(index: Int, chatID: String) throws -> MuseReplySelection {
        guard chatID == question.chatID, question.choices.indices.contains(index), !submitted else {
            throw MuseExtensionError.stale
        }
        submitted = true // An ambiguous acknowledgement cannot authorize a second send.
        let label = question.choices[index]
        let origin: [String: Any] = [
            "kind": "options_widget", "widget_id": question.widgetID,
            "message_id": question.serverMessageID, "option_index": index,
            "interaction_id": UUID().uuidString.lowercased()
        ]
        let mutation: [String: Any]? = question.baseVersion.map { version in
            ["widget_id": question.widgetID, "base_version": version,
             "mutation_id": UUID().uuidString.lowercased(), "state": ["selectedText": label]]
        }
        return MuseReplySelection(label: label, messageOrigin: origin, stateMutation: mutation)
    }
}

/// A local native document format. It is deliberately not an upstream WASM manifest.
struct MuseNativeApp: Codable, Equatable, Identifiable {
    struct Element: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case text, timer, progress, button, gauge }
        let id: String
        let kind: Kind
        let title: String
        let value: Double?
    }
    let id: String
    let title: String
    let elements: [Element]
    static func decode(_ data: Data) throws -> MuseNativeApp {
        guard data.count <= 64 * 1024 else { throw MuseExtensionError.limit }
        let app = try JSONDecoder().decode(Self.self, from: data)
        guard validID(app.id), !app.title.isEmpty, app.title.utf8.count <= 256,
              (1...32).contains(app.elements.count),
              Set(app.elements.map(\.id)).count == app.elements.count,
              app.elements.allSatisfy({ validID($0.id) && $0.title.utf8.count <= 2048 && ($0.value?.isFinite ?? true) }) else {
            throw MuseExtensionError.invalid
        }
        return app
    }
    static func validID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil
    }
}
struct MuseNativeAppSession {
    let app: MuseNativeApp
    private(set) var values: [String: Double] = [:]
    private(set) var running = true
    init(app: MuseNativeApp) {
        self.app = app
        for element in app.elements { values[element.id] = element.value ?? 0 }
    }
    mutating func update(id: String, value: Double) throws {
        guard running, values[id] != nil, value.isFinite else { throw MuseExtensionError.invalid }
        values[id] = value
    }
    mutating func stop() { running = false }
}

/// A bounded, owner-scoped outbox. No automatic retry after an ambiguous transmission.
struct MuseVoiceOutbox: Codable {
    struct Entry: Codable, Equatable, Identifiable {
        enum State: String, Codable, Equatable { case pending, sending, uncertain }
        let id: UUID
        let chatID: String
        let wav: Data
        let durationSeconds: Int
        var state: State
    }
    let pairingID: String
    private(set) var entries: [Entry] = []
    static let maxBytes = 8 * 1024 * 1024
    static let maxEntries = 16
    init(pairingID: String) {
        self.pairingID = pairingID
    }

    mutating func enqueue(chatID: String, wav: Data, durationSeconds: Int) throws -> UUID {
        guard chatID.utf8.count <= 256, wav.count >= 44,
              (1...600).contains(durationSeconds),
              wav.prefix(4) == Data("RIFF".utf8), wav.dropFirst(8).prefix(4) == Data("WAVE".utf8) else {
            throw MuseExtensionError.invalid
        }
        guard entries.count < Self.maxEntries, wav.count <= Self.maxBytes,
              entries.reduce(0, { $0 + $1.wav.count }) <= Self.maxBytes - wav.count else {
            throw MuseExtensionError.limit
        }
        let id = UUID()
        entries.append(Entry(id: id, chatID: chatID, wav: wav, durationSeconds: durationSeconds, state: .pending))
        return id
    }
    mutating func begin(id: UUID, pairingID: String) throws -> Entry {
        guard pairingID == self.pairingID, let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].state == .pending else { throw MuseExtensionError.stale }
        entries[index].state = .sending
        return entries[index]
    }
    mutating func finish(id: UUID, acknowledged: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id && $0.state == .sending }) else { return }
        if acknowledged { entries.remove(at: i) } else { entries[i].state = .uncertain }
    }
    mutating func recoverInterruptedSends() -> Bool {
        var recovered = false
        for i in entries.indices where entries[i].state == .sending {
            entries[i].state = .uncertain
            recovered = true
        }
        return recovered
    }

    mutating func remove(id: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].state != .sending else { throw MuseExtensionError.stale }
        entries.remove(at: index)
    }

    mutating func clear() { entries.removeAll() }
}

enum MuseExtensionPermission: String, Codable, Hashable {
    case chatRead, chatSend, localFiles, sensors, audio, remoteInput
}
struct MuseCapabilityDescriptor: Codable, Equatable {
    let name: String
    let operations: [String]
    let permission: MuseExtensionPermission?
}
struct MuseCapabilityRegistry {
    private(set) var devices: [MuseCapabilityDescriptor] = []
    mutating func register(_ device: MuseCapabilityDescriptor) throws {
        guard MuseNativeApp.validID(device.name), (1...16).contains(device.operations.count),
              device.operations.allSatisfy(MuseNativeApp.validID),
              devices.count < 32, !devices.contains(where: { $0.name == device.name }) else {
            throw MuseExtensionError.invalid
        }
        devices.append(device)
    }
    func available(granted: Set<MuseExtensionPermission>) -> [MuseCapabilityDescriptor] {
        devices.filter { $0.permission.map(granted.contains) ?? true }
    }
}
enum MuseCommandDecision: String, Codable { case allow, confirm, block }
struct MuseExtensionCommandPolicy {
    let rules: [String: MuseCommandDecision]
    func evaluate(_ name: String, registered: Set<String>) -> MuseCommandDecision {
        guard registered.contains(name) else { return .block }
        return rules[name] ?? .confirm
    }
}

protocol MuseWakeWordDetector: AnyObject {
    // PCM format and preprocessing belong to the selected model adapter.
    func reset()
    func consumePCM(_ pcm: Data) throws -> Bool
}
protocol MuseDuplexAudioProcessor: AnyObject {
    func reset()
    func speakerReference(_ pcm: Data)
    func processMicrophone(_ pcm: Data) throws -> Data
}
protocol MuseRelayTransport: AnyObject {
    // A relay must establish an authenticated session before transferring bytes.
    func send(_ payload: Data) async throws
    func close()
}
enum MuseMirrorInput: Codable, Equatable {
    case tap(x: Double, y: Double)
    case text(String)
    var valid: Bool {
        switch self {
        case .tap(let x, let y): return x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y)
        case .text(let text): return text.utf8.count <= 1024
        }
    }
}

/// Public reply semantics shared by live chat and history (Muse SDK #807).
enum MuseReplyText {
    static func id(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let prefix = "assistant-msg-"
        let key = raw.hasPrefix(prefix) ? String(raw.dropFirst(prefix.count)) : raw
        return key.isEmpty ? nil : key
    }

    static func isCommentary(_ block: [String: Any]) -> Bool {
        (block["recipient"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "commentary"
    }

    // nil means no update. An explicit empty string clears even a streamed draft.
    static func publicText(_ payload: [String: Any], id key: String) -> String? {
        if let display = payload["display_text"] as? String { return display }
        if let transcript = payload["transcript"] as? String { return transcript }
        guard let transcript = payload["transcript"] as? [String: Any],
              let rows = transcript["messages"] as? [Any],
              let row = rows.compactMap({ $0 as? [String: Any] }).last(where: {
                  $0["role"] as? String == "assistant" && id($0["id"] as? String) == key
              }), let blocks = row["content"] as? [Any] else { return nil }
        return blocks.compactMap { item -> String? in
            guard let block = item as? [String: Any], block["type"] as? String == "text",
                  !isCommentary(block), let text = block["text"] as? String, !text.isEmpty else { return nil }
            return text
        }.joined(separator: "\n")
    }

    static func update(text: String, done: Bool, name: String, key: String,
                       payload: [String: Any]) -> (text: String, done: Bool) {
        if name == "delta.text_append", !done, let delta = payload["text"] as? String {
            return (text + clean(delta), false)
        }
        guard name == "message.assistant" || (name == "delta.message_done" && !done) else { return (text, done) }
        let ready = name == "delta.message_done" || payload["display_text_ready"] as? Bool != false
        let content = payload["content"] as? String
        let final = publicText(payload, id: key) ?? content.flatMap { $0.isEmpty ? nil : $0 }
        if let final, ready || (!done && !final.isEmpty) { return (clean(final), ready) }
        return (text, ready || done)
    }

    static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            scalar == "\t" || scalar == "\n" || (scalar.value >= 0x20 && !(0x7f...0x9f).contains(scalar.value))
        }))
    }
}

/// Swift adaptation of Meta SDK 8dc5508 mg_subtitle_ref.split_words and
/// muse_subs_core wrap / scroll_end. Chat gives cumulative text, not BLE frame cues.
struct MuseCallBand {
    static func words(_ text: String, offset: Int = 0, maxWordsBytes: Int = 266) -> [(Int, String)] {
        let bytes = Array(text.utf8)
        guard offset >= 0, offset < bytes.count, bytes[offset] & 0xc0 != 0x80 else { return [] }
        let limit = max(4, min(255, maxWordsBytes - 11))
        var result = [(Int, String)]()
        var start = offset
        var space = false
        for i in offset...bytes.count {
            let separator = i < bytes.count && [9, 10, 13, 32].contains(bytes[i])
            if i == bytes.count || (space && !separator) {
                while start < i {
                    var end = min(i, start + limit)
                    while end < i && bytes[end] & 0xc0 == 0x80 { end -= 1 }
                    result.append((start, String(decoding: bytes[start..<end], as: UTF8.self)))
                    start = end
                }
            }
            space = separator
        }
        return result
    }

    static func wrap(_ text: String, fits: (String) -> Bool) -> [String] {
        var lines = [String]()
        var line = ""
        var separator = ""
        for (_, word) in words(text) {
            let body = word.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { separator = " "; continue }
            let candidate = line + (line.isEmpty ? "" : separator) + body
            if fits(candidate) { line = candidate }
            else {
                if !line.isEmpty { lines.append(line) }
                line = ""
                for character in body {
                    if !line.isEmpty && !fits(line + String(character)) {
                        lines.append(line)
                        line = ""
                    }
                    line.append(character)
                }
            }
            separator = word.last?.isWhitespace == true ? " " : ""
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    private var id: String?
    private var source = ""
    private var lines = [String]()
    private var end = 0
    private var received = Date.distantPast
    private var advanced = Date.distantPast
    private var waitingForAudio = false
    private var lastPlayback = Date.distantPast
    private var expired = false
    private var final = false
    private var retired = [String]()

    mutating func receive(_ text: String, id: String, done: Bool, waitForAudio: Bool,
                          now: Date, fits: (String) -> Bool) {
        guard !text.isEmpty, !retired.contains(id) else { return }
        if self.id != id {
            if let old = self.id {
                retired.append(old)
                if retired.count > 64 { retired.removeFirst() }
            }
            self.id = id
            end = 0
            advanced = .distantPast
            source = ""
            waitingForAudio = waitForAudio
            lastPlayback = .distantPast
            final = false
        }
        final = final || done
        guard text != source else { return }
        source = text
        expired = false
        lines = Self.wrap(text, fits: fits)
        if lines.count < end { end = lines.count; advanced = now }
        received = now
    }

    mutating func visible(now: Date, playing: Bool, holdDuringPlayback: Bool = false) -> String? {
        guard !lines.isEmpty, !expired else { return nil }
        if waitingForAudio {
            guard playing, now.timeIntervalSince(received) < 15 else { return nil }
            waitingForAudio = false
        }
        if holdDuringPlayback && playing { lastPlayback = now }
        // Meta spaces bursts by >=150ms. Without word timestamps allow reading
        // time proportional to the length of each new line in a server burst.
        let interval = end == 0 ? 0 : max(0.15, min(1.8, Double(lines[end - 1].count) / 18))
        if end < lines.count && now.timeIntervalSince(advanced) >= interval {
            end += 1
            advanced = now
        }
        guard end > 0 else { return nil }
        if end == lines.count && now.timeIntervalSince(max(received, advanced, lastPlayback)) >= (final ? 3 : 4.5) {
            expired = true
            return nil
        }
        return lines[max(0, end - 2)..<end].joined(separator: "\n")
    }
}

/// A local Modern request can have several cumulative reply snapshots.
/// Keep the full pending text outside the bounded two-line presentation model.
struct MuseChatCaptionStream {
    private var order: [String] = []
    private var parts: [String: String] = [:]
    private var band = MuseCallBand()

    mutating func receive(id: String, text: String, done: Bool, now: Date, fits: (String) -> Bool) {
        guard !text.isEmpty else { return }
        if parts[id] == nil { order.append(id) }
        parts[id] = text
        let joined = order.compactMap { parts[$0] }.joined(separator: " ")
        band.receive(joined, id: "request", done: done && id == order.last,
                     waitForAudio: false, now: now, fits: fits)
    }

    mutating func visible(now: Date) -> String? {
        band.visible(now: now, playing: false)
    }
}

/// Ephemeral display-only subtitle, never persisted to chat history or sent to Muse.
struct MuseModernSubtitle: Equatable {
    private(set) var text = ""
    private var updatedAt: Date?
    static let lifetime: TimeInterval = 15

    mutating func replace(_ raw: String, now: Date = Date()) {
        // Keep the latest words; preserve complete Unicode graphemes and bound the overlay.
        let clean = MuseReplyText.clean(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let next = String(clean.suffix(360))
        guard next != text else { return } // Duplicate final packets must not revive old subtitles.
        text = next
        updatedAt = next.isEmpty ? nil : now
    }

    mutating func clear() {
        text = ""
        updatedAt = nil
    }

    func visibleText(now: Date = Date()) -> String? {
        guard let updatedAt, !text.isEmpty,
              now.timeIntervalSince(updatedAt) >= 0,
              now.timeIntervalSince(updatedAt) < Self.lifetime else { return nil }
        return text
    }
}
