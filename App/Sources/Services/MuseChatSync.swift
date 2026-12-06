import Foundation

struct MuseServerChatMessage: Equatable {
    let author: MuseChatItem.Author
    let text: String
    let messageID: String
    var sessionID: String? = nil
    let createdAt: Date
}

/// Reads the deliberately small, loosely-versioned `/chat/history` response without depending on
/// one wrapper shape. Only user and assistant text is imported; tool calls and hidden reasoning are
/// ignored.
enum MuseServerHistory {
    private static let iso8601Fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso8601Plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ data: Data, now: Date = Date()) -> [MuseServerChatMessage] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var raw: [(author: MuseChatItem.Author, text: String, id: String, sessionID: String?, date: Date?)] = []
        collect(root, into: &raw)
        var seen = Set<String>()
        let unique = raw.filter { seen.insert($0.id).inserted }
        return unique.enumerated().map { index, message in
            MuseServerChatMessage(
                author: message.author,
                text: message.text,
                messageID: message.id,
                sessionID: message.sessionID,
                createdAt: message.date ?? now.addingTimeInterval(TimeInterval(index - unique.count))
            )
        }.sorted { $0.createdAt == $1.createdAt ? $0.messageID < $1.messageID : $0.createdAt < $1.createdAt }
    }

    private static func collect(
        _ value: Any,
        into result: inout [(author: MuseChatItem.Author, text: String, id: String, sessionID: String?, date: Date?)]
    ) {
        if let object = value as? [String: Any] {
            if let role = object["role"] as? String,
               let author = author(role),
               let id = string(object["id"]) ?? string(object["message_id"]),
               let text = text(from: object), !text.isEmpty {
                result.append((author, text, id, sessionID(from: object), date(from: object)))
                return
            }
            for key in ["chat_events", "messages", "history", "items", "results", "data", "result"] {
                if let child = object[key] { collect(child, into: &result) }
            }
        } else if let array = value as? [Any] {
            for child in array { collect(child, into: &result) }
        }
    }

    private static func author(_ role: String) -> MuseChatItem.Author? {
        switch role.lowercased() {
        case "user": return .user
        case "assistant", "muse": return .muse
        default: return nil
        }
    }

    private static func text(from object: [String: Any]) -> String? {
        var parts: [String] = []
        for key in ["display_text", "text"] {
            if let value = string(object[key]), !value.isEmpty {
                parts.append(value)
                break
            }
        }
        if let content = object["content"] as? [Any] {
            for item in content {
                guard let dict = item as? [String: Any] else { continue }
                let type = (dict["type"] as? String ?? "").lowercased()
                if parts.isEmpty,
                   let text = string(dict["text"]) ?? string(dict["display_text"]) ?? string(dict["fallback_text"]),
                   !text.isEmpty,
                   (type == "text" || type == "markdown" || type == "rich_text" || type.isEmpty) {
                    parts.append(text)
                } else if type != "text" {
                    parts.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: dict))
                    if let nested = dict["data"] as? [String: Any] {
                        parts.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: nested))
                    }
                }
            }
        } else if parts.isEmpty, let value = object["content"] as? String, !value.isEmpty {
            parts.append(value)
        }
        if parts.isEmpty {
            if let transcript = string(object["transcript"]) {
                parts.append(transcript)
            } else if let transcript = object["transcript"] as? [String: Any],
                      let messages = transcript["messages"] as? [[String: Any]] {
                let texts = messages.compactMap { msg -> String? in
                    guard (msg["role"] as? String)?.lowercased() != "user" else { return nil }
                    if let blocks = msg["content"] as? [[String: Any]] {
                        let joined = blocks.compactMap { string($0["text"]) }.joined(separator: "\n")
                        return joined.isEmpty ? nil : joined
                    }
                    return string(msg["text"]) ?? string(msg["display_text"])
                }
                if !texts.isEmpty { parts.append(texts.joined(separator: "\n")) }
            }
        }
        var extraMedia = MuseChatTimeline.extractImageMarkdown(from: object)
        if let payload = object["payload"] as? [String: Any] {
            extraMedia.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: payload))
            if let data = payload["data"] as? [String: Any] {
                extraMedia.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: data))
            }
            if extraMedia.isEmpty {
                for fb in [string(payload["fallback_text"]), string((payload["data"] as? [String: Any])?["fallback_text"])] {
                    if let fb {
                        extraMedia.append(fb)
                        break
                    }
                }
            }
        }
        if let presentations = object["presentations"] as? [Any] {
            for item in presentations {
                if let dict = item as? [String: Any] {
                    extraMedia.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: dict))
                    if let nested = dict["data"] as? [String: Any] {
                        extraMedia.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: nested))
                    }
                }
            }
        }
        let joined = parts.joined(separator: "\n")
        let joinedLower = joined.lowercased()
        var seenKeys = Set<String>()
        for link in extraMedia {
            let key = MuseChatTimeline.canonicalResourceKey(link)
            guard seenKeys.insert(key).inserted else { continue }
            let pathSuffix = key.hasPrefix("sandbox:/") ? String(key.dropFirst("sandbox:/".count)) : key
            if !joinedLower.contains(pathSuffix) && !joined.contains(link) && !parts.contains(link) {
                parts.append(link)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func sessionID(from object: [String: Any]) -> String? {
        let payload = object["payload"] as? [String: Any]
        let context = object["chat_context"] as? [String: Any]
        let payloadContext = payload?["chat_context"] as? [String: Any]
        let isThread = bool(object["is_thread"]) ?? bool(payload?["is_thread"])
        // Main-chat events carry a session ID too. An explicit non-thread marker keeps that
        // internal ID from appearing in the UI as a selectable side chat.
        guard isThread != false else { return nil }
        return string(object["session_id"])
            ?? string(payload?["session_id"])
            ?? string(context?["chat_id"])
            ?? string(payloadContext?["chat_id"])
    }

    private static func date(from object: [String: Any]) -> Date? {
        if let number = object["occurred_at_ms"] as? NSNumber {
            return Date(timeIntervalSince1970: number.doubleValue / 1_000)
        }
        if let string = object["occurred_at_ms"] as? String, let raw = Double(string) {
            return Date(timeIntervalSince1970: raw / 1_000)
        }
        for key in ["created_at", "createdAt", "timestamp", "time"] {
            if let number = object[key] as? NSNumber {
                let raw = number.doubleValue
                return Date(timeIntervalSince1970: raw > 10_000_000_000 ? raw / 1_000 : raw)
            }
            if let string = object[key] as? String {
                if let raw = Double(string) {
                    return Date(timeIntervalSince1970: raw > 10_000_000_000 ? raw / 1_000 : raw)
                }
                if let parsed = iso8601Fractional.date(from: string) ?? iso8601Plain.date(from: string) { return parsed }
            }
        }
        return nil
    }

    private static func string(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return nil
    }
}

struct MuseSyncedMessage: Codable, Equatable {
    let id: UUID
    let author: String
    let text: String
    let museMessageID: String?
    var sessionID: String? = nil
    let createdAt: Date
    let updatedAt: Date
    let hasImage: Bool
}

struct MuseSyncedHistory: Codable, Equatable {
    var version = 1
    var clearedBefore: Date?
    var messages: [MuseSyncedMessage]
}

/// Combines the histories of several devices. Holds no state, so it can be tested without iCloud.
enum MuseChatMerge {
    static func mergeServer(
        local: [MuseChatItem],
        server: [MuseServerChatMessage],
        clearedBefore: Date?
    ) -> [MuseChatItem] {
        var items = local
        for message in server where clearedBefore.map({ message.createdAt > $0 }) ?? true {
            if let index = items.firstIndex(where: {
                guard let localID = $0.museMessageID else { return false }
                return localID == message.messageID || localID.hasPrefix(message.messageID + "#")
            }) {
                items[index].museMessageID = message.messageID
                if items[index].text != message.text { items[index].text = message.text }
                continue
            }
            if let index = items.firstIndex(where: {
                $0.museMessageID == nil && $0.author == message.author && $0.text == message.text
                    && $0.sessionID == message.sessionID
                    && abs($0.createdAt.timeIntervalSince(message.createdAt)) < 120
            }) {
                items[index].museMessageID = message.messageID
                continue
            }
            items.append(MuseChatItem(
                author: message.author,
                text: message.text,
                museMessageID: message.messageID,
                sessionID: message.sessionID,
                createdAt: message.createdAt
            ))
        }
        return Array(ordered(uniqueReplies(items)).suffix(MuseChatStore.maxStoredItems))
    }

    static func merge(
        local: [MuseChatItem],
        remote: MuseSyncedHistory,
        clearedBefore localCleared: Date?
    ) -> (items: [MuseChatItem], clearedBefore: Date?) {
        let cleared = [localCleared, remote.clearedBefore].compactMap { $0 }.max()
        var items = local
        var indexByID = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) })
        for message in remote.messages {
            if let index = indexByID[message.id] {
                if message.updatedAt > items[index].updatedAt {
                    items[index].text = message.text
                    items[index].updatedAt = message.updatedAt
                }
            } else if let author = MuseChatItem.Author(storedName: message.author) {
                indexByID[message.id] = items.count
                items.append(MuseChatItem(
                    id: message.id,
                    author: author,
                    text: message.text,
                    museMessageID: message.museMessageID,
                    sessionID: message.sessionID,
                    createdAt: message.createdAt,
                    updatedAt: message.updatedAt,
                    hasRemoteImage: message.hasImage
                ))
            }
        }
        if let cleared { items.removeAll { $0.createdAt <= cleared } }
        return (Array(ordered(uniqueReplies(items)).suffix(MuseChatStore.maxStoredItems)), cleared)
    }

    /// Newest messages that fit: iCloud key-value storage holds about 1 MB per app.
    static func encoded(items: [MuseChatItem], clearedBefore: Date?, maxBytes: Int) -> Data? {
        var messages = items
            .filter { $0.author != .system }
            .suffix(MuseChatStore.maxStoredItems)
            .map { item in
                MuseSyncedMessage(
                    id: item.id,
                    author: item.author.storedName,
                    text: item.text,
                    museMessageID: item.museMessageID,
                    sessionID: item.sessionID,
                    createdAt: item.createdAt,
                    updatedAt: item.updatedAt,
                    hasImage: item.image != nil || item.hasRemoteImage
                )
            }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        while true {
            let history = MuseSyncedHistory(clearedBefore: clearedBefore, messages: messages)
            guard let json = try? encoder.encode(history),
                  let compressed = try? (json as NSData).compressed(using: .zlib) as Data else { return nil }
            if compressed.count <= maxBytes { return compressed }
            guard !messages.isEmpty else { return nil }
            messages.removeFirst(max(1, messages.count / 8))
        }
    }

    static func decoded(_ data: Data) -> MuseSyncedHistory? {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder().decode(MuseSyncedHistory.self, from: json)
    }

    /// Two devices on the main chat can both record the same Muse reply under their own IDs.
    private static func uniqueReplies(_ items: [MuseChatItem]) -> [MuseChatItem] {
        var firstIndex: [String: Int] = [:]
        var result: [MuseChatItem] = []
        for item in ordered(items) {
            guard let messageID = item.museMessageID else {
                result.append(item)
                continue
            }
            if let index = firstIndex[messageID] {
                if item.updatedAt > result[index].updatedAt {
                    result[index].text = item.text
                    result[index].updatedAt = item.updatedAt
                }
            } else {
                firstIndex[messageID] = result.count
                result.append(item)
            }
        }
        return result
    }

    private static func ordered(_ items: [MuseChatItem]) -> [MuseChatItem] {
        items.sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt
        }
    }
}

protocol MuseCloudKeyValues: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Data?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: MuseCloudKeyValues {}

/// Shares the chat text between devices on one Apple ID. Photos stay on the device that took them.
/// iCloud delivers changes when it chooses, usually within minutes. Main thread only.
final class MuseChatCloudSync {
    static let maxBytes = 900_000
    private static let historyKey = "chat-history-v1"
    private static let enabledKey = "MuseGadgetLegacy.iCloudChatSync"
    private static let clearedKey = "MuseGadgetLegacy.chatClearedBefore"

    var onRemoteChange: (() -> Void)?

    private let cloud: MuseCloudKeyValues
    private let defaults: UserDefaults
    private let publishDelay: TimeInterval
    private var pendingItems: [MuseChatItem]?
    private var pendingPublish: DispatchWorkItem?

    init(
        cloud: MuseCloudKeyValues = NSUbiquitousKeyValueStore.default,
        defaults: UserDefaults = .standard,
        publishDelay: TimeInterval = 5
    ) {
        self.cloud = cloud
        self.defaults = defaults
        self.publishDelay = publishDelay
    }

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    var isAccountAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    var clearedBefore: Date? {
        get { defaults.object(forKey: Self.clearedKey) as? Date }
        set { defaults.set(newValue, forKey: Self.clearedKey) }
    }

    func start() {
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloud,
            queue: .main
        ) { [weak self] _ in
            self?.onRemoteChange?()
        }
        synchronize()
    }

    func synchronize() {
        guard isEnabled else { return }
        cloud.synchronize()
    }

    func remoteHistory() -> MuseSyncedHistory? {
        guard isEnabled else { return nil }
        return cloud.data(forKey: Self.historyKey).flatMap(MuseChatMerge.decoded)
    }

    /// Coalesces writes: iCloud throttles apps that store too often.
    func publish(_ items: [MuseChatItem]) {
        guard isEnabled else { return }
        pendingItems = items
        pendingPublish?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pendingPublish = work
        DispatchQueue.main.asyncAfter(deadline: .now() + publishDelay, execute: work)
    }

    func flush() {
        pendingPublish?.cancel()
        pendingPublish = nil
        guard isEnabled, let items = pendingItems else { return }
        pendingItems = nil
        guard let data = MuseChatMerge.encoded(
            items: items,
            clearedBefore: clearedBefore,
            maxBytes: Self.maxBytes
        ), data != cloud.data(forKey: Self.historyKey) else { return }
        cloud.set(data, forKey: Self.historyKey)
        cloud.synchronize()
    }
}
