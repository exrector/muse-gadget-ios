import AppKit
import Contacts
import CoreGraphics
import EventKit
import Foundation
import IOKit.ps
import ServiceManagement
import UserNotifications

/// Нативные сервисы macOS для команд Muse и автозапуска приложения.
enum MacNativeCapabilities {
    private static let eventStore = EKEventStore()
    private static let contactStore = CNContactStore()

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
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("pal-screen-\(UUID().uuidString).jpg")
            defer { try? FileManager.default.removeItem(at: tmpURL) }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-m", "-t", "jpg", tmpURL.path]
            do {
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0,
                      let raw = try? Data(contentsOf: tmpURL),
                      !raw.isEmpty else {
                    completion(.failure(NSError(domain: "PalMacAgain", code: 500, userInfo: [NSLocalizedDescriptionKey: "capture_failed"])))
                    return
                }
                if raw.count <= maxBytes {
                    completion(.success(raw))
                    return
                }
                // Сжимаем до ≤ 1600 px, если скриншот Retina больше 2 МБ
                guard let image = NSImage(data: raw),
                      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    completion(.failure(NSError(domain: "PalMacAgain", code: 413, userInfo: [NSLocalizedDescriptionKey: "capture_too_large"])))
                    return
                }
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
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSGraphicsContext.current?.imageInterpolation = .high
                image.draw(in: NSRect(x: 0, y: 0, width: dstW, height: dstH), from: .zero, operation: .copy, fraction: 1.0)
                NSGraphicsContext.restoreGraphicsState()

                for q in [0.78, 0.58, 0.40] {
                    if let compressed = rep.representation(using: .jpeg, properties: [.compressionFactor: q]),
                       compressed.count <= maxBytes {
                        completion(.success(compressed))
                        return
                    }
                }
                completion(.failure(NSError(domain: "PalMacAgain", code: 413, userInfo: [NSLocalizedDescriptionKey: "capture_too_large"])))
            } catch {
                completion(.failure(error))
            }
        }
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
}
