import AppKit
import AVFoundation
import Combine
import Darwin
import CoreBluetooth
import os
import SwiftUI
import UniformTypeIdentifiers

extension DeviceIdentity {
    var displayName: String {
        let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Pal Mac Again" : name
    }
}

final class MacCommandRegistry: MuseCommandDispatching {
    weak var voiceCall: MuseVoiceCall?
    var gadgetChatIDProvider: (() -> String)?
    var onSaveFileToDownloads: ((_ path: String, _ completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void) -> Void)?
    var onSendScreenCapture: ((_ jpegData: Data, _ completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void) -> Void)?
    var onSendCameraPhoto: ((_ jpegData: Data, _ completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void) -> Void)?
    var onCaptionChanged: ((_ text: String) -> Void)?
    var callStatusProvider: (() -> [String: Any])?
    var deviceHealthProvider: (() -> [String: Any])?
    var chatCatalogSubmit: (([String: Any]) -> Bool)?
    var chatIdentityProvider: (() -> [String: Any])?

    private let speechSynthesizer = AVSpeechSynthesizer()

    var commandSpecs: [String: Any] {
        var specs: [String: Any] = [
            "chat.catalog.submit": [
                "description": MuseChatDirectoryProbe.commandDescription,
                "params": [
                    "request_id": ["type": "string", "required": true],
                    "catalog_json": ["type": "string", "required": true]
                ]
            ],
            "device.chat_identity": [
                "description": "Return only this gadget's own chat UUID, exact node ID and local connection status, not the currently selected external chat. Use it to bind device presence to a chat.",
                "params": [:]
            ],
            "device.health": [
                "description": "Return macOS gadget health and connection status.",
                "params": [:],
            ],
            "device.status": [
                "description": "Return this Mac's battery level, charging state, OS version, and frontmost app.",
                "params": [:],
            ],
            "screen.capture": [
                "description": "Capture a screenshot of the user's Mac screen and send it to this chat so Muse can see what is on screen.",
                "params": [:],
            ],
            "camera.capture": [
                "description": "Take a single JPEG photo from the Mac's webcam and send it to this chat so Muse can see through the camera.",
                "params": [:],
            ],
            "clipboard.get": [
                "description": "Read the current plain text from the Mac clipboard.",
                "params": [:],
            ],
            "url.open": [
                "description": "Open an http or https URL in the default browser on this Mac.",
                "params": [
                    "url": ["type": "string", "required": true],
                ],
            ],
            "notify.send": [
                "description": "Show a native macOS notification banner to the user.",
                "params": [
                    "title": ["type": "string", "required": false],
                    "body": ["type": "string", "required": true],
                    "subtitle": ["type": "string", "required": false],
                ],
            ],
            "calendar.list": [
                "description": "List upcoming macOS Calendar events for the next N days (default 7).",
                "params": [
                    "days": ["type": "integer", "required": false],
                ],
            ],
            "calendar.create": [
                "description": "Create a new macOS Calendar event (ISO-8601 start_iso and end_iso).",
                "params": [
                    "title": ["type": "string", "required": true],
                    "start_iso": ["type": "string", "required": false],
                    "end_iso": ["type": "string", "required": false],
                    "notes": ["type": "string", "required": false],
                ],
            ],
            "reminders.list": [
                "description": "List incomplete macOS Reminders.",
                "params": [:],
            ],
            "reminders.create": [
                "description": "Create a new macOS Reminder.",
                "params": [
                    "title": ["type": "string", "required": true],
                    "due_iso": ["type": "string", "required": false],
                    "notes": ["type": "string", "required": false],
                ],
            ],
            "contacts.search": [
                "description": "Search macOS Contacts by name.",
                "params": [
                    "query": ["type": "string", "required": true],
                    "limit": ["type": "integer", "required": false],
                ],
            ],
            "call.start": [
                "description": "Start a live voice or video call with Muse on this Mac.",
                "params": [:],
            ],
            "call.status": [
                "description": "Return live call state on this Mac, including whether the microphone or speaker is muted, whether call video is hidden, and whether Hey Muse wake word is listening.",
                "params": [:],
            ],
            "call.mute": [
                "description": "Mute the microphone during an active call.",
                "params": [:],
            ],
            "call.unmute": [
                "description": "Unmute the microphone during an active call.",
                "params": [:],
            ],
            "call.hangup": [
                "description": "End the active call. Call this when the user asks to hang up; do not speak a second farewell afterward.",
                "params": [:],
            ],
            "clipboard.set": [
                "description": "Copy text to the Mac clipboard.",
                "params": [
                    "text": ["type": "string", "required": true],
                ],
            ],
            "audio.speak": [
                "description": "Speak a short phrase aloud on this Mac when not in an active call.",
                "params": [
                    "text": ["type": "string", "required": true],
                ],
            ],
            "display.set_name": [
                "description": "Set Muse's display name on this gadget.",
                "params": [
                    "name": ["type": "string", "required": true],
                ],
            ],
            "display.set_caption": [
                "description": "Show a short status caption on the Mac gadget dial.",
                "params": [
                    "text": ["type": "string", "required": true],
                ],
            ],
            "display.draw_file": [
                "description": "Send a file or image from the VM to this Mac; it is automatically saved to the user's Downloads folder.",
                "params": [
                    "path": ["type": "string", "required": true],
                ],
            ],
            "downloads.list": [
                "description": "List files in the user's macOS Downloads folder (names, sizes, modified dates, and total count).",
                "params": [
                    "limit": ["type": "integer", "required": false],
                ],
            ],
            "fs.roots": [
                "description": "List macOS folders the user has granted Muse access to (always includes Downloads plus any folders added in Settings).",
                "params": [:],
            ],
            "fs.list": [
                "description": "List files and subfolders inside a user-authorized macOS folder.",
                "params": [
                    "path": ["type": "string", "required": true],
                    "limit": ["type": "integer", "required": false],
                ],
            ],
            "fs.read": [
                "description": "Read a UTF-8 text file (up to 64 KB per call, supports byte offset for chunked reading of large files) inside a user-authorized macOS folder.",
                "params": [
                    "path": ["type": "string", "required": true],
                    "offset": ["type": "integer", "required": false],
                    "max_bytes": ["type": "integer", "required": false],
                ],
            ],
            "fs.write": [
                "description": "Create or overwrite a UTF-8 text file inside a user-authorized macOS folder.",
                "params": [
                    "path": ["type": "string", "required": true],
                    "content": ["type": "string", "required": true],
                ],
            ],
            "file.list_transfers": [
                "description": "List large files recently dropped onto Pal Again on this Mac that are ready for lossless chunked download via file.read_chunk.",
                "params": [:],
            ],
            "file.read_chunk": [
                "description": "Read a lossless binary chunk (base64, max 163840 raw bytes per call) from a large dropped file on this Mac by transfer_id and byte offset. Loop until has_more is false and verify sha256.",
                "params": [
                    "transfer_id": ["type": "string", "required": true],
                    "offset": ["type": "integer", "required": false],
                    "length": ["type": "integer", "required": false],
                ],
            ],
            "shortcuts.run": [
                "description": "Run an Apple Shortcut on this Mac by name (works in App Sandbox via shortcuts:// URL scheme).",
                "params": [
                    "name": ["type": "string", "required": true],
                    "input": ["type": "string", "required": false],
                ],
            ],
            "app.list": [
                "description": "List running desktop applications on this Mac (name, bundle_id, pid, active state).",
                "params": [:],
            ],
            "app.open": [
                "description": "Open or bring to front an application on this Mac by name or bundle_id (e.g. 'Safari', 'Notes', 'com.apple.Terminal').",
                "params": [
                    "name": ["type": "string", "required": true],
                ],
            ],
            "fs.mkdir": [
                "description": "Create a directory (with intermediate directories) inside an authorized folder.",
                "params": [
                    "path": ["type": "string", "required": true],
                ],
            ],
            "fs.move": [
                "description": "Move or rename a file or folder inside authorized folders.",
                "params": [
                    "from": ["type": "string", "required": true],
                    "to": ["type": "string", "required": true],
                ],
            ],
            "fs.delete": [
                "description": "Safely move a file or folder inside an authorized folder to macOS Trash.",
                "params": [
                    "path": ["type": "string", "required": true],
                ],
            ],
            "fs.search": [
                "description": "Search for files by filename substring inside an authorized folder.",
                "params": [
                    "path": ["type": "string", "required": true],
                    "query": ["type": "string", "required": true],
                    "limit": ["type": "integer", "required": false],
                ],
            ],
            "timer.set": [
                "description": "Set a countdown timer on this Mac (plays sound, shows notification, and notifies Muse in chat when done).",
                "params": [
                    "seconds": ["type": "integer", "required": true],
                    "label": ["type": "string", "required": false],
                ],
            ],
            "timer.list": [
                "description": "List active countdown timers on this Mac.",
                "params": [:],
            ],
            "timer.cancel": [
                "description": "Cancel an active timer by id.",
                "params": [
                    "id": ["type": "string", "required": true],
                ],
            ],
            "audio.devices": [
                "description": "List available audio input (microphones) and output (speakers) devices and which ones are active by default.",
                "params": [:],
            ],
            "display.info": [
                "description": "List connected displays on this Mac with resolution, scale factor, and main display status.",
                "params": [:],
            ],
        ]
        if !MacNativeCapabilities.isSandboxed {
            specs["audio.volume"] = [
                "description": "Get or set the Mac's output volume (0-100) and mute state.",
                "params": [
                    "level": ["type": "integer", "required": false],
                    "muted": ["type": "boolean", "required": false],
                ],
            ]
            specs["media.control"] = [
                "description": "Control media playback on this Mac (play_pause, next, previous).",
                "params": [
                    "action": ["type": "string", "required": true],
                ],
            ]
            specs["shortcuts.list"] = [
                "description": "List available Apple Shortcuts on this Mac.",
                "params": [:],
            ]
            specs["system.run"] = [
                "description": "Execute a zsh shell command on this Mac (prompts the user for approval unless approved for the session).",
                "params": [
                    "command": ["type": "string", "required": true],
                    "timeout_s": ["type": "number", "required": false],
                ],
            ]
            specs["app.quit"] = [
                "description": "Gracefully quit a running desktop application by name or bundle_id (Direct Edition only).",
                "params": [
                    "name": ["type": "string", "required": true],
                ],
            ]
            specs["window.list"] = [
                "description": "List visible application windows on screen with app name, title, and size (Direct Edition only).",
                "params": [
                    "limit": ["type": "integer", "required": false],
                ],
            ]
            specs["applescript.run"] = [
                "description": "Execute an AppleScript snippet via osascript after explicit user approval (Direct Edition only).",
                "params": [
                    "script": ["type": "string", "required": true],
                ],
            ]
            specs["computer.status"] = [
                "description": "Check Computer Use readiness on this Mac: Accessibility trust, Screen Recording permission, cursor position, frontmost app, and displays (Direct Edition only).",
                "params": [:],
            ]
            specs["computer.move"] = [
                "description": "Move the macOS mouse cursor to screen coordinates (x, y) (Direct Edition + Computer Use enabled).",
                "params": [
                    "x": ["type": "number", "required": true],
                    "y": ["type": "number", "required": true],
                ],
            ]
            specs["computer.click"] = [
                "description": "Click the mouse at screen coordinates (x, y). Supports button ('left'/'right'), clicks (1-3), and modifiers (['cmd','shift','alt','ctrl']).",
                "params": [
                    "x": ["type": "number", "required": true],
                    "y": ["type": "number", "required": true],
                    "button": ["type": "string", "required": false],
                    "clicks": ["type": "integer", "required": false],
                    "modifiers": ["type": "array", "required": false],
                ],
            ]
            specs["computer.drag"] = [
                "description": "Drag the mouse smoothly from (from_x, from_y) to (to_x, to_y).",
                "params": [
                    "from_x": ["type": "number", "required": true],
                    "from_y": ["type": "number", "required": true],
                    "to_x": ["type": "number", "required": true],
                    "to_y": ["type": "number", "required": true],
                ],
            ]
            specs["computer.scroll"] = [
                "description": "Scroll vertically (dy) and/or horizontally (dx) in lines, optionally moving to (x, y) first.",
                "params": [
                    "dx": ["type": "integer", "required": false],
                    "dy": ["type": "integer", "required": false],
                    "x": ["type": "number", "required": false],
                    "y": ["type": "number", "required": false],
                ],
            ]
            specs["computer.type"] = [
                "description": "Type Unicode text into the currently focused field on this Mac.",
                "params": [
                    "text": ["type": "string", "required": true],
                ],
            ]
            specs["computer.key"] = [
                "description": "Press a key or keyboard shortcut (e.g. 'enter', 'escape', 'tab', 'cmd+c', 'cmd+v', 'cmd+l', 'cmd+space').",
                "params": [
                    "combo": ["type": "string", "required": true],
                ],
            ]
            specs["computer.inspect"] = [
                "description": "Inspect the Accessibility UI tree of the frontmost window (returns interactive elements with id, role, title, and x/y coordinates).",
                "params": [
                    "max_elements": ["type": "integer", "required": false],
                ],
            ]
            specs["computer.action"] = [
                "description": "Perform an Accessibility action ('press', 'focus', 'set_value') on an element_id returned by computer.inspect.",
                "params": [
                    "element_id": ["type": "string", "required": true],
                    "action": ["type": "string", "required": false],
                    "value": ["type": "string", "required": false],
                ],
            ]
            // Пользовательские JSON-команды из ~/Library/Application Support/PalAgain/commands.json
            for (customName, customSpec) in MacCustomCommandsManager.shared.commandSpecs() where specs[customName] == nil {
                specs[customName] = customSpec
            }
        }
        return specs
    }

    func dispatchCommand(
        name: String,
        arguments: [String: Any],
        timeoutMS: Int?,
        onWorkerFinished: @escaping () -> Void,
        completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void
    ) {
        let finish: (Bool, [String: Any]) -> Void = { ok, value in
            MacTelemetryService.shared.record("command_finish", detail: "\(name.prefix(96)):\(ok ? "success" : "failure")")
            completion(ok, value)
            onWorkerFinished()
        }
        switch name {
        case "chat.catalog.submit":
            DispatchQueue.main.async { [weak self] in
                let accepted = self?.chatCatalogSubmit?(arguments) == true
                finish(accepted, accepted ? ["accepted": true] : ["error": "no_matching_catalog_request"])
            }
        case "device.chat_identity":
            DispatchQueue.main.async { [weak self] in
                guard let value = self?.chatIdentityProvider?() else { finish(false, ["error": "unavailable"]); return }
                finish(true, value)
            }
        case "device.health":
            DispatchQueue.main.async { [weak self] in
                let health = self?.deviceHealthProvider?() ?? ["status": "ok", "platform": "macos"]
                finish(true, health)
            }
        case "device.status":
            finish(true, MacNativeCapabilities.deviceStatus())
        case "screen.capture":
            MacNativeCapabilities.captureMainScreenJPEG { [weak self] result in
                switch result {
                case .success(let jpeg):
                    guard let onSend = self?.onSendScreenCapture else {
                        finish(false, ["error": "unavailable"])
                        return
                    }
                    onSend(jpeg) { ok, info in
                        finish(ok, info)
                    }
                case .failure(let err):
                    finish(false, ["error": err.localizedDescription])
                }
            }
        case "camera.capture":
            MacNativeCapabilities.captureCameraPhotoJPEG { [weak self] result in
                switch result {
                case .success(let jpeg):
                    guard let onSend = self?.onSendCameraPhoto else {
                        finish(false, ["error": "unavailable"])
                        return
                    }
                    onSend(jpeg) { ok, info in
                        finish(ok, info)
                    }
                case .failure(let err):
                    finish(false, ["error": err.localizedDescription])
                }
            }
        case "clipboard.get":
            DispatchQueue.main.async {
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                let clipped = text.count > 32_768 ? String(text.prefix(32_768)) : text
                finish(true, ["text": clipped, "length": text.count, "truncated": text.count > 32_768])
            }
        case "url.open":
            let raw = (arguments["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: raw),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                finish(false, ["error": "invalid_url"])
                return
            }
            DispatchQueue.main.async {
                let opened = NSWorkspace.shared.open(url)
                finish(opened, ["opened": opened, "url": raw])
            }
        case "notify.send":
            let title = arguments["title"] as? String ?? "Muse"
            let body = (arguments["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle = arguments["subtitle"] as? String
            guard !body.isEmpty else {
                finish(false, ["error": "empty_body"])
                return
            }
            MacNativeCapabilities.sendNotification(title: title, body: body, subtitle: subtitle) { ok, info in
                finish(ok, info)
            }
        case "audio.volume":
            MacNativeCapabilities.handleVolume(arguments: arguments) { ok, info in
                finish(ok, info)
            }
        case "media.control":
            let action = arguments["action"] as? String ?? "play_pause"
            MacNativeCapabilities.handleMediaControl(action: action) { ok, info in
                finish(ok, info)
            }
        case "calendar.list":
            let days = arguments["days"] as? Int ?? 7
            MacNativeCapabilities.listCalendarEvents(days: days) { ok, info in
                finish(ok, info)
            }
        case "calendar.create":
            MacNativeCapabilities.createCalendarEvent(arguments: arguments) { ok, info in
                finish(ok, info)
            }
        case "reminders.list":
            MacNativeCapabilities.listReminders { ok, info in
                finish(ok, info)
            }
        case "reminders.create":
            MacNativeCapabilities.createReminder(arguments: arguments) { ok, info in
                finish(ok, info)
            }
        case "contacts.search":
            let query = arguments["query"] as? String ?? ""
            let limit = arguments["limit"] as? Int ?? 10
            MacNativeCapabilities.searchContacts(query: query, limit: limit) { ok, info in
                finish(ok, info)
            }
        case "call.start":
            let thread = gadgetChatIDProvider?()
            DispatchQueue.main.async { [weak voiceCall] in
                voiceCall?.start(threadID: thread)
            }
            finish(true, ["started": true])
        case "call.status":
            DispatchQueue.main.async { [weak self] in
                let status = self?.callStatusProvider?() ?? ["in_call": false, "call_phase": "idle"]
                finish(true, status)
            }
        case "call.mute":
            DispatchQueue.main.async { [weak voiceCall] in
                voiceCall?.isMuted = true
            }
            finish(true, ["muted": true])
        case "call.unmute":
            DispatchQueue.main.async { [weak voiceCall] in
                voiceCall?.isMuted = false
            }
            finish(true, ["muted": false])
        case "call.hangup":
            DispatchQueue.main.async { [weak voiceCall] in
                _ = voiceCall?.requestRemoteHangUp()
            }
            finish(true, ["ended": true])
        case "clipboard.set":
            let text = arguments["text"] as? String ?? ""
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            finish(true, ["copied": true, "length": text.count])
        case "shortcuts.list":
            guard !MacNativeCapabilities.isSandboxed else {
                finish(false, ["error": "unsupported_in_sandbox"])
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                proc.arguments = ["list"]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = Pipe()
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let names = out.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
                    finish(proc.terminationStatus == 0, ["shortcuts": names])
                } catch {
                    finish(false, ["error": error.localizedDescription])
                }
            }
        case "shortcuts.run":
            let shortcutName = (arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shortcutName.isEmpty else {
                finish(false, ["error": "missing_name"])
                return
            }
            let inputText = arguments["input"] as? String
            if MacNativeCapabilities.isSandboxed {
                MacNativeCapabilities.runShortcutViaURL(name: shortcutName, input: inputText) { ok, info in
                    finish(ok, info)
                }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                proc.arguments = ["run", shortcutName]
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                if let inputText, let data = inputText.data(using: .utf8) {
                    let inPipe = Pipe()
                    proc.standardInput = inPipe
                    try? inPipe.fileHandleForWriting.write(contentsOf: data)
                    try? inPipe.fileHandleForWriting.close()
                }
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    finish(proc.terminationStatus == 0, ["ran": shortcutName, "output": out])
                } catch {
                    finish(false, ["error": error.localizedDescription])
                }
            }
        case "system.run":
            let command = (arguments["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let timeout = (arguments["timeout_s"] as? Double) ?? Double(arguments["timeout_s"] as? Int ?? 30)
            MacNativeCapabilities.runShellCommand(command: command, timeoutSeconds: timeout, requireApproval: true) { ok, info in
                finish(ok, info)
            }
        case "audio.speak":
            let text = (arguments["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                finish(false, ["error": "empty_text"])
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let utterance = AVSpeechUtterance(string: text)
                self.speechSynthesizer.speak(utterance)
            }
            finish(true, ["spoken": true])
        case "display.set_name":
            let newName = (arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !newName.isEmpty { MuseAgentName.save(newName) }
            finish(!newName.isEmpty, ["name": newName])
        case "display.set_caption":
            let caption = (arguments["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { [weak self] in
                self?.onCaptionChanged?(caption)
            }
            finish(true, ["caption": caption])
        case "display.draw_file":
            let path = arguments["path"] as? String ?? ""
            guard let onSaveFileToDownloads else {
                finish(false, ["error": "unavailable"])
                return
            }
            onSaveFileToDownloads(path) { success, value in
                finish(success, value)
            }
        case "downloads.list":
            let limit = max(1, min(100, arguments["limit"] as? Int ?? 50))
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withDownloadsAccess { dir -> [String: Any] in
                    let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
                    let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
                    let fmt = ISO8601DateFormatter()
                    let sorted = urls.sorted { a, b in
                        let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        return da > db
                    }
                    let items: [[String: Any]] = sorted.prefix(limit).map { u in
                        let rv = try? u.resourceValues(forKeys: Set(keys))
                        var entry: [String: Any] = [
                            "name": u.lastPathComponent,
                            "is_directory": rv?.isDirectory ?? false,
                        ]
                        if let sz = rv?.fileSize { entry["size_bytes"] = sz }
                        if let m = rv?.contentModificationDate { entry["modified"] = fmt.string(from: m) }
                        return entry
                    }
                    return [
                        "path": dir.path,
                        "total_count": urls.count,
                        "shown_count": items.count,
                        "files": items,
                    ]
                }
                switch res {
                case .success(let payload): finish(true, payload)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.roots":
            finish(true, ["roots": MacScopedFolderManager.shared.allAllowedRoots()])
        case "fs.list":
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { finish(false, ["error": "missing_path"]); return }
            let limit = max(1, min(150, arguments["limit"] as? Int ?? 60))
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: path) { dirURL -> [String: Any] in
                    let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
                    let urls = try FileManager.default.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
                    let fmt = ISO8601DateFormatter()
                    let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    let items: [[String: Any]] = sorted.prefix(limit).map { u in
                        let rv = try? u.resourceValues(forKeys: Set(keys))
                        var entry: [String: Any] = [
                            "name": u.lastPathComponent,
                            "path": u.path,
                            "is_directory": rv?.isDirectory ?? false,
                        ]
                        if let sz = rv?.fileSize { entry["size_bytes"] = sz }
                        if let m = rv?.contentModificationDate { entry["modified"] = fmt.string(from: m) }
                        return entry
                    }
                    return ["path": dirURL.path, "total_count": urls.count, "shown_count": items.count, "entries": items]
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.read":
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { finish(false, ["error": "missing_path"]); return }
            let offset = max(0, arguments["offset"] as? Int ?? 0)
            let maxBytes = max(256, min(65_536, arguments["max_bytes"] as? Int ?? 65_536))
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: path) { fileURL -> [String: Any] in
                    let data = try Data(contentsOf: fileURL)
                    let total = data.count
                    let start = min(offset, total)
                    let end = min(start + maxBytes, total)
                    let slice = data[start..<end]
                    let text = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
                    return [
                        "path": fileURL.path,
                        "total_bytes": total,
                        "offset": start,
                        "read_bytes": slice.count,
                        "has_more": end < total,
                        "content": text,
                    ]
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.write":
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let content = arguments["content"] as? String ?? ""
            guard !path.isEmpty else { finish(false, ["error": "missing_path"]); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: path) { fileURL -> [String: Any] in
                    try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let data = Data(content.utf8)
                    try data.write(to: fileURL, options: .atomic)
                    return ["path": fileURL.path, "bytes": data.count, "written": true]
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "file.list_transfers":
            finish(true, ["transfers": MacDroppedTransferStore.shared.listTransfers()])
        case "file.read_chunk":
            let transferID = (arguments["transfer_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !transferID.isEmpty else { finish(false, ["error": "missing_transfer_id"]); return }
            let offset = max(0, arguments["offset"] as? Int ?? 0)
            let length = arguments["length"] as? Int ?? MacDroppedTransferStore.defaultChunkBytes
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacDroppedTransferStore.shared.readChunk(transferID: transferID, offset: offset, length: length) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "app.list":
            DispatchQueue.main.async {
                let apps = MacNativeCapabilities.listRunningApps()
                finish(true, ["count": apps.count, "apps": apps])
            }
        case "app.open":
            let name = (arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            MacNativeCapabilities.openApp(nameOrBundleID: name) { res in
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "app.quit":
            let name = (arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                switch MacNativeCapabilities.quitApp(nameOrBundleID: name) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.mkdir":
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { finish(false, ["error": "missing_path"]); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: path) { dirURL -> [String: Any] in
                    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    return ["created": true, "path": dirURL.path]
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.move":
            let fromPath = (arguments["from"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let toPath = (arguments["to"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fromPath.isEmpty, !toPath.isEmpty else { finish(false, ["error": "missing_from_or_to"]); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: fromPath) { srcURL -> [String: Any] in
                    let inner = MacScopedFolderManager.shared.withAccess(to: toPath) { dstURL -> [String: Any] in
                        try FileManager.default.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: srcURL, to: dstURL)
                        return ["moved": true, "from": srcURL.path, "to": dstURL.path]
                    }
                    return try inner.get()
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.delete":
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { finish(false, ["error": "missing_path"]); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: path) { targetURL -> [String: Any] in
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: targetURL, resultingItemURL: &resulting)
                    return ["trashed": true, "path": targetURL.path, "trash_path": resulting?.path ?? ""]
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "fs.search":
            let path = (arguments["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let query = (arguments["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !path.isEmpty, !query.isEmpty else { finish(false, ["error": "missing_path_or_query"]); return }
            let limit = max(1, min(100, arguments["limit"] as? Int ?? 40))
            DispatchQueue.global(qos: .userInitiated).async {
                let res = MacScopedFolderManager.shared.withAccess(to: path) { dirURL -> [String: Any] in
                    var matches: [[String: Any]] = []
                    if let enumerator = FileManager.default.enumerator(
                        at: dirURL,
                        includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                        options: [.skipsHiddenFiles, .skipsPackageDescendants]
                    ) {
                        var scanned = 0
                        for case let fileURL as URL in enumerator {
                            scanned += 1
                            if scanned > 4000 { break }
                            if fileURL.lastPathComponent.lowercased().contains(query) {
                                let rv = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                                matches.append([
                                    "name": fileURL.lastPathComponent,
                                    "path": fileURL.path,
                                    "is_directory": rv?.isDirectory ?? false,
                                    "size_bytes": rv?.fileSize ?? 0
                                ])
                                if matches.count >= limit { break }
                            }
                        }
                    }
                    return ["root": dirURL.path, "query": query, "count": matches.count, "matches": matches]
                }
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "timer.set":
            let seconds = arguments["seconds"] as? Int ?? 0
            guard seconds > 0 else { finish(false, ["error": "invalid_seconds"]); return }
            let label = arguments["label"] as? String ?? "Timer"
            finish(true, MacTimerManager.shared.setTimer(seconds: seconds, label: label))
        case "timer.list":
            let list = MacTimerManager.shared.listTimers()
            finish(true, ["count": list.count, "timers": list])
        case "timer.cancel":
            let id = (arguments["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { finish(false, ["error": "missing_id"]); return }
            let ok = MacTimerManager.shared.cancelTimer(id: id)
            finish(ok, ["cancelled": ok, "id": id])
        case "audio.devices":
            finish(true, MacNativeCapabilities.audioDevicesInfo())
        case "display.info":
            DispatchQueue.main.async {
                finish(true, MacNativeCapabilities.displayInfo())
            }
        case "window.list":
            let limit = max(1, min(60, arguments["limit"] as? Int ?? 30))
            DispatchQueue.main.async {
                switch MacNativeCapabilities.listVisibleWindows(limit: limit) {
                case .success(let list): finish(true, ["count": list.count, "windows": list])
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "applescript.run":
            let script = arguments["script"] as? String ?? ""
            MacNativeCapabilities.runAppleScript(script) { res in
                switch res {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.status":
            DispatchQueue.main.async {
                finish(true, MacComputerUseEngine.shared.statusPayload())
            }
        case "computer.move":
            let x = (arguments["x"] as? Double) ?? Double(arguments["x"] as? Int ?? 0)
            let y = (arguments["y"] as? Double) ?? Double(arguments["y"] as? Int ?? 0)
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.moveCursor(x: x, y: y) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.click":
            let x = (arguments["x"] as? Double) ?? Double(arguments["x"] as? Int ?? 0)
            let y = (arguments["y"] as? Double) ?? Double(arguments["y"] as? Int ?? 0)
            let button = arguments["button"] as? String ?? "left"
            let clicks = arguments["clicks"] as? Int ?? 1
            let mods = arguments["modifiers"] as? [String] ?? []
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.click(x: x, y: y, button: button, clicks: clicks, modifiers: mods) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.drag":
            let fx = (arguments["from_x"] as? Double) ?? Double(arguments["from_x"] as? Int ?? 0)
            let fy = (arguments["from_y"] as? Double) ?? Double(arguments["from_y"] as? Int ?? 0)
            let tx = (arguments["to_x"] as? Double) ?? Double(arguments["to_x"] as? Int ?? 0)
            let ty = (arguments["to_y"] as? Double) ?? Double(arguments["to_y"] as? Int ?? 0)
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.drag(fromX: fx, fromY: fy, toX: tx, toY: ty) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.scroll":
            let dx = Int32(arguments["dx"] as? Int ?? 0)
            let dy = Int32(arguments["dy"] as? Int ?? 0)
            let x = (arguments["x"] as? Double) ?? (arguments["x"] as? Int).map(Double.init)
            let y = (arguments["y"] as? Double) ?? (arguments["y"] as? Int).map(Double.init)
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.scroll(dx: dx, dy: dy, x: x, y: y) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.type":
            let text = arguments["text"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.typeText(text) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.key":
            let combo = arguments["combo"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.pressKey(combo: combo) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.inspect":
            let maxEl = arguments["max_elements"] as? Int ?? 80
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.inspectFrontmostUI(maxElements: maxEl) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        case "computer.action":
            let elemID = (arguments["element_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let action = arguments["action"] as? String ?? "press"
            let value = arguments["value"] as? String
            DispatchQueue.global(qos: .userInitiated).async {
                switch MacComputerUseEngine.shared.performUIAction(elementID: elemID, action: action, value: value) {
                case .success(let val): finish(true, val)
                case .failure(let err): finish(false, ["error": err.localizedDescription])
                }
            }
        default:
            if !MacNativeCapabilities.isSandboxed && MacCustomCommandsManager.shared.hasCommand(name) {
                MacCustomCommandsManager.shared.execute(name: name, params: arguments) { ok, val in
                    finish(ok, val)
                }
            } else {
                finish(false, ["error": "unsupported_command"])
            }
        }
    }
}

// Acquire before creating PalMacState. Two launchd/Launch Services requests
// can race before either process appears in NSWorkspace. Never unlink the lock.
private enum PalInstance {
    static func acquire(in directory: URL) throws -> Int32? {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("instance.lock").path
        let fd = Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        let code = errno
        close(fd)
        if code == EWOULDBLOCK { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}

@main
struct PalMacAgainEntry {
    static func main() {
        let lock: Int32
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true)
            guard let fd = try PalInstance.acquire(in: support.appendingPathComponent("PalMacAgain")) else { return }
            lock = fd
        } catch {
            NSLog("Pal Again: cannot lock the application directory (%ld)", (error as NSError).code)
            return
        }
        defer { close(lock) }
        let app = NSApplication.shared
        let delegate = PalMacAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

enum MacHardwareCapabilities {
    /// Новые Mac на базе Apple Silicon (M1 / M2 / M3 / M4 и новее) с аппаратным Neural Engine.
    static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    /// Статическое удаление фона (кэшируемое по петле) требует macOS 14+ (Vision Instance Mask).
    static var supportsIdleCutout: Bool {
        if #available(macOS 14.0, *) { return true }
        return false
    }

    /// Удаление фона в реальном времени во время видеозвонка разрешено только на Apple Silicon + macOS 14+.
    static var supportsRealtimeCallCutout: Bool {
        if #available(macOS 14.0, *) { return isAppleSilicon }
        return false
    }
}

enum PalMacLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case en = "en"
    case ru = "ru"
    case es = "es"
    case zhHans = "zh-Hans"
    case ja = "ja"
    case de = "de"
    case fr = "fr"
    case it = "it"
    case ko = "ko"
    case ptBR = "pt-BR"
    case zhHant = "zh-Hant"

    var id: String { rawValue }

    var languageCode: String? {
        self == .system ? nil : rawValue
    }

    var title: String {
        switch self {
        case .system: return PalL10n.text("mac.lang.system")
        case .en: return "English"
        case .ru: return "Русский"
        case .es: return "Español"
        case .zhHans: return "简体中文"
        case .ja: return "日本語"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .it: return "Italiano"
        case .ko: return "한국어"
        case .ptBR: return "Português (Brasil)"
        case .zhHant: return "繁體中文"
        }
    }
}

enum MacPermissionStatus: Equatable {
    case granted
    case notDetermined
    case denied
    case systemManaged
}

final class PalMacState: ObservableObject {
    private static let showMenuBarKey = "PalMacAgain.showMenuBarIcon"
    private static let alwaysOnTopKey = "PalMacAgain.alwaysOnTop"
    private static let selectedSkinKey = "PalMacAgain.selectedSkin"
    private static let edgeDockEdgeKey = "PalMacAgain.edgeDockEdge"
    private static let edgeDockFractionKey = "PalMacAgain.edgeDockFraction"
    private static let edgeDockIconKey = "PalMacAgain.edgeDockIcon"
    private static let customEdgeIconPathKey = "PalMacAgain.customEdgeIconPath"
    private static let gadgetChatKey = "PalMacAgain.gadgetChatSessionID"
    private static let gadgetGreetingKey = "PalMacAgain.gadgetChatGreetingPending"
    private static let loggingEnabledKey = "PalMacAgain.loggingEnabled"
    private static let downloadsVerifiedKey = "PalMacAgain.downloadsVerified"
    private static let removeAvatarBgKey = "PalMacAgain.removeAvatarBackground"
    private static let removeCallBgKey = "PalMacAgain.removeCallBackground"
    private static let wakeWordEnabledKey = "PalMacAgain.wakeWordEnabled"
    private static let wakeWordSensitivityKey = "PalMacAgain.wakeWordSensitivity"
    private static let appLanguageKey = "PalMacAgain.appLanguage"
    private static let skinScaleKey = "PalMacAgain.skinScale"
    private static let companionBallVariantKey = "PalMacAgain.companionBallVariant"
    private static let companionBallAutoCloseKey = "PalMacAgain.companionBallAutoClose"
    private static let wastelandPaletteKey = "PalMacAgain.wastelandPalette"
    private static let wastelandColorVideoKey = "PalMacAgain.wastelandColorVideo"
    private static let communicatorSoundsKey = "PalMacAgain.communicatorSoundsEnabled"
    private static let communicatorAutoOpenKey = "PalMacAgain.communicatorAutoOpenOnCall"
    private static let tricorderSoundsKey = "PalMacAgain.tricorderSoundsEnabled"
    private static let chatFontSizeKey = "PalMacAgain.chatFontSize"
    private static let chatSessionModeKey = "PalMacAgain.chatSessionMode"
    private static let chatAutoSyncKey = "PalMacAgain.chatAutoSync"
    private static let chatAlwaysOnTopKey = "PalMacAgain.chatAlwaysOnTop"

    @Published var gadgetChatSessionID: String
    @Published var captionFontSize = CaptionFont.load() {
        didSet { UserDefaults.standard.set(Double(captionFontSize), forKey: CaptionFont.key) }
    }
    @Published var callCaptionsEnabled = UserDefaults.standard.bool(forKey: "PalMacAgain.callCaptions") {
        didSet { UserDefaults.standard.set(callCaptionsEnabled, forKey: "PalMacAgain.callCaptions") }
    }
    @Published var isInCall = false {
        didSet { if isInCall { MuseChatAudioPlayback.shared.stop() } }
    }
    @Published var isMuted = false
    @Published var isCallVideoVisible = false
    @Published var isMinimizedToEdge = false {
        didSet {
            if oldValue != isMinimizedToEdge {
                MacTelemetryService.shared.record("edge_dock", detail: isMinimizedToEdge ? "minimized" : "expanded")
            }
        }
    }
    @Published var genieProgress: CGFloat = 0

    var genieAnchor: UnitPoint {
        switch edgeDockEdge {
        case .right: return .trailing
        case .left: return .leading
        case .top: return .top
        case .bottom: return .bottom
        }
    }
    @Published var edgeDockEdge: EdgeDockEdge {
        didSet {
            UserDefaults.standard.set(edgeDockEdge.rawValue, forKey: Self.edgeDockEdgeKey)
        }
    }
    @Published var edgeDockOffsetFraction: Double {
        didSet {
            UserDefaults.standard.set(edgeDockOffsetFraction, forKey: Self.edgeDockFractionKey)
        }
    }
    @Published var edgeDockIconStyle: EdgeDockIconStyle {
        didSet {
            UserDefaults.standard.set(edgeDockIconStyle.rawValue, forKey: Self.edgeDockIconKey)
        }
    }
    @Published var customEdgeIconPath: String? {
        didSet {
            UserDefaults.standard.set(customEdgeIconPath, forKey: Self.customEdgeIconPathKey)
        }
    }
    @Published var videoCallsWithAvatar: Bool {
        didSet {
            UserDefaults.standard.set(videoCallsWithAvatar, forKey: MuseVoiceCall.videoCallsKey)
            runtime.restartConnection()
        }
    }
    @Published var fullDuplexCalls: Bool {
        didSet {
            UserDefaults.standard.set(fullDuplexCalls, forKey: MuseVoiceCall.fullDuplexKey)
        }
    }
    @Published var callSoundsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(callSoundsEnabled, forKey: MuseVoiceCall.callSoundsEnabledKey)
        }
    }
    @Published var museGreetsFirst: Bool {
        didSet {
            UserDefaults.standard.set(museGreetsFirst, forKey: MuseVoiceCall.greetingKey)
        }
    }
    @Published var callIdleTimeout: MuseCallIdleTimeout {
        didSet {
            UserDefaults.standard.set(callIdleTimeout.rawValue, forKey: MuseVoiceCall.idleTimeoutKey)
        }
    }
    @Published var wakeWordEnabled: Bool {
        didSet {
            UserDefaults.standard.set(wakeWordEnabled, forKey: Self.wakeWordEnabledKey)
            syncWakeWordState()
        }
    }
    @Published var wakeWordSensitivity: PalWakeWordSensitivity {
        didSet {
            UserDefaults.standard.set(wakeWordSensitivity.rawValue, forKey: Self.wakeWordSensitivityKey)
            syncWakeWordState()
        }
    }
    @Published var isWakeWordListening = false
    @Published var isSpeakerMuted = false
    @Published var isVideoHidden = false
    @Published var micLevel: Double = 0
    @Published var speakerLevel: Double = 0
    @Published var recentChatMessages: [GadgetChatEntry] = []
    @Published var isChatOpen = false {
        didSet { if oldValue != isChatOpen { updateChatHistoryPolling() } }
    }
    @Published var chatMessages: [MacChatMessage] = []
    @Published var pendingChatAttachments: [URL] = []
    @Published var chatActivity: String? = nil
    @Published var chatIsThinking = false
    private var chatThinkingTimeoutItem: DispatchWorkItem?
    @Published var isSyncingChat = false
    @Published var chatFontSize: MacChatFontSize {
        didSet { UserDefaults.standard.set(chatFontSize.rawValue, forKey: Self.chatFontSizeKey) }
    }
    @Published var connectedChats: [MacConnectedChat] = []
    @Published private(set) var discoveredChatDirectory: [MuseChatDirectoryEntry] = MuseChatDirectorySnapshot.load()
    @Published private(set) var discoveredChatDevices: [MuseChatDirectoryDevice] = MuseChatDirectorySnapshot.loadDevices()
    func chatDirectoryPresentation(_ chatID: String, title: String) -> MuseChatDirectoryPresentation {
        #if DEBUG
        let alias = localChatAliases[chatID]
        #else
        let alias: String? = nil
        #endif
        return .init(chatID: chatID, title: title, directory: discoveredChatDirectory, devices: discoveredChatDevices,
            currentChatID: gadgetChatSessionID, currentDeviceID: identity.nodeID,
            currentTitle: identity.displayName, localAlias: alias)
    }
    @Published private(set) var isDiscoveringChats = false
    @Published private(set) var chatDirectoryError: String?
    private var chatDirectoryProbe: MuseChatDirectoryProbe?
#if DEBUG
    private var lastCatalogSubmissionID: String?
#endif
#if DEBUG
    @Published private(set) var localDeviceChatIDs = Set<String>()
    @Published private(set) var localChatAliases: [String: String] = [:]
    func toggleLocalControlForSelectedChat() {
        guard !MacNativeCapabilities.isSandboxed, chatSessionMode == .connected, let id = selectedConnectedChatID else { return }
        if localDeviceChatIDs.contains(id) { localDeviceChatIDs.remove(id) }
        else { localDeviceChatIDs.insert(id) }
    }
#endif
    @Published private(set) var selectedConnectedChatID: String?
    private static let connectedChatsKey = "PalMacAgain.connectedChats"
    private static let selectedConnectedChatKey = "PalMacAgain.selectedConnectedChat"
    @Published var chatSessionMode: MacChatSessionMode {
        didSet { UserDefaults.standard.set(chatSessionMode.rawValue, forKey: Self.chatSessionModeKey) }
    }
    @Published var chatAutoSync: Bool {
        didSet {
            UserDefaults.standard.set(chatAutoSync, forKey: Self.chatAutoSyncKey)
            updateChatHistoryPolling()
        }
    }
    @Published var chatAlwaysOnTop: Bool {
        didSet {
            UserDefaults.standard.set(chatAlwaysOnTop, forKey: Self.chatAlwaysOnTopKey)
            onChatAlwaysOnTopChanged?(chatAlwaysOnTop)
        }
    }
    private var chatClearedBefore: Date?
    private var chatHistorySyncInFlight = false
    private var chatHistorySyncPending = false
    private var chatHistoryTimer: Timer?
    private var acceptedHistoryAnchors: [String: Set<String>] = [:]

    var agentName: String { MuseAgentName.saved ?? "Muse" }

    var activeChatSessionID: String? {
        switch chatSessionMode {
        case .main: return nil
        case .gadget: return gadgetChatSessionID
        case .connected: return selectedConnectedChatID ?? gadgetChatSessionID
        }
    }

    var activeChatTitle: String {
        switch chatSessionMode {
        case .main: return PalL10n.text("mac.chat.mode.main")
        case .gadget: return PalL10n.text("mac.chat.mode.gadget")
        case .connected:
            guard let id = selectedConnectedChatID, let chat = connectedChats.first(where: { $0.id == id }) else {
                return PalL10n.text("mac.chat.mode.gadget")
            }
            return chatDirectoryPresentation(id, title: chat.title).displayTitle
        }
    }

    var visibleChatMessages: [MacChatMessage] {
        let targetSession = activeChatSessionID
        return chatMessages.filter { msg in
            if msg.author == .muse && msg.text.isEmpty && !msg.isStreaming { return false }
            if let cleared = chatClearedBefore, msg.timestamp < cleared { return false }
            if targetSession == nil {
                return msg.sessionID == nil || msg.sessionID?.isEmpty == true
            }
            return msg.sessionID == targetSession || (chatSessionMode == .gadget && msg.sessionID == nil)
        }
    }
    @Published var allowsKeyboardInput = false {
        didSet {
            onAllowsKeyInputChanged?(allowsKeyboardInput)
        }
    }
    @Published var appLanguage: PalMacLanguage {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: Self.appLanguageKey)
            PalL10n.setLanguageCode(appLanguage.languageCode)
            refreshBadge()
            onLanguageChanged?()
        }
    }
    @Published var selectedSkin: PalMacSkin {
        didSet {
            UserDefaults.standard.set(selectedSkin.rawValue, forKey: Self.selectedSkinKey)
            if selectedSkin != .medicalTricorder {
                tricorderScannerDetached = false
                tricorderMainBodyHidden = false
            }
            onSkinLayoutChanged?()
            if oldValue != selectedSkin {
                MacTelemetryService.shared.record("skin_change", detail: selectedSkin.rawValue)
            }
        }
    }
    @Published var skinScale: Double {
        didSet {
            let clamped = min(max(skinScale, 0.70), 1.35)
            if clamped != skinScale {
                skinScale = clamped
                return
            }
            UserDefaults.standard.set(skinScale, forKey: Self.skinScaleKey)
            onSkinLayoutChanged?()
        }
    }
    @Published var companionBallVariant: CompanionBallVariant {
        didSet {
            UserDefaults.standard.set(companionBallVariant.rawValue, forKey: Self.companionBallVariantKey)
        }
    }
    @Published var companionBallAutoClose: Bool {
        didSet {
            UserDefaults.standard.set(companionBallAutoClose, forKey: Self.companionBallAutoCloseKey)
        }
    }
    @Published var wastelandPalette: WastelandCRTPalette {
        didSet {
            UserDefaults.standard.set(wastelandPalette.rawValue, forKey: Self.wastelandPaletteKey)
        }
    }
    @Published var wastelandColorVideo: Bool {
        didSet {
            UserDefaults.standard.set(wastelandColorVideo, forKey: Self.wastelandColorVideoKey)
        }
    }
    @Published var communicatorSoundsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(communicatorSoundsEnabled, forKey: Self.communicatorSoundsKey)
        }
    }
    @Published var communicatorAutoOpenOnCall: Bool {
        didSet {
            UserDefaults.standard.set(communicatorAutoOpenOnCall, forKey: Self.communicatorAutoOpenKey)
        }
    }
    @Published var tricorderScannerDetached: Bool = false {
        didSet {
            onScannerDetachedChanged?(tricorderScannerDetached)
            if !tricorderScannerDetached {
                tricorderMainBodyHidden = false
            }
        }
    }
    @Published var tricorderMainBodyHidden: Bool = false {
        didSet {
            onMainBodyHiddenChanged?(tricorderMainBodyHidden)
        }
    }
    @Published var tricorderSoundsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(tricorderSoundsEnabled, forKey: Self.tricorderSoundsKey)
        }
    }
    @Published var isAlwaysOnTop: Bool {
        didSet {
            UserDefaults.standard.set(isAlwaysOnTop, forKey: Self.alwaysOnTopKey)
            onAlwaysOnTopChanged?(isAlwaysOnTop)
        }
    }
    @Published var showMenuBarIcon: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: Self.showMenuBarKey)
            onShowMenuBarChanged?(showMenuBarIcon)
        }
    }
    @Published var loggingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(loggingEnabled, forKey: Self.loggingEnabledKey)
        }
    }
    @Published var telemetryEnabled: Bool {
        didSet {
            MacTelemetryService.shared.enabled = telemetryEnabled
        }
    }
    @Published var removeAvatarBackground: Bool {
        didSet {
            UserDefaults.standard.set(removeAvatarBackground, forKey: Self.removeAvatarBgKey)
            if effectiveRemoveIdleBackground, let img = avatarImage, avatarCutoutImage == nil {
                generateAvatarCutout(from: img)
            }
        }
    }
    @Published var removeCallBackground: Bool {
        didSet {
            UserDefaults.standard.set(removeCallBackground, forKey: Self.removeCallBgKey)
            voiceCall.video.removeCallBackground = effectiveRemoveCallBackground
        }
    }

    var effectiveRemoveIdleBackground: Bool {
        MacHardwareCapabilities.supportsIdleCutout && removeAvatarBackground
    }

    var effectiveRemoveCallBackground: Bool {
        MacHardwareCapabilities.supportsRealtimeCallCutout && removeCallBackground
    }
    @Published var pairingState: PairingCoordinator.State
    @Published var runtimeState: MuseRuntimeState = .idle
    let logStore = MacLogStore()
    @Published var sdkTokenInput = ""
    @Published var wifiSSIDInput: String
    @Published var hasStoredToken: Bool
    @Published var isPaired: Bool
    @Published var pairedUsername: String?
    @Published var statusBadge: String
    @Published var needsApproval = false
    @Published var transientCallError: String?
    private var transientCallErrorWorkItem: DispatchWorkItem?
    @Published var avatarImage: NSImage? {
        didSet {
            if let img = avatarImage, removeAvatarBackground {
                generateAvatarCutout(from: img)
            } else if avatarImage == nil {
                avatarCutoutImage = nil
            }
            refreshAvatarBackground()
        }
    }
    @Published var avatarCutoutImage: NSImage?
    @Published var avatarFiles: [String: URL] = [:]
    @Published var avatarVersion = UUID()
    @Published var avatarOneShot: String?
    /// Оформление, зафиксированное владельцем в Настройках; поверх системного.
    @Published var appearanceMode = MuseAppearanceMode.stored {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: MuseAppearanceMode.defaultsKey)
            applyAppearanceOverride()
            refreshAvatarAppearance()
        }
    }
    /// The backdrop the current avatar art was drawn on; the avatar square matches it.
    @Published var avatarBackgroundColor: Color = .white
    @Published var avatarState: MuseAvatarState = .idle
    @Published var avatarsPreparing = 0
    @Published var lastDroppedFile: String?
    @Published var lastSavedDownloadURL: URL?
    @Published var grantedFolders: [String] = MacScopedFolderManager.shared.grantedFolderPaths()
    @Published var micPermission: MacPermissionStatus = .notDetermined
    @Published var cameraPermission: MacPermissionStatus = .notDetermined
    @Published var bluetoothPermission: MacPermissionStatus = .notDetermined
    @Published var downloadsPermission: MacPermissionStatus = .notDetermined
    @Published var screenCapturePermission: MacPermissionStatus = .notDetermined
    @Published var accessibilityPermission: MacPermissionStatus = .notDetermined
    @Published var automationPermission: MacPermissionStatus = .notDetermined
    @Published var computerUseEnabled: Bool = MacComputerUseEngine.shared.isEnabled {
        didSet {
            MacComputerUseEngine.shared.isEnabled = computerUseEnabled
            if computerUseEnabled && !MacComputerUseEngine.isAccessibilityTrusted(prompt: false) {
                _ = MacComputerUseEngine.isAccessibilityTrusted(prompt: true)
            }
            refreshPermissionStatuses()
        }
    }
    @Published var notificationsPermission: MacPermissionStatus = .notDetermined
    @Published var calendarPermission: MacPermissionStatus = .notDetermined
    @Published var remindersPermission: MacPermissionStatus = .notDetermined
    @Published var contactsPermission: MacPermissionStatus = .notDetermined
    @Published var launchAtLogin: Bool = MacNativeCapabilities.isLaunchAtLoginEnabled {
        didSet {
            guard launchAtLogin != MacNativeCapabilities.isLaunchAtLoginEnabled else { return }
            _ = MacNativeCapabilities.setLaunchAtLogin(launchAtLogin)
            let actual = MacNativeCapabilities.isLaunchAtLoginEnabled
            if actual != launchAtLogin {
                launchAtLogin = actual
            }
            let actualKeep = MacNativeCapabilities.isKeepAliveEnabled
            if keepAliveEnabled != actualKeep {
                keepAliveEnabled = actualKeep
            }
        }
    }
    @Published var keepAliveEnabled: Bool = MacNativeCapabilities.isKeepAliveEnabled {
        didSet {
            guard keepAliveEnabled != MacNativeCapabilities.isKeepAliveEnabled else { return }
            _ = MacNativeCapabilities.setKeepAlive(keepAliveEnabled)
            let actual = MacNativeCapabilities.isKeepAliveEnabled
            if actual != keepAliveEnabled {
                keepAliveEnabled = actual
            }
            let actualLaunch = MacNativeCapabilities.isLaunchAtLoginEnabled
            if launchAtLogin != actualLaunch {
                launchAtLogin = actualLaunch
            }
        }
    }
    @Published var customCommandsCount: Int = MacCustomCommandsManager.shared.count
    @Published var doctorReportText: String?
    @Published var isRunningDoctor = false
    @Published var museServerReachable: Bool?
    @Published var museServerStatusText: String = ""
    @Published var pairingSecondsRemaining: Int = 0
    private var pairingCountdownTimer: Timer?

    private var permissionProbePeripheral: CBPeripheralManager?
    private var notificationObservers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    let identity: DeviceIdentity
    let credentials = CredentialStore()
    private var startupSDKToken: String?
    let pairing: PairingCoordinator
    let commands = MacCommandRegistry()
    let runtime: MuseRuntime
    let voiceCall: MuseVoiceCall
    let vmImages = MuseVMImageService()

    /// System appearance changed: re-pick the server's light/dark avatar variants.
    func refreshAvatarAppearance() {
        refreshAvatarBackground()
        vmImages.syncFromVM()
    }

    func applyAppearanceOverride() {
        switch appearanceMode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func refreshAvatarBackground() {
        let sampled = avatarFiles[MuseAvatarState.idle.rawValue]
            .flatMap { MuseVMImageService.backgroundColor(ofVideoAt: $0) }
            ?? avatarImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                .flatMap { MuseVMImageService.backgroundColor(fromCGImage: $0) }
        if let cg = sampled {
            avatarBackgroundColor = Color(cg)
        } else {
            avatarBackgroundColor = MuseVMImageService.currentAppearanceIsDark ? .black : .white
        }
    }
    let wakeWord = MacWakeWordService()

    var avatarAnimationName: String {
        avatarOneShot ?? avatarState.rawValue
    }

    var onAlwaysOnTopChanged: ((Bool) -> Void)?
    var onShowMenuBarChanged: ((Bool) -> Void)?
    var onWakeWordExpand: (() -> Void)?
    var onLanguageChanged: (() -> Void)?
    var onSkinLayoutChanged: (() -> Void)?
    var onAllowsKeyInputChanged: ((Bool) -> Void)?
    var onScannerDetachedChanged: ((Bool) -> Void)?
    var onMainBodyHiddenChanged: ((Bool) -> Void)?
    var onToggleChatWindow: (() -> Void)?
    var onChatAlwaysOnTopChanged: ((Bool) -> Void)?
    var onOpenPairingWindow: ((_ autoStart: Bool) -> Void)?
    var onClosePairingWindow: (() -> Void)?

    var isPairingBusy: Bool {
        switch pairingState {
        case .bluetooth, .advertising, .connected, .encrypted, .provisioning:
            return true
        case .idle, .needsSDKToken, .paired, .failed:
            return false
        }
    }

    /// Security framework calls run here, before constructing AppKit-bound state, on a worker queue.
    static func prepareStartup() throws -> MacCredentialStartup {
        let defaults = UserDefaults.standard
        let credentials = CredentialStore()
        return try MacCredentialStartup.prepare(
            readCredentials: credentials.readStartupCredentials,
            readSDKToken: credentials.readStartupSDKToken,
            readIdentityData: credentials.readStartupIdentityData,
            readChatID: {
                if let id = defaults.string(forKey: Self.gadgetChatKey), !id.isEmpty { return id }
                return try Self.readChatSessionIDFromKeychain()
            },
            resolveIdentity: { data, allowCreate in
                let store = DeviceIdentityStore(
                    defaults: defaults,
                    backupFileURL: DeviceIdentityStore.defaultBackupURL(),
                    loadKeychainData: { data },
                    saveKeychainData: { try credentials.saveDeviceIdentityData($0) }
                )
                return allowCreate ? store.loadOrCreate() : store.loadExisting()
            },
            resolveChatID: { existing in
                if let existing {
                    defaults.set(existing, forKey: Self.gadgetChatKey)
                    return existing
                }
                let id = UUID().uuidString.lowercased()
                Self.saveChatSessionIDToKeychain(id)
                defaults.set(id, forKey: Self.gadgetChatKey)
                defaults.set(true, forKey: Self.gadgetGreetingKey)
                return id
            }
        )
    }

    init(startup: MacCredentialStartup) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.showMenuBarKey) == nil {
            defaults.set(true, forKey: Self.showMenuBarKey)
        }
        if defaults.object(forKey: Self.alwaysOnTopKey) == nil {
            defaults.set(true, forKey: Self.alwaysOnTopKey)
        }
        if defaults.object(forKey: Self.loggingEnabledKey) == nil {
            defaults.set(true, forKey: Self.loggingEnabledKey)
        }
        if defaults.object(forKey: Self.removeAvatarBgKey) == nil {
            defaults.set(false, forKey: Self.removeAvatarBgKey)
        }
        if defaults.object(forKey: Self.removeCallBgKey) == nil {
            defaults.set(false, forKey: Self.removeCallBgKey)
        }
        self.showMenuBarIcon = defaults.bool(forKey: Self.showMenuBarKey)
        self.isAlwaysOnTop = defaults.bool(forKey: Self.alwaysOnTopKey)
        self.loggingEnabled = defaults.bool(forKey: Self.loggingEnabledKey)
        self.telemetryEnabled = MacTelemetryService.shared.enabled
        self.removeAvatarBackground = defaults.bool(forKey: Self.removeAvatarBgKey)
        self.removeCallBackground = defaults.bool(forKey: Self.removeCallBgKey)
        self.edgeDockEdge = EdgeDockEdge(rawValue: defaults.string(forKey: Self.edgeDockEdgeKey) ?? "") ?? .right
        let savedFrac = defaults.object(forKey: Self.edgeDockFractionKey) as? Double ?? 0.68
        self.edgeDockOffsetFraction = min(max(savedFrac, 0.05), 0.95)
        self.edgeDockIconStyle = EdgeDockIconStyle(rawValue: defaults.string(forKey: Self.edgeDockIconKey) ?? "") ?? .paw
        self.customEdgeIconPath = defaults.string(forKey: Self.customEdgeIconPathKey)
        self.videoCallsWithAvatar = defaults.object(forKey: MuseVoiceCall.videoCallsKey) as? Bool ?? true
        self.fullDuplexCalls = MuseVoiceCall.fullDuplex
        self.callSoundsEnabled = MuseVoiceCall.callSoundsEnabled
        self.museGreetsFirst = MuseVoiceCall.greets
        self.callIdleTimeout = MuseVoiceCall.idleTimeoutOption
        self.wakeWordEnabled = defaults.bool(forKey: Self.wakeWordEnabledKey)
        self.wakeWordSensitivity = PalWakeWordSensitivity(rawValue: defaults.string(forKey: Self.wakeWordSensitivityKey) ?? "") ?? .automatic
        let savedScale = defaults.object(forKey: Self.skinScaleKey) as? Double ?? 1.0
        self.skinScale = min(max(savedScale, 0.70), 1.35)
        self.companionBallVariant = CompanionBallVariant(rawValue: defaults.string(forKey: Self.companionBallVariantKey) ?? "") ?? .classic
        self.companionBallAutoClose = defaults.object(forKey: Self.companionBallAutoCloseKey) as? Bool ?? true
        self.wastelandPalette = WastelandCRTPalette(rawValue: defaults.string(forKey: Self.wastelandPaletteKey) ?? "") ?? .green
        self.wastelandColorVideo = defaults.bool(forKey: Self.wastelandColorVideoKey)
        self.communicatorSoundsEnabled = defaults.object(forKey: Self.communicatorSoundsKey) as? Bool ?? true
        self.communicatorAutoOpenOnCall = defaults.object(forKey: Self.communicatorAutoOpenKey) as? Bool ?? true
        self.tricorderSoundsEnabled = defaults.object(forKey: Self.tricorderSoundsKey) as? Bool ?? true
        self.chatFontSize = MacChatFontSize(rawValue: defaults.string(forKey: Self.chatFontSizeKey) ?? "") ?? .medium
        self.chatSessionMode = MacChatSessionMode(rawValue: defaults.string(forKey: Self.chatSessionModeKey) ?? "") ?? .gadget
        self.chatAutoSync = defaults.object(forKey: Self.chatAutoSyncKey) as? Bool ?? true
        self.chatAlwaysOnTop = defaults.object(forKey: Self.chatAlwaysOnTopKey) as? Bool ?? true
        let loadedChat = MacChatLocalStore.shared.load()
        self.chatMessages = loadedChat.messages
        self.chatClearedBefore = loadedChat.clearedBefore
        let savedLangRaw = defaults.string(forKey: Self.appLanguageKey) ?? ""
        let initialLang = PalMacLanguage(rawValue: savedLangRaw) ?? .system
        PalL10n.setLanguageCode(initialLang.languageCode)
        self.appLanguage = initialLang
        let savedSkinRaw = defaults.string(forKey: Self.selectedSkinKey) ?? ""
        self.selectedSkin = PalMacSkin(rawValue: savedSkinRaw) ?? .circuitGlass

        let loadedIdentity = startup.identity
        self.identity = loadedIdentity
        self.pairing = PairingCoordinator(identity: loadedIdentity, credentials: credentials,
                                          initialState: startup.credentials == nil ? .idle : .paired)
        let createdRuntime = MuseRuntime(identity: loadedIdentity, commands: commands, credentialStore: credentials)
        self.runtime = createdRuntime
        self.voiceCall = MuseVoiceCall(runtime: createdRuntime)
        self.voiceCall.video.removeCallBackground = MacHardwareCapabilities.supportsRealtimeCallCutout && defaults.bool(forKey: Self.removeCallBgKey)
        self.gadgetChatSessionID = startup.chatID
        if let data = defaults.data(forKey: Self.connectedChatsKey),
           let chats = try? JSONDecoder().decode([MacConnectedChat].self, from: data) {
            self.connectedChats = chats
        }
        self.selectedConnectedChatID = defaults.string(forKey: Self.selectedConnectedChatKey)
        self.pairingState = pairing.state
        self.wifiSSIDInput = CurrentWiFi.pairingSSID()

        let savedToken = startup.sdkToken
        self.startupSDKToken = savedToken
        self.hasStoredToken = (savedToken?.isEmpty == false)
        let savedCreds = startup.credentials
        self.isPaired = (savedCreds != nil)
        self.pairedUsername = savedCreds?.username
        self.statusBadge = Self.badgeText(pairing: pairing.state, runtime: .idle, callPhase: .idle, isPaired: savedCreds != nil, hasToken: savedToken?.isEmpty == false)
        if chatSessionMode == .connected && !connectedChats.contains(where: { $0.id == selectedConnectedChatID }) {
            chatSessionMode = .gadget
        }
        createdRuntime.setChatSession(activeChatSessionID)
        refreshPermissionStatuses()

        pairing.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.pairingState = newState
            // Initial pairing state came from the authorized worker read. New pairing
            // credentials are supplied through onCredentialsStored; don't re-prompt here.
            self.refreshBadge()
        }
        pairing.onLog = { [weak self] line in
            self?.appendLog("[BLE] " + line)
        }
        pairing.onCredentialsStored = { [weak self] creds in
            guard let self else { return }
            self.isPaired = true
            self.pairedUsername = creds.username
            self.appendLog("[VM] Запуск подключения к Muse VM…")
            self.runtime.start(credentials: creds)
            self.refreshBadge()
        }

        runtime.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.runtimeState = newState
            self.appendLog("[VMState] \(newState)")
            MacTelemetryService.shared.record("runtime_state", detail: "\(newState)")
            self.refreshBadge()
            self.syncWakeWordState()
            if newState == .registered {
                self.syncAvatarFromVM()
                self.sendGadgetGreetingIfNeeded()
                self.syncChatHistory()
            }
        }
        runtime.onLog = { [weak self] line in
            self?.appendLog("[VM] " + line)
        }
        runtime.connectivity.onEvent = { [weak self] line in
            self?.appendLog("[Net] " + line)
            if line == "chat_http_404", let self, self.activeChatSessionID == self.gadgetChatSessionID {
                self.handleMissingGadgetChat()
            }
        }
        runtime.onUnpaired = { [weak self] in
            self?.forgetPairing()
        }

        runtime.onVMSelected = { [weak vmImages] node, vm in vmImages?.selectVM(nodeID: node, vmID: vm) }
        vmImages.requestGadgetAPI = { [weak runtime] request in
            guard let runtime else { throw MuseRuntimeError.notConnected }
            return try await runtime.request(request)
        }
        commands.voiceCall = voiceCall
        commands.gadgetChatIDProvider = { [weak self] in self?.gadgetChatSessionID ?? "" }
        commands.callStatusProvider = { [weak self] in
            self?.currentCallStatusPayload() ?? ["in_call": false, "call_phase": "idle"]
        }
        commands.chatIdentityProvider = { [weak self] in
            guard let self else { return [:] }
            return ["session_id": self.gadgetChatSessionID, "device_id": self.identity.nodeID, "online": self.isOnline]
        }
        commands.chatCatalogSubmit = { [weak self] arguments in self?.acceptChatDirectorySubmission(arguments) ?? false }
        commands.deviceHealthProvider = { [weak self] in
            self?.currentDeviceHealthPayload() ?? ["status": "ok", "platform": "macos"]
        }
        commands.onCaptionChanged = { [weak self] caption in
            guard let self, !caption.isEmpty else { return }
            self.statusBadge = caption
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                self?.refreshBadge()
            }
        }
        commands.onSaveFileToDownloads = { [weak self] path, completion in
            guard let self else { completion(false, ["error": "unavailable"]); return }
            self.downloadVMFileToDownloads(path: path, replyBeforeTimeout: true, completion: completion)
        }
        commands.onSendScreenCapture = { [weak self] jpeg, completion in
            guard let self else { completion(false, ["error": "unavailable"]); return }
            self.appendLog("[Screen] Отправка скриншота экрана в Muse (\(jpeg.count) байт)")
            self.runtime.sendMediaAttachment(
                data: jpeg,
                filename: "mac-screen.jpg",
                mimeType: "image/jpeg",
                sessionID: self.chatSessionMode == .connected ? self.gadgetChatSessionID : (self.activeChatSessionID ?? self.gadgetChatSessionID)
            ) { result in
                switch result {
                case .success:
                    completion(true, ["captured": true, "sent_to_chat": true, "bytes": jpeg.count])
                case .failure(let err):
                    completion(false, ["error": err.localizedDescription])
                }
            }
        }
        commands.onSendCameraPhoto = { [weak self] jpeg, completion in
            guard let self else { completion(false, ["error": "unavailable"]); return }
            self.appendLog("[Camera] Отправка фото с камеры в Muse (\(jpeg.count) байт)")
            self.runtime.sendMediaAttachment(
                data: jpeg,
                filename: "mac-camera.jpg",
                mimeType: "image/jpeg",
                sessionID: self.chatSessionMode == .connected ? self.gadgetChatSessionID : (self.activeChatSessionID ?? self.gadgetChatSessionID)
            ) { result in
                switch result {
                case .success:
                    completion(true, ["captured": true, "sent_to_chat": true, "bytes": jpeg.count, "filename": "mac-camera.jpg"])
                case .failure(let err):
                    completion(false, ["error": err.localizedDescription])
                }
            }
        }

        runtime.onChatRecord = { [weak self] record in
            self?.handleIncomingChatRecord(record)
        }
        runtime.onNeedsApprovalChanged = { [weak self] needed in
            self?.needsApproval = needed
        }
        MacTimerManager.shared.onTimerFired = { [weak self] label in
            guard let self, self.isOnline else { return }
            self.runtime.sendChat("⏰ Таймер «\(label)» завершён.", sessionID: self.chatSessionMode == .connected ? self.gadgetChatSessionID : (self.activeChatSessionID ?? self.gadgetChatSessionID)) { _ in }
        }

        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isPaired else { return }
            self.appendLog("[Power] Mac вышел из сна — переподключение VM")
            self.runtime.restartConnection()
        }
        notificationObservers.append(wakeObserver)

        let activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshPermissionStatuses()
        }
        notificationObservers.append(activeObserver)

        if !MacNativeCapabilities.isSandboxed {
            MacLocalIPCServer.shared.onSayMessage = { [weak self] text, done in
                guard let self else { done(false, "app_deallocated"); return }
                guard self.isOnline else { done(false, "offline"); return }
                let sid = self.activeChatSessionID ?? self.gadgetChatSessionID
                if self.chatSessionMode == .connected {
#if DEBUG
                    guard self.localDeviceChatIDs.contains(sid) else { done(false, "target_not_authorized"); return }
#else
                    done(false, "device_chat_unavailable"); return
#endif
                }
                self.runtime.sendChat(text, sessionID: sid) { result in
                    switch result {
                    case .success: done(true, "sent")
                    case .failure(let err): done(false, err.localizedDescription)
                    }
                }
            }
            MacLocalIPCServer.shared.onStatusRequest = { [weak self] in
                guard let self else { return ["online": false] }
                return [
                    "edition": "direct",
                    "online": self.isOnline,
                    "paired": self.isPaired,
                    "node_id": self.identity.nodeID,
                    "status": self.statusBadge,
                    "call_phase": "\(self.voiceCall.phase)",
                    "active_chat": self.activeChatSessionID ?? self.gadgetChatSessionID,
                    "custom_commands": self.customCommandsCount,
                    "keep_alive": self.keepAliveEnabled
                ]
            }
            MacLocalIPCServer.shared.onDoctorRequest = { [weak self] done in
                guard let self else { done(["ok": false]); return }
                self.collectDoctorPayload(completion: done)
            }
#if DEBUG
            // Explicit per-launch allowlist for private device-chat automation.
            // These requests do not switch the ordinary Mac chat or change voice routing.
            let args = ProcessInfo.processInfo.arguments
            var targets: [String: String] = [:]
            for index in args.indices where args[index] == "--local-chat-target" {
                guard args.indices.contains(index + 1) else { continue }
                let parts = args[index + 1].split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, !parts[0].isEmpty, parts[0].utf8.count <= 128,
                      let session = UUID(uuidString: parts[1]), targets.count < 32 else { continue }
                targets[parts[0]] = session.uuidString.lowercased()
            }
            for (title, id) in targets where !connectedChats.contains(where: { $0.id == id }) {
                connectedChats.append(MacConnectedChat(id: id, title: title))
            }
            for (title, id) in targets.sorted(by: { $0.key < $1.key }) where localChatAliases[id] == nil { localChatAliases[id] = title }
            localDeviceChatIDs.formUnion(targets.values)
            // A debug operator may supply a server ID independently verified on
            // a physically owned device; accept only for an explicitly allowed chat.
            for index in args.indices where args[index] == "--local-chat-anchor" {
                guard args.indices.contains(index + 1) else { continue }
                let parts = args[index + 1].split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, let sid = UUID(uuidString: parts[0])?.uuidString.lowercased(),
                      localDeviceChatIDs.contains(sid), let anchor = UUID(uuidString: parts[1])?.uuidString.lowercased() else { continue }
                acceptedHistoryAnchors[sid, default: []].insert(anchor)
            }
            if !targets.isEmpty, let data = try? JSONEncoder().encode(connectedChats) {
                UserDefaults.standard.set(data, forKey: Self.connectedChatsKey)
            }
            MacLocalIPCServer.shared.onDeviceChatRequest = { [weak self] request, done in
                guard let self else { done(["ok": false, "error": "app_deallocated"]); return }
                let action = request["action"] as? String
                let allowed = self.connectedChats.filter { self.localDeviceChatIDs.contains($0.id) }
                if action == "chat.list" {
                    done(["ok": true, "online": self.isOnline, "targets": allowed.map {
                        ["name": $0.title, "session": $0.id]
                    }])
                    return
                }
                guard let name = request["target"] as? String else {
                    done(["ok": false, "error": "target_not_authorized"]); return
                }
                let matches = allowed.filter { $0.id == name.lowercased() || $0.title == name }
                guard matches.count == 1, let session = matches.first?.id else {
                    done(["ok": false, "error": "target_not_authorized_or_ambiguous"]); return
                }
                guard self.isOnline else { done(["ok": false, "error": "offline"]); return }
                if action == "chat.directory.refresh" || action == "chat.directory.read" {
                    guard self.activeChatSessionID == session else {
                        done(["ok": false, "error": "select_target_first"]); return
                    }
                    if action == "chat.directory.refresh" {
                        guard !self.voiceCall.phase.isActive, !self.chatIsThinking, !self.isDiscoveringChats else {
                            done(["ok": false, "error": "busy"]); return
                        }
                        self.refreshChatDirectory()
                    }
                    done(["ok": true, "loading": self.isDiscoveringChats,
                          "entries": self.discoveredChatDirectory.map { ["title": $0.title, "session_id": $0.id] },
                          "device_count": self.discoveredChatDevices.count,
                          "bound_count": self.discoveredChatDirectory.filter { $0.device != nil }.count,
                          "submission_id": self.lastCatalogSubmissionID ?? "",
                          "error": self.chatDirectoryError ?? ""])
                    return
                }
                if action == "chat.select" {
                    guard self.selectConnectedChat(session) else {
                        done(["ok": false, "error": "chat_busy_or_missing"]); return
                    }
                    done(["ok": true, "session": session, "status": "selected"])
                    return
                }
                if action == "chat.read" {
                    let limit = min(max(request["limit"] as? Int ?? 20, 1), 50)
                    let messages: [[String: Any]] = self.chatMessages.filter {
                        $0.sessionID?.lowercased() == session && !$0.text.isEmpty
                    }.suffix(limit).map {
                        ["id": $0.id, "role": $0.author.rawValue, "text": $0.text,
                         "timestamp": $0.timestamp.timeIntervalSince1970, "session": session,
                         "streaming": $0.isStreaming]
                    }
                    done(["ok": true, "session": session, "messages": messages, "source": "local_chat_cache"])
                    return
                }
                if action == "chat.history" {
                    let limit = min(max(request["limit"] as? Int ?? 20, 1), 50)
                    self.runtime.fetchChatHistory(limit: limit, sessionID: session) { result in
                        switch result {
                        case .failure(let error): done(["ok": false, "error": error.localizedDescription])
                        case .success(let data):
                            let messages = MacServerHistoryParser.parse(data, fallbackSessionID: nil)
                            let anchors = self.verifiedHistoryIDs(session)
                            let exact = MacServerHistoryParser.scoped(messages, session: session, verifiedIDs: anchors)
                            let anchor = request["anchor"] as? String
                            let anchorMatched = anchor.map { value in messages.contains(where: { $0.text == value && ($0.sessionID == nil || $0.sessionID?.lowercased() == session) }) } ?? false
                            let scoped: [[String: Any]] = exact.map {
                                ["id": $0.id, "role": $0.author.rawValue, "text": $0.text,
                                 "timestamp": $0.timestamp.timeIntervalSince1970, "session": session]
                            }
                            done(["ok": !exact.isEmpty, "session": session, "messages": scoped,
                                  "anchor_matched": anchorMatched,
                                  "unscoped_count": messages.filter { $0.sessionID == nil }.count,
                                  "other_session_count": messages.filter { $0.sessionID != nil && $0.sessionID?.lowercased() != session }.count,
                                  "error": exact.isEmpty ? "no_explicitly_matched_history" : ""])
                        }
                    }
                    return
                }
                guard action == "chat.send", let text = (request["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty, text.utf8.count <= 8192 else {
                    done(["ok": false, "error": "invalid_chat_request"]); return
                }
                guard !self.voiceCall.phase.isActive else {
                    done(["ok": false, "error": "mac_call_active"]); return
                }
                self.runtime.sendChat(text, sessionID: session) { result in
                    switch result {
                    case .success(let response):
                        self.recordAcceptedChat(response: response, text: text, session: session)
                        if self.activeChatSessionID == session { self.syncChatHistory() }
                        done(["ok": true, "status": "server_accepted", "session": session])
                    case .failure(let error): done(["ok": false, "error": error.localizedDescription])
                    }
                }
            }
#endif
            MacLocalIPCServer.shared.startIfAllowed()
        }

        voiceCall.onTrace = { [weak self] line in
            self?.appendLog("[Call] " + line)
        }
        voiceCall.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                guard let self else { return }
                self.appendLog("[CallPhase] \(phase)")
                self.syncWakeWordState()
                if case .ended(let reason) = phase,
                   !reason.isEmpty,
                   reason != PalL10n.text("Разговор завершён"),
                   reason != PalL10n.text("Muse завершил разговор") {
                    self.transientCallErrorWorkItem?.cancel()
                    self.transientCallError = reason
                    let item = DispatchWorkItem { [weak self] in
                        self?.transientCallError = nil
                    }
                    self.transientCallErrorWorkItem = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: item)
                } else if phase.isActive {
                    self.transientCallErrorWorkItem?.cancel()
                    self.transientCallError = nil
                }
            }
            .store(in: &cancellables)

        wakeWord.$isListening
            .receive(on: DispatchQueue.main)
            .sink { [weak self] listening in
                self?.isWakeWordListening = listening
            }
            .store(in: &cancellables)

        wakeWord.onLog = { [weak self] line in
            self?.appendLog("[HeyMuse] \(line)")
        }
        wakeWord.onWakeWord = { [weak self] in
            guard let self, self.wakeWordEnabled, !self.voiceCall.isMuted, !self.voiceCall.phase.isActive else { return }
            MacTelemetryService.shared.record("wake_word", detail: "detected")
            self.onWakeWordExpand?()
            self.voiceCall.start(threadID: self.gadgetChatSessionID)
        }
        Publishers.CombineLatest3(
            voiceCall.$isVideoCall,
            voiceCall.$hasVideo,
            voiceCall.$videoSize
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] isVideo, hasVideo, size in
            guard let self, isVideo || hasVideo || size != nil else { return }
            let sizeText = size.map { "\(Int($0.width))x\(Int($0.height))" } ?? "nil"
            self.appendLog("[CallVideo] isVideo=\(isVideo) hasVideo=\(hasVideo) size=\(sizeText)")
        }
        .store(in: &cancellables)
        Publishers.CombineLatest4(
            voiceCall.$phase,
            voiceCall.$isVoiceAudible,
            voiceCall.$hasVideo,
            voiceCall.$isVideoHidden
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] phase, isAudible, hasVideo, isHidden in
            guard let self else { return }
            self.isInCall = phase.isActive
            self.isCallVideoVisible = hasVideo && !isHidden
            if isAudible || phase == .speaking {
                self.avatarState = .speaking
            } else if phase == .listening {
                self.avatarState = .listening
            } else if phase == .thinking || phase == .connecting {
                self.avatarState = .thinking
            } else {
                self.avatarState = .idle
            }
            self.refreshBadge()
        }
        .store(in: &cancellables)

        voiceCall.$isMuted
            .receive(on: DispatchQueue.main)
            .sink { [weak self] muted in
                self?.isMuted = muted
                self?.syncWakeWordState()
            }
            .store(in: &cancellables)
        voiceCall.$isSpeakerMuted
            .receive(on: DispatchQueue.main)
            .sink { [weak self] muted in
                self?.isSpeakerMuted = muted
            }
            .store(in: &cancellables)
        voiceCall.$isVideoHidden
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hidden in
                self?.isVideoHidden = hidden
            }
            .store(in: &cancellables)
        voiceCall.$inputAudioLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                self?.micLevel = level
            }
            .store(in: &cancellables)
        voiceCall.$outputAudioLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                self?.speakerLevel = level
            }
            .store(in: &cancellables)

        reloadAvatarFromStore()

        let center = NotificationCenter.default
        notificationObservers.append(
            center.addObserver(forName: .museAvatarChanged, object: nil, queue: .main) { [weak self] _ in
                self?.reloadAvatarFromStore()
            }
        )
        notificationObservers.append(
            center.addObserver(forName: .museAvatarPreparing, object: nil, queue: .main) { [weak self] note in
                self?.avatarsPreparing = note.object as? Int ?? 0
            }
        )
        notificationObservers.append(
            center.addObserver(forName: .museAvatarPlay, object: nil, queue: .main) { [weak self] note in
                guard let request = note.object as? MuseAvatarPlayRequest else { return }
                self?.avatarOneShot = request.name
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.4, request.duration)) {
                    if self?.avatarOneShot == request.name {
                        self?.avatarOneShot = nil
                    }
                }
            }
        )

        if let savedCreds {
            appendLog("[App] Старт Pal Mac Again (creds OK)")
            runtime.start(credentials: savedCreds)
        } else {
            appendLog("[App] Старт Pal Mac Again (не спарен)")
        }
    }

    deinit {
        notificationObservers.forEach(NotificationCenter.default.removeObserver)
    }

    var isOnline: Bool {
        isPaired && runtimeState == .registered
    }

    var isConnectingOrSyncing: Bool {
        if avatarsPreparing > 0 { return true }
        switch runtimeState {
        case .fetchingVM, .connecting, .handshaking, .registering:
            return true
        case .idle, .registered, .failed:
            return false
        }
    }

    static let logFileURL: URL = {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Logs/PalMacAgain", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pal-mac-again.log")
    }()

    private static let logTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private static let logIOQueue = DispatchQueue(label: "com.exrector.PalMacAgain.logIO", qos: .utility)
    private static let osLog = Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "macos")

    private static let mirrorLogURL: URL = {
        #if DEBUG
        if MacNativeCapabilities.isSandboxed,
           let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            return downloads.appendingPathComponent(".pal-mac-again-debug.log")
        }
        #endif
        return URL(fileURLWithPath: "/tmp/pal-mac-again.log")
    }()

    private func appendLog(_ line: String) {
        guard loggingEnabled else { return }
        let stamped = "[\(Self.logTimeFormatter.string(from: Date()))] \(line)"
        Self.osLog.notice("\(stamped, privacy: .public)")
        logStore.append(stamped)

        #if DEBUG
        let targets = [Self.logFileURL, Self.mirrorLogURL]
        #else
        let targets = MacNativeCapabilities.isSandboxed ? [Self.logFileURL] : [Self.logFileURL, Self.mirrorLogURL]
        #endif
        Self.logIOQueue.async {
            guard let data = (stamped + "\n").data(using: .utf8) else { return }
            for url in targets {
                if let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                } else {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
    }

    func shareLogs(from view: NSView? = nil) {
        let url = Self.logFileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            let fallback = "[Pal Mac Again] Лог-файл пуст.\n"
            try? fallback.data(using: .utf8)?.write(to: url, options: .atomic)
        }
        if let anchorView = view ?? NSApp.keyWindow?.contentView {
            let picker = NSSharingServicePicker(items: [url])
            let rect = NSRect(x: anchorView.bounds.midX, y: anchorView.bounds.minY + 40, width: 1, height: 1)
            picker.show(relativeTo: rect, of: anchorView, preferredEdge: .minY)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func openSystemPrivacyPane(_ pane: MacNativeCapabilities.PrivacyPane) {
        MacNativeCapabilities.openSystemSettings(for: pane)
    }

    func openLogFile() {
        NSWorkspace.shared.open(Self.logFileURL)
    }

    func copyLogsToClipboard() {
        let text = (try? String(contentsOf: Self.logFileURL, encoding: .utf8)) ?? logStore.snapshotText()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func refreshBadge() {
        statusBadge = Self.badgeText(
            pairing: pairingState,
            runtime: runtimeState,
            callPhase: voiceCall.phase,
            isPaired: isPaired,
            hasToken: hasStoredToken
        )
    }

    private static func badgeText(
        pairing: PairingCoordinator.State,
        runtime: MuseRuntimeState,
        callPhase: MuseVoiceCall.Phase,
        isPaired: Bool,
        hasToken: Bool
    ) -> String {
        switch callPhase {
        case .connecting: return PalL10n.text("mac.status.calling")
        case .listening: return PalL10n.text("mac.status.listening")
        case .thinking: return PalL10n.text("mac.status.thinking")
        case .speaking: return PalL10n.text("mac.status.speaking")
        case .idle, .ended: break
        }
        switch pairing {
        case .advertising: return PalL10n.text("mac.status.ble_searching")
        case .connected: return PalL10n.text("mac.status.ble_connected")
        case .encrypted: return PalL10n.text("mac.status.ble_encrypted")
        case .provisioning: return PalL10n.text("mac.status.ble_provisioning")
        case .failed: return PalL10n.text("mac.status.ble_error")
        default: break
        }
        if isPaired {
            switch runtime {
            case .fetchingVM: return PalL10n.text("mac.status.vm_fetching")
            case .connecting: return PalL10n.text("mac.status.vm_connecting")
            case .handshaking: return PalL10n.text("mac.status.vm_handshaking")
            case .registering: return PalL10n.text("mac.status.vm_registering")
            case .registered: return PalL10n.text("mac.status.online_muse")
            case .failed: return PalL10n.text("mac.status.connection_error")
            case .idle: return PalL10n.text("mac.status.ready")
            }
        }
        return hasToken ? PalL10n.text("mac.status.unpaired") : PalL10n.text("mac.status.needs_token")
    }

    private func syncWakeWordState() {
        wakeWord.update(
            enabled: wakeWordEnabled && !voiceCall.isMuted,
            runtimeReady: isOnline,
            callActive: voiceCall.phase.isActive,
            sensitivity: wakeWordSensitivity
        )
    }

    private func currentCallStatusPayload() -> [String: Any] {
        let phaseName: String
        switch voiceCall.phase {
        case .idle: phaseName = "idle"
        case .connecting: phaseName = "connecting"
        case .listening: phaseName = "listening"
        case .thinking: phaseName = "thinking"
        case .speaking: phaseName = "speaking"
        case .ended: phaseName = "ended"
        }
        var payload: [String: Any] = [
            "in_call": voiceCall.phase.isActive,
            "call_phase": phaseName,
            "is_video_call": voiceCall.isVideoCall,
            "mic_muted": voiceCall.isMuted,
            "speaker_muted": voiceCall.isSpeakerMuted,
            "video_hidden": voiceCall.isVideoHidden,
            "wake_word_enabled": wakeWordEnabled,
            "wake_word_listening": wakeWord.isActivelyReceivingAudio,
            "minimized": isMinimizedToEdge,
        ]
        if let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName {
            payload["frontmost_app"] = frontApp
        }
        return payload
    }

    private func currentDeviceHealthPayload() -> [String: Any] {
        var payload = MacNativeCapabilities.deviceStatus()
        payload["status"] = isOnline ? "ok" : "connecting"
        payload["app_version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        payload["app_build"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        payload["is_sandboxed"] = MacNativeCapabilities.isSandboxed
        payload["skin"] = selectedSkin.rawValue
        payload["minimized"] = isMinimizedToEdge
        func permLabel(_ s: MacPermissionStatus) -> String {
            switch s {
            case .granted: return "granted"
            case .denied: return "denied"
            case .notDetermined: return "not_determined"
            case .systemManaged: return "system_managed"
            }
        }
        payload["permissions"] = [
            "microphone": permLabel(micPermission),
            "camera": permLabel(cameraPermission),
            "bluetooth": permLabel(bluetoothPermission),
            "downloads": permLabel(downloadsPermission),
            "screen_capture": permLabel(screenCapturePermission),
            "accessibility": permLabel(accessibilityPermission),
            "computer_use_enabled": computerUseEnabled,
            "notifications": permLabel(notificationsPermission),
            "calendar": permLabel(calendarPermission),
            "reminders": permLabel(remindersPermission),
            "contacts": permLabel(contactsPermission),
        ]
        payload["call"] = currentCallStatusPayload()
        return payload
    }

    func reconnectRuntime() {
        let store = credentials
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try store.readStartupCredentials() }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let creds):
                    if let creds, self.isPaired { self.runtime.start(credentials: creds) }
                case .failure:
                    self.appendLog("[Keychain] Access unavailable; existing pairing retained")
                }
            }
        }
    }

    private var lastChatRepairAttemptAt: Date = .distantPast
    private var isCreatingGadgetChat = false

    private static let chatSessionKeychainService = "com.exrector.PalAgain.macOS"
    private static let chatSessionKeychainAccount = "gadgetChatSessionID"

    private static func saveChatSessionIDToKeychain(_ id: String) {
        let data = Data(id.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: chatSessionKeychainService,
            kSecAttrAccount as String: chatSessionKeychainAccount,
        ]
        let value = [kSecValueData as String: data]
        // Preserve the existing access controls, including on denied access.
        guard SecItemUpdate(query as CFDictionary, value as CFDictionary) == errSecItemNotFound else { return }
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func readChatSessionIDFromKeychain() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: chatSessionKeychainService,
            kSecAttrAccount as String: chatSessionKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
        guard let data = out as? Data, let str = String(data: data, encoding: .utf8), !str.isEmpty else {
            throw CredentialStoreError.encoding
        }
        return str
    }

    private func handleMissingGadgetChat() {
        guard !isCreatingGadgetChat else { return }
        let now = Date()
        guard now.timeIntervalSince(lastChatRepairAttemptAt) >= 30 else { return }
        lastChatRepairAttemptAt = now
        appendLog("[Chat] Сервер вернул 404 для чата \(gadgetChatSessionID) — создаём боковой чат заново")
        UserDefaults.standard.set(true, forKey: Self.gadgetGreetingKey)
        sendGadgetGreetingIfNeeded()
    }

    private func sendGadgetGreetingIfNeeded() {
        guard !isCreatingGadgetChat else { return }
        guard UserDefaults.standard.bool(forKey: Self.gadgetGreetingKey) else { return }
        isCreatingGadgetChat = true
        let chatID = gadgetChatSessionID
        let text = "Это чат гаджета \(identity.displayName) (Pal Again). Здесь его переписка и звонки."
        appendLog("[Chat] Отправка приветствия для создания бокового чата (\(chatID))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            guard self.runtimeState == .registered else {
                self.isCreatingGadgetChat = false
                return
            }
            self.runtime.sendChat(text, sessionID: chatID) { [weak self] result in
                guard let self else { return }
                self.isCreatingGadgetChat = false
                switch result {
                case .success(let info):
                    UserDefaults.standard.set(false, forKey: Self.gadgetGreetingKey)
                    Self.saveChatSessionIDToKeychain(chatID)
                    self.appendLog("[Chat] Боковой чат создан: \(info)")
                    if self.activeChatSessionID == chatID { self.runtime.setChatSession(chatID) }
                case .failure(let error):
                    self.appendLog("[Chat] Ошибка создания бокового чата: \(error.localizedDescription)")
                }
            }
        }
    }

    private func reloadAvatarFromStore() {
        let apply = { [weak self] in
            guard let self else { return }
            self.avatarFiles = self.vmImages.avatarVideoFiles()
            self.avatarVersion = UUID()
            self.avatarImage = self.vmImages.currentAvatar().flatMap { NSImage(data: $0) }
            self.refreshAvatarBackground()
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    private func generateAvatarCutout(from image: NSImage) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let cutout = MacAvatarBackgroundRemover.removeBackground(from: image)
            DispatchQueue.main.async {
                self?.avatarCutoutImage = cutout
            }
        }
    }

    private func syncAvatarFromVM() {
        vmImages.syncFromVM()
        vmImages.buildAvatarVideos()
    }

    func saveToken() {
        let trimmed = sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try pairing.saveSDKToken(trimmed)
            startupSDKToken = trimmed
            sdkTokenInput = ""
            hasStoredToken = true
            refreshBadge()
        } catch {
            appendLog("Токен отклонён: нужен формат mgst_...")
        }
    }

    func openPairingWindow(autoStart: Bool = false) {
        onOpenPairingWindow?(autoStart)
    }

    func startBluetoothPairing() {
        let cleanSSID = wifiSSIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSSID.isEmpty {
            CurrentWiFi.saveFallbackSSID(cleanSSID)
        }
        checkMuseServer()
        startPairingCountdown(seconds: 600)
        onOpenPairingWindow?(false)
        pairing.start(sdkToken: startupSDKToken)
    }

    func checkMuseServer() {
        MacNativeCapabilities.checkMuseServerReachability { [weak self] ok, detail in
            self?.museServerReachable = ok
            self?.museServerStatusText = detail
        }
    }

    private func startPairingCountdown(seconds: Int) {
        pairingCountdownTimer?.invalidate()
        pairingSecondsRemaining = seconds
        pairingCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if self.isPaired || !self.isPairingBusy {
                t.invalidate()
                self.pairingCountdownTimer = nil
                self.pairingSecondsRemaining = 0
                return
            }
            if self.pairingSecondsRemaining > 1 {
                self.pairingSecondsRemaining -= 1
            } else {
                t.invalidate()
                self.pairingCountdownTimer = nil
                self.pairingSecondsRemaining = 0
                self.appendLog("[BLE] Pairing window timed out — stopping BLE advertising")
                self.stopBluetoothPairing()
            }
        }
    }

    func reloadCustomCommands() {
        let count = MacCustomCommandsManager.shared.reload()
        customCommandsCount = count
        appendLog("[CustomCmd] Загружено пользовательских команд: \(count)")
        if isOnline {
            runtime.restartConnection()
        }
    }

    func openCustomCommandsConfig() {
        MacCustomCommandsManager.shared.ensureTemplateAndOpen()
        customCommandsCount = MacCustomCommandsManager.shared.count
    }

    func collectDoctorPayload(completion: @escaping ([String: Any]) -> Void) {
        refreshPermissionStatuses()
        MacNativeCapabilities.checkMuseServerReachability { [weak self] reachable, detail in
            guard let self else { return }
            let osVer = ProcessInfo.processInfo.operatingSystemVersionString
            let payload: [String: Any] = [
                "edition": MacNativeCapabilities.isSandboxed ? "sandbox" : "direct",
                "macos": osVer,
                "node_id": self.identity.nodeID,
                "paired": self.isPaired,
                "has_sdk_token": self.hasStoredToken,
                "vm_online": self.isOnline,
                "status_badge": self.statusBadge,
                "muse_api_reachable": reachable,
                "muse_api_detail": detail,
                "launch_at_login": self.launchAtLogin,
                "keep_alive": self.keepAliveEnabled,
                "ipc_socket_active": MacLocalIPCServer.shared.socketActive,
                "ipc_cli_path": MacLocalIPCServer.cliHelperURL.path,
                "custom_commands_count": self.customCommandsCount,
                "permissions": [
                    "microphone": "\(self.micPermission)",
                    "camera": "\(self.cameraPermission)",
                    "bluetooth": "\(self.bluetoothPermission)",
                    "downloads": "\(self.downloadsPermission)",
                    "screen_capture": "\(self.screenCapturePermission)",
                    "accessibility": "\(self.accessibilityPermission)",
                    "automation": "\(self.automationPermission)",
                    "notifications": "\(self.notificationsPermission)",
                    "calendar": "\(self.calendarPermission)",
                    "reminders": "\(self.remindersPermission)",
                    "contacts": "\(self.contactsPermission)"
                ]
            ]
            completion(payload)
        }
    }

    func runDoctor() {
        isRunningDoctor = true
        collectDoctorPayload { [weak self] p in
            guard let self else { return }
            self.isRunningDoctor = false
            let perms = (p["permissions"] as? [String: String]) ?? [:]
            let okMark: (Bool) -> String = { $0 ? "✅" : "⚠️" }
            let permMark: (String) -> String = { v in v == "granted" ? "✅" : (v == "denied" ? "❌" : "⚪️") }
            var lines: [String] = [
                "=== Pal Mac Again Doctor ===",
                "Edition: \(p["edition"] ?? "?") · macOS \(p["macos"] ?? "?")",
                "Node ID: \(p["node_id"] ?? "?")",
                "\(okMark(p["paired"] as? Bool == true)) Paired: \(p["paired"] as? Bool == true ? "yes" : "no") · Token: \(p["has_sdk_token"] as? Bool == true ? "saved" : "missing")",
                "\(okMark(p["muse_api_reachable"] as? Bool == true)) api.muse.ai: \(p["muse_api_detail"] ?? "?")",
                "\(okMark(p["vm_online"] as? Bool == true)) Muse VM: \(p["status_badge"] ?? "?")",
                "Launch at Login: \(p["launch_at_login"] as? Bool == true ? "ON" : "OFF") · KeepAlive: \(p["keep_alive"] as? Bool == true ? "ON" : "OFF")",
            ]
            if !MacNativeCapabilities.isSandboxed {
                lines.append("\(okMark(p["ipc_socket_active"] as? Bool == true)) Local IPC CLI: \(p["ipc_cli_path"] ?? "?")")
                lines.append("Custom JSON commands: \(p["custom_commands_count"] ?? 0)")
            }
            lines.append("Permissions:")
            for key in ["microphone", "camera", "bluetooth", "downloads", "screen_capture", "accessibility", "automation", "notifications", "calendar", "reminders", "contacts"] {
                if let val = perms[key] {
                    lines.append("  \(permMark(val)) \(key): \(val)")
                }
            }
            self.doctorReportText = lines.joined(separator: "\n")
        }
    }

    func pasteTokenFromClipboard() {
        if let text = NSPasteboard.general.string(forType: .string) {
            sdkTokenInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func refreshPermissionStatuses() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micPermission = .granted
        case .denied, .restricted: micPermission = .denied
        case .notDetermined: micPermission = .notDetermined
        @unknown default: micPermission = .notDetermined
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: cameraPermission = .granted
        case .denied, .restricted: cameraPermission = .denied
        case .notDetermined: cameraPermission = .notDetermined
        @unknown default: cameraPermission = .notDetermined
        }

        switch CBManager.authorization {
        case .allowedAlways: bluetoothPermission = .granted
        case .denied, .restricted: bluetoothPermission = .denied
        case .notDetermined: bluetoothPermission = .notDetermined
        @unknown default: bluetoothPermission = .notDetermined
        }

        let hasDownloadsBookmark = MacScopedFolderManager.shared.hasGrantedDownloadsBookmark
        if hasDownloadsBookmark {
            downloadsPermission = .granted
        } else if UserDefaults.standard.bool(forKey: Self.downloadsVerifiedKey) {
            let targetPath: String = {
                if MacNativeCapabilities.isSandboxed,
                   let sandboxDownloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                    return sandboxDownloads.path
                }
                return URL(fileURLWithPath: MacScopedFolderManager.realUserHomeDirectory())
                    .appendingPathComponent("Downloads", isDirectory: true)
                    .path
            }()
            if (try? FileManager.default.contentsOfDirectory(atPath: targetPath)) != nil {
                downloadsPermission = .granted
            } else {
                UserDefaults.standard.set(false, forKey: Self.downloadsVerifiedKey)
                downloadsPermission = .denied
            }
        } else {
            downloadsPermission = .notDetermined
        }

        screenCapturePermission = MacNativeCapabilities.screenCaptureGranted ? .granted : .notDetermined
        accessibilityPermission = MacComputerUseEngine.isAccessibilityTrusted(prompt: false) ? .granted : .notDetermined
        if !MacNativeCapabilities.isSandboxed {
            automationPermission = MacNativeCapabilities.automationPermissionStatus
        }
        calendarPermission = MacNativeCapabilities.calendarPermissionStatus
        remindersPermission = MacNativeCapabilities.remindersPermissionStatus
        contactsPermission = MacNativeCapabilities.contactsPermissionStatus
        MacNativeCapabilities.notificationStatus { [weak self] st in
            self?.notificationsPermission = st
        }
        if launchAtLogin != MacNativeCapabilities.isLaunchAtLoginEnabled {
            launchAtLogin = MacNativeCapabilities.isLaunchAtLoginEnabled
        }
    }

    func requestScreenCapturePermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        if MacNativeCapabilities.screenCaptureGranted {
            screenCapturePermission = .granted
            completion?()
            return
        }
        let grantedNow = MacNativeCapabilities.requestScreenCaptureAccess()
        refreshPermissionStatuses()
        if !grantedNow && completion == nil {
            // На macOS 14/15/26 повторный CGRequestScreenCaptureAccess может тихо ничего не открыть — открываем нужную панель
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self else { return }
                self.refreshPermissionStatuses()
                if self.screenCapturePermission != .granted {
                    self.openSystemPrivacyPane(.screenCapture)
                }
            }
        }
        completion?()
    }

    func requestAccessibilityPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        if MacComputerUseEngine.isAccessibilityTrusted(prompt: false) {
            accessibilityPermission = .granted
            completion?()
            return
        }
        _ = MacComputerUseEngine.isAccessibilityTrusted(prompt: true)
        if completion == nil {
            openSystemPrivacyPane(.accessibility)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.refreshPermissionStatuses()
            completion?()
        }
    }

    func requestAutomationPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let current = MacNativeCapabilities.automationPermissionStatus
        if current == .granted {
            automationPermission = .granted
            completion?()
            return
        }
        if current == .denied {
            automationPermission = .denied
            if completion == nil { openSystemPrivacyPane(.automation) }
            completion?()
            return
        }
        MacNativeCapabilities.requestAutomationAccess { [weak self] st in
            guard let self else { return }
            self.automationPermission = st
            if st == .denied && completion == nil {
                self.openSystemPrivacyPane(.automation)
            }
            completion?()
        }
    }

    func requestNotificationsPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        MacNativeCapabilities.notificationStatus { [weak self] current in
            guard let self else { completion?(); return }
            self.notificationsPermission = current
            if current == .granted {
                completion?()
                return
            }
            if current == .denied {
                if completion == nil { self.openSystemPrivacyPane(.notifications) }
                completion?()
                return
            }
            MacNativeCapabilities.requestNotifications { [weak self] _ in
                self?.refreshPermissionStatuses()
                completion?()
            }
        }
    }

    func requestCalendarPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let current = MacNativeCapabilities.calendarPermissionStatus
        calendarPermission = current
        if current == .granted {
            completion?()
            return
        }
        if current == .denied {
            if completion == nil { openSystemPrivacyPane(.calendar) }
            completion?()
            return
        }
        MacNativeCapabilities.requestCalendarAccess { [weak self] _ in
            self?.refreshPermissionStatuses()
            completion?()
        }
    }

    func requestRemindersPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let current = MacNativeCapabilities.remindersPermissionStatus
        remindersPermission = current
        if current == .granted {
            completion?()
            return
        }
        if current == .denied {
            if completion == nil { openSystemPrivacyPane(.reminders) }
            completion?()
            return
        }
        MacNativeCapabilities.requestRemindersAccess { [weak self] _ in
            self?.refreshPermissionStatuses()
            completion?()
        }
    }

    func requestContactsPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let current = MacNativeCapabilities.contactsPermissionStatus
        contactsPermission = current
        if current == .granted {
            completion?()
            return
        }
        if current == .denied {
            if completion == nil { openSystemPrivacyPane(.contacts) }
            completion?()
            return
        }
        MacNativeCapabilities.requestContactsAccess { [weak self] _ in
            self?.refreshPermissionStatuses()
            completion?()
        }
    }

    func requestMicPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.refreshPermissionStatuses()
                    completion?()
                }
            }
        case .denied, .restricted:
            micPermission = .denied
            if completion == nil { openSystemPrivacyPane(.microphone) }
            completion?()
        case .authorized:
            micPermission = .granted
            completion?()
        @unknown default:
            completion?()
        }
    }

    func requestCameraPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.refreshPermissionStatuses()
                    completion?()
                }
            }
        case .denied, .restricted:
            cameraPermission = .denied
            if completion == nil { openSystemPrivacyPane(.camera) }
            completion?()
        case .authorized:
            cameraPermission = .granted
            completion?()
        @unknown default:
            completion?()
        }
    }

    func requestBluetoothPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        switch CBManager.authorization {
        case .notDetermined:
            permissionProbePeripheral = CBPeripheralManager(delegate: nil, queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.refreshPermissionStatuses()
                completion?()
            }
        case .denied, .restricted:
            bluetoothPermission = .denied
            if completion == nil { openSystemPrivacyPane(.bluetooth) }
            completion?()
        case .allowedAlways:
            bluetoothPermission = .granted
            completion?()
        @unknown default:
            completion?()
        }
    }

    func requestDownloadsPermission(completion: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        if MacScopedFolderManager.shared.hasGrantedDownloadsBookmark {
            downloadsPermission = .granted
            completion?()
            return
        }
        if downloadsPermission == .denied, completion == nil {
            openSystemPrivacyPane(.filesAndFolders)
            return
        }
        let targetURL: URL
        if MacNativeCapabilities.isSandboxed,
           let sandboxDownloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            targetURL = sandboxDownloads
        } else {
            targetURL = URL(fileURLWithPath: MacScopedFolderManager.realUserHomeDirectory())
                .appendingPathComponent("Downloads", isDirectory: true)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: targetURL.path)
                DispatchQueue.main.async {
                    UserDefaults.standard.set(true, forKey: Self.downloadsVerifiedKey)
                    self?.downloadsPermission = .granted
                    completion?()
                }
            } catch {
                DispatchQueue.main.async {
                    UserDefaults.standard.set(false, forKey: Self.downloadsVerifiedKey)
                    self?.downloadsPermission = .denied
                    if completion == nil {
                        self?.openSystemPrivacyPane(.filesAndFolders)
                    }
                    completion?()
                }
            }
        }
    }

    /// Последовательно запрашивает только ещё НЕ выданные системные разрешения macOS одно за другим,
    /// не перебивая нативные диалоги окном Системных настроек.
    func requestAllPendingPermissions() {
        NSApp.activate(ignoringOtherApps: true)
        refreshPermissionStatuses()
        var steps: [(@escaping () -> Void) -> Void] = []
        if micPermission != .granted { steps.append { [weak self] next in self?.requestMicPermission(completion: next) } }
        if cameraPermission != .granted { steps.append { [weak self] next in self?.requestCameraPermission(completion: next) } }
        if notificationsPermission != .granted { steps.append { [weak self] next in self?.requestNotificationsPermission(completion: next) } }
        if calendarPermission != .granted { steps.append { [weak self] next in self?.requestCalendarPermission(completion: next) } }
        if remindersPermission != .granted { steps.append { [weak self] next in self?.requestRemindersPermission(completion: next) } }
        if contactsPermission != .granted { steps.append { [weak self] next in self?.requestContactsPermission(completion: next) } }
        if downloadsPermission != .granted { steps.append { [weak self] next in self?.requestDownloadsPermission(completion: next) } }
        if bluetoothPermission != .granted { steps.append { [weak self] next in self?.requestBluetoothPermission(completion: next) } }
        if screenCapturePermission != .granted { steps.append { [weak self] next in self?.requestScreenCapturePermission(completion: next) } }
        if !MacNativeCapabilities.isSandboxed && automationPermission != .granted {
            steps.append { [weak self] next in self?.requestAutomationPermission(completion: next) }
        }
        func run(_ index: Int) {
            guard index < steps.count else {
                refreshPermissionStatuses()
                return
            }
            let step = steps[index]
            step {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    run(index + 1)
                }
            }
        }
        run(0)
    }

    func refreshWiFiSSID() {
        wifiSSIDInput = CurrentWiFi.pairingSSID()
    }

    func stopBluetoothPairing() {
        pairingCountdownTimer?.invalidate()
        pairingCountdownTimer = nil
        pairingSecondsRemaining = 0
        pairing.stop()
    }

    func forgetPairing() {
        MuseChatAudioPlayback.shared.stop()
        chatAttachmentGeneration = UUID()
        let requests = chatAttachmentRequests.values.flatMap { $0 }
        chatAttachmentRequests.removeAll()
        chatDownloadedFiles.removeAll()
        requests.forEach { $0(.failure(ChatAttachmentError.unavailable)) }
        runtime.stopForPairingRemoval()
        try? pairing.forgetPairing()
        let newChat = UUID().uuidString.lowercased()
        UserDefaults.standard.set(newChat, forKey: Self.gadgetChatKey)
        Self.saveChatSessionIDToKeychain(newChat)
        UserDefaults.standard.set(true, forKey: Self.gadgetGreetingKey)
        gadgetChatSessionID = newChat
        connectedChats = []
        discoveredChatDirectory = []
        discoveredChatDevices = []
        MuseChatDirectorySnapshot.clear()
        chatDirectoryProbe = nil
        acceptedHistoryAnchors.removeAll()
        isDiscoveringChats = false
        chatDirectoryError = nil
#if DEBUG
        localDeviceChatIDs.removeAll()
#endif
        selectedConnectedChatID = nil
        UserDefaults.standard.removeObject(forKey: Self.connectedChatsKey)
        UserDefaults.standard.removeObject(forKey: Self.selectedConnectedChatKey)
        chatSessionMode = .gadget
        runtime.setChatSession(newChat)
        isPaired = false
        pairedUsername = nil
        avatarImage = nil
        isInCall = false
        refreshBadge()
    }

    func toggleCall() {
        if voiceCall.phase.isActive {
            appendLog("[CallUI] Пользователь нажал завершить звонок")
            voiceCall.hangUp()
        } else {
            appendLog("[CallUI] Пользователь нажал начать звонок (thread=\(gadgetChatSessionID))")
            voiceCall.start(threadID: gadgetChatSessionID)
        }
    }

    func toggleMute() {
        voiceCall.isMuted.toggle()
    }

    func toggleSpeakerMute() {
        voiceCall.isSpeakerMuted.toggle()
    }

    func toggleVideoHidden() {
        voiceCall.isVideoHidden.toggle()
    }

    func openLastSavedDownload() {
        if let url = lastSavedDownloadURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func addGrantedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = PalL10n.text("mac.folders.panel_prompt")
        panel.message = PalL10n.text("mac.folders.panel_message")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            var addedAny = false
            for url in panel.urls {
                if MacScopedFolderManager.shared.addFolder(url) {
                    addedAny = true
                    appendLog("[FS] Пользователь выдал доступ к папке: \(url.path)")
                }
            }
            if addedAny {
                grantedFolders = MacScopedFolderManager.shared.grantedFolderPaths()
                MacTelemetryService.shared.record("folder_access", detail: "added")
            }
        }
    }

    func removeGrantedFolder(_ path: String) {
        MacScopedFolderManager.shared.removeFolder(path: path)
        grantedFolders = MacScopedFolderManager.shared.grantedFolderPaths()
        MacTelemetryService.shared.record("folder_access", detail: "removed")
        appendLog("[FS] Доступ к папке отозван: \(path)")
    }

    func pickCustomEdgeIcon() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = PalL10n.text("mac.picker.edge_icon_title")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            customEdgeIconPath = url.path
            edgeDockIconStyle = .custom
        }
    }

    private func extractURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = item as? URL {
                        urls.append(url)
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            completion(urls)
        }
    }

    /// Перетаскивание файла на аватар: мгновенная отправка без подтверждения (подтверждение используется только в окне чата).
    func acceptDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        extractURLs(from: providers) { [weak self] urls in
            guard let self, !urls.isEmpty else { return }
            self.handleDroppedFile(urls: urls)
        }
        return !providers.isEmpty
    }

    /// Перетаскивание файла прямо на окно чата: прикрепляет файл в строку ввода для подтверждения перед отправкой.
    func acceptDroppedProvidersForChat(_ providers: [NSItemProvider]) -> Bool {
        extractURLs(from: providers) { [weak self] urls in
            guard let self, !urls.isEmpty else { return }
            self.stagePendingChatAttachments(urls)
        }
        return !providers.isEmpty
    }

    func stagePendingChatAttachments(_ urls: [URL]) {
        guard chatSessionMode != .connected else {
            showTransientNotice(PalL10n.text("Connected chats currently support text only")); return
        }
        for url in urls {
            if !pendingChatAttachments.contains(url) {
                pendingChatAttachments.append(url)
            }
        }
    }

    func removePendingChatAttachment(_ url: URL) {
        pendingChatAttachments.removeAll { $0 == url }
    }

    func pickFilesForChatStaging() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            stagePendingChatAttachments(panel.urls)
        }
    }

    func confirmAndSendChat(text: String, attachments: [URL]) {
        pendingChatAttachments.removeAll()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            sendTextMessage(trimmed)
        }
        if !attachments.isEmpty {
            handleDroppedFile(urls: attachments)
        }
    }

    private func confirmAndSendDroppedFilesFromOrb(_ urls: [URL]) {
        let limited = Array(urls.prefix(3))
        let names = limited.map { url -> String in
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            return "• \(url.lastPathComponent) (\(sizeStr))"
        }.joined(separator: "\n")

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = PalL10n.text("mac.chat.attach_file")
        alert.informativeText = names
        alert.addButton(withTitle: PalL10n.text("mac.chat.send"))
        alert.addButton(withTitle: PalL10n.text("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            handleDroppedFile(urls: limited)
        }
    }

    func handleDroppedFile(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let directLimit = 2 * 1024 * 1024
        for url in urls.prefix(3) {
            let filename = url.lastPathComponent
            lastDroppedFile = filename
            statusBadge = PalL10n.format("mac.drop.sending", filename)
            appendLog("[Drop] Отправка файла в Muse: \(filename)")

            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                appendLog("[Drop] Не удалось прочитать файл \(filename)")
                showTransientNotice(PalL10n.text("mac.drop.error"))
                continue
            }

            let extType = UTType(filenameExtension: url.pathExtension)
            let mimeType = extType?.preferredMIMEType ?? "application/octet-stream"

            // Единое правило для всех типов файлов без конвертации и сжатия:
            // ≤ 2 МБ — быстро через SDK /chat/stream,
            // > 2 МБ (или при отказе /chat/stream) — без потерь через чанковый резак `file.read_chunk`.
            if data.count > directLimit {
                stageLargeFileTransfer(url: url)
                continue
            }

            uploadDroppedPayload(data: data, sourceURL: url, filename: filename, mimeType: mimeType)
        }
    }

    private func stageLargeFileTransfer(url: URL) {
        let filename = url.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let entry = try MacDroppedTransferStore.shared.register(sourceURL: url)
                let sizeMB = String(format: "%.2f", Double(entry.totalBytes) / (1024.0 * 1024.0))
                let prompt = """
                Я передал тебе большой файл с Mac без потерь: `\(entry.filename)` (\(sizeMB) МБ, `\(entry.totalBytes)` байт, MIME `\(entry.mimeType)`).
                `transfer_id`: `\(entry.id)`
                `sha256`: `\(entry.sha256)`
                Забери его себе в `workspace/user/uploads/\(entry.filename)` с помощью команды `file.read_chunk(transfer_id="\(entry.id)", offset=0, length=163840)` в цикле, пока `has_more` равно `true`, и проверь SHA-256.
                """
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.appendLog("[Drop] Большой файл подготовлен к чанковой передаче: \(entry.id) \(entry.filename) (\(entry.totalBytes) байт, sha256=\(entry.sha256.prefix(12))…)")
                    self.runtime.sendChat(prompt, sessionID: self.gadgetChatSessionID) { [weak self] result in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            switch result {
                            case .success:
                                self.appendLog("[Drop] Уведомление о чанковой передаче \(entry.id) отправлено Muse")
                                MacTelemetryService.shared.record("file_drop", detail: "chunked_staged")
                                self.statusBadge = PalL10n.format("mac.drop.sent", filename)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                                    self?.refreshBadge()
                                }
                            case .failure(let err):
                                self.appendLog("[Drop] Ошибка отправки уведомления о \(entry.id): \(err)")
                                self.showTransientNotice(PalL10n.text("mac.drop.error"))
                            }
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.appendLog("[Drop] Ошибка подготовки чанковой передачи \(filename): \(error.localizedDescription)")
                    self?.showTransientNotice(PalL10n.text("mac.drop.error"))
                }
            }
        }
    }

    private func uploadDroppedPayload(data: Data, sourceURL: URL, filename: String, mimeType: String) {
        appendLog("[Drop] Отправка по SDK /chat/stream: \(filename) (\(mimeType), \(data.count) байт)")
        runtime.sendMediaAttachment(
            data: data,
            filename: filename,
            mimeType: mimeType,
            sessionID: gadgetChatSessionID
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                if case .failure(let err) = result {
                    self.appendLog("[Drop] /chat/stream отклонил \(filename) (\(err)); переключаемся на чанковый резак без потерь")
                    self.stageLargeFileTransfer(url: sourceURL)
                    return
                }
                self.finishDroppedUpload(filename: filename, result: result)
            }
        }
    }

    private func showTransientNotice(_ message: String) {
        transientCallErrorWorkItem?.cancel()
        transientCallError = message
        let item = DispatchWorkItem { [weak self] in
            self?.transientCallError = nil
            self?.refreshBadge()
        }
        transientCallErrorWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: item)
    }

    private func finishDroppedUpload(filename: String, result: Result<[String: Any], Error>) {
        switch result {
        case .success:
            appendLog("[Drop] Файл успешно доставлен в Muse: \(filename)")
            MacTelemetryService.shared.record("file_drop", detail: "success")
            statusBadge = PalL10n.format("mac.drop.sent", filename)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.refreshBadge()
            }
        case .failure(let err):
            appendLog("[Drop] Ошибка отправки \(filename): \(err)")
            MacTelemetryService.shared.record("file_drop", detail: "failure")
            showTransientNotice(PalL10n.text("mac.drop.error"))
        }
    }

    // Keep exact VM-path associations for files downloaded by the current pairing.
    // Never choose a same-named unrelated file from the user's Downloads folder.
    private var chatDownloadedFiles: [String: URL] = [:]
    private var chatAttachmentGeneration = UUID()
    private var chatAttachmentRequests: [String: [(Result<URL, Error>) -> Void]] = [:]

    private enum ChatAttachmentError: Error { case unavailable, empty, invalidPath }

    func loadChatAttachment(_ attachment: MuseSandboxAttachment, completion: @escaping (Result<URL, Error>) -> Void) {
        let path = attachment.vmPath
        guard MuseVMImageService.isValidVMPath(path) else { completion(.failure(ChatAttachmentError.invalidPath)); return }
        if let url = chatDownloadedFiles[path], FileManager.default.fileExists(atPath: url.path) {
            completion(.success(url)); return
        }
        guard isPaired, runtimeState == .registered else { completion(.failure(ChatAttachmentError.unavailable)); return }
        if chatAttachmentRequests[path] != nil { chatAttachmentRequests[path]?.append(completion); return }
        chatAttachmentRequests[path] = [completion]
        let generation = chatAttachmentGeneration
        runtime.readVMFile(path: path, maxBytes: 128 * 1024 * 1024) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.chatAttachmentGeneration == generation else { return }
                let callbacks = self.chatAttachmentRequests.removeValue(forKey: path) ?? []
                let fileResult = result.flatMap { data -> Result<URL, Error> in
                    guard !data.isEmpty else { return .failure(ChatAttachmentError.empty) }
                    do {
                        let url = try self.saveReceivedFileToDownloads(name: (path as NSString).lastPathComponent, data: data)
                        self.chatDownloadedFiles[path] = url
                        return .success(url)
                    } catch { return .failure(error) }
                }
                callbacks.forEach { $0(fileResult) }
            }
        }
    }

    private func downloadVMFileToDownloads(
        path: String,
        replyBeforeTimeout: Bool = false,
        completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void
    ) {
        guard MuseVMImageService.isValidVMPath(path) else {
            completion(false, ["error": "invalid_path"])
            return
        }
        let name = (path as NSString).lastPathComponent
        let attachmentGeneration = chatAttachmentGeneration
        let lock = NSLock()
        var replied = false
        var backgroundAckItem: DispatchWorkItem?

        func finishCommandOnce(_ ok: Bool, _ payload: [String: Any]) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if replied { return false }
            replied = true
            backgroundAckItem?.cancel()
            backgroundAckItem = nil
            completion(ok, payload)
            return true
        }

        if replyBeforeTimeout {
            let item = DispatchWorkItem { [weak self] in
                guard finishCommandOnce(true, [
                    "status": "downloading_in_background",
                    "delivered": false,
                    "filename": name,
                    "note": "Large file download is still running in background on Mac; confirmation will be sent in chat once saved."
                ]) else { return }
                self?.appendLog("[Downloads] Большой файл \(name) качается в фоне (> 20 с) — отправлен предварительный ответ Muse до таймаута")
            }
            backgroundAckItem = item
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20.0, execute: item)
        }

        runtime.readVMFile(path: path, maxBytes: 128 * 1024 * 1024) { [weak self] result in
            guard let self else {
                _ = finishCommandOnce(false, ["error": "unavailable"])
                return
            }
            switch result {
            case .success(let data):
                do {
                    let savedURL = try self.saveReceivedFileToDownloads(name: name, data: data)
                    self.appendLog("[Downloads] Сохранён файл от Muse: \(savedURL.path) (\(data.count) байт)")
                    DispatchQueue.main.async {
                        if self.chatAttachmentGeneration == attachmentGeneration { self.chatDownloadedFiles[path] = savedURL }
                        self.statusBadge = PalL10n.format("mac.drop.downloaded", savedURL.lastPathComponent)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in self?.refreshBadge() }
                    }
                    let deliveredNow = finishCommandOnce(true, [
                        "saved": true,
                        "delivered": true,
                        "filename": savedURL.lastPathComponent,
                        "path": savedURL.path,
                        "bytes": data.count
                    ])
                    if !deliveredNow && replyBeforeTimeout {
                        let sizeMB = String(format: "%.2f", Double(data.count) / (1024.0 * 1024.0))
                        let confirm = "Файл `\(savedURL.lastPathComponent)` (\(sizeMB) МБ, `\(data.count)` байт) успешно докачан в фоне и сохранён в Загрузки на Mac."
                        self.runtime.sendChat(confirm, sessionID: self.gadgetChatSessionID) { _ in }
                    }
                } catch {
                    if !finishCommandOnce(false, ["error": "save_failed"]) && replyBeforeTimeout {
                        self.runtime.sendChat("Не удалось сохранить файл `\(name)` в Загрузки на Mac.", sessionID: self.gadgetChatSessionID) { _ in }
                    }
                }
            case .failure(let error):
                if !finishCommandOnce(false, ["error": error.localizedDescription]) && replyBeforeTimeout {
                    self.runtime.sendChat("Не удалось скачать файл `\(name)` на Mac: \(error.localizedDescription)", sessionID: self.gadgetChatSessionID) { _ in }
                }
            }
        }
    }

    func toggleChatWindow() {
        onToggleChatWindow?()
    }


    func refreshChatDirectory() {
        guard isOnline, !voiceCall.phase.isActive, !chatIsThinking, !isDiscoveringChats else { return }
        let probe = MuseChatDirectoryProbe(sessionID: activeChatSessionID)
        chatDirectoryProbe = probe
        isDiscoveringChats = true
        chatDirectoryError = nil
        sendTextMessage(probe.prompt(deviceID: identity.nodeID))
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, self.chatDirectoryProbe?.nonce == probe.nonce else { return }
            self.chatDirectoryProbe = nil
            self.isDiscoveringChats = false
            self.chatDirectoryError = PalL10n.text("Chat list unavailable. Try a link instead.")
        }
    }

    private func acceptChatDirectorySubmission(_ arguments: [String: Any]) -> Bool {
        guard let probe = chatDirectoryProbe,
              let result = probe.parseSubmission(arguments, sessionID: activeChatSessionID) else { return false }
        chatDirectoryProbe = nil
        isDiscoveringChats = false
        switch result {
        case .directory(let rows, let devices):
#if DEBUG
            lastCatalogSubmissionID = probe.nonce
#endif
            discoveredChatDirectory = rows
            discoveredChatDevices = devices
            MuseChatDirectorySnapshot.save(rows, devices: devices)
            chatDirectoryError = nil
        case .unavailable: chatDirectoryError = PalL10n.text("Chat list unavailable. Try a link instead.")
        }
        return true
    }

    func connectDiscoveredChat(_ entry: MuseChatDirectoryEntry) {
        guard discoveredChatDirectory.contains(entry), !voiceCall.phase.isActive,
              !chatIsThinking, pendingChatAttachments.isEmpty else { return }
        if entry.id == gadgetChatSessionID { setChatSessionMode(.gadget); return }
        if !connectedChats.contains(where: { $0.id == entry.id }) {
            connectedChats.append(MacConnectedChat(id: entry.id, title: entry.title))
            if let data = try? JSONEncoder().encode(connectedChats) {
                UserDefaults.standard.set(data, forKey: Self.connectedChatsKey)
            }
        }
        _ = selectConnectedChat(entry.id)
    }

    func connectExistingChat() {
        let alert = NSAlert()
        alert.messageText = PalL10n.text("Connect existing chat")
        alert.informativeText = PalL10n.text("Paste a Muse chat link or session UUID and give it a name.")
        let reference = NSTextField(string: NSPasteboard.general.string(forType: .string) ?? "")
        reference.placeholderString = "https://muse.ai/thread/…"
        let name = NSTextField(string: "")
        name.placeholderString = PalL10n.text("Chat name")
        let stack = NSStackView(views: [reference, name])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 380, height: 58)
        reference.widthAnchor.constraint(equalToConstant: 380).isActive = true
        name.widthAnchor.constraint(equalToConstant: 380).isActive = true
        alert.accessoryView = stack
        alert.addButton(withTitle: PalL10n.text("Connect"))
        alert.addButton(withTitle: PalL10n.text("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let id = MacConnectedChat.sessionID(from: reference.stringValue) else {
            showTransientNotice(PalL10n.text("Invalid Muse chat link")); return
        }
        if id == gadgetChatSessionID { setChatSessionMode(.gadget); return }
        let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = connectedChats.firstIndex(where: { $0.id == id }) {
            if !title.isEmpty { connectedChats[index].title = title }
        } else {
            connectedChats.append(MacConnectedChat(id: id, title: title.isEmpty ? String(id.prefix(8)) : title))
        }
        if let data = try? JSONEncoder().encode(connectedChats) {
            UserDefaults.standard.set(data, forKey: Self.connectedChatsKey)
        }
        _ = selectConnectedChat(id)
    }

    @discardableResult
    func selectConnectedChat(_ id: String) -> Bool {
        guard !voiceCall.phase.isActive, !chatIsThinking, pendingChatAttachments.isEmpty,
              connectedChats.contains(where: { $0.id == id }) else { return false }
        selectedConnectedChatID = id
        UserDefaults.standard.set(id, forKey: Self.selectedConnectedChatKey)
        chatSessionMode = .connected
        runtime.setChatSession(id)
        chatActivity = nil
        if chatAutoSync { syncChatHistory() }
        return true
    }

    func setChatSessionMode(_ mode: MacChatSessionMode) {
        guard chatSessionMode != mode, !voiceCall.phase.isActive, !chatIsThinking, pendingChatAttachments.isEmpty else { return }
        chatSessionMode = mode
        runtime.setChatSession(activeChatSessionID)
        chatIsThinking = false
        chatActivity = nil
        if chatAutoSync {
            syncChatHistory()
        }
    }

    func startFreshGadgetChat() {
        let freshID = UUID().uuidString.lowercased()
        gadgetChatSessionID = freshID
        UserDefaults.standard.set(freshID, forKey: Self.gadgetChatKey)
        Self.saveChatSessionIDToKeychain(freshID)
        chatSessionMode = .gadget
        runtime.setChatSession(freshID)
        chatIsThinking = false
        chatActivity = nil
        appendLog("[Chat] Создан новый боковой чат: \(freshID)")
        sendTextMessage("Это новый чат гаджета \(identity.displayName) (Pal Again).")
    }

    func clearLocalChatHistory() {
        chatClearedBefore = Date()
        let active = activeChatSessionID
        chatMessages.removeAll { msg in
            if active == nil { return msg.sessionID == nil || msg.sessionID?.isEmpty == true }
            return msg.sessionID == active
        }
        MacChatLocalStore.shared.save(messages: chatMessages, clearedBefore: chatClearedBefore)
    }

    func pickFilesToSendToMuse() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            handleDroppedFile(urls: panel.urls)
        }
    }

    private func verifiedHistoryIDs(_ session: String) -> Set<String> {
        Set(chatMessages.filter { $0.sessionID == session }.compactMap(\.museMessageID))
            .union(acceptedHistoryAnchors[session] ?? [])
    }

    private func recordAcceptedChat(response: [String: Any], text: String, session: String?) {
        let payload = response["result"] as? [String: Any] ?? response
        let id = (payload["message_id"] as? String) ?? (payload["reply_to_message_id"] as? String)
        if let session, let id, !id.isEmpty {
            var ids = acceptedHistoryAnchors[session] ?? []
            if ids.count >= 64 { ids.removeAll() }
            ids.insert(id)
            acceptedHistoryAnchors[session] = ids
        }
        if let id, let existing = chatMessages.firstIndex(where: { $0.sessionID == session && $0.museMessageID == id }) {
            chatMessages[existing].isStreaming = false
        } else if let index = chatMessages.lastIndex(where: {
            $0.sessionID == session && $0.author == .user && $0.museMessageID == nil
              && $0.text == text && abs(Date().timeIntervalSince($0.timestamp)) < 120
        }) {
            chatMessages[index].museMessageID = id
        } else {
            chatMessages.append(.init(id: UUID().uuidString, museMessageID: id, author: .user,
                                      text: text, timestamp: Date(), sessionID: session))
        }
        MacChatLocalStore.shared.save(messages: chatMessages, clearedBefore: chatClearedBefore)
    }

    private func updateChatHistoryPolling() {
        chatHistoryTimer?.invalidate()
        chatHistoryTimer = nil
        guard isChatOpen, chatAutoSync else { return }
        syncChatHistory()
        chatHistoryTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            guard let self, self.isChatOpen, self.chatAutoSync, self.isOnline,
                  self.chatSessionMode == .connected, !self.chatHistorySyncInFlight else { return }
            self.syncChatHistory()
        }
    }

    func syncChatHistory() {
        guard isOnline else { return }
        if chatHistorySyncInFlight {
            chatHistorySyncPending = true
            return
        }
        let requestedSession = activeChatSessionID
        chatHistorySyncInFlight = true
        isSyncingChat = true
        runtime.fetchChatHistory(limit: 50, sessionID: requestedSession) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.chatHistorySyncInFlight = false
                self.isSyncingChat = false
                defer {
                    if self.chatHistorySyncPending {
                        self.chatHistorySyncPending = false
                        self.syncChatHistory()
                    }
                }
                guard self.activeChatSessionID == requestedSession else { return }
                guard case .success(let data) = result else { return }
                var serverMsgs = MacServerHistoryParser.parse(data, fallbackSessionID: nil)
                if self.chatSessionMode == .connected, let requestedSession {
                    serverMsgs = MacServerHistoryParser.scoped(serverMsgs, session: requestedSession,
                                                               verifiedIDs: self.verifiedHistoryIDs(requestedSession))
                } else {
                    serverMsgs = serverMsgs.map { row in var row = row; row.sessionID = row.sessionID ?? requestedSession; return row }
                }
                guard !serverMsgs.isEmpty else { return }
                self.mergeServerChatMessages(serverMsgs)
            }
        }
    }

    private func mergeServerChatMessages(_ server: [MacChatMessage]) {
        var ordered = chatMessages
        for index in ordered.indices where ordered[index].author == .muse {
            ordered[index].museMessageID = MuseReplyText.id(ordered[index].museMessageID ?? ordered[index].id)
        }
        for remote in server {
            if let cleared = chatClearedBefore, remote.timestamp < cleared { continue }
            let key = remote.museMessageID ?? remote.id
            if let idx = ordered.firstIndex(where: { ($0.museMessageID ?? $0.id) == key && $0.sessionID == remote.sessionID }) {
                ordered[idx].text = MacServerHistoryParser.mergeMediaLinks(
                    into: remote.text, links: MacServerHistoryParser.workspaceLinks(in: ordered[idx].text))
                ordered[idx].isStreaming = false
                ordered[idx].sessionID = remote.sessionID ?? ordered[idx].sessionID
            } else if let dupIdx = ordered.firstIndex(where: {
                $0.museMessageID == nil && $0.sessionID == remote.sessionID && $0.author == remote.author && $0.text == remote.text
                    && abs($0.timestamp.timeIntervalSince(remote.timestamp)) < 120
            }) {
                ordered[dupIdx].museMessageID = remote.museMessageID
                ordered[dupIdx].isStreaming = false
            } else {
                ordered.append(remote)
            }
        }
        ordered.sort { $0.timestamp < $1.timestamp }
        if ordered.count > 200 {
            ordered.removeFirst(ordered.count - 200)
        }
        chatMessages = ordered
        MacChatLocalStore.shared.save(messages: chatMessages, clearedBefore: chatClearedBefore)
    }

    private func setChatThinking(_ thinking: Bool, activity: String? = nil) {
        chatThinkingTimeoutItem?.cancel()
        chatThinkingTimeoutItem = nil
        chatIsThinking = thinking
        chatActivity = thinking ? activity : nil
        if thinking {
            let item = DispatchWorkItem { [weak self] in
                self?.chatIsThinking = false
                self?.chatActivity = nil
            }
            chatThinkingTimeoutItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 30.0, execute: item)
        }
    }

    func sendTextMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isPaired else { return }
        let targetSession = activeChatSessionID
        let msg = MacChatMessage(
            id: UUID().uuidString,
            museMessageID: nil,
            author: .user,
            text: trimmed,
            timestamp: Date(),
            isStreaming: false,
            sessionID: targetSession
        )
        chatMessages.append(msg)
        if chatMessages.count > 200 { chatMessages.removeFirst(chatMessages.count - 200) }
        MacChatLocalStore.shared.save(messages: chatMessages, clearedBefore: chatClearedBefore)
        setChatThinking(true)
        sendQuickChat(trimmed)
    }

    func sendQuickChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isOnline else { return }
        let entry = GadgetChatEntry(
            id: UUID().uuidString,
            role: "user",
            text: trimmed,
            timestamp: Date()
        )
        recentChatMessages.append(entry)
        if recentChatMessages.count > 40 {
            recentChatMessages.removeFirst(recentChatMessages.count - 40)
        }
        let target = activeChatSessionID
        runtime.sendChat(trimmed, sessionID: target) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let response):
                    self.recordAcceptedChat(response: response, text: trimmed, session: target)
                    if self.activeChatSessionID == target { self.syncChatHistory() }
                case .failure(let err):
                    self.setChatThinking(false)
                    self.appendLog("[Chat] Ошибка отправки сообщения: \(err.localizedDescription)")
                }
            }
        }
    }

    private func updateLiveCompactChat(from record: [String: Any]) {
        guard let eventName = record["event"] as? String else { return }
        let payload = record["payload"] as? [String: Any] ?? [:]
        let eventSession = (payload["session_id"] as? String)
            ?? (record["session_id"] as? String)
            ?? (payload["chat_id"] as? String)
        let targetSession = activeChatSessionID
        if let es = eventSession, !es.isEmpty, es != targetSession { return }

        switch eventName {
        case "agent.status":
            let code = ((payload["activity_code"] as? String) ?? "").lowercased()
            let detail = ((payload["activity_text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isExplicitlyThinking = ["thinking", "working", "running", "processing", "searching", "generating"].contains(code)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeChatSessionID == targetSession else { return }
                // Обновляем подпись активности только если мы действительно ждём ответ в чате —
                // фоновые/холостые статусы сервера больше никогда не включают вечное «Muse думает…».
                if self.chatIsThinking {
                    if isExplicitlyThinking {
                        self.setChatThinking(true, activity: detail.isEmpty ? nil : detail)
                    } else if code.isEmpty || code == "online" || code == "idle" || code == "ready" {
                        self.setChatThinking(false)
                    }
                }
            }
        case "task.status":
            let status = ((payload["status"] as? String) ?? "").lowercased()
            let detail = ((payload["activity_text"] as? String) ?? (payload["status_text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let terminal = (payload["is_terminal"] as? Bool == true) || (payload["done"] as? Bool == true)
                || ["completed", "failed", "cancelled", "canceled", "done", "idle", "ready"].contains(status)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeChatSessionID == targetSession else { return }
                if terminal {
                    self.setChatThinking(false)
                } else if self.chatIsThinking && !detail.isEmpty {
                    self.setChatThinking(true, activity: detail)
                }
            }
        case "message.user":
            let messageID = (payload["message_id"] as? String) ?? (payload["id"] as? String) ?? ""
            let rawText = (payload["display_text"] as? String) ?? (payload["text"] as? String) ?? (payload["content"] as? String) ?? ""
            let clean = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeChatSessionID == targetSession else { return }
                if !messageID.isEmpty, self.chatMessages.contains(where: { $0.museMessageID == messageID }) { return }
                if let dupIdx = self.chatMessages.lastIndex(where: {
                    $0.author == .user && $0.sessionID == targetSession && $0.text == clean && Date().timeIntervalSince($0.timestamp) < 60
                }) {
                    if !messageID.isEmpty { self.chatMessages[dupIdx].museMessageID = messageID }
                    return
                }
                let msg = MacChatMessage(
                    id: messageID.isEmpty ? UUID().uuidString : messageID,
                    museMessageID: messageID.isEmpty ? nil : messageID,
                    author: .user,
                    text: clean,
                    timestamp: Date(),
                    isStreaming: false,
                    sessionID: eventSession ?? targetSession
                )
                self.chatMessages.append(msg)
                MacChatLocalStore.shared.save(messages: self.chatMessages, clearedBefore: self.chatClearedBefore)
            }
        case "delta.presentation":
            let data = payload["data"] as? [String: Any] ?? [:]
            let links = MuseChatTimeline.extractImageMarkdown(from: payload) + MuseChatTimeline.extractImageMarkdown(from: data)
            let text = MacServerHistoryParser.mergeMediaLinks(into: "", links: links)
            guard !text.isEmpty else { return }
            let messageID = (payload["message_id"] as? String) ?? (record["message_id"] as? String)
                ?? (payload["id"] as? String) ?? ""
            let key = MuseReplyText.id(messageID) ?? UUID().uuidString
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeChatSessionID == targetSession else { return }
                if let index = self.chatMessages.firstIndex(where: {
                    $0.author == .muse && $0.sessionID == targetSession && ($0.museMessageID ?? $0.id) == key
                }) {
                    self.chatMessages[index].text = MacServerHistoryParser.mergeMediaLinks(into: self.chatMessages[index].text, links: links)
                } else {
                    self.chatMessages.append(MacChatMessage(id: key, museMessageID: key, author: .muse,
                                                           text: text, timestamp: Date(), sessionID: targetSession))
                }
                MacChatLocalStore.shared.save(messages: self.chatMessages, clearedBefore: self.chatClearedBefore)
            }
        case "delta.message_start", "delta.text_append", "delta.message_done", "message.assistant":
            if (payload["role"] as? String)?.lowercased() == "user" { return }
            let messageID = (payload["message_id"] as? String)
                ?? (record["message_id"] as? String)
                ?? (payload["id"] as? String)
                ?? ""
            guard let key = MuseReplyText.id(messageID) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeChatSessionID == targetSession else { return }
                let index = self.chatMessages.firstIndex {
                    $0.author == .muse && $0.sessionID == targetSession && MuseReplyText.id($0.museMessageID ?? $0.id) == key
                }
                let previous = index.map { self.chatMessages[$0] }
                var row = payload
                if eventName == "message.assistant" || eventName == "delta.message_done",
                   let text = payload["text"] as? String, !text.isEmpty {
                    row["content"] = text
                }
                let reply = MuseReplyText.update(text: previous?.text ?? "", done: previous?.isStreaming == false,
                                                 name: eventName, key: key, payload: row)
                if let index {
                    self.chatMessages[index].text = MacServerHistoryParser.mergeMediaLinks(
                        into: reply.text, links: MacServerHistoryParser.workspaceLinks(in: previous?.text ?? ""))
                    self.chatMessages[index].isStreaming = !reply.done
                } else {
                    self.chatMessages.append(MacChatMessage(
                        id: key, museMessageID: key, author: .muse, text: reply.text,
                        timestamp: Date(), isStreaming: !reply.done, sessionID: eventSession ?? targetSession
                    ))
                }
                if reply.done {
                    self.setChatThinking(false)
                    MacChatLocalStore.shared.save(messages: self.chatMessages, clearedBefore: self.chatClearedBefore)
                } else {
                    self.setChatThinking(true, activity: self.chatActivity)
                }
            }
        default:
            break
        }
    }

    private func handleIncomingChatRecord(_ record: [String: Any]) {
        voiceCall.ingestVideoCaption(record)
        updateLiveCompactChat(from: record)
        let eventName = ((record["event"] as? String) ?? "").lowercased()
        let payload = record["payload"] as? [String: Any] ?? [:]
        let role = ((payload["role"] as? String) ?? (record["role"] as? String) ?? (record["sender"] as? String) ?? "").lowercased()
        if !role.isEmpty {
            let keys = record.keys.sorted().joined(separator: ",")
            appendLog("[ChatIn] event=\(eventName) role=\(role) keys=[\(keys)]")
        }
        // Показываем в списке недавних сообщений только обычные ответы assistant (как в официальном SDK).
        // Файлы сохраняются в ~/Downloads только по явной команде `display.draw_file`,
        // а не через слепое сканирование `workspace/...` в истории чата.
        guard eventName == "message.assistant", role.isEmpty || role == "assistant" else { return }
        let textCandidate = (payload["text"] as? String)
            ?? (payload["content"] as? String)
            ?? (record["text"] as? String)
            ?? (record["content"] as? String)
            ?? (record["message"] as? String)
            ?? ""
        let trimmedText = textCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        let entry = GadgetChatEntry(
            id: (payload["message_id"] as? String) ?? (payload["id"] as? String) ?? (record["id"] as? String) ?? UUID().uuidString,
            role: "assistant",
            text: trimmedText,
            timestamp: Date()
        )
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !self.recentChatMessages.contains(where: { $0.id == entry.id }) {
                self.recentChatMessages.append(entry)
                if self.recentChatMessages.count > 40 {
                    self.recentChatMessages.removeFirst(self.recentChatMessages.count - 40)
                }
            }
        }
    }

    func saveReceivedFileToDownloads(name: String, data: Data) throws -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeName = (name as NSString).lastPathComponent
        var target = downloads.appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: target.path) {
            let stem = target.deletingPathExtension().lastPathComponent
            let ext = target.pathExtension
            let stamp = Int(Date().timeIntervalSince1970)
            target = downloads.appendingPathComponent(ext.isEmpty ? "\(stem)-\(stamp)" : "\(stem)-\(stamp).\(ext)")
        }
        try data.write(to: target, options: .atomic)
        MacTelemetryService.shared.record("file_download", detail: "saved")
        DispatchQueue.main.async { [weak self] in
            self?.lastSavedDownloadURL = target
        }
        return target
    }
}

private enum CaptionFont {
    static let key = "PalMacAgain.captionFontSize"
    static let standard: CGFloat = 18
    static let range: ClosedRange<CGFloat> = 12...36

    static func load(from defaults: UserDefaults = .standard) -> CGFloat {
        let value = CGFloat(defaults.double(forKey: key))
        return range.contains(value) ? value.rounded() : standard
    }

    // Scale the panel with the text, keeping the call's timed segments intact.
    static func lineWidth(size: CGFloat, screenWidth: CGFloat) -> CGFloat {
        min(screenWidth - 90, 480 * max(1, size / standard))
    }
}

private struct CallCaptionView: View {
    let caller: String?
    let answer: String?
    let width: CGFloat
    let fontSize: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 5) {
            if let caller = caller { line(caller, symbol: "mic.fill", tint: Color(red: 0.70, green: 0.94, blue: 1)) }
            if let answer = answer { line(answer, symbol: "waveform", tint: .white) }
        }
        .fixedSize()
    }

    private func line(_ text: String, symbol: String, tint: Color) -> some View {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let natural = (text as NSString).size(withAttributes: [.font: font]).width
        return HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: max(11, fontSize * 0.78), weight: .medium))
            Text(verbatim: text)
                .font(.system(size: fontSize, weight: .medium))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: min(width, ceil(natural) + 2))
        }
        .foregroundColor(tint)
        .shadow(color: .black, radius: 2, y: 1)
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.black.opacity(reduceTransparency ? 0.94 : 0.42)))
    }
}

private final class CallCaptionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none
    }

    func show(caller: String?, answer: String?, fontSize: CGFloat, in area: NSRect) {
        let width = CaptionFont.lineWidth(size: fontSize, screenWidth: area.width)
        let view = NSHostingView(rootView: CallCaptionView(caller: caller, answer: answer,
                                                           width: width, fontSize: fontSize))
        let size = view.fittingSize
        contentView = view
        setFrame(NSRect(x: round(area.midX - size.width / 2), y: area.minY + 54,
                        width: ceil(size.width), height: ceil(size.height)), display: true)
        if !isVisible { orderFrontRegardless() }
    }
}

final class FloatingCharmPanel: NSPanel {
    private static let originXKey = "PalMacAgain.panelOriginX"
    private static let originYKey = "PalMacAgain.panelOriginY"
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var didDrag = false

    static func savedOrigin(for size: NSSize) -> NSPoint? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: originXKey) != nil,
              defaults.object(forKey: originYKey) != nil else { return nil }
        let point = NSPoint(
            x: defaults.double(forKey: originXKey),
            y: defaults.double(forKey: originYKey)
        )
        let rect = NSRect(origin: point, size: size)
        guard let fallback = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame else { return nil }
        let visible = MacWindowGeometry.bestVisible(for: rect, screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback)
        return MacWindowGeometry.fit(rect, in: visible, minSize: size, maxSize: size, topOverflow: 18).origin
    }

    private func persistOrigin() {
        let defaults = UserDefaults.standard
        defaults.set(Double(frame.origin.x), forKey: Self.originXKey)
        defaults.set(Double(frame.origin.y), forKey: Self.originYKey)
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        allowsToolTipsWhenApplicationIsInactive = true
    }

    var allowsKeyInput = false
    var topEdgeOverflow: CGFloat = 18
    override var canBecomeKey: Bool { allowsKeyInput }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let targetScreen = screen ?? self.screen ?? NSScreen.main else { return frameRect }
        let visible = targetScreen.visibleFrame
        var r = frameRect
        // Позволяем невидимому полю тени заходить под строку меню, чтобы видимый корпус
        // прижимался вплотную к верхнему краю экрана, как обычные окна macOS.
        let maxY = visible.maxY + topEdgeOverflow
        if r.maxY > maxY {
            r.origin.y = maxY - r.height
        }
        return r
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            dragStartMouse = NSEvent.mouseLocation
            dragStartOrigin = frame.origin
            didDrag = false
            super.sendEvent(event)
        case .leftMouseDragged:
            if let startMouse = dragStartMouse, let startOrigin = dragStartOrigin {
                let current = NSEvent.mouseLocation
                let dx = current.x - startMouse.x
                let dy = current.y - startMouse.y
                if abs(dx) > 3 || abs(dy) > 3 {
                    didDrag = true
                    setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                    return
                }
            }
            super.sendEvent(event)
        case .leftMouseUp:
            let wasDrag = didDrag
            if dragStartMouse != nil && wasDrag {
                persistOrigin()
            }
            dragStartMouse = nil
            dragStartOrigin = nil
            didDrag = false
            if wasDrag { return }
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }
}

final class MedicalScannerPanel: NSPanel {
    var onDragEnded: ((NSRect) -> Void)?
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var didDrag = false

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        allowsToolTipsWhenApplicationIsInactive = true
    }

    override var canBecomeKey: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            dragStartMouse = NSEvent.mouseLocation
            dragStartOrigin = frame.origin
            didDrag = false
            super.sendEvent(event)
        case .leftMouseDragged:
            if let startMouse = dragStartMouse, let startOrigin = dragStartOrigin {
                let current = NSEvent.mouseLocation
                let dx = current.x - startMouse.x
                let dy = current.y - startMouse.y
                if abs(dx) > 3 || abs(dy) > 3 {
                    didDrag = true
                    setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                    return
                }
            }
            super.sendEvent(event)
        case .leftMouseUp:
            let wasDrag = didDrag
            dragStartMouse = nil
            dragStartOrigin = nil
            didDrag = false
            if wasDrag {
                onDragEnded?(frame)
                return
            }
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }
}

final class PalMacAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let settingsOriginXKey = "PalMacAgain.settingsOriginX"
    private static let settingsOriginYKey = "PalMacAgain.settingsOriginY"
    private static let chatLayoutBySkinKey = "PalMacAgain.chatLayoutBySkin"

    private struct SkinChatLayout: Codable {
        var relX: Double   // смещение X относительно левого края окна аватара
        var relY: Double   // смещение Y относительно нижнего края окна аватара
        var width: Double
        var height: Double
        var isOpen: Bool
    }

    // AppKit state is constructed on the main thread only after the worker has
    // read the Keychain. During the authorization dialog only the startup UI exists.
    private var state: PalMacState!
    private let startupQueue = DispatchQueue(label: "PalMacAgain.keychainStartup", qos: .userInitiated)
    private var startupInProgress = false
    private var startupWindow: NSWindow?
    private var panel: FloatingCharmPanel?
    private var captionPanel: CallCaptionPanel?
    private var captionSubscription: AnyCancellable?

    private struct CaptionLines: Equatable {
        let fontSize: CGFloat
        let caller: String?
        let answer: String?
    }

    private func observeCaptions() {
        let call = state.voiceCall
        call.captionWidth = 460
        captionSubscription = Publishers.CombineLatest4(call.$phase, call.$callerSubtitle,
                                                        call.$modernSubtitle, call.$isUserSpeaking)
            .combineLatest(state.$callCaptionsEnabled, state.$captionFontSize)
            .receive(on: DispatchQueue.main)
            .map { [weak self] _ -> CaptionLines? in
                guard let self = self, self.state.callCaptionsEnabled else { return nil }
                let lines = self.state.voiceCall.macCaptionLines(now: Date())
                guard lines.caller != nil || lines.answer != nil else { return nil }
                return CaptionLines(fontSize: self.state.captionFontSize, caller: lines.caller, answer: lines.answer)
            }
            .removeDuplicates()
            .sink { [weak self] lines in
                guard let self = self else { return }
                guard let lines = lines, let screen = self.panel?.screen ?? NSScreen.main else {
                    self.captionPanel?.orderOut(nil)
                    self.captionPanel = nil
                    return
                }
                let window = self.captionPanel ?? CallCaptionPanel()
                self.captionPanel = window
                window.show(caller: lines.caller, answer: lines.answer,
                            fontSize: lines.fontSize, in: screen.visibleFrame)
            }
    }

    private var scannerPanel: MedicalScannerPanel?
    private var edgePanel: EdgeDockPanel?
    private var chatPanel: FloatingChatPanel?
    private var settingsWindow: NSWindow?
    private var pairingWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var permissionRefreshTimer: Timer?
    private var appearanceObservation: NSKeyValueObservation?
    private var isAnimatingTransition = false

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard state != nil else {
            startupWindow?.makeKeyAndOrderFront(nil)
            return true
        }
        if state.isMinimizedToEdge {
            expandFromEdge()
        } else {
            panel?.orderFrontRegardless()
        }
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupEditMenuForShortcuts()
        beginCredentialStartup()
    }

    @objc private func beginCredentialStartup() {
        guard state == nil, !startupInProgress else { return }
        startupInProgress = true
        if startupWindow != nil { showCredentialStartupWindow(error: nil) }
        // Don't flash a progress panel for ordinary launches.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.startupInProgress, self.state == nil else { return }
            self.showCredentialStartupWindow(error: nil)
        }
        startupQueue.async { [weak self] in
            let result = Result { try PalMacState.prepareStartup() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.startupInProgress = false
                switch result {
                case .success(let startup):
                    self.startupWindow?.orderOut(nil)
                    self.startupWindow = nil
                    self.state = PalMacState(startup: startup)
                    self.finishLaunching()
                case .failure(let error):
                    self.showCredentialStartupWindow(error: error)
                }
            }
        }
    }

    private func showCredentialStartupWindow(error: Error?) {
        let russian = (UserDefaults.standard.string(forKey: "PalMacAgain.appLanguage")
                       ?? Locale.preferredLanguages.first ?? "").hasPrefix("ru")
        let title: String
        let detail: String
        if let error {
            title = russian ? "Не удалось открыть сохранённые данные" : "Could not open saved credentials"
            if error is MacCredentialStartup.StartupError {
                detail = russian
                    ? "Сохранённое подключение найдено, но его идентификатор устройства недоступен. Ничего не сброшено. Восстановите прежние данные и повторите попытку."
                    : "A saved pairing exists, but its device identity could not be restored. Nothing was reset. Restore the existing identity and try again."
            } else if case CredentialStoreError.encoding = error {
                detail = russian
                    ? "Не удалось прочитать сохранённые данные. Они не удалены. Повторите попытку после восстановления данных."
                    : "Saved data could not be decoded. It was not deleted. Try again after restoring the data."
            } else {
                detail = russian
                    ? "Разблокируйте Связку ключей, разрешите Pal Again доступ в системном окне macOS и повторите попытку. Существующее подключение сохранено."
                    : "Unlock your Keychain, authorize Pal Again in the macOS security dialog, then try again. Your existing pairing is preserved."
            }
        } else {
            title = russian ? "Открытие Связки ключей…" : "Opening Keychain…"
            detail = russian
                ? "Если macOS запрашивает доступ Pal Again к сохранённым данным, подтвердите его в системном окне. Приложение ожидает вашего решения."
                : "If macOS asks whether Pal Again may access its saved data, approve it in the system dialog. The app is waiting for your decision."
        }
        let win = startupWindow ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 220),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        win.isReleasedWhenClosed = false
        win.title = "Pal Again"
        let text = NSTextField(wrappingLabelWithString: detail)
        text.preferredMaxLayoutWidth = 392
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: 15)
        let retry = NSButton(title: russian ? "Повторить" : "Retry", target: self, action: #selector(beginCredentialStartup))
        retry.isEnabled = error != nil && !startupInProgress
        let quit = NSButton(title: russian ? "Выйти" : "Quit", target: self, action: #selector(quitApp))
        let buttons = NSStackView(views: [retry, quit])
        let stack = NSStackView(views: [titleLabel, text, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        win.contentView = stack
        if startupWindow == nil { win.center() }
        startupWindow = win
        win.orderFrontRegardless()
        if error != nil { NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil) }
    }

    private func finishLaunching() {
        // Shorten native AppKit tooltip delay for this app (default macOS delay is ~1000-1500ms).
        UserDefaults.standard.set(180, forKey: "NSInitialToolTipDelay")
        MacTelemetryService.shared.record("app_launch", detail: MacNativeCapabilities.isSandboxed ? "sandbox" : "direct")
        MacTelemetryService.shared.record("skin_change", detail: state.selectedSkin.rawValue)
        setupEditMenuForShortcuts()
        setupFloatingPanel()
        observeCaptions()
        setupEdgePanel()
        updateStatusItem(visible: state.showMenuBarIcon)
        state.refreshPermissionStatuses()
        state.applyAppearanceOverride()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.state.refreshAvatarAppearance() }
        }
        state.onAlwaysOnTopChanged = { [weak self] onTop in
            let level: NSWindow.Level = onTop ? .floating : .normal
            self?.panel?.level = level
            self?.scannerPanel?.level = level
            self?.edgePanel?.level = level
        }
        state.onShowMenuBarChanged = { [weak self] visible in
            self?.updateStatusItem(visible: visible)
        }
        state.onWakeWordExpand = { [weak self] in
            guard let self else { return }
            if self.state.isMinimizedToEdge {
                self.expandFromEdge()
            }
        }
        state.onLanguageChanged = { [weak self] in
            guard let self else { return }
            self.setupEditMenuForShortcuts()
            if self.state.showMenuBarIcon {
                self.updateStatusItem(visible: false)
                self.updateStatusItem(visible: true)
            }
        }
        state.onToggleChatWindow = { [weak self] in
            self?.toggleChatWindow()
        }
        state.onChatAlwaysOnTopChanged = { [weak self] onTop in
            self?.chatPanel?.level = onTop ? .floating : .normal
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleToggleOrbNotification), name: Notification.Name("com.exrector.pal.toggleOrb"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleToggleCallNotification), name: Notification.Name("com.exrector.pal.toggleCall"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleToggleMuteNotification), name: Notification.Name("com.exrector.pal.toggleMute"), object: nil)
        state.onOpenPairingWindow = { [weak self] autoStart in
            self?.openPairingWindow(autoStart: autoStart)
        }
        state.onClosePairingWindow = { [weak self] in
            self?.pairingWindow?.orderOut(nil)
        }
        state.onSkinLayoutChanged = { [weak self] in
            self?.resizePanelForCurrentSkin()
            self?.applySavedChatLayout(for: self?.state.selectedSkin ?? .circuitGlass)
        }
        state.onAllowsKeyInputChanged = { [weak self] allows in
            self?.panel?.allowsKeyInput = allows
            if allows {
                NSApp.activate(ignoringOtherApps: true)
                self?.panel?.makeKey()
            }
        }
        state.onScannerDetachedChanged = { [weak self] detached in
            self?.updateDetachedScannerWindow(detached: detached)
        }
        state.onMainBodyHiddenChanged = { [weak self] hidden in
            self?.updateMainPanelVisibility(hidden: hidden)
        }
        // Восстанавливаем сохранённое состояние/размер/позицию чата для активного скина при старте
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.applySavedChatLayout(for: self.state.selectedSkin)
            if !self.state.isPaired {
                self.openPairingWindow(autoStart: self.state.hasStoredToken)
            }
        }
    }

    private func setupEditMenuForShortcuts() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: PalL10n.text("mac.menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func updateStatusItem(visible: Bool) {
        if !visible {
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "circle.inset.filled", accessibilityDescription: "Pal Mac Again")
        }
        let menu = NSMenu()
        menu.addItem(withTitle: PalL10n.text("mac.menu.toggle_orb"), action: #selector(togglePanel), keyEquivalent: "p")
        let topItem = NSMenuItem(title: PalL10n.text("mac.menu.always_on_top"), action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        topItem.state = state.isAlwaysOnTop ? .on : .off
        menu.addItem(topItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: PalL10n.text("mac.pairing.window_title") + "…", action: #selector(openPairingWindowAction), keyEquivalent: "")
        menu.addItem(withTitle: PalL10n.text("mac.action.settings_ellipsis"), action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: PalL10n.text("mac.menu.quit"), action: #selector(quitApp), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private var currentPanelSize: NSSize {
        let base = state.selectedSkin.baseCanvasSize
        return NSSize(
            width: round(base.width * state.skinScale),
            height: round(base.height * state.skinScale)
        )
    }

    private func resizePanelForCurrentSkin() {
        guard let panel else { return }
        let newSize = currentPanelSize
        panel.topEdgeOverflow = state.selectedSkin.topEdgeOverflow * state.skinScale
        let oldFrame = panel.frame
        let centerX = oldFrame.midX
        let centerY = oldFrame.midY
        var newOrigin = NSPoint(x: round(centerX - newSize.width * 0.5), y: round(centerY - newSize.height * 0.5))
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            newOrigin.x = min(max(newOrigin.x, visible.minX), max(visible.minX, visible.maxX - newSize.width))
            newOrigin.y = min(max(newOrigin.y, visible.minY), max(visible.minY, visible.maxY - newSize.height))
        }
        panel.setFrame(NSRect(origin: newOrigin, size: newSize), display: true)
    }

    private func updateMainPanelVisibility(hidden: Bool) {
        guard let panel else { return }
        if hidden && state.selectedSkin == .medicalTricorder && state.tricorderScannerDetached {
            panel.orderOut(nil)
        } else if !state.isMinimizedToEdge {
            panel.orderFrontRegardless()
        }
    }

    private func updateDetachedScannerWindow(detached: Bool) {
        if !detached {
            guard let sp = scannerPanel else { return }
            if let panel, !state.tricorderMainBodyHidden {
                // Smooth magnetic snap-back animation toward the Tricorder's scanner bay
                let targetPoint = NSPoint(
                    x: panel.frame.maxX - sp.frame.width - 14,
                    y: panel.frame.midY - sp.frame.height * 0.5
                )
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.28
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    sp.animator().setFrameOrigin(targetPoint)
                    sp.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    sp.orderOut(nil)
                    sp.alphaValue = 1.0
                    self?.scannerPanel = nil
                })
            } else {
                sp.orderOut(nil)
                scannerPanel = nil
            }
            return
        }

        let scannerSize = NSSize(width: 108, height: 168)
        let panelFrame = panel?.frame ?? NSRect(x: 400, y: 300, width: 266, height: 448)
        let startOrigin = NSPoint(
            x: panelFrame.maxX - scannerSize.width - 14,
            y: panelFrame.midY - scannerSize.height * 0.5
        )
        let popOrigin = NSPoint(
            x: min((NSScreen.main?.visibleFrame.maxX ?? 1400) - scannerSize.width - 12, panelFrame.maxX + 14),
            y: panelFrame.midY - scannerSize.height * 0.5
        )

        if scannerPanel == nil {
            let sp = MedicalScannerPanel(contentRect: NSRect(origin: startOrigin, size: scannerSize))
            sp.level = state.isAlwaysOnTop ? .floating : .normal
            sp.contentView = NSHostingView(
                rootView: MedicalScannerFloatingView(
                    state: state,
                    onDockBack: { [weak self] in
                        if self?.state.tricorderSoundsEnabled == true {
                            RetroAudioSynth.shared.playTricorderWarble()
                        }
                        self?.state.tricorderScannerDetached = false
                    },
                    onToggleMainBody: { [weak self] in
                        self?.state.tricorderMainBodyHidden.toggle()
                    }
                )
            )
            sp.onDragEnded = { [weak self] frame in
                guard let self, let mainPanel = self.panel, !self.state.tricorderMainBodyHidden else { return }
                let bayCenter = NSPoint(x: mainPanel.frame.maxX - 36, y: mainPanel.frame.midY)
                let scannerCenter = NSPoint(x: frame.midX, y: frame.midY)
                if hypot(bayCenter.x - scannerCenter.x, bayCenter.y - scannerCenter.y) < 76 {
                    if self.state.tricorderSoundsEnabled {
                        RetroAudioSynth.shared.playTricorderWarble()
                    }
                    self.state.tricorderScannerDetached = false
                }
            }
            sp.alphaValue = 0
            sp.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                sp.animator().setFrameOrigin(popOrigin)
                sp.animator().alphaValue = 1.0
            }
            scannerPanel = sp
        } else {
            scannerPanel?.orderFrontRegardless()
        }
    }

    private func setupFloatingPanel() {
        let size = currentPanelSize
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let defaultOrigin = NSPoint(x: visible.maxX - size.width - 28, y: visible.minY + 28)
        let origin = FloatingCharmPanel.savedOrigin(for: size) ?? defaultOrigin
        let panel = FloatingCharmPanel(contentRect: NSRect(origin: origin, size: size))
        panel.topEdgeOverflow = state.selectedSkin.topEdgeOverflow * state.skinScale
        panel.level = state.isAlwaysOnTop ? .floating : .normal
        panel.contentView = NSHostingView(
            rootView: CharmSkinHostView(
                state: state,
                onOpenSettings: { [weak self] in self?.openSettings() },
                onToggleMenuBar: { [weak self] in self?.state.showMenuBarIcon.toggle() },
                onHide: { [weak self] in self?.minimizeToEdge() },
                onQuit: { NSApp.terminate(nil) }
            )
        )
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func setupEdgePanel() {
        let edge = EdgeDockPanel(
            edge: state.edgeDockEdge,
            fraction: state.edgeDockOffsetFraction,
            rootView: AnyView(EdgeDockHandleView(state: state))
        )
        edge.level = state.isAlwaysOnTop ? .floating : .normal
        edge.onClick = { [weak self] in
            self?.expandFromEdge()
        }
        edge.onPositionChanged = { [weak self] newEdge, newFraction in
            self?.state.edgeDockEdge = newEdge
            self?.state.edgeDockOffsetFraction = newFraction
        }
        self.edgePanel = edge
    }

    /// Анимация втягивания в краевую лапу («эффект джинна»).
    private func minimizeToEdge() {
        guard let panel, let edgePanel, !isAnimatingTransition, !state.isMinimizedToEdge else { return }
        isAnimatingTransition = true
        state.isMinimizedToEdge = true

        let targetOrigin = EdgeDockPanel.origin(
            for: state.edgeDockEdge,
            fraction: state.edgeDockOffsetFraction,
            on: panel.screen ?? NSScreen.main
        )
        edgePanel.setFrameOrigin(targetOrigin)
        let targetFrame = NSRect(origin: targetOrigin, size: EdgeDockPanel.size)
        let savedFrame = panel.frame

        edgePanel.alphaValue = 0
        edgePanel.orderFrontRegardless()

        withAnimation(.easeIn(duration: 0.48)) {
            state.genieProgress = 1.0
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.50
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.48, 0.0, 0.2, 1.0)
            panel.animator().setFrame(targetFrame, display: true)
            panel.animator().alphaValue = 0.0
            edgePanel.animator().alphaValue = 1.0
        }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            panel.setFrame(savedFrame, display: false)
            panel.alphaValue = 1.0
            self?.state.genieProgress = 0.0
            self?.isAnimatingTransition = false
        })
    }

    /// Плавное разворачивание часов из лапы обратно на рабочее место («эффект джинна»).
    private func expandFromEdge() {
        guard let panel, let edgePanel, !isAnimatingTransition, state.isMinimizedToEdge else { return }
        isAnimatingTransition = true
        state.isMinimizedToEdge = false

        let charmSize = currentPanelSize
        let visible = (edgePanel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let defaultOrigin = NSPoint(x: visible.maxX - charmSize.width - 28, y: visible.minY + 28)
        let targetOrigin = FloatingCharmPanel.savedOrigin(for: charmSize) ?? defaultOrigin
        let targetFrame = NSRect(origin: targetOrigin, size: charmSize)

        let startFrame = edgePanel.frame
        state.genieProgress = 1.0
        panel.setFrame(startFrame, display: false)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()

        withAnimation(.spring(response: 0.54, dampingFraction: 0.72)) {
            state.genieProgress = 0.0
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.52
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            panel.animator().setFrame(targetFrame, display: true)
            panel.animator().alphaValue = 1.0
            edgePanel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            edgePanel.orderOut(nil)
            edgePanel.alphaValue = 1.0
            self?.isAnimatingTransition = false
        })
    }

    @objc private func togglePanel() {
        if state.isMinimizedToEdge {
            expandFromEdge()
        } else {
            minimizeToEdge()
        }
    }

    @objc private func handleToggleOrbNotification() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if NSApp.isHidden { NSApp.unhide(nil) }
            self.togglePanel()
        }
    }

    @objc private func handleToggleCallNotification() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if NSApp.isHidden { NSApp.unhide(nil) }
            if self.state.isMinimizedToEdge {
                self.expandFromEdge()
            }
            self.state.toggleCall()
        }
    }

    @objc private func handleToggleMuteNotification() {
        DispatchQueue.main.async { [weak self] in
            self?.state.toggleMute()
        }
    }

    @objc private func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        state.isAlwaysOnTop.toggle()
        sender.state = state.isAlwaysOnTop ? .on : .off
    }

    private static func savedSettingsOrigin(for size: NSSize) -> NSPoint? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: settingsOriginXKey) != nil,
              defaults.object(forKey: settingsOriginYKey) != nil else { return nil }
        let point = NSPoint(
            x: defaults.double(forKey: settingsOriginXKey),
            y: defaults.double(forKey: settingsOriginYKey)
        )
        let rect = NSRect(origin: point, size: size)
        guard let fallback = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame else { return nil }
        let visible = MacWindowGeometry.bestVisible(for: rect, screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback)
        return MacWindowGeometry.fit(rect, in: visible, minSize: size, maxSize: size).origin
    }

    private func persistSettingsOrigin(_ window: NSWindow) {
        let defaults = UserDefaults.standard
        defaults.set(Double(window.frame.origin.x), forKey: Self.settingsOriginXKey)
        defaults.set(Double(window.frame.origin.y), forKey: Self.settingsOriginYKey)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === settingsWindow {
            state.refreshPermissionStatuses()
        }
    }

    func windowDidMove(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === settingsWindow {
            persistSettingsOrigin(win)
        }
        if let win = notification.object as? NSWindow, win === chatPanel {
            persistChatLayout(for: state.selectedSkin, frame: win.frame, isOpen: win.isVisible)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === settingsWindow {
            persistSettingsOrigin(win)
            stopSettingsPermissionPolling()
        }
        if let win = notification.object as? NSWindow, win === chatPanel {
            state.isChatOpen = false
            persistChatLayout(for: state.selectedSkin, frame: win.frame, isOpen: false)
        }
    }

    private func startSettingsPermissionPolling() {
        stopSettingsPermissionPolling()
        permissionRefreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self, self.settingsWindow?.isVisible == true else {
                self?.stopSettingsPermissionPolling()
                return
            }
            self.state.refreshPermissionStatuses()
        }
    }

    private func stopSettingsPermissionPolling() {
        permissionRefreshTimer?.invalidate()
        permissionRefreshTimer = nil
    }

    private func loadChatLayouts() -> [String: SkinChatLayout] {
        guard let data = UserDefaults.standard.data(forKey: Self.chatLayoutBySkinKey),
              let dict = try? JSONDecoder().decode([String: SkinChatLayout].self, from: data) else {
            return [:]
        }
        return dict
    }

    private func loadChatLayout(for skin: PalMacSkin) -> SkinChatLayout? {
        loadChatLayouts()[skin.rawValue]
    }

    private func persistChatLayout(for skin: PalMacSkin, frame: NSRect?, isOpen: Bool) {
        var all = loadChatLayouts()
        let rect = frame ?? chatPanel?.frame ?? defaultChatFrame()
        let orb = panel?.frame ?? NSRect(x: 200, y: 200, width: 268, height: 268)
        all[skin.rawValue] = SkinChatLayout(
            relX: Double(rect.origin.x - orb.origin.x),
            relY: Double(rect.origin.y - orb.origin.y),
            width: Double(rect.size.width),
            height: Double(rect.size.height),
            isOpen: isOpen
        )
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: Self.chatLayoutBySkinKey)
        }
    }

    private func defaultChatFrame() -> NSRect {
        let defaultSize = NSSize(width: 340, height: 460)
        if let orbFrame = panel?.frame, let screen = panel?.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            let rightX = orbFrame.maxX + 12
            let leftX = orbFrame.minX - defaultSize.width - 12
            let chosenX = (rightX + defaultSize.width <= visible.maxX) ? rightX : max(visible.minX + 12, leftX)
            let chosenY = min(max(visible.minY + 12, orbFrame.midY - defaultSize.height * 0.5), visible.maxY - defaultSize.height - 12)
            return MacWindowGeometry.chat(NSRect(origin: NSPoint(x: chosenX, y: chosenY), size: defaultSize), in: visible)
        }
        return NSRect(origin: NSPoint(x: 240, y: 240), size: defaultSize)
    }

    /// Восстанавливает прямоугольник чата относительно текущего положения аватара с умным отражением,
    /// чтобы чат НИКОГДА не уходил за пределы видимой области монитора (например, если аватар сдвинули к краю экрана).
    private func resolvedChatFrame(from saved: SkinChatLayout) -> NSRect {
        let orb = panel?.frame ?? NSRect(x: 200, y: 200, width: 268, height: 268)
        let screen = panel?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let fitted = MacWindowGeometry.chat(NSRect(x: 0, y: 0, width: CGFloat(saved.width), height: CGFloat(saved.height)), in: visible)
        let width = fitted.width
        let height = fitted.height
        let gap: CGFloat = 10

        var x = orb.origin.x + CGFloat(saved.relX)
        var y = orb.origin.y + CGFloat(saved.relY)

        // Если чат планировался снизу от аватара, но не влезает снизу экрана — отражаем наверх
        if y < visible.minY && (orb.maxY + gap + height) <= visible.maxY {
            y = orb.maxY + gap
        } else if (y + height) > visible.maxY && (orb.minY - gap - height) >= visible.minY {
            // Если планировался сверху, но не влезает сверху — отражаем вниз
            y = orb.minY - gap - height
        }

        // Если чат планировался справа, но не влезает справа — отражаем влево
        if (x + width) > visible.maxX && (orb.minX - gap - width) >= visible.minX {
            x = orb.minX - gap - width
        } else if x < visible.minX && (orb.maxX + gap + width) <= visible.maxX {
            // Если планировался слева, но не влезает слева — отражаем вправо
            x = orb.maxX + gap
        }

        // Финальная страховка: гарантированно в пределах видимой области экрана
        return MacWindowGeometry.chat(NSRect(x: x, y: y, width: width, height: height), in: visible)
    }

    private func clampedChatFrame(_ raw: NSRect) -> NSRect {
        let fallback = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = MacWindowGeometry.bestVisible(for: raw, screens: NSScreen.screens.map(\.visibleFrame), fallback: fallback)
        return MacWindowGeometry.chat(raw, in: visible)
    }

    private func ensureChatPanel(initialFrame: NSRect) -> FloatingChatPanel {
        if let existing = chatPanel { return existing }
        let chatWin = FloatingChatPanel(contentRect: clampedChatFrame(initialFrame))
        chatWin.level = state.chatAlwaysOnTop ? .floating : .normal
        chatWin.delegate = self
        chatWin.isReleasedWhenClosed = false
        chatWin.onFrameCommitted = { [weak self] newFrame in
            guard let self else { return }
            let fitted = self.clampedChatFrame(newFrame)
            if fitted != newFrame { self.chatPanel?.setFrame(fitted, display: true) }
            self.persistChatLayout(for: self.state.selectedSkin, frame: fitted, isOpen: self.state.isChatOpen)
        }
        chatWin.contentView = NSHostingView(rootView: MacChatPanelView(state: state, onClose: { [weak self] in
            guard let self else { return }
            self.chatPanel?.orderOut(nil)
            self.state.isChatOpen = false
            self.persistChatLayout(for: self.state.selectedSkin, frame: self.chatPanel?.frame, isOpen: false)
        }))
        chatPanel = chatWin
        return chatWin
    }

    private func applySavedChatLayout(for skin: PalMacSkin) {
        guard let saved = loadChatLayout(for: skin) else { return }
        let savedRect = resolvedChatFrame(from: saved)
        if saved.isOpen {
            let win = ensureChatPanel(initialFrame: savedRect)
            win.setFrame(savedRect, display: true)
            state.isChatOpen = true
            win.orderFrontRegardless()
        } else if let existing = chatPanel {
            existing.setFrame(savedRect, display: false)
            if existing.isVisible {
                existing.orderOut(nil)
            }
            state.isChatOpen = false
        }
    }

    @objc private func toggleChatWindow() {
        let skin = state.selectedSkin
        if let existing = chatPanel, existing.isVisible {
            existing.orderOut(nil)
            state.isChatOpen = false
            persistChatLayout(for: skin, frame: existing.frame, isOpen: false)
            return
        }
        let targetRect: NSRect
        if let saved = loadChatLayout(for: skin) {
            targetRect = resolvedChatFrame(from: saved)
        } else {
            targetRect = defaultChatFrame()
        }
        let chatWin = ensureChatPanel(initialFrame: targetRect)
        chatWin.setFrame(targetRect, display: true)
        state.isChatOpen = true
        persistChatLayout(for: skin, frame: chatWin.frame, isOpen: true)
        NSApp.activate(ignoringOtherApps: true)
        chatWin.makeKeyAndOrderFront(nil)
    }

    private func fittedWindowRect(preferred: NSSize, minSize: NSSize, savedOrigin: NSPoint? = nil) -> NSRect {
        let visible = (panel?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let width = min(preferred.width, max(minSize.width, floor(visible.width - 28)))
        let height = min(preferred.height, max(minSize.height, floor(visible.height - 36)))
        let size = NSSize(width: width, height: height)
        let origin: NSPoint
        if let saved = savedOrigin {
            let maxX = max(visible.minX, visible.maxX - size.width)
            let maxY = max(visible.minY, visible.maxY - size.height)
            origin = NSPoint(
                x: min(max(saved.x, visible.minX), maxX),
                y: min(max(saved.y, visible.minY), maxY)
            )
        } else {
            origin = NSPoint(
                x: round(visible.minX + (visible.width - size.width) * 0.5),
                y: round(visible.minY + (visible.height - size.height) * 0.5)
            )
        }
        return NSRect(origin: origin, size: size)
    }

    private func clampWindowToVisibleScreen(_ window: NSWindow, minSize: NSSize) {
        let visible = (window.screen ?? panel?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        var frame = window.frame
        let maxW = max(minSize.width, floor(visible.width - 24))
        let maxH = max(minSize.height, floor(visible.height - 32))
        if frame.width > maxW { frame.size.width = maxW }
        if frame.height > maxH { frame.size.height = maxH }
        let maxX = max(visible.minX, visible.maxX - frame.width)
        let maxY = max(visible.minY, visible.maxY - frame.height)
        frame.origin.x = min(max(frame.origin.x, visible.minX), maxX)
        frame.origin.y = min(max(frame.origin.y, visible.minY), maxY)
        if frame != window.frame {
            window.setFrame(frame, display: true)
        }
    }

    @objc private func openPairingWindowAction() {
        openPairingWindow(autoStart: false)
    }

    private func openPairingWindow(autoStart: Bool) {
        state.refreshWiFiSSID()
        state.refreshPermissionStatuses()
        let minSize = NSSize(width: 320, height: 340)
        if pairingWindow == nil {
            let rect = fittedWindowRect(preferred: NSSize(width: 440, height: 550), minSize: minSize)
            let win = NSWindow(
                contentRect: rect,
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = PalL10n.text("mac.pairing.window_title")
            win.minSize = minSize
            win.delegate = self
            win.setFrame(rect, display: false)
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(
                rootView: MacPairingView(
                    state: state,
                    onClose: { [weak win] in
                        win?.orderOut(nil)
                    }
                )
            )
            pairingWindow = win
        } else if let win = pairingWindow {
            clampWindowToVisibleScreen(win, minSize: minSize)
        }
        NSApp.activate(ignoringOtherApps: true)
        pairingWindow?.makeKeyAndOrderFront(nil)
        if autoStart && state.hasStoredToken && !state.isPaired && !state.isPairingBusy {
            state.startBluetoothPairing()
        }
    }

    @objc private func openSettings() {
        if let existing = settingsWindow, existing.isVisible {
            persistSettingsOrigin(existing)
            stopSettingsPermissionPolling()
            existing.orderOut(nil)
            return
        }
        state.refreshWiFiSSID()
        state.refreshPermissionStatuses()
        let minSize = NSSize(width: 340, height: 320)
        if settingsWindow == nil {
            let preferred = NSSize(width: 500, height: 640)
            let saved = Self.savedSettingsOrigin(for: preferred)
            let rect = fittedWindowRect(preferred: preferred, minSize: minSize, savedOrigin: saved)
            let win = NSWindow(
                contentRect: rect,
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Pal Mac Again"
            win.minSize = minSize
            win.delegate = self
            win.setFrame(rect, display: false)
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: MacSettingsView(state: state))
            settingsWindow = win
        } else if let win = settingsWindow {
            clampWindowToVisibleScreen(win, minSize: minSize)
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        startSettingsPermissionPolling()
    }

    func applicationWillTerminate(_ notification: Notification) {
        MacLocalIPCServer.shared.stop()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

private struct CaptionFontControl: View {
    @Binding var size: CGFloat
    let sliderWidth: CGFloat
    let previewWidth: CGFloat

    var body: some View {
        let title = PalL10n.text("mac.captions.size")
        let reset = PalL10n.text("mac.captions.reset")
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline)
                Spacer()
                Slider(value: $size, in: CaptionFont.range, step: 1)
                    .frame(width: sliderWidth)
                    .accessibilityLabel(Text(title))
                    .accessibilityValue(Text("\(Int(size)) pt"))
                Text("\(Int(size)) pt")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38, alignment: .trailing)
                Button { size = CaptionFont.standard } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(size == CaptionFont.standard)
                .help(reset)
                .accessibilityLabel(Text(reset))
            }
            CallCaptionView(caller: nil, answer: PalL10n.text("mac.captions.preview"),
                            width: previewWidth, fontSize: size)
        }
    }
}

private struct MacSettingsView: View {
    @ObservedObject var state: PalMacState

    var body: some View {
        GeometryReader { proxy in
            let menuWidth = min(210, max(135, floor(proxy.size.width * 0.44)))
            let sliderWidth = min(150, max(90, menuWidth - 52))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                // Фирменная шапка Cognitive Labs по центру наверху (как в iOS Pal Again)
                HStack(spacing: 6) {
                    Text(verbatim: "COGNITIVE").kerning(0.5)
                    Image("cognitiveMark")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30, height: 30)
                    Text(verbatim: "LABS").kerning(0.5)
                }
                .font(.custom("HelveticaNeue-Medium", size: 15))
                .foregroundColor(.primary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 2)
                .padding(.bottom, 4)
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "Cognitive Labs"))

                // Информация о гаджете и статус сети
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pal Mac Again")
                            .font(.headline)
                        Text(PalL10n.format("mac.settings.gadget_name", state.identity.displayName))
                            .font(.subheadline.weight(.medium))
                        Text("Node ID: \(state.identity.nodeID) · BLE: \(state.identity.bluetoothName)")
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    HStack(spacing: 5) {
                        Circle()
                            .fill(state.isOnline ? Color.green : Color.yellow)
                            .frame(width: 8, height: 8)
                        Text(state.isOnline ? PalL10n.text("mac.status.online") : (state.isPaired ? PalL10n.text("mac.status.offline") : PalL10n.text("mac.status.unpaired")))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(state.isOnline ? .green : .orange)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background((state.isOnline ? Color.green : Color.orange).opacity(0.14))
                    .clipShape(Capsule())
                }

                Divider()

                // Компактный чат и синхронизация (как в iOS)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(PalL10n.text("mac.chat.settings"))
                            .font(.subheadline.bold())
                        Spacer()
                        Button(state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat")) {
                            state.toggleChatWindow()
                        }
                        .controlSize(.small)
                    }

                    HStack {
                        Text(PalL10n.text("mac.chat.session"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        UniformMacActionMenu(
                            title: state.activeChatTitle,
                            items: [
                                .init(
                                    title: PalL10n.text("mac.chat.mode.gadget"),
                                    systemImage: "bubble.left",
                                    isChecked: state.chatSessionMode == .gadget,
                                    action: { state.setChatSessionMode(.gadget) }
                                ),
                                .init(
                                    title: PalL10n.text("mac.chat.mode.main"),
                                    systemImage: "globe",
                                    isChecked: state.chatSessionMode == .main,
                                    action: { state.setChatSessionMode(.main) }
                                ),
                                .init(
                                    title: PalL10n.text("mac.chat.sync_now"),
                                    systemImage: "arrow.clockwise",
                                    isEnabled: state.isOnline && !state.isSyncingChat,
                                    isSeparatorBefore: true,
                                    action: { state.syncChatHistory() }
                                ),
                                .init(
                                    title: PalL10n.text("mac.chat.new_chat"),
                                    systemImage: "square.and.pencil",
                                    isEnabled: state.isOnline,
                                    action: { state.startFreshGadgetChat() }
                                ),
                                .init(
                                    title: PalL10n.text("mac.chat.clear"),
                                    systemImage: "trash",
                                    action: { state.clearLocalChatHistory() }
                                )
                            ]
                        )
                        .frame(width: menuWidth, height: 24)
                    }

                    HStack {
                        Text(PalL10n.text("mac.chat.font_size"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Picker("", selection: $state.chatFontSize) {
                            ForEach(MacChatFontSize.allCases) { size in
                                Text(PalL10n.text(size.labelKey)).tag(size)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: menuWidth)
                    }

                    rightToggle(PalL10n.text("mac.chat.always_on_top"), isOn: $state.chatAlwaysOnTop)
                }

                Divider()

                // Внешний вид, язык и маркер экрана
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(PalL10n.text("settings.appearance.title"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        UniformMacPopUpButton(
                            items: MuseAppearanceMode.allCases.map { .init(title: $0.title) },
                            selectedIndex: MuseAppearanceMode.allCases.firstIndex(of: state.appearanceMode) ?? 0,
                            onSelect: { idx in
                                state.appearanceMode = MuseAppearanceMode.allCases[idx]
                            }
                        )
                        .frame(width: menuWidth, height: 24)
                    }

                    HStack {
                        Text(PalL10n.text("mac.settings.language"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        UniformMacPopUpButton(
                            items: PalMacLanguage.allCases.map { .init(title: $0.title) },
                            selectedIndex: PalMacLanguage.allCases.firstIndex(of: state.appLanguage) ?? 0,
                            onSelect: { idx in
                                state.appLanguage = PalMacLanguage.allCases[idx]
                            }
                        )
                        .frame(width: menuWidth, height: 24)
                    }

                    HStack {
                        Text(PalL10n.text("mac.settings.skin"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        UniformMacPopUpButton(
                            items: PalMacSkin.allCases.map { .init(title: $0.title, systemImage: $0.icon) },
                            selectedIndex: PalMacSkin.allCases.firstIndex(of: state.selectedSkin) ?? 0,
                            onSelect: { idx in
                                state.selectedSkin = PalMacSkin.allCases[idx]
                            }
                        )
                        .frame(width: menuWidth, height: 24)
                    }

                    HStack {
                        Text(PalL10n.text("mac.menu.scale"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Slider(value: $state.skinScale, in: 0.75...1.30, step: 0.05)
                            .frame(width: sliderWidth)
                        Text("\(Int(round(state.skinScale * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }

                    if state.selectedSkin == .companionBall {
                        HStack {
                            Text(PalL10n.text("mac.ball.variant"))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            UniformMacPopUpButton(
                                items: CompanionBallVariant.allCases.map { .init(title: $0.title) },
                                selectedIndex: CompanionBallVariant.allCases.firstIndex(of: state.companionBallVariant) ?? 0,
                                onSelect: { idx in
                                    state.companionBallVariant = CompanionBallVariant.allCases[idx]
                                }
                            )
                            .frame(width: menuWidth, height: 24)
                        }
                        rightToggle(PalL10n.text("mac.ball.auto_close"), isOn: $state.companionBallAutoClose)
                    } else if state.selectedSkin == .wastelandTerminal {
                        HStack {
                            Text(PalL10n.text("mac.crt.palette"))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            UniformMacPopUpButton(
                                items: WastelandCRTPalette.allCases.map { .init(title: $0.title) },
                                selectedIndex: WastelandCRTPalette.allCases.firstIndex(of: state.wastelandPalette) ?? 0,
                                onSelect: { idx in
                                    state.wastelandPalette = WastelandCRTPalette.allCases[idx]
                                }
                            )
                            .frame(width: menuWidth, height: 24)
                        }
                        rightToggle(PalL10n.text("mac.crt.color_video"), isOn: $state.wastelandColorVideo)
                    } else if state.selectedSkin == .federationCommunicator {
                        rightToggle(PalL10n.text("mac.comm.sounds"), isOn: $state.communicatorSoundsEnabled)
                        rightToggle(PalL10n.text("mac.comm.auto_open"), isOn: $state.communicatorAutoOpenOnCall)
                    } else if state.selectedSkin == .medicalTricorder {
                        rightToggle(PalL10n.text("mac.comm.sounds"), isOn: $state.tricorderSoundsEnabled)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PalL10n.text("mac.settings.marker"))
                                .font(.subheadline.weight(.medium))
                            Text(PalL10n.text("mac.settings.marker_subtitle"))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        UniformMacPopUpButton(
                            items: EdgeDockIconStyle.allCases.map { .init(title: $0.title, systemImage: $0.sfSymbolName) },
                            selectedIndex: EdgeDockIconStyle.allCases.firstIndex(of: state.edgeDockIconStyle) ?? 0,
                            onSelect: { idx in
                                let style = EdgeDockIconStyle.allCases[idx]
                                state.edgeDockIconStyle = style
                                if style == .custom && (state.customEdgeIconPath == nil || state.customEdgeIconPath?.isEmpty == true) {
                                    state.pickCustomEdgeIcon()
                                }
                            }
                        )
                        .frame(width: menuWidth, height: 24)

                        if state.edgeDockIconStyle == .custom {
                            Button(PalL10n.text("mac.settings.choose")) {
                                state.pickCustomEdgeIcon()
                            }
                            .controlSize(.small)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        rightToggle(
                            PalL10n.text("mac.settings.remove_avatar_bg"),
                            badge: "Hard Alpha",
                            isOn: MacHardwareCapabilities.supportsIdleCutout ? $state.removeAvatarBackground : .constant(false)
                        )
                        .disabled(!MacHardwareCapabilities.supportsIdleCutout)
                        Text(
                            MacHardwareCapabilities.supportsIdleCutout
                                ? PalL10n.text("mac.settings.hard_alpha_hint")
                                : PalL10n.text("mac.settings.macos14_only")
                        )
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        rightToggle(
                            PalL10n.text("mac.settings.remove_call_bg"),
                            badge: "Hard Alpha",
                            isOn: MacHardwareCapabilities.supportsRealtimeCallCutout ? $state.removeCallBackground : .constant(false)
                        )
                        .disabled(!MacHardwareCapabilities.supportsRealtimeCallCutout)
                        if !MacHardwareCapabilities.supportsRealtimeCallCutout {
                            Text(PalL10n.text("mac.settings.apple_silicon_only"))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    rightToggle(PalL10n.text("mac.menu.always_on_top"), isOn: $state.isAlwaysOnTop)
                    rightToggle(PalL10n.text("mac.settings.menubar_icon"), isOn: $state.showMenuBarIcon)
                    if MacNativeCapabilities.supportsLaunchAtLogin {
                        rightToggle(PalL10n.text("mac.settings.launch_at_login"), isOn: $state.launchAtLogin)
                    }
                    if !MacNativeCapabilities.isSandboxed {
                        rightToggle(PalL10n.text("mac.settings.keep_alive"), isOn: $state.keepAliveEnabled)
                    }
                }

                Divider()

                // Справка по обмену файлами (лимит 2 МБ)
                VStack(alignment: .leading, spacing: 6) {
                    Text(PalL10n.text("mac.settings.files_section"))
                        .font(.subheadline.weight(.medium))
                    Text(PalL10n.text("mac.settings.files_guide"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack {
                        Text(PalL10n.text("mac.settings.folders_title"))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(PalL10n.text("mac.settings.folders_add")) { state.addGrantedFolder() }
                            .controlSize(.small)
                    }
                    .padding(.top, 4)

                    if state.grantedFolders.isEmpty {
                        Text(PalL10n.text("mac.settings.folders_empty"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(state.grantedFolders, id: \.self) { folder in
                                HStack(spacing: 6) {
                                    Image(systemName: "folder.fill")
                                        .font(.caption)
                                        .foregroundColor(.accentColor)
                                    Text((folder as NSString).abbreviatingWithTildeInPath)
                                        .font(.caption.monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button {
                                        state.removeGrantedFolder(folder)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                Divider()

                // Звонки
                VStack(alignment: .leading, spacing: 8) {
                    Text(PalL10n.text("mac.settings.calls_section"))
                        .font(.subheadline.weight(.medium))
                    rightToggle(PalL10n.text("mac.settings.hey_muse"), isOn: $state.wakeWordEnabled)
                    HStack {
                        Text(PalL10n.text("mac.settings.hey_muse_sensitivity"))
                            .font(.subheadline)
                        Spacer()
                        UniformMacPopUpButton(
                            items: PalWakeWordSensitivity.allCases.map { .init(title: $0.title) },
                            selectedIndex: PalWakeWordSensitivity.allCases.firstIndex(of: state.wakeWordSensitivity) ?? 0,
                            onSelect: { idx in
                                state.wakeWordSensitivity = PalWakeWordSensitivity.allCases[idx]
                            }
                        )
                        .frame(width: menuWidth, height: 24)
                    }
                    Text(state.wakeWordSensitivity.hint)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    rightToggle(PalL10n.text("mac.settings.video_calls"), isOn: $state.videoCallsWithAvatar)
                    rightToggle(PalL10n.text("mac.settings.full_duplex"), isOn: $state.fullDuplexCalls)
                    rightToggle(PalL10n.text("settings.call_sounds.title"), isOn: $state.callSoundsEnabled)
                    rightToggle(PalL10n.text("mac.settings.muse_greets"), isOn: $state.museGreetsFirst)
                    HStack {
                        Text(PalL10n.text("mac.settings.idle_timeout"))
                            .font(.subheadline)
                        Spacer()
                        UniformMacPopUpButton(
                            items: MuseCallIdleTimeout.allCases.map { .init(title: $0.localizedTitle) },
                            selectedIndex: MuseCallIdleTimeout.allCases.firstIndex(of: state.callIdleTimeout) ?? 0,
                            onSelect: { idx in
                                state.callIdleTimeout = MuseCallIdleTimeout.allCases[idx]
                            }
                        )
                        .frame(width: menuWidth, height: 24)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    rightToggle(PalL10n.text("mac.captions.title"), isOn: $state.callCaptionsEnabled)
                    CaptionFontControl(size: $state.captionFontSize, sliderWidth: sliderWidth,
                                       previewWidth: max(100, proxy.size.width - 140))
                }

                Divider()

                // 1. SDK-токен (неактивен, если гаджет уже спарен)
                VStack(alignment: .leading, spacing: 6) {
                    Text(PalL10n.text("mac.settings.token_section"))
                        .font(.subheadline.weight(.medium))
                    HStack(spacing: 8) {
                        SecureField("mgst_...", text: $state.sdkTokenInput)
                            .textFieldStyle(.roundedBorder)
                            .disabled(state.isPaired)
                        Button(PalL10n.text("mac.settings.paste")) { state.pasteTokenFromClipboard() }
                            .fixedSize()
                            .disabled(state.isPaired)
                        Button(PalL10n.text("mac.settings.save")) { state.saveToken() }
                            .fixedSize()
                            .disabled(state.isPaired || state.sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text(
                        state.isPaired
                            ? PalL10n.text("mac.settings.token_locked")
                            : (state.hasStoredToken ? PalL10n.text("mac.settings.token_saved") : PalL10n.text("mac.settings.token_hint"))
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                }

                Divider()

                // 2. Wi-Fi сеть и Bluetooth (полные кнопки без обрезки)
                VStack(alignment: .leading, spacing: 8) {
                    Text(PalL10n.text("mac.settings.wifi_ble_section"))
                        .font(.subheadline.weight(.medium))
                    HStack {
                        TextField(PalL10n.text("mac.settings.wifi_placeholder"), text: $state.wifiSSIDInput)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            state.refreshWiFiSSID()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help(PalL10n.text("mac.settings.wifi_refresh_help"))
                    }
                    Text(PalL10n.text("mac.settings.wifi_hint"))
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    HStack {
                        Text(PalL10n.text("mac.settings.pairing_actions"))
                            .font(.subheadline)
                        Spacer()
                        UniformMacActionMenu(
                            title: PalL10n.text("mac.settings.choose"),
                            items: [
                                .init(
                                    title: PalL10n.text("mac.settings.open_pairing"),
                                    systemImage: "antenna.radiowaves.left.and.right",
                                    isEnabled: !state.isPaired,
                                    action: { state.openPairingWindow(autoStart: state.hasStoredToken) }
                                ),
                                .init(
                                    title: PalL10n.text("mac.settings.stop_pairing"),
                                    systemImage: "stop.circle",
                                    isEnabled: state.pairingState != .idle,
                                    action: { state.stopBluetoothPairing() }
                                ),
                                .init(
                                    title: PalL10n.text("mac.settings.reconnect"),
                                    systemImage: "arrow.clockwise",
                                    isEnabled: state.isPaired,
                                    action: { state.reconnectRuntime() }
                                ),
                                .init(
                                    title: PalL10n.text("mac.settings.forget_pairing"),
                                    systemImage: "trash",
                                    isEnabled: state.isPaired,
                                    action: { state.forgetPairing() }
                                )
                            ]
                        )
                        .frame(width: menuWidth, height: 24)
                    }

                    HStack(spacing: 8) {
                        Text("BLE: \(state.pairingState.title) · VM: \(state.statusBadge)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        if !state.isPaired {
                            Button(PalL10n.text("mac.pairing.show_window")) {
                                state.openPairingWindow(autoStart: false)
                            }
                            .controlSize(.small)
                        }
                    }
                }

                Divider()

                // 3. Системные разрешения macOS (честные статусы + прямой запрос или переход в нужную панель)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(PalL10n.text("mac.settings.permissions_section"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Button(PalL10n.text("mac.settings.request_all")) {
                            state.requestAllPendingPermissions()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button {
                            state.refreshPermissionStatuses()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .controlSize(.small)
                        .help(PalL10n.text("mac.settings.refresh"))
                    }

                    VStack(spacing: 8) {
                        permissionRow(
                            icon: "mic.fill",
                            title: PalL10n.text("mac.perm.mic"),
                            subtitle: PalL10n.text("mac.perm.mic_sub"),
                            status: state.micPermission,
                            onAction: { state.requestMicPermission() }
                        )
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "video.fill",
                            title: PalL10n.text("mac.perm.camera"),
                            subtitle: PalL10n.text("mac.perm.camera_sub"),
                            status: state.cameraPermission,
                            onAction: { state.requestCameraPermission() }
                        )
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "dot.radiowaves.left.and.right",
                            title: PalL10n.text("mac.perm.bluetooth"),
                            subtitle: PalL10n.text("mac.perm.bluetooth_sub"),
                            status: state.bluetoothPermission,
                            onAction: { state.requestBluetoothPermission() }
                        )
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "folder.fill",
                            title: PalL10n.text("mac.perm.downloads"),
                            subtitle: PalL10n.text("mac.perm.downloads_sub"),
                            status: state.downloadsPermission,
                            onAction: { state.requestDownloadsPermission() }
                        )
                        if #available(macOS 15.0, *) {
                            Divider().opacity(0.45)
                            permissionRow(
                                icon: "network",
                                title: PalL10n.text("mac.perm.local_network"),
                                subtitle: PalL10n.text("mac.perm.local_network_sub"),
                                status: .systemManaged,
                                onAction: { state.openSystemPrivacyPane(.localNetwork) }
                            )
                        }
                        if !MacNativeCapabilities.isSandboxed {
                            Divider().opacity(0.45)
                            permissionRow(
                                icon: "bolt.horizontal.fill",
                                title: PalL10n.text("mac.perm.automation"),
                                subtitle: PalL10n.text("mac.perm.automation_sub"),
                                status: state.automationPermission,
                                onAction: { state.requestAutomationPermission() }
                            )
                        }
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "macwindow",
                            title: PalL10n.text("mac.perm.screen"),
                            subtitle: PalL10n.text("mac.perm.screen_sub"),
                            status: state.screenCapturePermission,
                            onAction: { state.requestScreenCapturePermission() }
                        )
                        if !MacNativeCapabilities.isSandboxed {
                            Divider().opacity(0.45)
                            permissionRow(
                                icon: "cursorarrow.click.2",
                                title: PalL10n.text("mac.perm.accessibility"),
                                subtitle: PalL10n.text("mac.perm.accessibility_sub"),
                                status: state.accessibilityPermission,
                                onAction: { state.requestAccessibilityPermission() }
                            )
                            Divider().opacity(0.45)
                            rightToggle(PalL10n.text("mac.settings.computer_use"), isOn: $state.computerUseEnabled)
                        }
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "bell.badge.fill",
                            title: PalL10n.text("mac.perm.notifications"),
                            subtitle: PalL10n.text("mac.perm.notifications_sub"),
                            status: state.notificationsPermission,
                            onAction: { state.requestNotificationsPermission() }
                        )
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "calendar",
                            title: PalL10n.text("mac.perm.calendar"),
                            subtitle: PalL10n.text("mac.perm.calendar_sub"),
                            status: state.calendarPermission,
                            onAction: { state.requestCalendarPermission() }
                        )
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "checklist",
                            title: PalL10n.text("mac.perm.reminders"),
                            subtitle: PalL10n.text("mac.perm.reminders_sub"),
                            status: state.remindersPermission,
                            onAction: { state.requestRemindersPermission() }
                        )
                        Divider().opacity(0.45)
                        permissionRow(
                            icon: "person.crop.circle",
                            title: PalL10n.text("mac.perm.contacts"),
                            subtitle: PalL10n.text("mac.perm.contacts_sub"),
                            status: state.contactsPermission,
                            onAction: { state.requestContactsPermission() }
                        )
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Divider()

                // 4. Диагностика и логи (без текстового окна)
                VStack(alignment: .leading, spacing: 8) {
                    Text(PalL10n.text("mac.settings.logs_section"))
                        .font(.subheadline.weight(.medium))
                    rightToggle(PalL10n.text("mac.settings.logging_toggle"), isOn: $state.loggingEnabled)
                    rightToggle(PalL10n.text("mac.settings.telemetry_toggle"), isOn: $state.telemetryEnabled)
                    Text(PalL10n.text("mac.settings.telemetry_hint"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(PalL10n.text("mac.settings.logs_hint"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(state.isRunningDoctor ? "…" : PalL10n.text("mac.settings.doctor")) {
                            state.runDoctor()
                        }
                        .disabled(state.isRunningDoctor)
                        .fixedSize()
                        Button(PalL10n.text("mac.settings.share_logs")) {
                            state.shareLogs()
                        }
                        .fixedSize()
                    }
                    if let report = state.doctorReportText {
                        VStack(alignment: .leading, spacing: 6) {
                            ScrollView {
                                Text(report)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            }
                            .frame(height: 130)
                            .background(Color(NSColor.textBackgroundColor))
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                            )
                            HStack {
                                Button(PalL10n.text("mac.settings.copy_doctor")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(report, forType: .string)
                                }
                                .controlSize(.small)
                                Spacer()
                                Button(PalL10n.text("mac.pairing.close_button")) {
                                    state.doctorReportText = nil
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    if !MacNativeCapabilities.isSandboxed {
                        Divider().opacity(0.5)
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(PalL10n.text("mac.settings.custom_commands")) (\(state.customCommandsCount))")
                                    .font(.caption.weight(.medium))
                                Text(PalL10n.text("mac.settings.ipc_hint"))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Button(PalL10n.text("mac.settings.edit_json")) {
                                state.openCustomCommandsConfig()
                            }
                            .controlSize(.small)
                            Button {
                                state.reloadCustomCommands()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .controlSize(.small)
                            .help(PalL10n.text("mac.settings.refresh"))
                        }
                    }
                }

                Divider()

                // 5. Помощь и о приложении
                VStack(alignment: .leading, spacing: 8) {
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
                    let edition = MacNativeCapabilities.isSandboxed ? "App Store Sandbox" : "Direct Edition"
                    HStack {
                        Text(PalL10n.text("mac.about.section"))
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("v\(version) (\(build)) · \(edition)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    Text(PalL10n.text("mac.about.summary"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let licenseURL = URL(string: "https://github.com/exrector/muse-gadget-ios/blob/main/LICENSE") {
                        Link("Pal Again Noncommercial and No AI License 1.0", destination: licenseURL)
                            .font(.caption2)
                    }
                    if let licenseURL = URL(string: "https://github.com/exrector/muse-gadget-ios/blob/main/LICENSES/Apache-2.0.txt") {
                        Link("Apache License 2.0", destination: licenseURL)
                            .font(.caption2)
                    }
                    HStack(spacing: 8) {
                        Button(PalL10n.text("about.user_guide")) {
                            if let url = URL(string: "https://github.com/exrector/muse-gadget-ios/blob/main/MacApp/USER-GUIDE.md") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                        Button("GitHub") {
                            if let url = URL(string: "https://github.com/exrector/muse-gadget-ios") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                        Button(PalL10n.text("mac.about.support")) {
                            if let url = URL(string: "mailto:support@exrector.com") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                        Spacer()
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        }
        .frame(minWidth: 340, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
    }

    private func rightToggle(_ title: String, badge: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.subheadline)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.15))
                    .clipShape(Capsule())
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func permissionRow(
        icon: String,
        title: String,
        subtitle: String,
        status: MacPermissionStatus,
        onAction: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(status == .granted ? .green : (status == .denied ? .orange : .secondary))
                .frame(width: 24, height: 24)
                .background(
                    (status == .granted ? Color.green : (status == .denied ? Color.orange : Color.primary))
                        .opacity(0.10)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Spacer()

            switch status {
            case .granted:
                Label(PalL10n.text("mac.perm.granted"), systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.green)
            case .notDetermined:
                Button(PalL10n.text("mac.perm.allow"), action: onAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
            case .denied:
                Button(PalL10n.text("mac.perm.open_settings"), action: onAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
            case .systemManaged:
                Button(PalL10n.text("mac.perm.open_settings"), action: onAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }
}

/// Нативный `NSPopUpButton` фиксированной ширины для единообразных раскрывающихся меню в Настройках macOS.
private struct UniformMacPopUpButton: NSViewRepresentable {
    struct Item: Equatable {
        let title: String
        var systemImage: String? = nil
    }

    let items: [Item]
    let selectedIndex: Int
    let onSelect: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        syncItems(button)
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context: Context) {
        context.coordinator.onSelect = onSelect
        let currentTitles = nsView.itemTitles
        let desiredTitles = items.map(\.title)
        if currentTitles != desiredTitles {
            syncItems(nsView)
        }
        if selectedIndex >= 0 && selectedIndex < nsView.numberOfItems && nsView.indexOfSelectedItem != selectedIndex {
            nsView.selectItem(at: selectedIndex)
        }
    }

    private func syncItems(_ button: NSPopUpButton) {
        button.removeAllItems()
        for item in items {
            let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            if let symbol = item.systemImage,
               let img = NSImage(systemSymbolName: symbol, accessibilityDescription: item.title) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                menuItem.image = img.withSymbolConfiguration(cfg) ?? img
            }
            button.menu?.addItem(menuItem)
        }
        if selectedIndex >= 0 && selectedIndex < button.numberOfItems {
            button.selectItem(at: selectedIndex)
        }
    }

    final class Coordinator: NSObject {
        var onSelect: (Int) -> Void
        init(onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            let idx = sender.indexOfSelectedItem
            guard idx >= 0 else { return }
            onSelect(idx)
        }
    }
}

/// Нативное pull-down меню действий (`NSPopUpButton(pullsDown: true)`) фиксированной ширины 210 pt для единообразия Настроек.
private struct UniformMacActionMenu: NSViewRepresentable {
    struct ActionItem {
        let title: String
        var systemImage: String? = nil
        var isEnabled: Bool = true
        var isChecked: Bool = false
        var isSeparatorBefore: Bool = false
        let action: () -> Void
    }

    let title: String
    let items: [ActionItem]

    func makeCoordinator() -> Coordinator {
        Coordinator(items: items)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.controlSize = .regular
        button.autoenablesItems = false
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rebuildMenu(button, coordinator: context.coordinator)
        return button
    }

    func updateNSView(_ nsView: NSPopUpButton, context: Context) {
        context.coordinator.items = items
        rebuildMenu(nsView, coordinator: context.coordinator)
    }

    private func rebuildMenu(_ button: NSPopUpButton, coordinator: Coordinator) {
        button.removeAllItems()
        button.addItem(withTitle: title) // 0-й элемент в pullsDown = заголовок кнопки
        for (idx, item) in items.enumerated() {
            if item.isSeparatorBefore {
                button.menu?.addItem(.separator())
            }
            let menuItem = NSMenuItem(
                title: item.title,
                action: #selector(Coordinator.trigger(_:)),
                keyEquivalent: ""
            )
            menuItem.target = coordinator
            menuItem.tag = idx
            menuItem.isEnabled = item.isEnabled
            menuItem.state = item.isChecked ? .on : .off
            if let symbol = item.systemImage,
               let img = NSImage(systemSymbolName: symbol, accessibilityDescription: item.title) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                menuItem.image = img.withSymbolConfiguration(cfg) ?? img
            }
            button.menu?.addItem(menuItem)
        }
    }

    final class Coordinator: NSObject {
        var items: [ActionItem]
        init(items: [ActionItem]) { self.items = items }

        @objc func trigger(_ sender: NSMenuItem) {
            let idx = sender.tag
            guard idx >= 0 && idx < items.count, items[idx].isEnabled else { return }
            items[idx].action()
        }
    }
}

// MARK: - Native Pairing Window (macOS 12+)

private struct MacPairingView: View {
    @ObservedObject var state: PalMacState
    let onClose: () -> Void

    private var currentStepIndex: Int {
        if state.isPaired || state.pairingState == .paired { return 4 }
        if !state.hasStoredToken { return 0 }
        switch state.pairingState {
        case .idle, .needsSDKToken, .failed:
            return 1
        case .bluetooth, .advertising:
            return 2
        case .connected, .encrypted, .provisioning:
            return 3
        case .paired:
            return 4
        }
    }

    private var statusTitle: String {
        if state.isPaired {
            return PalL10n.text("mac.pairing.status.paired")
        }
        if !state.hasStoredToken {
            return PalL10n.text("mac.pairing.status.need_token")
        }
        switch state.pairingState {
        case .idle:
            return PalL10n.text("mac.pairing.status.ready")
        case .needsSDKToken:
            return PalL10n.text("mac.pairing.status.need_token")
        case .bluetooth(let value):
            return "\(PalL10n.text("mac.pairing.status.bluetooth")): \(value)"
        case .advertising(let name):
            return PalL10n.format("mac.pairing.status.advertising", name)
        case .connected:
            return PalL10n.text("mac.pairing.status.connected")
        case .encrypted:
            return PalL10n.text("mac.pairing.status.encrypted")
        case .provisioning:
            return PalL10n.text("mac.pairing.status.provisioning")
        case .paired:
            return PalL10n.text("mac.pairing.status.paired")
        case .failed(let msg):
            return "\(PalL10n.text("mac.pairing.status.failed")): \(msg)"
        }
    }

    private var statusAccent: Color {
        if state.isPaired { return .green }
        switch state.pairingState {
        case .failed:
            return .red
        case .advertising, .bluetooth:
            return .blue
        case .connected, .encrypted, .provisioning:
            return .orange
        case .paired:
            return .green
        case .idle, .needsSDKToken:
            return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
            // Заголовок и пульсирующий индикатор
            HStack(spacing: 14) {
                MacPairPulse(
                    isBusy: state.isPairingBusy,
                    isPaired: state.isPaired,
                    isError: {
                        if case .failed = state.pairingState { return true }
                        return false
                    }(),
                    tint: statusAccent
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(statusTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("BLE: \(state.identity.bluetoothName)")
                            .font(.caption.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .cornerRadius(4)
                        Text(state.identity.nodeID)
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                        if state.pairingSecondsRemaining > 0 && state.isPairingBusy {
                            let mins = state.pairingSecondsRemaining / 60
                            let secs = state.pairingSecondsRemaining % 60
                            Text(String(format: "%d:%02d", mins, secs))
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.orange)
                        }
                    }
                    if let reachable = state.museServerReachable {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(reachable ? Color.green : Color.red)
                                .frame(width: 6, height: 6)
                            Text("api.muse.ai: \(reachable ? state.museServerStatusText : state.museServerStatusText)")
                                .font(.caption2)
                                .foregroundColor(reachable ? .secondary : .red)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(10)

            // 4-шаговая шкала прогресса
            HStack(spacing: 6) {
                stepPill(index: 1, title: PalL10n.text("mac.pairing.step.token"))
                stepPill(index: 2, title: PalL10n.text("mac.pairing.step.ble"))
                stepPill(index: 3, title: PalL10n.text("mac.pairing.step.handshake"))
                stepPill(index: 4, title: PalL10n.text("mac.pairing.step.done"))
            }

            if state.isPaired {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundColor(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PalL10n.text("mac.pairing.done_title"))
                                .font(.headline)
                            Text("VM: \(state.statusBadge)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    Text(PalL10n.text("mac.pairing.done_subtitle"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.10))
                .cornerRadius(10)
            } else if !state.hasStoredToken {
                VStack(alignment: .leading, spacing: 8) {
                    Text(PalL10n.text("mac.settings.token_section"))
                        .font(.subheadline.weight(.semibold))
                    Text(PalL10n.text("mac.settings.token_hint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    HStack(spacing: 8) {
                        SecureField("mgst_...", text: $state.sdkTokenInput)
                            .textFieldStyle(.roundedBorder)
                        Button(PalL10n.text("mac.settings.paste")) {
                            state.pasteTokenFromClipboard()
                        }
                        .fixedSize()
                        Button(PalL10n.text("mac.settings.save")) {
                            state.saveToken()
                            if state.hasStoredToken {
                                state.startBluetoothPairing()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .fixedSize()
                        .disabled(state.sdkTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(12)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(10)
            } else {
                // Пошаговая инструкция (как на iOS)
                VStack(alignment: .leading, spacing: 10) {
                    instructionRow(number: "1", text: PalL10n.text("mac.pairing.instr_1"))
                    instructionRow(number: "2", text: PalL10n.text("mac.pairing.instr_2"))
                    instructionRow(number: "3", text: PalL10n.format("mac.pairing.instr_3", state.identity.bluetoothName))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(10)

                // Wi-Fi SSID (опционально)
                HStack(spacing: 8) {
                    Text("Wi-Fi:")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    TextField(PalL10n.text("mac.settings.wifi_placeholder"), text: $state.wifiSSIDInput)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Button {
                        state.refreshWiFiSSID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help(PalL10n.text("mac.settings.wifi_refresh_help"))
                }
            }

            // Живые события BLE для наглядности (изолированный ObservableObject с троттлингом)
            MacPairingLiveLogView(logStore: state.logStore)
                }
            }

            Divider()

            // Нижняя панель кнопок
            HStack(spacing: 10) {
                if state.isPaired {
                    Spacer()
                    Button(PalL10n.text("mac.pairing.done_button")) {
                        onClose()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    if state.hasStoredToken {
                        if state.isPairingBusy {
                            Button(PalL10n.text("mac.settings.stop_pairing")) {
                                state.stopBluetoothPairing()
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button(PalL10n.text("mac.pairing.start_button")) {
                                state.startBluetoothPairing()
                            }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                        }
                    }
                    Spacer()
                    Button(PalL10n.text("mac.pairing.close_button")) {
                        onClose()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 340, maxHeight: .infinity)
        .onAppear {
            state.checkMuseServer()
        }
    }

    private func stepPill(index: Int, title: String) -> some View {
        let isCompleted = currentStepIndex > index || (index == 4 && currentStepIndex >= 4)
        let isCurrent = currentStepIndex == index && index < 4
        let color: Color = isCompleted ? .green : (isCurrent ? .accentColor : .secondary.opacity(0.35))
        return HStack(spacing: 4) {
            Image(systemName: isCompleted ? "checkmark.circle.fill" : "\(index).circle.fill")
                .font(.caption)
                .foregroundColor(color)
            Text(title)
                .font(.caption2.weight(isCurrent || isCompleted ? .semibold : .regular))
                .foregroundColor(isCurrent || isCompleted ? .primary : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(color.opacity(isCompleted || isCurrent ? 0.14 : 0.08))
        .cornerRadius(6)
    }

    private func instructionRow(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.18))
                .foregroundColor(.accentColor)
                .clipShape(Circle())
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct MacPairPulse: View {
    let isBusy: Bool
    let isPaired: Bool
    let isError: Bool
    let tint: Color
    @State private var pulse = false

    var body: some View {
        ZStack {
            if isBusy {
                Circle()
                    .stroke(tint.opacity(pulse ? 0.0 : 0.55), lineWidth: 3)
                    .frame(width: pulse ? 44 : 24, height: pulse ? 44 : 24)
                    .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: pulse)
            }
            Circle()
                .fill(tint.opacity(0.18))
                .frame(width: 34, height: 34)
            Image(systemName: isPaired ? "checkmark" : (isError ? "exclamationmark.triangle.fill" : "antenna.radiowaves.left.and.right"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(tint)
        }
        .frame(width: 44, height: 44)
        .onAppear {
            pulse = isBusy
        }
        .onChange(of: isBusy) { newValue in
            pulse = newValue
        }
    }
}

/// Изолированное хранилище UI-логов с троттлингом: не вызывает перерисовку всего PalMacState
/// при частых событиях звонка/чата (критично для старых Intel Mac и высокой нагрузки CPU).
final class MacLogStore: ObservableObject {
    @Published private(set) var lines: [String] = []
    private let lock = NSLock()
    private var buffer: [String] = []
    private var flushScheduled = false
    private let maxLines = 250

    func append(_ line: String) {
        lock.lock()
        buffer.append(line)
        if buffer.count > maxLines {
            buffer.removeFirst(buffer.count - maxLines)
        }
        let shouldSchedule = !flushScheduled
        flushScheduled = true
        lock.unlock()

        guard shouldSchedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let snapshot = self.buffer
            self.flushScheduled = false
            self.lock.unlock()
            self.lines = snapshot
        }
    }

    func snapshotText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return buffer.joined(separator: "\n")
    }
}

private struct MacPairingLiveLogView: View {
    @ObservedObject var logStore: MacLogStore

    private var recentBLELogs: [String] {
        let filtered = logStore.lines.filter {
            $0.contains("[BLE]") || $0.contains("[VM]") || $0.contains("Токен") || $0.contains("Token")
        }
        return Array(filtered.suffix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(PalL10n.text("mac.pairing.live_log"))
                .font(.caption.weight(.medium))
                .foregroundColor(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if recentBLELogs.isEmpty {
                        Text(PalL10n.text("mac.pairing.log_empty"))
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(Array(recentBLELogs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(6)
            }
            .frame(height: 82)
            .background(Color(NSColor.textBackgroundColor))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            )
        }
    }
}
