import Foundation

enum MuseChatUpdate: Equatable {
    /// A user message emitted live by the server in this chat (e.g. voice/video call speech or another device).
    case userMessage(messageID: String, text: String)
    case reply(messageID: String, text: String, done: Bool)
    case spokenReply(text: String)
    /// A reply to a request the gadget stopped waiting for. It never ends the current turn.
    case lateReply(messageID: String, text: String, done: Bool)
    /// Muse sent media or a form, which a gadget cannot fetch; `text` is what can be shown instead.
    case presentation(id: String, text: String, late: Bool)
    /// A finished message of Muse's in this chat that answers no request of this gadget.
    case otherMessage
    case replyQuestion(MuseReplyQuestion)
    case activity(String?)
    case finished
}

/// Follows Muse's shared main chat for the requests this gadget sent.
///
/// Native port of the message rules in the SDK's `linux/src/musegadget/muse_turn.py`: events wait
/// for the request's acknowledgement, replies are keyed by message ID so a final
/// `message.assistant` replaces its deltas, and messages answering other clients are dropped.
final class MuseChatTimeline {
    private struct Reply {
        var text = ""
        var done = false
        var late = false
    }

    /// The one request the gadget let go of while Muse was still on it, as the SDK's ESP32 firmware
    /// remembers it (b4bee64): its reply is kept when it comes, and it is forgotten once that reply
    /// is done or 30 minutes after it was let go.
    private struct LateRequest {
        var ids: Set<String>
        let since: Date
        var busy = true
        var lastStatus: Date
        var notedIdle = false
    }

    static let lateIdleExpiry: TimeInterval = 10
    static let lateMaxAge: TimeInterval = 30 * 60

    private static let maxTextBytes = 64 * 1024
    private static let maxPendingEvents = 64
    private static let maxTrackedMessages = 256
    private static let terminalStatuses: Set<String> = ["completed", "failed", "errored", "cancelled", "canceled"]
    private static let inactiveTaskStatuses: Set<String> = ["pending_init", "idle", "none"]

    private var userIDs: Set<String> = []
    private var acknowledgedUserIDs: Set<String> = []
    private var seenUserMessages: [String: String] = [:]
    private var seenUserMessageOrder: [String] = []
    private var activeSessionID: String?
    private var sessionID: String?
    private var replies: [String: Reply] = [:]
    private var replyOrder: [String] = []
    private var ignored: Set<String> = []
    private var ignoredOrder: [String] = []
    // A row can name another chat while its subsequent deltas omit the session.
    // Keep the observed ownership separate from request-level ignored replies.
    private var foreignChatIDs: Set<String> = []
    private var foreignChatOrder: [String] = []
    private var pending: [[String: Any]] = []
    private var holding = false
    // Separate from userIDs: other clients' echoes must never grant speech ownership.
    private var wantsSpokenReply = false
    private var spokenRequestIDs: Set<String> = []
    private var spokenReplyIDs: Set<String> = []
    // Optional subtitles have independent ownership and do not enable audio synthesis.
    private var wantsCaptionReply = false
    private var captionRequestIDs: Set<String> = []
    private var captionReplyIDs: Set<String> = []
    private var late: LateRequest?
    private var presented: Set<String> = []
    private var presentedOrder: [String] = []
    private var replyQuestions: [String: MuseReplyQuestion] = [:]
    private var replyQuestionOrder: [String] = []
    /// Messages of the current turn, which a late reply may answer instead of the request itself.
    private var turnMessages: Set<String> = []
    private var lateEventNotes = 0
    /// The chat the current or late request belongs to.
    var currentSessionID: String? { activeSessionID ?? sessionID }

    /// Binds the timeline to the currently open chat session so live server-pushed turns
    /// (video/voice calls, proactive greetings, or other devices in the same chat) stream
    /// directly without waiting for a local `/chat/stream` request.
    func setActiveSession(_ id: String?) {
        if id != currentSessionID {
            cancelSpokenReply()
            cancelCaptionReply()
            foreignChatIDs.removeAll()
            foreignChatOrder.removeAll()
        }
        activeSessionID = id
        sessionID = id
    }
    /// Content-free notes for the diagnostics log: why a late request was forgotten or a row skipped.
    var onNote: ((String) -> Void)?
    /// True while Muse's latest status for the current request says it is working on it.
    private(set) var isMuseWorking = false
    var now: () -> Date = Date.init

    /// True when a request was acknowledged and its reply has not finished.
    var hasBoundRequest: Bool { !userIDs.isEmpty }

    /// Holds events until `acknowledge` binds the next user message.
    func expectRequest(speakReply: Bool = false, captionReply: Bool = false) {
        cancelSpokenReply()
        cancelCaptionReply()
        wantsSpokenReply = speakReply
        wantsCaptionReply = captionReply
        holding = true
        isMuseWorking = false
    }

    func cancelSpokenReply() {
        wantsSpokenReply = false
        spokenRequestIDs.removeAll()
        spokenReplyIDs.removeAll()
    }

    func cancelCaptionReply() {
        wantsCaptionReply = false
        captionRequestIDs.removeAll()
        captionReplyIDs.removeAll()
    }

    func ownsCaptionReply(_ id: String) -> Bool {
        captionReplyIDs.contains(id)
    }

    func abandonRequest() {
        cancelSpokenReply()
        cancelCaptionReply()
        holding = false
        pending.removeAll()
    }

    /// Stops presenting the current turn locally. Muse has no documented semantic cancel route for
    /// ordinary chat, so the request is let go of and its reply, if it comes, arrives as late.
    func stopCurrentReply() {
        detachCurrentRequest()
    }

    /// Lets go of the current request without losing its reply. Returns false when there was none.
    @discardableResult
    func detachCurrentRequest() -> Bool {
        cancelSpokenReply()
        cancelCaptionReply()
        holding = false
        pending.removeAll()
        isMuseWorking = false
        guard !userIDs.isEmpty else { return false }
        // As the ESP32's pending_arm: the request and every message its turn already showed.
        let ids = userIDs.union(turnMessages)
        late = LateRequest(ids: ids, since: now(), lastStatus: now())
        lateEventNotes = 0
        for id in turnMessages { replies[id]?.late = true }
        userIDs.removeAll()
        turnMessages.removeAll()
        return true
    }

    /// The reply came another way, such as from the chat's history.
    func forgetLateRequest(reason: String) {
        guard late != nil else { return }
        late = nil
        onNote?("late_forgotten:" + reason)
    }

    var isWaitingForLateReply: Bool {
        expireLateRequest()
        return late != nil
    }

    private func expireLateRequest() {
        guard let request = late else { return }
        let time = now()
        if time.timeIntervalSince(request.since) > Self.lateMaxAge {
            late = nil; onNote?("late_forgotten:age"); return
        }
        // The ESP32 also forgets 10 s after Muse stops saying it is working. Measured on the iPad
        // (2026-11-12), Muse said it was idle and answered a long task two minutes later, so the
        // gadget keeps waiting: only an answer naming this request can match it.
        if !request.busy, time.timeIntervalSince(request.lastStatus) > Self.lateIdleExpiry,
           !request.notedIdle {
            late?.notedIdle = true
            onNote?("late_idle")
        }
    }

    func acknowledge(_ response: [String: Any]) -> [MuseChatUpdate] {
        let result = response["result"] as? [String: Any] ?? response
        if let activeSessionID,
           let returnedSession = result["session_id"] as? String,
           !returnedSession.isEmpty,
           returnedSession != activeSessionID {
            onNote?("ack_session_mismatch")
            cancelSpokenReply()
            cancelCaptionReply()
            holding = false
            pending.removeAll()
            return []
        }
        userIDs.removeAll()
        turnMessages.removeAll()
        for key in ["message_id", "reply_to_message_id"] {
            if let value = result[key] as? String, !value.isEmpty {
                userIDs.insert(value)
                acknowledgedUserIDs.insert(value)
                if wantsSpokenReply, let id = MuseReplyText.id(value) { spokenRequestIDs.insert(id) }
                if wantsCaptionReply, let id = MuseReplyText.id(value) { captionRequestIDs.insert(id) }
            }
        }
        if let session = result["session_id"] as? String, !session.isEmpty { sessionID = session }
        holding = false
        let held = pending
        pending.removeAll()
        return held.flatMap(feed)
    }

    func feed(_ event: [String: Any]) -> [MuseChatUpdate] {
        guard event["type"] as? String == "event",
              let payload = event["payload"] as? [String: Any] else { return [] }
        let eventSession = (payload["session_id"] as? String) ?? (event["session_id"] as? String)
        // While a late request is remembered, every event is noted without content, to see what Muse
        // sends for a long task: its kind, whom it answers and which chat it is in.
        if late != nil, lateEventNotes < 60, let name = event["event"] as? String, name != "delta.text_append" {
            lateEventNotes += 1
            let parent = Self.parent(of: payload) ?? Self.parent(of: payload["data"] as? [String: Any] ?? [:])
            let whom = parent == nil ? "none" : (isLate(parent) ? "late" : (userIDs.contains(parent!) ? "cur" : "other"))
            let chat = eventSession == nil ? "none" : (eventSession == sessionID ? "same" : "other")
            onNote?("ev:\(name.prefix(40)):p=\(whom):s=\(chat)")
        }
        let targetSession = activeSessionID ?? sessionID
        let eventName = event["event"] as? String ?? ""
        let messageEvent = eventName == "message.user" || eventName == "message.assistant"
            || eventName == "delta.message_start" || eventName == "delta.text_append"
            || eventName == "delta.message_done"
        let messageID = messageEvent ? MuseReplyText.id(Self.nonEmpty(payload["message_id"])
            ?? Self.nonEmpty(event["message_id"]) ?? Self.nonEmpty(payload["id"])) : nil
        if let eventSession, !eventSession.isEmpty, let targetSession, eventSession != targetSession {
            if let messageID { rememberForeignChatID(messageID) }
            return []
        }
        // Explicit current-session events remain authoritative. Only suppress ambiguous
        // follow-ups when an earlier event actually identified the other chat.
        if eventSession?.isEmpty != false, messageEvent,
           (messageID.map { foreignChatIDs.contains($0) } == true
             || Self.parent(of: payload).map { foreignChatIDs.contains($0) } == true) {
            if let messageID { rememberForeignChatID(messageID) }
            return []
        }
        if holding {
            // A subscription replay of a user row must not exhaust the held-event
            // budget while /chat/stream is waiting for its acknowledgement. Never
            // deduplicate text deltas (equal adjacent text can be legitimate), and
            // keep distinct IDs even when their spoken/typed words match.
            if eventName == "message.user", let id = Self.userEventID(event, payload: payload),
               let index = pending.firstIndex(where: { held in
                   guard held["event"] as? String == "message.user",
                         let heldPayload = held["payload"] as? [String: Any] else { return false }
                   let heldSession = (heldPayload["session_id"] as? String) ?? (held["session_id"] as? String)
                   return heldSession == eventSession && Self.userEventID(held, payload: heldPayload) == id
               }) {
                // Preserve a correction to the row rather than discard it, but
                // never replace a valid row with a textless duplicate. Keep different
                // session scopes separate until acknowledgement can resolve ownership.
                if let text = Self.userEventText(payload),
                   let heldPayload = pending[index]["payload"] as? [String: Any],
                   text != Self.userEventText(heldPayload) { pending[index] = event }
                return []
            }
            if pending.count < Self.maxPendingEvents { pending.append(event) }
            return []
        }
        expireLateRequest()
        guard let name = event["event"] as? String else { return [] }
        if name == "widget.state_updated" {
            return widgetStateUpdated(payload)
        }
        if name == "message.user" {
            return userMessage(event: event, payload: payload, eventSession: eventSession)
        }
        let inActiveSession = activeSessionID != nil && eventSession == activeSessionID
        let finishedMessage = (name == "message.assistant" && payload["display_text_ready"] as? Bool != false)
            && payload["role"] as? String != "user"
        // Nothing to bind to: the message came from elsewhere, so the app reads the chat's history.
        guard !userIDs.isEmpty || late != nil || inActiveSession else { return finishedMessage ? [.otherMessage] : [] }
        switch name {
        case "agent.status", "task.status":
            return status(name: name, payload: payload, inActiveSession: inActiveSession)
        case "delta.message_start", "delta.text_append", "delta.message_done", "message.assistant":
            return message(name: name, event: event, payload: payload, inActiveSession: inActiveSession)
        case "delta.presentation":
            return presentation(event: event, payload: payload, inActiveSession: inActiveSession)
        default:
            if name != "sessions.updated" && name != "hatch.voice.realtime_event" {
                onNote?("unknown_event:\(name.prefix(40))")
            }
            return []
        }
    }

    private static func userEventID(_ event: [String: Any], payload: [String: Any]) -> String? {
        nonEmpty(payload["message_id"]) ?? nonEmpty(event["message_id"]) ?? nonEmpty(payload["id"])
    }

    private static func userEventText(_ payload: [String: Any]) -> String? {
        nonEmpty(payload["display_text"]) ?? nonEmpty(payload["text"]) ?? nonEmpty(payload["content"])
    }

    private func userMessage(event: [String: Any], payload: [String: Any], eventSession: String?) -> [MuseChatUpdate] {
        guard let messageID = Self.userEventID(event, payload: payload),
              let rawText = Self.userEventText(payload) else { return [] }
        let clean = MuseReplyText.clean(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let text = Self.safeTruncateUTF8(clean, maxBytes: Self.maxTextBytes)
        if sessionID == nil, let eventSession, !eventSession.isEmpty {
            sessionID = eventSession
        }
        userIDs.insert(messageID)
        // Echo of a text message this gadget just sent via `/chat/stream` is already in the chat.
        if acknowledgedUserIDs.contains(messageID) { return [] }
        if seenUserMessages[messageID] == text { return [] }
        if seenUserMessages[messageID] == nil {
            seenUserMessageOrder.append(messageID)
            while seenUserMessageOrder.count > Self.maxTrackedMessages {
                seenUserMessages.removeValue(forKey: seenUserMessageOrder.removeFirst())
            }
        }
        seenUserMessages[messageID] = text
        return [.userMessage(messageID: messageID, text: text)]
    }

    private func isLate(_ id: String?) -> Bool {
        guard let id, let late else { return false }
        return late.ids.contains(id) || replies[id]?.late == true
    }

    /// `delta.presentation` is not documented. As seen by other gadgets (muse-gadget-sdk#186) it
    /// describes audio, video or images by a path the gadget may not read, or carries a form as
    /// HTML, with `fallback_text`. Only that text and the kind of media are shown.
    private func presentation(event: [String: Any], payload: [String: Any], inActiveSession: Bool) -> [MuseChatUpdate] {
        let data = payload["data"] as? [String: Any] ?? [:]
        let parent = Self.parent(of: payload) ?? Self.parent(of: data)
        let messageID = MuseReplyText.id(Self.nonEmpty(payload["message_id"]) ?? Self.nonEmpty(event["message_id"]))
        let late = isLate(parent) || isLate(messageID)
        let current: Bool
        if inActiveSession {
            current = true
        } else if let parent {
            current = userIDs.contains(parent) || (replies[parent].map { !$0.late } ?? false)
        } else if let messageID, let reply = replies[messageID] {
            current = !reply.late
        } else {
            current = !userIDs.isEmpty
        }
        guard late || current else { return [] }
        let kinds = [("audio", "audio"), ("videos", "video"), ("video", "video"), ("images", "image"),
                     ("image", "image"), ("html", "form")]
            .filter { data[$0.0] != nil || payload[$0.0] != nil }.map(\.1)
        let kind = kinds.first ?? "attachment"
        let fallback = MuseReplyText.clean(
            (data["fallback_text"] as? String) ?? (payload["fallback_text"] as? String) ?? ""
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = (Self.nonEmpty(payload["id"]) ?? messageID ?? parent ?? "") + "#" + kind
        let text = Self.safeTruncateUTF8(fallback, maxBytes: 4096)
        let imageLinks = Self.extractImageMarkdown(from: data) + Self.extractImageMarkdown(from: payload)
        var uniqueLinks: [String] = []
        var seenLinks = Set<String>()
        for link in imageLinks where seenLinks.insert(Self.canonicalResourceKey(link)).inserted { uniqueLinks.append(link) }
        // Ignore empty internal HTML presentations (such as call start/end cards) that have no
        // fallback text and no media/file links.
        if kind == "form", uniqueLinks.isEmpty, text.isEmpty { return [] }
        guard presented.insert(key).inserted else { return [] }
        presentedOrder.append(key)
        while presentedOrder.count > Self.maxTrackedMessages {
            presented.remove(presentedOrder.removeFirst())
        }
        var bodyParts: [String] = []
        if uniqueLinks.isEmpty {
            bodyParts.append(Self.mediaMarker(kind))
        } else {
            bodyParts.append(contentsOf: uniqueLinks)
        }
        // Do not append fallback_text when it only repeats a workspace/sandbox link already in uniqueLinks.
        let textRepeatsLink = !uniqueLinks.isEmpty && uniqueLinks.contains { link in
            let key = Self.canonicalResourceKey(link)
            let pathSuffix = key.hasPrefix("sandbox:/") ? String(key.dropFirst("sandbox:/".count)) : key
            return text.lowercased().contains(pathSuffix)
        }
        if !text.isEmpty, !textRepeatsLink { bodyParts.append(text) }
        return [.presentation(id: key, text: bodyParts.joined(separator: "\n"), late: late)]
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "bmp", "tiff", "tif", "avif", "svg"
    ]

    /// Pulls `/workspace/...` or `sandbox:/workspace/...` paths (images, PDFs, documents, audio,
    /// video, etc.) out of presentation/history payloads so `MuseSandboxMarkup` renders images
    /// inline and non-image files as downloadable attachment cards.
    static func extractImageMarkdown(from object: [String: Any]) -> [String] {
        var links: [String] = []
        func collect(_ value: Any?, labelHint: String? = nil) {
            if let str = value as? String {
                if let md = markdownLinkIfWorkspaceResource(str, labelHint: labelHint) { links.append(md) }
            } else if let dict = value as? [String: Any] {
                let label = (dict["label"] as? String) ?? (dict["name"] as? String) ?? (dict["title"] as? String) ?? labelHint
                for key in ["path", "file_path", "vm_path", "document_path", "image_path", "video_path", "audio_path", "url", "uri", "src", "sandbox_url", "image_url"] {
                    collect(dict[key], labelHint: label)
                }
            } else if let array = value as? [Any] {
                for item in array { collect(item, labelHint: labelHint) }
            }
        }
        for key in ["images", "image", "image_path", "documents", "document", "document_path",
                    "files", "file", "file_path", "videos", "video", "video_path",
                    "audio", "audio_path", "attachments", "media", "resources"] {
            collect(object[key])
        }
        var unique: [String] = []
        var seen = Set<String>()
        for link in links where seen.insert(canonicalResourceKey(link)).inserted {
            unique.append(link)
        }
        return unique
    }

    /// Normalizes a markdown resource link or raw URL to a canonical deduplication key so
    /// `sandbox:/workspace/foo.jpg`, `sandbox://workspace/foo.jpg`, and different labels for the
    /// same file never produce duplicate inline images or attachment cards.
    static func canonicalResourceKey(_ linkOrURL: String) -> String {
        var target = linkOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = target.range(of: "]("), target.hasSuffix(")") {
            target = String(target[open.upperBound..<target.index(before: target.endIndex)])
        }
        let lower = target.lowercased()
        if lower.hasPrefix("sandbox://") {
            let rest = String(target.dropFirst("sandbox://".count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return "sandbox:/" + rest.lowercased()
        }
        if lower.hasPrefix("sandbox:/") {
            let rest = String(target.dropFirst("sandbox:/".count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return "sandbox:/" + rest.lowercased()
        }
        if lower.hasPrefix("/workspace/") || lower.hasPrefix("workspace/") {
            let rest = target.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return "sandbox:/" + rest.lowercased()
        }
        return lower
    }

    static func markdownLinkIfWorkspaceResource(_ raw: String, labelHint: String? = nil) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        let resolvedURL: String
        if lower.hasPrefix("sandbox:") {
            resolvedURL = trimmed
        } else if lower.hasPrefix("/workspace/") || lower.hasPrefix("workspace/") {
            let normalized = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
            resolvedURL = "sandbox:\(normalized)"
        } else if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            resolvedURL = trimmed
        } else {
            return nil
        }
        let cleanPath = resolvedURL.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? resolvedURL
        let fileName = (cleanPath as NSString).lastPathComponent
        let ext = (fileName as NSString).pathExtension.lowercased()
        let label = (labelHint?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? (fileName.isEmpty ? "file" : fileName)
        if imageExtensions.contains(ext) {
            return "![\(label)](\(resolvedURL))"
        }
        return "[\(label)](\(resolvedURL))"
    }

    /// The first line of a presentation's chat bubble; the app localizes it.
    static func mediaMarker(_ kind: String) -> String {
        switch kind {
        case "audio": return "presentation.audio"
        case "video": return "presentation.video"
        case "image": return "presentation.image"
        case "form": return "presentation.form"
        default: return "presentation.attachment"
        }
    }

    private func status(name: String, payload: [String: Any], inActiveSession: Bool) -> [MuseChatUpdate] {
        let parent = Self.parent(of: payload)
        // As the ESP32's pending_event: with no turn of its own, a status that names the late
        // request or names no request at all says whether Muse is still working on it.
        if late != nil, isLate(parent) || (parent == nil && userIDs.isEmpty) {
            late?.busy = Self.isBusy(name: name, payload: payload)
            late?.lastStatus = now()
            return []
        }
        guard !userIDs.isEmpty || inActiveSession else { return [] }
        let linked = parent.map { userIDs.contains($0) || replies[$0] != nil } ?? false
        if parent != nil, !linked { return [] }
        if name == "task.status" {
            let status = (payload["status"] as? String) ?? ""
            let detail = MuseReplyText.clean((payload["activity_text"] as? String) ?? (payload["status_text"] as? String) ?? "")
            let isTerminal = (payload["is_terminal"] as? Bool == true)
                || (payload["done"] as? Bool == true)
                || Self.terminalStatuses.contains(status)
            if isTerminal {
                isMuseWorking = false
                return [.finished]
            }
            if status.isEmpty || Self.inactiveTaskStatuses.contains(status) {
                isMuseWorking = false
                return [.activity(nil)]
            }
            isMuseWorking = true
            return [.activity(detail)]
        }
        if name == "agent.status", linked || (inActiveSession && parent == nil) {
            let code = (payload["activity_code"] as? String) ?? ""
            let detail = MuseReplyText.clean(payload["activity_text"] as? String ?? "")
            let isIdle = code.isEmpty || code == "online" || code == "idle"
            isMuseWorking = !isIdle
            return [.activity(isIdle ? nil : detail)]
        }
        return []
    }

    private static func isBusy(name: String, payload: [String: Any]) -> Bool {
        if name == "task.status" {
            guard let status = payload["status"] as? String, !status.isEmpty else { return false }
            return !terminalStatuses.contains(status) && !inactiveTaskStatuses.contains(status)
        }
        let code = (payload["activity_code"] as? String) ?? ""
        return !(code.isEmpty || code == "online" || code == "idle")
    }

    private func message(name: String, event: [String: Any], payload: [String: Any], inActiveSession: Bool) -> [MuseChatUpdate] {
        guard let rawID = Self.nonEmpty(payload["message_id"])
                ?? Self.nonEmpty(event["message_id"])
                ?? Self.nonEmpty(payload["id"]),
              let messageID = MuseReplyText.id(rawID),
              payload["role"] as? String != "user" else { return [] }
        let parent = Self.parent(of: payload)
        // A conflicting explicit parent revokes a previous speech link even when the
        // usual display filter rejects this particular row before it reaches the renderer.
        if let parent, parent != messageID, !spokenRequestIDs.contains(parent) {
            spokenReplyIDs.remove(messageID)
        }
        if let parent, parent != messageID, !captionRequestIDs.contains(parent) {
            captionReplyIDs.remove(messageID)
        }
        if parent == messageID, replies[messageID] == nil, !inActiveSession { return [] }
        if replies[messageID]?.late == true || (replies[messageID] == nil && isLate(parent)) {
            return lateMessage(name: name, messageID: messageID, payload: payload)
        }
        guard !userIDs.isEmpty || inActiveSession else {
            if late != nil, name == "message.assistant" {
                onNote?(parent == nil ? "late_skip:no_parent" : "late_skip:other_parent")
                return [.otherMessage]
            }
            return []
        }
        var reply = replies[messageID]
        if !inActiveSession, let parent, parent != messageID, !userIDs.contains(parent), replies[parent] == nil {
            if reply == nil { ignore(messageID) }
            return name == "message.assistant" ? [.otherMessage] : []
        }
        if reply == nil {
            if ignored.contains(messageID) { return name == "message.assistant" ? [.otherMessage] : [] }
            track(messageID)
            reply = Reply()
        }
        turnMessages.insert(messageID)
        guard var current = reply else { return [] }

        current = Self.updated(current, name: name, messageID: messageID, payload: payload)
        replies[messageID] = current
        if wantsCaptionReply, !captionRequestIDs.contains(messageID),
           let parent, parent != messageID, captionRequestIDs.contains(parent),
           captionReplyIDs.count < Self.maxTrackedMessages {
            captionReplyIDs.insert(messageID)
        }
        var updates: [MuseChatUpdate] = [.reply(messageID: messageID, text: current.text, done: current.done)]
        // Only a canonical public answer explicitly linked to this local voice request, or a
        // previously linked delta ID. Never read arbitrary proactive, late or history messages.
        if wantsSpokenReply, !spokenRequestIDs.isEmpty, !spokenRequestIDs.contains(messageID) {
            if let parent, parent != messageID {
                if spokenRequestIDs.contains(parent) {
                    if spokenReplyIDs.count < Self.maxTrackedMessages { spokenReplyIDs.insert(messageID) }
                } else {
                    spokenReplyIDs.remove(messageID)
                }
            }
            if name == "message.assistant", payload["display_text_ready"] as? Bool != false,
               current.done, spokenReplyIDs.contains(messageID),
               (payload["role"] == nil || payload["role"] as? String == "assistant"),
               MuseReplyText.publicText(payload, id: messageID) != nil {
                let text = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
                cancelSpokenReply() // Consume before emitting to avoid duplicate speech.
                if !text.isEmpty, text.utf8.count <= 1_000 { updates.append(.spokenReply(text: text)) }
            }
        }
        if current.done, let sessionID, !sessionID.isEmpty,
           let widgets = payload["widgets"] as? [[String: Any]],
           let widget = widgets.first(where: { $0["kind"] as? String == "option" }),
           var question = try? MuseReplyQuestion(chatID: sessionID, messageID: rawID,
                                                 widget: widget, fallbackTitle: current.text) {
            let key = questionKey(sessionID, messageID, question.widgetID)
            if let previous = replyQuestions[key] { question.preserveState(from: previous) }
            retain(question, for: key)
            updates.append(.replyQuestion(question))
        }
        return updates
    }

    private func widgetStateUpdated(_ payload: [String: Any]) -> [MuseChatUpdate] {
        let hostMessageID = MuseReplyText.id(Self.nonEmpty(payload["host_message_id"]) ?? Self.nonEmpty(payload["message_id"]))
        let widgetID = Self.nonEmpty(payload["widget_id"])
        guard let sessionID, !sessionID.isEmpty, let hostMessageID, let widgetID,
              let state = payload["state"] as? [String: Any] else { return [] }
        let key = questionKey(sessionID, hostMessageID, widgetID)
        guard var question = replyQuestions[key] else { return [] }
        question.updateState(state)
        retain(question, for: key)
        return [.replyQuestion(question)]
    }

    private func retain(_ question: MuseReplyQuestion, for key: String) {
        if replyQuestions[key] == nil { replyQuestionOrder.append(key) }
        replyQuestions[key] = question
        while replyQuestionOrder.count > Self.maxTrackedMessages {
            replyQuestions.removeValue(forKey: replyQuestionOrder.removeFirst())
        }
    }

    private func questionKey(_ chatID: String, _ messageID: String, _ widgetID: String) -> String {
        [chatID, messageID, widgetID].joined(separator: "\u{1F}")
    }

    private static func updated(_ reply: Reply, name: String, messageID: String, payload: [String: Any]) -> Reply {
        var current = reply
        (current.text, current.done) = MuseReplyText.update(
            text: reply.text, done: reply.done, name: name, key: messageID, payload: payload
        )
        if current.text.utf8.count > Self.maxTextBytes {
            current.text = Self.safeTruncateUTF8(current.text, maxBytes: Self.maxTextBytes)
        }
        return current
    }

    /// Truncates a string to at most `maxBytes` UTF-8 bytes without splitting a multi-byte
    /// scalar (Cyrillic, emoji, etc.) in the middle.
    private static func safeTruncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var bytes = 0
        var end = text.startIndex
        for idx in text.indices {
            let next = text.index(after: idx)
            let charBytes = text[idx..<next].utf8.count
            if bytes + charBytes > maxBytes { break }
            bytes += charBytes
            end = next
        }
        return String(text[..<end])
    }

    private func lateMessage(name: String, messageID: String, payload: [String: Any]) -> [MuseChatUpdate] {
        var current = replies[messageID] ?? Reply(late: true)
        if replies[messageID] == nil { track(messageID) }
        current.late = true
        current = Self.updated(current, name: name, messageID: messageID, payload: payload)
        replies[messageID] = current
        late?.ids.insert(messageID)
        if current.done { late = nil; onNote?("late_reply_done") }
        guard current.done || !current.text.isEmpty else { return [] }
        return [.lateReply(messageID: messageID, text: current.text, done: current.done)]
    }

    private func track(_ messageID: String) {
        replyOrder.append(messageID)
        if replyOrder.count > Self.maxTrackedMessages {
            replies.removeValue(forKey: replyOrder.removeFirst())
        }
    }

    private func rememberForeignChatID(_ messageID: String) {
        guard foreignChatIDs.insert(messageID).inserted else { return }
        foreignChatOrder.append(messageID)
        if foreignChatOrder.count > Self.maxTrackedMessages {
            foreignChatIDs.remove(foreignChatOrder.removeFirst())
        }
    }

    private func ignore(_ messageID: String) {
        guard ignored.insert(messageID).inserted else { return }
        ignoredOrder.append(messageID)
        if ignoredOrder.count > Self.maxTrackedMessages {
            ignored.remove(ignoredOrder.removeFirst())
        }
    }

    private static func parent(of payload: [String: Any]) -> String? {
        MuseReplyText.id(nonEmpty(payload["reply_to_message_id"]) ?? nonEmpty(payload["parent_message_id"]))
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty else { return nil }
        return value
    }

}

/// A server-accepted, fresh user turn is the primary evidence. For video
/// events lacking a call tag, require the active chat scope plus local speech
/// AFTER admission. A microphone level by itself never interrupts anything.
struct PalVoiceMotionTurnGate {
    private(set) var latestUser: String?
    private var armedUser: String?
    private var armedAt: TimeInterval?
    mutating func reset() { latestUser = nil; disarm() }
    mutating func disarm() { armedUser = nil; armedAt = nil }
    mutating func arm(now: TimeInterval) {
        guard let current = latestUser, !current.isEmpty, now.isFinite else { return }
        // Subsequent motor actions in the same turn must not move the
        // admission timestamp past speech that arrived during the first one.
        if armedUser == current, armedAt != nil { return }
        armedUser = current; armedAt = now
    }
    mutating func acceptUser(_ id: String, explicitCallTag: Bool, lastLocalSpeech: TimeInterval) -> Bool {
        guard !id.isEmpty, id != latestUser else { return false }
        latestUser = id
        guard let armedUser, let armedAt, id != armedUser,
              explicitCallTag || (lastLocalSpeech.isFinite && lastLocalSpeech > armedAt) else { return false }
        disarm()
        return true
    }
}

/// Mirror a live timeline update, never history. Without a call tag this is a
/// same-chat user line, not proof of who spoke into the local microphone.
enum MuseVideoCallerLine {
    static func hasExactCallTag(_ event: [String:Any], call: String) -> Bool {
        let payload = event["payload"] as? [String:Any] ?? [:]
        let tags = [event["call_id"],payload["call_id"],event["voice_call_id"],payload["voice_call_id"]].compactMap { $0 }
        return !call.isEmpty && !tags.isEmpty && tags.allSatisfy { $0 as? String == call }
    }

    static func accepts(_ event: [String: Any], thread: String?, call: String, id: String) -> Bool {
        guard let thread, !thread.isEmpty, !call.isEmpty, !id.isEmpty,
              event["type"] as? String == "event", event["event"] as? String == "message.user",
              let payload = event["payload"] as? [String: Any],
              payload["role"] == nil || payload["role"] as? String == "user",
              !MuseReplyText.isCommentary(payload) else { return false }
        let threads = [event["session_id"], payload["session_id"]].compactMap { $0 }
        let calls = [event["call_id"], payload["call_id"], event["voice_call_id"], payload["voice_call_id"]].compactMap { $0 }
        return !threads.isEmpty && threads.allSatisfy { $0 as? String == thread }
            && calls.allSatisfy { $0 as? String == call }
    }
}

/// A server call tag takes precedence. With no tag, only a verified chat's voice stream is
/// eligible; the player must also be playing a local reply before the view shows those words.
struct MuseServerCallCaptionGate {
    // One spoken turn can contain a short voice preface and multiple public
    // runtime replies. The timeline supplies cumulative text for each message.
    private var user: String?
    private var order: [String] = []
    private var parts: [String: String] = [:]
    private var parents: Set<String> = []
    private var completedAt: TimeInterval?
    private var retired: [String] = []

    @discardableResult
    mutating func beginUser(_ id: String) -> Bool {
        guard user != id else { return false }
        retired = Array((retired + order).suffix(128))
        user = id
        order.removeAll()
        parts.removeAll()
        parents.removeAll()
        completedAt = nil
        bound.removeAll()
        voiceOnly.removeAll()
        return true
    }

    var segmentCount: Int { order.count }

    mutating func snapshot(id: String, text: String, done: Bool, now: TimeInterval)
        -> (id: String, text: String, done: Bool)? {
        guard bound.contains(id), let first = order.first, let last = order.last else { return nil }
        if !text.isEmpty || done { parts[id] = text }
        if done && id == last && completedAt == nil { completedAt = now }
        let combined = order.compactMap { parts[$0] }.filter { !$0.isEmpty }.joined(separator: " ")
        return (first, combined, completedAt != nil)
    }

    private var bound: Set<String> = []
    private var denied: Set<String> = []
    private var voiceOnly: Set<String> = []

    func needsLocalPlayback(_ messageID: String) -> Bool { voiceOnly.contains(messageID) }

    mutating func accepts(_ event: [String: Any], callID: String, threadID: String?, messageID: String,
                          allowVoiceSource: Bool = false, playing: Bool = false, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard !callID.isEmpty, event["type"] as? String == "event",
              let name = event["event"] as? String,
              let payload = event["payload"] as? [String: Any],
              name == "message.assistant" || name == "delta.message_start" ||
              name == "delta.text_append" || name == "delta.message_done",
              payload["role"] == nil || payload["role"] as? String == "assistant",
              !MuseReplyText.isCommentary(payload) else { return false }

        // An event may carry metadata in the envelope or its payload. Disagreements fail closed.
        let tags = [event["call_id"], payload["call_id"], event["voice_call_id"], payload["voice_call_id"]].compactMap { $0 }
        let threads = [event["session_id"], payload["session_id"]].compactMap { $0 }
        if tags.contains(where: { $0 as? String != callID }) ||
            (threadID != nil && threads.contains(where: { $0 as? String != threadID })) {
            bound.remove(messageID)
            voiceOnly.remove(messageID)
            if denied.count < 128 { denied.insert(messageID) }
            return false
        }
        guard !denied.contains(messageID), !retired.contains(messageID) else { return false }
        let parent = MuseReplyText.id(payload["reply_to_message_id"] as? String)
            ?? MuseReplyText.id(payload["parent_message_id"] as? String)
        if !tags.isEmpty && (bound.count < 128 || bound.contains(messageID)) {
            bound.insert(messageID)
            voiceOnly.remove(messageID)
        } else if allowVoiceSource && bound.count < 128, !bound.contains(messageID),
                  name == "delta.message_start",
                  let threadID, threads.contains(where: { $0 as? String == threadID }),
                  let metadata = payload["metadata"] as? [String: Any] {
            let source = metadata["source"] as? String
            if source == "runtime" {
                // A generic runtime event alone is never evidence of a call.
                guard !voiceOnly.isEmpty, let end = completedAt, now >= end else { return false }
                if let parent, parent != messageID {
                    guard parent == user || parents.contains(parent) || bound.contains(parent) else { return false }
                    // A long spoken introduction can outlast the ordinary five-second
                    // window. Only extend it for a live, explicitly linked voice turn.
                    guard now - end <= 5 || (playing && (parent == user || voiceOnly.contains(parent))) else { return false }
                } else {
                    // Self-parented rows exist on dedicated gadget threads.
                    guard user != nil, now - end <= 2 else { return false }
                }
            } else if source != "runtime.voice_audio" { return false }
            bound.insert(messageID)
            voiceOnly.insert(messageID)
        }
        if bound.contains(messageID), !order.contains(messageID) {
            if let parent, parent != messageID { parents.insert(parent) }
            order.append(messageID)
            completedAt = nil
        }
        return bound.contains(messageID)
    }
}

/// Some side-chat history responses omit session IDs from every row. Only a
/// positive, previously verified server message ID can establish the selected
/// scope across that page; never infer scope from a title or matching prose.
enum MuseChatHistoryScope {
    struct Row: Equatable {
        let id: String
        let session: String?
    }
    static func indices(_ rows: [Row], session: String, verifiedIDs: Set<String>) -> [Int] {
        let exact = rows.indices.filter { rows[$0].session == session }
        let conflict = rows.contains { $0.session != nil && $0.session != session }
        let anchor = rows.contains { $0.session == nil && verifiedIDs.contains($0.id) }
        return anchor && !conflict ? Array(rows.indices) : exact
    }
}

/// Device presence is distinct from chat activity. Remote values are a short-lived
/// report from Muse, not an independently measured network connection.
struct MuseChatDirectoryDevice: Identifiable, Equatable, Codable {
    let id: String
    let title: String
    let online: Bool?
    let observed: Date
    let lastSeen: String?
    var model: String? = nil

    var displayTitle: String {
        guard let model, model != title else { return title }
        return title + " · " + model
    }

    func presence(now: Date = Date()) -> Bool? {
        guard now.timeIntervalSince(observed) >= 0, now.timeIntervalSince(observed) < 120 else { return nil }
        return online
    }
}

struct MuseChatDirectoryEntry: Identifiable, Equatable, Codable {
    let id: String
    let title: String
    var device: MuseChatDirectoryDevice? = nil
}

struct MuseChatDirectoryProbe {
    let nonce: String
    let sessionID: String?
    let expires: Date

    init(sessionID: String?, now: Date = Date(), nonce: String = UUID().uuidString.lowercased()) {
        self.sessionID = sessionID
        self.nonce = "PAL_CHAT_DIRECTORY_" + nonce
        self.expires = now.addingTimeInterval(90)
    }

    static let commandName = "chat.catalog.submit"
    static let commandDescription = """
    Reply to a user-initiated Pal Again catalog refresh. From your authorized chat.list and device.list tools, send only metadata using this command on the named requesting gadget, not as chat text. request_id is the exact pending ID. catalog_json is a JSON string: {"chats":[{"title":"name","session_id":"UUID","archived":false}],"devices":[{"id":"exact device ID","title":"name","model":"optional explicit model","online":true,"last_seen_at":"optional timestamp"}],"bindings":[{"session_id":"UUID","device_id":"exact device ID","source":"device.chat_identity"}]}. Only use a binding returned explicitly by a live device.chat_identity call, never guess from title. Omit unknown online or binding. If unavailable, send {"error":"unavailable"}. Up to 100 chats and 100 devices. Never read chat contents or modify chats. After command succeeds, reply briefly; do not print the catalog.
    """

    func prompt(deviceID: String) -> String {
        "Refresh Pal Again chats and device status via chat.catalog.submit on gadget \(deviceID), request_id \(nonce). Metadata only; no catalog in chat."
    }

    enum Result: Equatable {
        case directory([MuseChatDirectoryEntry], devices: [MuseChatDirectoryDevice])
        case unavailable
    }

    /// The Link invocation is accepted only for a currently pending, unexpired request,
    /// still in its originating selected chat. It cannot initiate a new request.
    func parseSubmission(_ arguments: [String: Any], sessionID: String?, now: Date = Date()) -> Result? {
        guard arguments["request_id"] as? String == nonce,
              let text = arguments["catalog_json"] as? String,
              sessionID == self.sessionID, now <= expires, text.utf8.count <= 100_000,
              let data = text.data(using: .utf8),
              let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parsePayload(result, now: now)
    }

    private func cleanTitle(_ raw: String) -> String? {
        let title = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && title.count <= 250 ? title : nil
    }

    private func cleanDeviceID(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf8.count <= 160, !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return raw
    }

    private func parsePayload(_ result: [String: Any], now: Date) -> Result? {
        if result["error"] is String { return .unavailable }
        guard let rows = result["chats"] as? [[String: Any]], rows.count <= 100 else { return nil }
        let rawDevices = result["devices"] as? [[String: Any]] ?? []
        let rawBindings = result["bindings"] as? [[String: Any]] ?? []
        guard rawDevices.count <= 100, rawBindings.count <= 100 else { return nil }
        var devices: [String: MuseChatDirectoryDevice] = [:]
        for row in rawDevices {
            guard let rawID = row["id"] as? String, let id = cleanDeviceID(rawID),
                  let rawTitle = row["title"] as? String, let title = cleanTitle(rawTitle) else { continue }
            guard devices[id] == nil else { continue }
            devices[id] = .init(id: id, title: title, online: row["online"] as? Bool, observed: now,
                                lastSeen: (row["last_seen_at"] as? String).map { String($0.prefix(100)) },
                                model: (row["model"] as? String).flatMap(cleanTitle))
        }
        var bindings: [String: Set<String>] = [:]
        for row in rawBindings {
            guard row["source"] as? String == "device.chat_identity",
                  let rawSession = row["session_id"] as? String, let uuid = UUID(uuidString: rawSession),
                  let deviceID = row["device_id"] as? String, devices[deviceID] != nil else { continue }
            bindings[uuid.uuidString.lowercased(), default: []].insert(deviceID)
        }
        var ids = Set<String>()
        var entries: [MuseChatDirectoryEntry] = []
        for row in rows {
            guard let rawID = row["session_id"] as? String, let uuid = UUID(uuidString: rawID),
                  let rawTitle = row["title"] as? String, let title = cleanTitle(rawTitle) else { return nil }
            let id = uuid.uuidString.lowercased()
            if row["archived"] as? Bool == true { continue }
            let linked = bindings[id].flatMap { $0.count == 1 ? $0.first : nil }.flatMap { devices[$0] }
            if ids.insert(id).inserted { entries.append(.init(id: id, title: title, device: linked)) }
        }
        return .directory(entries, devices: devices.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending })
    }
}

/// Short-lived local address book, cleared with pairing. No automation permission.
struct MuseChatDirectorySnapshot: Codable {
    static let key = "PalAgain.discoveredMuseChatDirectory.v1"
    let updated: Date
    let entries: [MuseChatDirectoryEntry]
    var devices: [MuseChatDirectoryDevice]? = nil

    private static func read(defaults: UserDefaults, now: Date) -> Self? {
        guard let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(Self.self, from: data),
              now.timeIntervalSince(snapshot.updated) >= 0,
              now.timeIntervalSince(snapshot.updated) < 24 * 60 * 60 else { return nil }
        return snapshot
    }

    static func load(defaults: UserDefaults = .standard, now: Date = Date()) -> [MuseChatDirectoryEntry] {
        read(defaults: defaults, now: now)?.entries ?? []
    }

    static func loadDevices(defaults: UserDefaults = .standard, now: Date = Date()) -> [MuseChatDirectoryDevice] {
        read(defaults: defaults, now: now)?.devices ?? []
    }

    static func save(_ rows: [MuseChatDirectoryEntry], devices: [MuseChatDirectoryDevice] = [], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(Self(updated: Date(), entries: rows, devices: devices)) {
            defaults.set(data, forKey: key)
        }
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

/// Presentation never treats an arbitrary conversation as a device. Local aliases
/// are explicit per-launch labels, not proof of remote presence.
struct MuseChatDirectoryPresentation: Equatable {
    enum Kind: Int { case current, configured, device, conversation }
    enum Status: Equatable {
        case online, offline, stale(Date), notReported, unlinked
    }
    let kind: Kind
    let title: String
    let conversationTitle: String
    let device: MuseChatDirectoryDevice?

    init(chatID: String, title: String, directory: [MuseChatDirectoryEntry],
         devices: [MuseChatDirectoryDevice], currentChatID: String?, currentDeviceID: String?,
         currentTitle: String, localAlias: String? = nil) {
        conversationTitle = title
        let binding = directory.first(where: { $0.id == chatID })?.device
        if chatID == currentChatID {
            kind = .current
            self.title = currentTitle
            device = devices.first(where: { $0.id == currentDeviceID })
                ?? (binding?.id == currentDeviceID ? binding : nil)
        } else if let localAlias {
            kind = .configured
            self.title = binding.map { $0.displayTitle == localAlias ? localAlias : localAlias + " · " + $0.displayTitle } ?? localAlias
            device = binding
        } else if let binding {
            kind = .device
            self.title = binding.displayTitle
            device = binding
        } else {
            kind = .conversation
            self.title = title
            device = nil
        }
    }

    var displayTitle: String {
        guard title != conversationTitle else { return title }
        return title + " · " + conversationTitle
    }

    func status(now: Date = Date()) -> Status {
        guard let device else { return kind == .conversation ? .unlinked : .notReported }
        let age = now.timeIntervalSince(device.observed)
        guard age >= 0, age < 120 else { return .stale(device.observed) }
        guard let online = device.presence(now: now) else { return .notReported }
        return online ? .online : .offline
    }

    static func status(for device: MuseChatDirectoryDevice, now: Date = Date()) -> Status {
        let age = now.timeIntervalSince(device.observed)
        guard age >= 0, age < 120 else { return .stale(device.observed) }
        guard let online = device.presence(now: now) else { return .notReported }
        return online ? .online : .offline
    }
}
