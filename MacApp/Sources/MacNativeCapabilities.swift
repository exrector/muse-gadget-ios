import AppKit
import Contacts
import CoreGraphics
import EventKit
import Foundation
import IOKit.ps
import ScreenCaptureKit
import ServiceManagement
import UserNotifications

/// Нативные сервисы macOS для команд Muse и автозапуска приложения.
enum MacNativeCapabilities {
    private static let eventStore = EKEventStore()
    private static let contactStore = CNContactStore()

    /// True when running inside the macOS App Sandbox (Mac App Store / TestFlight).
    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    // MARK: - Launch at Login (macOS 13+)

    static var supportsLaunchAtLogin: Bool {
        if #available(macOS 13.0, *) { return true }
        return false
    }

    static var isLaunchAtLoginEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    @discardableResult
    static func setLaunchAtLogin(_ enabled: Bool) -> Bool {
        guard #available(macOS 13.0, *) else { return false }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Screen Capture

    static var screenCaptureGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenCaptureAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func captureMainScreenJPEG(maxBytes: Int = 2 * 1024 * 1024, completion: @escaping (Result<Data, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard CGPreflightScreenCaptureAccess() else {
                DispatchQueue.main.async { _ = CGRequestScreenCaptureAccess() }
                completion(.failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "screen_capture_not_authorized"])))
                return
            }

            if #available(macOS 14.0, *) {
                Task {
                    do {
                        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                        let mainDisplayID = CGMainDisplayID()
                        guard let display = content.displays.first(where: { $0.displayID == mainDisplayID }) ?? content.displays.first else {
                            completion(.failure(NSError(domain: "PalMacAgain", code: 500, userInfo: [NSLocalizedDescriptionKey: "capture_no_display"])))
                            return
                        }
                        let filter = SCContentFilter(display: display, excludingWindows: [])
                        let config = SCStreamConfiguration()
                        config.width = min(display.width, 1600)
                        config.height = Int((Double(display.height) * Double(config.width) / max(1.0, Double(display.width))).rounded())
                        config.showsCursor = false
                        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        encodeCGImageToJPEG(cgImage, maxBytes: maxBytes, completion: completion)
                    } catch {
                        completion(.failure(error))
                    }
                }
                return
            }

            guard let cgImage = CGDisplayCreateImage(CGMainDisplayID()) else {
                completion(.failure(NSError(domain: "PalMacAgain", code: 500, userInfo: [NSLocalizedDescriptionKey: "capture_failed"])))
                return
            }
            encodeCGImageToJPEG(cgImage, maxBytes: maxBytes, completion: completion)
        }
    }

    private static func encodeCGImageToJPEG(_ cg: CGImage, maxBytes: Int, completion: @escaping (Result<Data, Error>) -> Void) {
        let srcW = CGFloat(cg.width)
        let srcH = CGFloat(cg.height)
        let scale = min(1.0, 1600.0 / max(srcW, srcH))
        let dstW = max(1, Int((srcW * scale).rounded()))
        let dstH = max(1, Int((srcH * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: dstW, pixelsHigh: dstH,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            completion(.failure(NSError(domain: "PalMacAgain", code: 500, userInfo: [NSLocalizedDescriptionKey: "encode_failed"])))
            return
        }

        let image = NSImage(cgImage: cg, size: NSSize(width: srcW, height: srcH))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: dstW, height: dstH), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        for q in [0.82, 0.65, 0.45, 0.30] {
            if let compressed = rep.representation(using: .jpeg, properties: [.compressionFactor: q]),
               compressed.count <= maxBytes {
                completion(.success(compressed))
                return
            }
        }
        completion(.failure(NSError(domain: "PalMacAgain", code: 413, userInfo: [NSLocalizedDescriptionKey: "capture_too_large"])))
    }

    // MARK: - Notifications

    static func notificationStatus(completion: @escaping (MacPermissionStatus) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status: MacPermissionStatus
            switch settings.authorizationStatus {
            case .authorized, .provisional: status = .granted
            case .denied: status = .denied
            case .notDetermined: status = .notDetermined
            @unknown default: status = .notDetermined
            }
            DispatchQueue.main.async { completion(status) }
        }
    }

    static func requestNotifications(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    static func sendNotification(title: String, body: String, subtitle: String?, completion: @escaping (Bool, [String: Any]) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let deliver = {
                let content = UNMutableNotificationContent()
                content.title = title.isEmpty ? "Muse" : title
                if let subtitle, !subtitle.isEmpty { content.subtitle = subtitle }
                content.body = body
                content.sound = .default
                let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                center.add(req) { error in
                    if let error {
                        completion(false, ["error": error.localizedDescription])
                    } else {
                        completion(true, ["delivered": true])
                    }
                }
            }
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    if granted { deliver() } else { completion(false, ["error": "notifications_denied"]) }
                }
            } else if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
                deliver()
            } else {
                completion(false, ["error": "notifications_denied"])
            }
        }
    }

    // MARK: - Volume & Media Keys

    static func handleVolume(arguments: [String: Any], completion: @escaping (Bool, [String: Any]) -> Void) {
        guard !isSandboxed else {
            completion(false, ["error": "unsupported_in_sandbox"])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            if let level = arguments["level"] as? Int {
                let clamped = max(0, min(100, level))
                _ = runOSAScript("set volume output volume \(clamped)")
            }
            if let muted = arguments["muted"] as? Bool {
                _ = runOSAScript("set volume output muted \(muted ? "true" : "false")")
            }
            let out = runOSAScript("get volume settings") ?? ""
            completion(true, ["settings": out.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
    }

    static func handleMediaControl(action: String, completion: @escaping (Bool, [String: Any]) -> Void) {
        guard !isSandboxed else {
            completion(false, ["error": "unsupported_in_sandbox"])
            return
        }
        let keyCode: Int32
        switch action.lowercased() {
        case "play", "pause", "play_pause", "toggle": keyCode = 16 // NX_KEYTYPE_PLAY
        case "next", "forward": keyCode = 17 // NX_KEYTYPE_NEXT
        case "previous", "prev", "back": keyCode = 18 // NX_KEYTYPE_PREVIOUS
        default:
            completion(false, ["error": "unsupported_media_action"])
            return
        }
        DispatchQueue.main.async {
            func postKey(down: Bool) {
                let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
                let data1 = Int((keyCode << 16) | ((down ? 0xa : 0xb) << 8))
                if let ev = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: flags,
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: data1,
                    data2: -1
                ), let cg = ev.cgEvent {
                    cg.post(tap: .cghidEventTap)
                }
            }
            postKey(down: true)
            postKey(down: false)
            completion(true, ["action": action])
        }
    }

    private static func runOSAScript(_ source: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        } catch {
            return nil
        }
    }

    // MARK: - EventKit (Calendar & Reminders)

    static var calendarPermissionStatus: MacPermissionStatus {
        let st = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            switch st {
            case .fullAccess, .writeOnly, .authorized: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }
        } else {
            switch st {
            case .authorized: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }
        }
    }

    static var remindersPermissionStatus: MacPermissionStatus {
        let st = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14.0, *) {
            switch st {
            case .fullAccess, .writeOnly, .authorized: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }
        } else {
            switch st {
            case .authorized: return .granted
            case .denied, .restricted: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }
        }
    }

    static func requestCalendarAccess(completion: @escaping (Bool) -> Void) {
        if #available(macOS 14.0, *) {
            eventStore.requestFullAccessToEvents { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        } else {
            eventStore.requestAccess(to: .event) { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    static func requestRemindersAccess(completion: @escaping (Bool) -> Void) {
        if #available(macOS 14.0, *) {
            eventStore.requestFullAccessToReminders { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        } else {
            eventStore.requestAccess(to: .reminder) { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    static func listCalendarEvents(days: Int, completion: @escaping (Bool, [String: Any]) -> Void) {
        guard calendarPermissionStatus == .granted else {
            completion(false, ["error": "calendar_not_authorized"])
            return
        }
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: max(1, min(30, days)), to: now) ?? now.addingTimeInterval(7 * 86400)
        let pred = eventStore.predicateForEvents(withStart: now, end: end, calendars: nil)
        let fmt = ISO8601DateFormatter()
        let items: [[String: Any]] = eventStore.events(matching: pred).prefix(40).map { ev in
            [
                "title": ev.title ?? "",
                "start": fmt.string(from: ev.startDate),
                "end": fmt.string(from: ev.endDate),
                "calendar": ev.calendar.title,
                "all_day": ev.isAllDay
            ]
        }
        completion(true, ["events": items, "count": items.count])
    }

    static func createCalendarEvent(arguments: [String: Any], completion: @escaping (Bool, [String: Any]) -> Void) {
        guard calendarPermissionStatus == .granted else {
            completion(false, ["error": "calendar_not_authorized"])
            return
        }
        let title = (arguments["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            completion(false, ["error": "missing_title"])
            return
        }
        let fmt = ISO8601DateFormatter()
        let start = (arguments["start_iso"] as? String).flatMap(fmt.date(from:)) ?? Date().addingTimeInterval(3600)
        let end = (arguments["end_iso"] as? String).flatMap(fmt.date(from:)) ?? start.addingTimeInterval(3600)
        let ev = EKEvent(eventStore: eventStore)
        ev.title = title
        ev.startDate = start
        ev.endDate = end
        ev.notes = arguments["notes"] as? String
        ev.calendar = eventStore.defaultCalendarForNewEvents
        do {
            try eventStore.save(ev, span: .thisEvent)
            completion(true, ["created": true, "title": title, "start": fmt.string(from: start)])
        } catch {
            completion(false, ["error": error.localizedDescription])
        }
    }

    static func listReminders(completion: @escaping (Bool, [String: Any]) -> Void) {
        guard remindersPermissionStatus == .granted else {
            completion(false, ["error": "reminders_not_authorized"])
            return
        }
        let pred = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        eventStore.fetchReminders(matching: pred) { reminders in
            let fmt = ISO8601DateFormatter()
            let items: [[String: Any]] = (reminders ?? []).prefix(40).map { rem in
                var entry: [String: Any] = ["title": rem.title ?? "", "list": rem.calendar.title]
                if let due = rem.dueDateComponents?.date {
                    entry["due"] = fmt.string(from: due)
                }
                return entry
            }
            completion(true, ["reminders": items, "count": items.count])
        }
    }

    static func createReminder(arguments: [String: Any], completion: @escaping (Bool, [String: Any]) -> Void) {
        guard remindersPermissionStatus == .granted else {
            completion(false, ["error": "reminders_not_authorized"])
            return
        }
        let title = (arguments["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            completion(false, ["error": "missing_title"])
            return
        }
        let rem = EKReminder(eventStore: eventStore)
        rem.title = title
        rem.notes = arguments["notes"] as? String
        rem.calendar = eventStore.defaultCalendarForNewReminders()
        let fmt = ISO8601DateFormatter()
        if let dueStr = arguments["due_iso"] as? String, let due = fmt.date(from: dueStr) {
            rem.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        }
        do {
            try eventStore.save(rem, commit: true)
            completion(true, ["created": true, "title": title])
        } catch {
            completion(false, ["error": error.localizedDescription])
        }
    }

    // MARK: - Contacts

    static var contactsPermissionStatus: MacPermissionStatus {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    static func requestContactsAccess(completion: @escaping (Bool) -> Void) {
        contactStore.requestAccess(for: .contacts) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    static func searchContacts(query: String, limit: Int, completion: @escaping (Bool, [String: Any]) -> Void) {
        guard contactsPermissionStatus == .granted else {
            completion(false, ["error": "contacts_not_authorized"])
            return
        }
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            completion(false, ["error": "missing_query"])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor
            ]
            do {
                let pred = CNContact.predicateForContacts(matchingName: clean)
                let matches = try contactStore.unifiedContacts(matching: pred, keysToFetch: keys)
                let items: [[String: Any]] = matches.prefix(max(1, min(20, limit))).map { c in
                    [
                        "name": "\(c.givenName) \(c.familyName)".trimmingCharacters(in: .whitespaces),
                        "phones": c.phoneNumbers.map { $0.value.stringValue },
                        "emails": c.emailAddresses.map { $0.value as String }
                    ]
                }
                completion(true, ["contacts": items, "count": items.count])
            } catch {
                completion(false, ["error": error.localizedDescription])
            }
        }
    }

    // MARK: - Device Status (Battery, Active App, OS)

    static func deviceStatus() -> [String: Any] {
        var result: [String: Any] = [
            "platform": "macos",
            "host": Host.current().localizedName ?? "Mac",
            "os_version": ProcessInfo.processInfo.operatingSystemVersionString
        ]
        if let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName {
            result["frontmost_app"] = frontApp
        }
        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                if let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] {
                    if let cap = desc[kIOPSCurrentCapacityKey as String] as? Int,
                       let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int, maxCap > 0 {
                        result["battery_percent"] = Int((Double(cap) / Double(maxCap) * 100.0).rounded())
                    }
                    if let charging = desc[kIOPSIsChargingKey as String] as? Bool {
                        result["is_charging"] = charging
                    }
                    if let state = desc[kIOPSPowerSourceStateKey as String] as? String {
                        result["power_source"] = state
                    }
                    break
                }
            }
        }
        return result
    }

    // MARK: - Terminal / Shell Execution (Direct / Non-Sandboxed macOS)

    private static var shellSessionApproved = false

    static func runShellCommand(
        command: String,
        timeoutSeconds: Double = 30,
        requireApproval: Bool = true,
        completion: @escaping (Bool, [String: Any]) -> Void
    ) {
        guard !isSandboxed else {
            completion(false, [
                "error": "unsupported_in_sandbox",
                "hint": "system.run requires the Direct (non-sandboxed) macOS build."
            ])
            return
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(false, ["error": "empty_command"])
            return
        }

        let execute = {
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
                proc.arguments = ["-lc", trimmed]
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                var timedOut = false
                let clampedTimeout = max(1, min(60, timeoutSeconds))
                let timer = DispatchWorkItem {
                    if proc.isRunning {
                        timedOut = true
                        proc.terminate()
                    }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + clampedTimeout, execute: timer)

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    timer.cancel()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let maxChars = 32_768
                    let stdoutRaw = String(data: outData, encoding: .utf8) ?? ""
                    let stderrRaw = String(data: errData, encoding: .utf8) ?? ""
                    let stdout = stdoutRaw.count > maxChars ? String(stdoutRaw.prefix(maxChars)) + "\n…[truncated]" : stdoutRaw
                    let stderr = stderrRaw.count > maxChars ? String(stderrRaw.prefix(maxChars)) + "\n…[truncated]" : stderrRaw
                    let ok = !timedOut && proc.terminationStatus == 0
                    completion(ok, [
                        "exit_code": Int(proc.terminationStatus),
                        "timed_out": timedOut,
                        "stdout": stdout,
                        "stderr": stderr,
                    ])
                } catch {
                    timer.cancel()
                    completion(false, ["error": error.localizedDescription])
                }
            }
        }

        if !requireApproval || shellSessionApproved {
            execute()
            return
        }

        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = PalL10n.text("mac.shell.approval_title")
            alert.informativeText = trimmed
            alert.addButton(withTitle: PalL10n.text("mac.shell.approval_run"))
            alert.addButton(withTitle: PalL10n.text("mac.shell.approval_session"))
            alert.addButton(withTitle: PalL10n.text("mac.shell.approval_deny"))
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                execute()
            } else if resp == .alertSecondButtonReturn {
                shellSessionApproved = true
                execute()
            } else {
                completion(false, ["error": "user_denied"])
            }
        }
    }

    // MARK: - Shortcuts via URL Scheme (App Sandbox compatible)

    static func runShortcutViaURL(name: String, input: String?, completion: @escaping (Bool, [String: Any]) -> Void) {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        var queryItems = [URLQueryItem(name: "name", value: name)]
        if let input, !input.isEmpty {
            queryItems.append(URLQueryItem(name: "input", value: "text"))
            queryItems.append(URLQueryItem(name: "text", value: input))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            completion(false, ["error": "invalid_shortcut_url"])
            return
        }
        DispatchQueue.main.async {
            let opened = NSWorkspace.shared.open(url)
            completion(opened, ["ran": name, "via": "shortcuts_url", "opened": opened])
        }
    }
}

/// Управляет папками, к которым пользователь выдал доступ через NSOpenPanel (Security-Scoped Bookmarks).
/// Полностью совместимо с macOS App Sandbox и Mac App Store.
final class MacScopedFolderManager {
    static let shared = MacScopedFolderManager()
    private static let bookmarksKey = "PalMacAgain.scopedFolderBookmarks"

    private let lock = NSLock()
    private var bookmarks: [String: Data] = [:] // standardized path -> bookmark data

    private init() {
        loadBookmarks()
    }

    private func loadBookmarks() {
        guard let saved = UserDefaults.standard.dictionary(forKey: Self.bookmarksKey) as? [String: Data] else { return }
        lock.lock()
        bookmarks = saved
        lock.unlock()
    }

    private func persistBookmarksLocked() {
        UserDefaults.standard.set(bookmarks, forKey: Self.bookmarksKey)
    }

    func grantedFolderPaths() -> [String] {
        lock.lock()
        let paths = bookmarks.keys.sorted()
        lock.unlock()
        return paths
    }

    @discardableResult
    func addFolder(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        do {
            let options: URL.BookmarkCreationOptions = MacNativeCapabilities.isSandboxed ? [.withSecurityScope] : []
            let data = try standardized.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
            lock.lock()
            bookmarks[standardized.path] = data
            persistBookmarksLocked()
            lock.unlock()
            return true
        } catch {
            return false
        }
    }

    func removeFolder(path: String) {
        lock.lock()
        bookmarks.removeValue(forKey: path)
        persistBookmarksLocked()
        lock.unlock()
    }

    /// Разрешённые корни: ~/Downloads + все папки, выбранные пользователем.
    func allAllowedRoots() -> [[String: Any]] {
        var result: [[String: Any]] = []
        if let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            result.append(["path": dl.standardizedFileURL.path, "name": dl.lastPathComponent, "builtin": true])
        }
        for path in grantedFolderPaths() {
            let url = URL(fileURLWithPath: path)
            result.append(["path": path, "name": url.lastPathComponent, "builtin": false])
        }
        return result
    }

    /// Выполняет блок с активным security-scoped доступом для указанного пути (если он внутри Downloads или выданной папки).
    func withAccess<T>(to rawPath: String, _ work: (URL) throws -> T) -> Result<T, Error> {
        let expanded = (rawPath as NSString).expandingTildeInPath
        let targetURL = URL(fileURLWithPath: expanded).standardizedFileURL
        let targetPath = targetURL.path

        // 1. Проверяем встроенную папку Downloads
        if let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.standardizedFileURL {
            let dlPath = dl.path
            if targetPath == dlPath || targetPath.hasPrefix(dlPath + "/") {
                do {
                    return .success(try work(targetURL))
                } catch {
                    return .failure(error)
                }
            }
        }

        // 2. Ищем подходящий Security-Scoped Bookmark
        lock.lock()
        let match = bookmarks
            .sorted { $0.key.count > $1.key.count }
            .first { targetPath == $0.key || targetPath.hasPrefix($0.key + "/") }
        lock.unlock()

        guard let (rootPath, data) = match else {
            return .failure(NSError(
                domain: "PalMacAgain",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "folder_not_authorized: ask the user to add this folder in Pal Again Settings -> Folder access"]
            ))
        }

        do {
            var stale = false
            let options: URL.BookmarkResolutionOptions = MacNativeCapabilities.isSandboxed ? [.withSecurityScope] : []
            let rootURL = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
            let accessed = rootURL.startAccessingSecurityScopedResource()
            defer { if accessed { rootURL.stopAccessingSecurityScopedResource() } }
            if stale {
                _ = addFolder(rootURL)
            }
            _ = rootPath
            return .success(try work(targetURL))
        } catch {
            return .failure(error)
        }
    }
}
