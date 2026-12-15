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

    var id: String { rawValue }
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

/// Локальное хранилище истории чата macOS (Application Support/PalAgain/mac-chat-history.json),
/// совместимое с серверной синхронизацией `/chat/history`.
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
        collect(root, into: &raw)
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

    private static func collect(
        _ value: Any,
        into result: inout [(author: MacChatAuthor, text: String, id: String, sessionID: String?, date: Date?)]
    ) {
        if let object = value as? [String: Any] {
            if let role = object["role"] as? String,
               let author = mapAuthor(role),
               let id = nonEmpty(object["id"]) ?? nonEmpty(object["message_id"]),
               let text = extractText(from: object), !text.isEmpty {
                result.append((author, text, id, extractSessionID(from: object), extractDate(from: object)))
                return
            }
            for key in ["chat_events", "messages", "history", "items", "results", "data", "result"] {
                if let child = object[key] { collect(child, into: &result) }
            }
        } else if let array = value as? [Any] {
            for child in array { collect(child, into: &result) }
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
        nonEmpty(obj["session_id"]) ?? nonEmpty(obj["chat_id"]) ?? nonEmpty(obj["thread_id"])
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

    private static func extractText(from obj: [String: Any]) -> String? {
        for key in ["display_text", "text"] {
            if let s = nonEmpty(obj[key]) { return s }
        }
        if let content = obj["content"] as? String {
            return nonEmpty(content)
        }
        if let blocks = obj["content"] as? [[String: Any]] {
            let parts = blocks.compactMap { block -> String? in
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

// MARK: - Borderless Floating Chat Panel

final class FloatingChatPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        minSize = NSSize(width: 280, height: 320)
        maxSize = NSSize(width: 680, height: 920)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        setFrameAutosaveName("PalMacAgain.chatPanelFrame")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Compact Chat View

struct MacChatPanelView: View {
    @ObservedObject var state: PalMacState
    let onClose: () -> Void

    @State private var draftText: String = ""
    @State private var isDropTargeted: Bool = false
    @State private var copiedMessageID: String?

    private var syncedGlowColor: Color {
        if isDropTargeted { return Color(red: 0.16, green: 0.58, blue: 1.0) }
        if state.transientCallError != nil || !state.isPaired {
            return Color(red: 0.96, green: 0.28, blue: 0.26)
        }
        if state.isInCall {
            return Color(red: 0.16, green: 0.58, blue: 1.0)
        }
        if state.isConnectingOrSyncing || state.chatIsThinking {
            return Color(red: 0.98, green: 0.78, blue: 0.22)
        }
        if state.isOnline {
            return Color(red: 0.18, green: 0.84, blue: 0.44)
        }
        return Color(red: 0.98, green: 0.78, blue: 0.22)
    }

    var body: some View {
        ZStack {
            // Лёгкий полупрозрачный корпус без стандартной рамки macOS
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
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
                            lineWidth: isDropTargeted ? 2.4 : 1.5
                        )
                )
                .shadow(color: syncedGlowColor.opacity(0.32), radius: 10, x: 0, y: 0)
                .shadow(color: Color.black.opacity(0.28), radius: 16, x: 0, y: 8)

            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.18)
                messagesArea
                Divider().opacity(0.18)
                composerBar
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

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
        .padding(10) // запас под мягкую подсветку контура
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            state.acceptDroppedProviders(providers)
        }
        .onAppear {
            if state.chatAutoSync {
                state.syncChatHistory()
            }
        }
    }

    // MARK: Top Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(syncedGlowColor)
                .frame(width: 8, height: 8)
                .shadow(color: syncedGlowColor.opacity(0.8), radius: 4)

            VStack(alignment: .leading, spacing: 1) {
                Text(state.agentName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if let activity = state.chatActivity, !activity.isEmpty {
                    Text(activity)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else {
                    Text(state.chatSessionMode == .main
                         ? PalL10n.text("mac.chat.mode.main")
                         : PalL10n.text("mac.chat.mode.gadget"))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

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
            .foregroundColor(.secondary)
            .help(PalL10n.text("mac.chat.sync_now"))

            Menu {
                Section {
                    Button {
                        state.setChatSessionMode(.gadget)
                    } label: {
                        Label(
                            PalL10n.text("mac.chat.mode.gadget"),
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
                Toggle(PalL10n.text("mac.chat.auto_sync"), isOn: $state.chatAutoSync)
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
                    .foregroundColor(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22, height: 22)
            .help(PalL10n.text("mac.chat.settings"))

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(PalL10n.text("mac.action.close_chat"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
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
                                fontSize: state.chatFontSize.pointSize,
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
                proxy.scrollTo("chat-bottom-anchor", anchor: .bottom)
            }
        }
    }

    // MARK: Bottom Composer (iOS-style: + file, text input, send)

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                state.pickFilesToSendToMuse()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.09), in: Circle())
            }
            .buttonStyle(.plain)
            .help(PalL10n.text("mac.chat.attach_file"))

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

            let canSend = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && state.isPaired
            Button(action: submitDraft) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 25))
                    .foregroundColor(canSend ? Color(red: 0.16, green: 0.58, blue: 1.0) : .secondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help(PalL10n.text("mac.chat.send"))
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
                .onSubmit { submitDraft() }
        } else {
            TextField(PalL10n.text("mac.chat.placeholder"), text: $draftText)
                .textFieldStyle(.plain)
                .font(.system(size: state.chatFontSize.pointSize))
                .onSubmit { submitDraft() }
        }
    }

    private func submitDraft() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftText = ""
        state.sendTextMessage(trimmed)
    }
}

private struct MacChatBubbleRow: View {
    let message: MacChatMessage
    let fontSize: CGFloat
    let isCopied: Bool
    let onCopy: () -> Void

    @State private var isHovered = false

    private var isUser: Bool { message.author == .user }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if isUser { Spacer(minLength: 28) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 3) {
                renderedText
                    .font(.system(size: fontSize))
                    .foregroundColor(isUser ? .white : .primary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(isUser
                                  ? Color(red: 0.16, green: 0.54, blue: 0.98).opacity(0.86)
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
                            .offset(x: isUser ? -10 : 10, y: -8)
                            .help(PalL10n.text("mac.chat.copy"))
                        }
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
    private var renderedText: some View {
        if let attributed = try? AttributedString(
            markdown: message.text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            Text(attributed)
        } else {
            Text(message.text)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}
