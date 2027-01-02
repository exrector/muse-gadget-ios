import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Models & Persistence

enum MacChatAuthor: String, Codable, Equatable {
    case user
    case muse
}

enum MacChatFontSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var pointSize: CGFloat {
        switch self {
        case .small: return 12
        case .medium: return 13.5
        case .large: return 15.5
        }
    }

    var labelKey: String {
        switch self {
        case .small: return "mac.chat.font.small"
        case .medium: return "mac.chat.font.medium"
        case .large: return "mac.chat.font.large"
        }
    }
}

enum MacChatSessionMode: String, CaseIterable, Identifiable {
    case gadget
    case main
    case connected

    var id: String { rawValue }
}

struct MacConnectedChat: Identifiable, Codable, Equatable {
    let id: String
    var title: String

    static func sessionID(from reference: String) -> String? {
        let clean = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: clean) { return id.uuidString.lowercased() }
        guard let url = URLComponents(string: clean), url.scheme == "https",
              let host = url.host?.lowercased(), host == "muse.ai" || host == "www.muse.ai" else { return nil }
        let keys = Set(["session_id", "sessionId", "chat_id", "chatId", "thread_id", "conversation_id"])
        let reference = url.queryItems?.first(where: { keys.contains($0.name) })?.value
            ?? url.path.split(separator: "/").last.map(String.init)
        return reference.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
    }
}

struct MacChatMessage: Identifiable, Codable, Equatable {
    let id: String
    var museMessageID: String?
    let author: MacChatAuthor
    var text: String
    var timestamp: Date
    var isStreaming: Bool = false
    var sessionID: String? = nil
}

/// Локальный кэш сообщений единого чата программы (`Application Support/PalAgain/mac-chat-history.json`).
final class MacChatLocalStore {
    static let shared = MacChatLocalStore()
    private static let maxStored = 200

    private struct Envelope: Codable {
        var version = 1
        var clearedBefore: Date?
        var messages: [MacChatMessage]
    }

    private let queue = DispatchQueue(label: "com.exrector.PalAgain.macChatStore")
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("PalAgain", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("mac-chat-history.json")
    }

    func load() -> (messages: [MacChatMessage], clearedBefore: Date?) {
        guard let data = try? Data(contentsOf: fileURL),
              let env = try? JSONDecoder().decode(Envelope.self, from: data) else {
            return ([], nil)
        }
        let cleaned = env.messages.map { msg -> MacChatMessage in
            var m = msg
            m.isStreaming = false
            return m
        }
        return (cleaned, env.clearedBefore)
    }

    func save(messages: [MacChatMessage], clearedBefore: Date?) {
        let trimmed = Array(messages.suffix(Self.maxStored))
        let env = Envelope(version: 1, clearedBefore: clearedBefore, messages: trimmed)
        queue.async { [fileURL] in
            guard let data = try? JSONEncoder().encode(env) else { return }
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Парсер ответа `/chat/history` сервера Muse (зеркало логики `MuseServerHistory.parse` из iOS-версии).
enum MacServerHistoryParser {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ data: Data, fallbackSessionID: String?, now: Date = Date()) -> [MacChatMessage] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var raw: [(author: MacChatAuthor, text: String, id: String, sessionID: String?, date: Date?)] = []
        collect(root, inheritedSession: nil, into: &raw)
        var seen = Set<String>()
        let unique = raw.filter { seen.insert($0.id).inserted }
        return unique.enumerated().map { idx, item in
            MacChatMessage(
                id: item.id,
                museMessageID: item.id,
                author: item.author,
                text: item.text,
                timestamp: item.date ?? now.addingTimeInterval(TimeInterval(idx - unique.count)),
                isStreaming: false,
                sessionID: item.sessionID ?? fallbackSessionID
            )
        }.sorted { a, b in
            if a.timestamp == b.timestamp { return a.id < b.id }
            return a.timestamp < b.timestamp
        }
    }

    static func scoped(_ rows: [MacChatMessage], session: String, verifiedIDs: Set<String>) -> [MacChatMessage] {
        let indices = MuseChatHistoryScope.indices(rows.map { .init(id: $0.museMessageID ?? $0.id, session: $0.sessionID) },
                                                  session: session, verifiedIDs: verifiedIDs)
        return indices.map { index in var row = rows[index]; row.sessionID = session; return row }
    }

    private static func collect(
        _ value: Any,
        inheritedSession: String?,
        into result: inout [(author: MacChatAuthor, text: String, id: String, sessionID: String?, date: Date?)]
    ) {
        if let object = value as? [String: Any] {
            let scope = extractSessionID(from: object) ?? inheritedSession
            if let role = object["role"] as? String,
               let author = mapAuthor(role),
               let rawID = nonEmpty(object["id"]) ?? nonEmpty(object["message_id"]),
               let id = author == .muse ? MuseReplyText.id(rawID) : rawID,
               let text = extractText(from: object, assistantID: author == .muse ? id : nil), !text.isEmpty {
                result.append((author, text, id, scope, extractDate(from: object)))
                return
            }
            for key in ["chat_events", "messages", "history", "items", "results", "data", "result"] {
                if let child = object[key] { collect(child, inheritedSession: scope, into: &result) }
            }
        } else if let array = value as? [Any] {
            for child in array { collect(child, inheritedSession: inheritedSession, into: &result) }
        }
    }

    private static func mapAuthor(_ role: String) -> MacChatAuthor? {
        switch role.lowercased() {
        case "user": return .user
        case "assistant", "muse": return .muse
        default: return nil
        }
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func extractSessionID(from obj: [String: Any]) -> String? {
        let value = nonEmpty(obj["session_id"]) ?? nonEmpty(obj["chat_id"]) ?? nonEmpty(obj["thread_id"])
        return value.map { UUID(uuidString: $0)?.uuidString.lowercased() ?? $0 }
    }

    private static func extractDate(from obj: [String: Any]) -> Date? {
        for key in ["created_at", "timestamp", "updated_at", "ts_ms"] {
            if let num = obj[key] as? Double {
                return Date(timeIntervalSince1970: num > 10_000_000_000 ? num / 1000.0 : num)
            }
            if let num = obj[key] as? Int {
                let d = Double(num)
                return Date(timeIntervalSince1970: d > 10_000_000_000 ? d / 1000.0 : d)
            }
            if let str = obj[key] as? String {
                if let d = isoFractional.date(from: str) ?? isoPlain.date(from: str) {
                    return d
                }
            }
        }
        return nil
    }

    private static func extractText(from obj: [String: Any], assistantID: String?) -> String? {
        let plain = extractPlainText(from: obj, assistantID: assistantID) ?? ""
        let payload = obj["payload"] as? [String: Any]
        var objects = [obj]
        if let payload { objects.append(payload) }
        for item in (obj["content"] as? [[String: Any]] ?? []) + (obj["presentations"] as? [[String: Any]] ?? []) {
            guard !MuseReplyText.isCommentary(item) else { continue }
            objects.append(item)
        }
        var links: [String] = []
        for object in objects {
            links.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: object))
            if let data = object["data"] as? [String: Any] {
                links.append(contentsOf: MuseChatTimeline.extractImageMarkdown(from: data))
            }
        }
        let result = mergeMediaLinks(into: plain, links: links)
        return result.isEmpty ? nil : result
    }

    static func mergeMediaLinks(into text: String, links: [String]) -> String {
        var result = text
        var seen = Set(MuseSandboxMarkup.parse(text).attachments.map(\.vmPath))
        for link in links {
            let parsed = MuseSandboxMarkup.parse(link)
            let paths = parsed.attachments.map(\.vmPath)
            guard !paths.isEmpty, paths.contains(where: { seen.insert($0).inserted }) else { continue }
            result += (result.isEmpty ? "" : "\n") + link
        }
        return result
    }

    static func workspaceLinks(in text: String) -> [String] {
        MuseSandboxMarkup.parse(text).attachments.map { attachment in
            let encoded = attachment.vmPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? attachment.vmPath
            // Encode brackets and parentheses in filenames so markdown cannot be injected.
            let target = encoded.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
            let name = attachment.displayName.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
            return (attachment.isImage ? "!" : "") + "[\(name)](sandbox:/\(target))"
        }
    }

    private static func extractPlainText(from obj: [String: Any], assistantID: String?) -> String? {
        if let assistantID, let text = MuseReplyText.publicText(obj, id: assistantID) { return text }
        for key in ["display_text", "text"] {
            if let s = nonEmpty(obj[key]) { return s }
        }
        if let content = obj["content"] as? String {
            return nonEmpty(content)
        }
        if let blocks = obj["content"] as? [[String: Any]] {
            let parts = blocks.compactMap { block -> String? in
                guard !MuseReplyText.isCommentary(block) else { return nil }
                let type = (block["type"] as? String ?? "").lowercased()
                guard type.isEmpty || type == "text" || type == "markdown" || type == "rich_text" else { return nil }
                return nonEmpty(block["text"]) ?? nonEmpty(block["display_text"]) ?? nonEmpty(block["fallback_text"])
            }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }
        if let transcript = nonEmpty(obj["transcript"]) {
            return transcript
        }
        return nil
    }
}

// MARK: - Borderless Floating Chat Panel (smooth 8-way resize + drag, no rectangular system shadow)

final class FloatingChatPanel: NSPanel {
    /// Должно совпадать с `.padding(cardInset)` в `MacChatPanelView`,
    /// чтобы зона ресайза проходила точно по видимому контуру скруглённой карточки.
    static let cardInset: CGFloat = 2
    private static let edgeHitMargin: CGFloat = 10
    private static let cornerHitMargin: CGFloat = 24

    private struct ResizeEdges: OptionSet {
        let rawValue: Int
        static let left   = ResizeEdges(rawValue: 1 << 0)
        static let right  = ResizeEdges(rawValue: 1 << 1)
        static let top    = ResizeEdges(rawValue: 1 << 2)
        static let bottom = ResizeEdges(rawValue: 1 << 3)
    }

    private var activeResizeEdges: ResizeEdges = []
    private var showingResizeCursor = false
    private var resizeStartMouse: NSPoint = .zero
    private var resizeStartFrame: NSRect = .zero
    var onFrameCommitted: ((NSRect) -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        minSize = NSSize(width: 300, height: 340)
        maxSize = NSSize(width: 760, height: 960)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func edges(at pointInWindow: NSPoint) -> ResizeEdges {
        let inset = Self.cardInset
        let m = Self.edgeHitMargin
        let cm = Self.cornerHitMargin
        let card = NSRect(
            x: inset,
            y: inset,
            width: frame.width - inset * 2,
            height: frame.height - inset * 2
        )
        guard card.insetBy(dx: -m, dy: -m).contains(pointInWindow) else { return [] }

        // 1. Сначала проверяем все 4 угла (с учётом скругления cornerRadius=22)
        let nearLeftCorner = pointInWindow.x <= card.minX + cm
        let nearRightCorner = pointInWindow.x >= card.maxX - cm
        let nearBottomCorner = pointInWindow.y <= card.minY + cm
        let nearTopCorner = pointInWindow.y >= card.maxY - cm

        if nearLeftCorner && nearBottomCorner { return [.left, .bottom] }
        if nearRightCorner && nearBottomCorner { return [.right, .bottom] }
        if nearLeftCorner && nearTopCorner { return [.left, .top] }
        if nearRightCorner && nearTopCorner { return [.right, .top] }

        // 2. Иначе проверяем 4 стороны
        var result: ResizeEdges = []
        if abs(pointInWindow.x - card.minX) <= m { result.insert(.left) }
        else if abs(pointInWindow.x - card.maxX) <= m { result.insert(.right) }

        if abs(pointInWindow.y - card.minY) <= m { result.insert(.bottom) }
        else if abs(pointInWindow.y - card.maxY) <= m { result.insert(.top) }

        return result
    }

    private func updateCursor(for edges: ResizeEdges) {
        if edges.isEmpty {
            NSCursor.arrow.set()
            return
        }
        let horiz = edges.contains(.left) || edges.contains(.right)
        let vert = edges.contains(.top) || edges.contains(.bottom)
        if horiz && vert {
            NSCursor.crosshair.set()
        } else if horiz {
            NSCursor.resizeLeftRight.set()
        } else if vert {
            NSCursor.resizeUpDown.set()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved:
            let hit = edges(at: event.locationInWindow)
            if !hit.isEmpty || showingResizeCursor {
                updateCursor(for: hit)
                showingResizeCursor = !hit.isEmpty
            }
            super.sendEvent(event)
        case .leftMouseDown:
            let hit = edges(at: event.locationInWindow)
            if !hit.isEmpty {
                activeResizeEdges = hit
                resizeStartMouse = NSEvent.mouseLocation
                resizeStartFrame = frame
                return
            }
            super.sendEvent(event)
        case .leftMouseDragged:
            if !activeResizeEdges.isEmpty {
                let current = NSEvent.mouseLocation
                let dx = current.x - resizeStartMouse.x
                let dy = current.y - resizeStartMouse.y
                var newFrame = resizeStartFrame

                if activeResizeEdges.contains(.right) {
                    newFrame.size.width = min(max(resizeStartFrame.width + dx, minSize.width), maxSize.width)
                }
                if activeResizeEdges.contains(.left) {
                    let proposedW = min(max(resizeStartFrame.width - dx, minSize.width), maxSize.width)
                    newFrame.origin.x = resizeStartFrame.maxX - proposedW
                    newFrame.size.width = proposedW
                }
                if activeResizeEdges.contains(.top) {
                    newFrame.size.height = min(max(resizeStartFrame.height + dy, minSize.height), maxSize.height)
                }
                if activeResizeEdges.contains(.bottom) {
                    let proposedH = min(max(resizeStartFrame.height - dy, minSize.height), maxSize.height)
                    newFrame.origin.y = resizeStartFrame.maxY - proposedH
                    newFrame.size.height = proposedH
                }
                setFrame(newFrame, display: true)
                return
            }
            super.sendEvent(event)
        case .leftMouseUp:
            if !activeResizeEdges.isEmpty {
                activeResizeEdges = []
                showingResizeCursor = false
                NSCursor.arrow.set()
                onFrameCommitted?(frame)
                return
            }
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }
}

/// Прозрачная область перетаскивания окна за шапку чата через нативный `window.performDrag(with:)`.
private struct ChatWindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragRegionNSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragRegionNSView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Compact Chat View

struct MacChatPanelView: View {
    @ObservedObject var state: PalMacState
    let onClose: () -> Void

    @State private var draftText: String = ""
    @State private var isDropTargeted: Bool = false
    @State private var copiedMessageID: String?
    @State private var directoryClock = Date()
    @FocusState private var isComposerFocused: Bool

    private var syncedGlowColor: Color {
        if isDropTargeted { return Color(red: 0.16, green: 0.58, blue: 1.0) }
        if state.transientCallError != nil || !state.isPaired {
            return Color(red: 0.96, green: 0.28, blue: 0.26)
        }
        if state.isInCall {
            return Color(red: 0.16, green: 0.58, blue: 1.0)
        }
        if state.isOnline {
            return Color(red: 0.18, green: 0.84, blue: 0.44)
        }
        return Color(red: 0.98, green: 0.78, blue: 0.22)
    }

    /// Единый контракт оформления чата от активного скина (`PalMacSkin.chatTheme(state:)`).
    private var theme: PalMacChatTheme {
        state.selectedSkin.chatTheme(state: state)
    }

    private var skinAccentColor: Color { theme.accent }

    var body: some View {
        ZStack {
            // Чистое матовое стекло без внешних теней + выразительная внутренняя акцентная рамка скина и внешний контур статуса
            let cardShape = RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
            let innerShape = RoundedRectangle(cornerRadius: max(8, theme.cornerRadius - 3), style: .continuous)
            cardShape
                .fill(.ultraThinMaterial)
                .overlay(cardShape.fill(theme.surfaceTint))
                .overlay(
                    innerShape
                        .strokeBorder(skinAccentColor.opacity(0.55), lineWidth: 1.0)
                        .padding(3)
                )
                .overlay(
                    cardShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    syncedGlowColor.opacity(0.85),
                                    syncedGlowColor.opacity(0.35),
                                    syncedGlowColor.opacity(0.75)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: isDropTargeted ? 2.2 : 1.4
                        )
                )

            VStack(spacing: 0) {
                // Выразительная фирменная полоса в гамме текущего скина
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                skinAccentColor.opacity(0.65),
                                skinAccentColor,
                                skinAccentColor.opacity(0.65)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: theme.stripHeight)
                headerBar
                    .background(theme.headerTint)
                Rectangle()
                    .fill(skinAccentColor.opacity(0.28))
                    .frame(height: 0.8)
                messagesArea
                if !state.pendingChatAttachments.isEmpty {
                    Divider().opacity(0.16)
                    pendingAttachmentsStrip
                }
                Divider().opacity(0.16)
                composerBar
            }
            .clipShape(cardShape)

            // Едва заметный индикатор ресайза в правом нижнем углу
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Image(systemName: "line.diagonal")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(.secondary.opacity(0.45))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.58, blue: 1.0).opacity(0.14))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.up.doc.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundColor(.white)
                            Text(PalL10n.text("mac.chat.drop_hint"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white)
                        }
                        .padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    )
                    .allowsHitTesting(false)
            }
        }
        .padding(FloatingChatPanel.cardInset)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            state.acceptDroppedProvidersForChat(providers)
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { directoryClock = $0 }
        .onAppear {
            directoryClock = Date()
            state.syncChatHistory()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isComposerFocused = true
            }
        }
    }

    // MARK: Top Bar (draggable)

    private var headerBar: some View {
        let headerPrimary: Color = theme.prefersLightHeaderContent ? .white : .primary
        let headerSecondary: Color = theme.prefersLightHeaderContent ? Color.white.opacity(0.74) : .secondary

        return ZStack {
            // За всю свободную область шапки можно свободно перетаскивать окно чата
            ChatWindowDragRegion()

            HStack(spacing: 8) {
                Circle()
                    .fill(syncedGlowColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: syncedGlowColor.opacity(0.8), radius: 4)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 1) {
                    Text(state.agentName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(headerPrimary)
                        .lineLimit(1)
                    if let activity = state.chatActivity, !activity.isEmpty {
                        Text(activity)
                            .font(.system(size: 10))
                            .foregroundColor(headerSecondary)
                            .lineLimit(1)
                    } else {
                        Text(state.activeChatTitle)
                            .font(.system(size: 10))
                            .foregroundColor(headerSecondary)
                            .lineLimit(1)
                    }
                }
                .allowsHitTesting(false)

                Spacer(minLength: 4)

                Button {
                    state.syncChatHistory()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .rotationEffect(.degrees(state.isSyncingChat ? 360 : 0))
                        .animation(state.isSyncingChat ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: state.isSyncingChat)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .foregroundColor(headerSecondary)
                .palToolTip(PalL10n.text("mac.chat.sync_now"))

                Menu {
                    Section {
                        Button {
                            state.setChatSessionMode(.gadget)
                        } label: {
                            Label(
                                state.chatDirectoryPresentation(state.gadgetChatSessionID, title: PalL10n.text("mac.chat.mode.gadget")).displayTitle + " · " + PalL10n.text("Это устройство"),
                                systemImage: state.chatSessionMode == .gadget ? "checkmark" : "bubble.left"
                            )
                        }
                        Button {
                            state.setChatSessionMode(.main)
                        } label: {
                            Label(
                                PalL10n.text("mac.chat.mode.main"),
                                systemImage: state.chatSessionMode == .main ? "checkmark" : "globe"
                            )
                        }
                    }
                    Section {
                        ForEach([MuseChatDirectoryPresentation.Kind.configured, .device, .conversation], id: \.rawValue) { kind in
                            let rows = state.connectedChats.filter { state.chatDirectoryPresentation($0.id, title: $0.title).kind == kind }
                            if !rows.isEmpty {
                                Section(directoryGroupTitle(kind)) {
                                    ForEach(rows) { chat in
                                        let presentation = state.chatDirectoryPresentation(chat.id, title: chat.title)
                                        Button { state.selectConnectedChat(chat.id) } label: {
                                            Label(directoryRowText(presentation, now: max(directoryClock, Date())), systemImage: state.activeChatSessionID == chat.id ? "checkmark" : presentation.status(now: max(directoryClock, Date())).icon)
                                        }
                                    }
                                }
                            }
                        }
                        Menu {
                            Button {
                                state.refreshChatDirectory()
                            } label: {
                                Label(state.isDiscoveringChats ? PalL10n.text("Loading chats…") : PalL10n.text("Find existing chats"),
                                      systemImage: "arrow.clockwise")
                            }
                            .disabled(!state.isOnline || state.isDiscoveringChats || state.chatIsThinking || state.isInCall)
                            if let error = state.chatDirectoryError { Text(error) }
                            ForEach([MuseChatDirectoryPresentation.Kind.current, .configured, .device, .conversation], id: \.rawValue) { kind in
                                let rows = state.discoveredChatDirectory.filter { state.chatDirectoryPresentation($0.id, title: $0.title).kind == kind }
                                if !rows.isEmpty {
                                    Section(directoryGroupTitle(kind)) {
                                        ForEach(rows) { chat in
                                            let presentation = state.chatDirectoryPresentation(chat.id, title: chat.title)
                                            Button { state.connectDiscoveredChat(chat) } label: {
                                                Label(directoryRowText(presentation, now: max(directoryClock, Date())), systemImage: state.activeChatSessionID == chat.id ? "checkmark" : presentation.status(now: max(directoryClock, Date())).icon)
                                            }
                                        }
                                    }
                                }
                            }
                            if !state.discoveredChatDevices.isEmpty {
                                Section(PalL10n.text("Device status (last snapshot)")) {
                                    ForEach(state.discoveredChatDevices) { device in
                                        Label(device.displayTitle + " · " + MuseChatDirectoryPresentation.status(for: device, now: max(directoryClock, Date())).localizedText, systemImage: MuseChatDirectoryPresentation.status(for: device, now: max(directoryClock, Date())).icon)
                                    }
                                }
                            }
                            Divider()
                            Button {
                                state.connectExistingChat()
                            } label: {
                                Label(PalL10n.text("Connect by link or ID"), systemImage: "link")
                            }
                        } label: {
                            Label(PalL10n.text("Connect existing chat"), systemImage: "link.badge.plus")
                        }
#if DEBUG
                        if !MacNativeCapabilities.isSandboxed, state.chatSessionMode == .connected, let id = state.activeChatSessionID {
                            Button {
                                state.toggleLocalControlForSelectedChat()
                            } label: {
                                Label(state.localDeviceChatIDs.contains(id) ? PalL10n.text("Disable local chat access") : PalL10n.text("Enable local chat access"),
                                      systemImage: state.localDeviceChatIDs.contains(id) ? "lock.open.fill" : "lock")
                            }
                        }
#endif
                    }
                    Divider()
                    Menu(PalL10n.text("mac.chat.font_size")) {
                        ForEach(MacChatFontSize.allCases) { size in
                            Button {
                                state.chatFontSize = size
                            } label: {
                                Label(
                                    PalL10n.text(size.labelKey),
                                    systemImage: state.chatFontSize == size ? "checkmark" : "textformat.size"
                                )
                            }
                        }
                    }
                    Toggle(PalL10n.text("mac.chat.always_on_top"), isOn: $state.chatAlwaysOnTop)
                    Divider()
                    Button {
                        state.startFreshGadgetChat()
                    } label: {
                        Label(PalL10n.text("mac.chat.new_chat"), systemImage: "square.and.pencil")
                    }
                    Button(role: .destructive) {
                        state.clearLocalChatHistory()
                    } label: {
                        Label(PalL10n.text("mac.chat.clear"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(headerSecondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .focusable(false)
                .frame(width: 22, height: 22)
                .palToolTip(PalL10n.text("mac.chat.settings"))

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(headerSecondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .palToolTip(PalL10n.text("mac.action.close_chat"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(height: 44)
    }

    // MARK: Messages Area

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if state.visibleChatMessages.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 22))
                                .foregroundColor(.secondary.opacity(0.6))
                            Text(PalL10n.text("mac.chat.empty"))
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                        .padding(.horizontal, 20)
                    } else {
                        ForEach(state.visibleChatMessages) { message in
                            MacChatBubbleRow(
                                message: message,
                                state: state,
                                fontSize: state.chatFontSize.pointSize,
                                fontDesign: theme.fontDesign,
                                accentColor: skinAccentColor,
                                isCopied: copiedMessageID == message.id,
                                onCopy: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(message.text, forType: .string)
                                    copiedMessageID = message.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                        if copiedMessageID == message.id {
                                            copiedMessageID = nil
                                        }
                                    }
                                }
                            )
                            .id(message.id)
                        }
                    }

                    if state.chatIsThinking {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                            Text(state.chatActivity?.isEmpty == false
                                 ? state.chatActivity!
                                 : PalL10n.text("mac.chat.thinking"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .id("chat-thinking-indicator")
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("chat-bottom-anchor")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .onChange(of: state.visibleChatMessages.count) { _ in
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: state.visibleChatMessages.last?.text) { _ in
                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
            }
            .onChange(of: state.chatIsThinking) { thinking in
                if thinking {
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                    }
                }
            }
            .onAppear {
                // A new session must start at its own newest message, not
                // inherit the previous conversation's absolute scroll offset.
                // Schedule once after SwiftUI installs the new lazy stack.
                DispatchQueue.main.async {
                    proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
                }
            }
        }
        .id(state.chatSessionMode.rawValue + ":" + (state.activeChatSessionID ?? ""))
    }

    // MARK: Staged Attachments Confirmation Bar (just like iOS)

    private var pendingAttachmentsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(state.pendingChatAttachments, id: \.self) { url in
                    HStack(spacing: 6) {
                        Image(systemName: iconForFile(url))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(red: 0.16, green: 0.58, blue: 1.0))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(url.lastPathComponent)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(formattedFileSize(url))
                                .font(.system(size: 9.5))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: 150, alignment: .leading)

                        Button {
                            state.removePendingChatAttachment(url)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Color(red: 0.16, green: 0.58, blue: 1.0).opacity(0.35), lineWidth: 0.8)
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    private func iconForFile(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "heic", "webp", "gif"].contains(ext) { return "photo" }
        if ["mp3", "wav", "m4a", "flac", "aac", "ogg"].contains(ext) { return "waveform" }
        if ["mp4", "mov", "mkv", "webm"].contains(ext) { return "film" }
        if ["zip", "gz", "tar", "rar", "7z"].contains(ext) { return "doc.zipper" }
        return "doc.fill"
    }

    private func formattedFileSize(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: Bottom Composer (iOS-style: + file, text input, confirm & send)

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                state.pickFilesForChatStaging()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
            .palToolTip(PalL10n.text("mac.chat.attach_file"))

            chatTextField
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
                )

            let hasContent = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !state.pendingChatAttachments.isEmpty
            let canSend = hasContent && state.isPaired
            Button(action: submitDraft) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 25))
                    .foregroundColor(canSend ? skinAccentColor : .secondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .palToolTip(PalL10n.text("mac.chat.send"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var chatTextField: some View {
        if #available(macOS 13.0, *) {
            TextField(PalL10n.text("mac.chat.placeholder"), text: $draftText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: state.chatFontSize.pointSize))
                .lineLimit(1...5)
                .focused($isComposerFocused)
                .onSubmit { submitDraft() }
        } else {
            TextField(PalL10n.text("mac.chat.placeholder"), text: $draftText)
                .textFieldStyle(.plain)
                .font(.system(size: state.chatFontSize.pointSize))
                .focused($isComposerFocused)
                .onSubmit { submitDraft() }
        }
    }

    private func submitDraft() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = state.pendingChatAttachments
        guard !trimmed.isEmpty || !files.isEmpty else { return }
        draftText = ""
        state.confirmAndSendChat(text: trimmed, attachments: files)
    }
}

private struct MacChatBubbleRow: View {
    let message: MacChatMessage
    @ObservedObject var state: PalMacState
    let fontSize: CGFloat
    let fontDesign: Font.Design
    let accentColor: Color
    let isCopied: Bool
    let onCopy: () -> Void

    @State private var isHovered = false

    private var isUser: Bool { message.author == .user }

    var body: some View {
        let markup = isUser ? MuseSandboxMarkup(text: message.text, attachments: []) : MuseSandboxMarkup.parse(message.text)
        let displayText = markup.text

        HStack(alignment: .bottom, spacing: 6) {
            if isUser { Spacer(minLength: 28) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 3) {
                if !displayText.isEmpty {
                renderedText(displayText)
                    .font(.system(size: fontSize, design: fontDesign))
                    .foregroundColor(isUser ? .white : .primary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(isUser
                                  ? accentColor.opacity(0.84)
                                  : Color.primary.opacity(0.09))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(
                                isUser ? Color.white.opacity(0.18) : Color.primary.opacity(0.08),
                                lineWidth: 0.6
                            )
                    )
                    .overlay(alignment: isUser ? .topLeading : .topTrailing) {
                        if isHovered || isCopied {
                            Button(action: onCopy) {
                                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(isCopied ? Color(red: 0.18, green: 0.84, blue: 0.44) : .secondary)
                                    .padding(5)
                                    .background(.regularMaterial, in: Circle())
                                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                            }
                            .buttonStyle(.plain)
                            .palToolTip(PalL10n.text("mac.chat.copy"))
                            .offset(x: isUser ? -10 : 10, y: -8)
                        }
                    }
                }

                ForEach(markup.attachments) { attachment in
                    MacChatAttachmentCard(attachment: attachment, state: state,
                                          playbackID: message.id + ":" + attachment.vmPath)
                }

                HStack(spacing: 4) {
                    Text(Self.timeFormatter.string(from: message.timestamp))
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary.opacity(0.75))
                    if message.isStreaming {
                        Text("•")
                            .font(.system(size: 9.5))
                            .foregroundColor(Color(red: 0.98, green: 0.78, blue: 0.22))
                    }
                }
                .padding(.horizontal, 4)
            }

            if !isUser { Spacer(minLength: 28) }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button(action: onCopy) {
                Label(PalL10n.text("mac.chat.copy"), systemImage: "doc.on.doc")
            }
        }
    }

    @ViewBuilder
    private func renderedText(_ text: String) -> some View {
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            Text(attributed)
        } else {
            Text(text)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

private struct MacChatAttachmentCard: View {
    let attachment: MuseSandboxAttachment
    @ObservedObject var state: PalMacState
    let playbackID: String
    @ObservedObject private var playback = MuseChatAudioPlayback.shared
    @State private var loading = false
    @State private var failed = false
    @State private var fileURL: URL?
    @State private var requestID = UUID()

    private var playing: Bool { playback.activeID == playbackID && playback.isPlaying }
    private var active: Bool { playback.activeID == playbackID }

    var body: some View {
        Button {
            guard !loading else { return }
            if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                open(fileURL); return
            }
            loading = true; failed = false
            let id = UUID(); requestID = id
            state.loadChatAttachment(attachment) { result in
                guard requestID == id else { return }
                loading = false
                switch result {
                case .success(let url): fileURL = url; open(url)
                case .failure: failed = true
                }
            }
        } label: {
            HStack(spacing: 8) {
                if loading { ProgressView().controlSize(.small).frame(width: 22) }
                else {
                    Image(systemName: attachment.isAudio
                          ? (playing ? "pause.circle.fill" : "play.circle.fill")
                          : (attachment.isImage ? "photo" : "doc.fill"))
                        .font(.system(size: 20))
                        .foregroundColor(failed || playback.failedID == playbackID ? .orange : .accentColor)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(attachment.displayName).lineLimit(2).truncationMode(.middle)
                        .font(.system(size: 12, weight: .medium))
                    if failed || playback.failedID == playbackID {
                        Text(PalL10n.text("Повторить")).font(.caption).foregroundColor(.orange)
                    } else if active {
                        Text(MuseChatAudioPlayback.clock(playback.elapsed) + " / " + MuseChatAudioPlayback.clock(playback.duration))
                            .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 2)
                if !attachment.isAudio { Image(systemName: "arrow.up.right.square").font(.caption) }
            }
            .padding(9)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(loading || (attachment.isAudio && state.isInCall))
        .accessibilityLabel(attachment.displayName)
        .accessibilityIdentifier("chat.attachment." + attachment.vmPath)
        .onDisappear {
            requestID = UUID()
            playback.stop(id: playbackID)
        }
    }

    private func open(_ url: URL) {
        if attachment.isAudio {
            guard !state.isInCall else { return }
            playback.toggle(id: playbackID, url: url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

private func directoryGroupTitle(_ kind: MuseChatDirectoryPresentation.Kind) -> String {
    switch kind {
    case .current: return PalL10n.text("Это устройство")
    case .configured: return PalL10n.text("chat.directory.configured")
    case .device: return PalL10n.text("chat.directory.devices")
    case .conversation: return PalL10n.text("chat.directory.conversations")
    }
}

private func directoryRowText(_ presentation: MuseChatDirectoryPresentation, now: Date) -> String {
    presentation.displayTitle + " · " + presentation.status(now: now).localizedText
}
