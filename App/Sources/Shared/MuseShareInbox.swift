import Foundation

/// Single local handoff between Share Extension and Pal Again. It holds no credentials or chat IDs.
struct MuseSharedDraft: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case text, link, image, document }

    static let maxFileBytes = 2 * 1024 * 1024
    static let maxTextBytes = 16 * 1024
    static let lifetime: TimeInterval = 24 * 60 * 60

    let id: UUID
    let createdAt: Date
    let kind: Kind
    let bytes: Data
    let filename: String?

    init(kind: Kind, bytes: Data, filename: String? = nil, now: Date = Date()) throws {
        self.id = UUID()
        self.createdAt = now
        self.kind = kind
        self.bytes = bytes
        self.filename = filename
        guard isValid else { throw MuseShareInbox.Error.invalid }
    }

    var text: String? {
        guard kind == .text || kind == .link else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    var isValid: Bool {
        guard !bytes.isEmpty else { return false }
        switch kind {
        case .text, .link:
            guard filename == nil, bytes.count <= Self.maxTextBytes, let text,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            if kind == .link {
                guard let link = URLComponents(string: text),
                      let scheme = link.scheme?.lowercased(), scheme == "https" || scheme == "http",
                      let host = link.host, !host.isEmpty, link.user == nil, link.password == nil else {
                    return false
                }
            }
            return true
        case .image, .document:
            guard bytes.count <= Self.maxFileBytes, let filename,
                  (1...180).contains(filename.utf8.count),
                  filename != ".", filename != "..",
                  !filename.contains("/"), !filename.contains("\\"),
                  !filename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                return false
            }
            return true
        }
    }

    func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(createdAt)
        return age >= 0 && age < Self.lifetime
    }
}

/// Coordinate against the same file in both processes. All reads are bounded, and confirmation
/// consumes a specific UUID atomically before sending, even if the network later has no ACK.
struct MuseShareInbox {
    enum Error: Swift.Error, Equatable { case invalid, occupied, unavailable, stale }

    static let appGroup = "group.com.exrector.MuseGadgetLegacy"
    private static let maxEnvelopeBytes = MuseSharedDraft.maxFileBytes + 4096
    let root: URL

    static func shared() -> Self? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            .map { Self(root: $0.appendingPathComponent("ShareInbox", isDirectory: true)) }
    }

    func stage(_ draft: MuseSharedDraft, now: Date = Date()) throws {
        guard draft.isValid, draft.isFresh(at: now) else { throw Error.invalid }
        try coordinate { url in
            guard try read(url, now: now) == nil else { throw Error.occupied }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(draft)
            guard data.count <= Self.maxEnvelopeBytes else { throw Error.invalid }
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            var staged = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? staged.setResourceValues(values)
        }
    }

    func pending(now: Date = Date()) throws -> MuseSharedDraft? {
        try coordinate { try read($0, now: now) }
    }

    func consume(id: UUID, now: Date = Date()) throws -> MuseSharedDraft {
        try coordinate { url in
            guard let draft = try read(url, now: now), draft.id == id else { throw Error.stale }
            try FileManager.default.removeItem(at: url)
            return draft
        }
    }

    private func read(_ url: URL, now: Date) throws -> MuseSharedDraft? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: Self.maxEnvelopeBytes + 1) ?? Data()
        guard data.count <= Self.maxEnvelopeBytes,
              let item = try? PropertyListDecoder().decode(MuseSharedDraft.self, from: data),
              item.isValid, item.isFresh(at: now) else {
            try FileManager.default.removeItem(at: url)
            return nil
        }
        return item
    }

    private func coordinate<T>(_ body: (URL) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("pending.plist", isDirectory: false)
        var coordinationError: NSError?
        var result: Result<T, Swift.Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Error.unavailable }
        return try result.get()
    }
}
