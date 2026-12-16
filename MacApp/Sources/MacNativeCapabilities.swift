import AppKit
import ApplicationServices
import AVFoundation
import Contacts
import CoreAudio
import CoreGraphics
import CryptoKit
import EventKit
import Foundation
import IOKit.ps
import ScreenCaptureKit
import ServiceManagement
import UniformTypeIdentifiers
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

    enum PrivacyPane {
        case microphone
        case camera
        case bluetooth
        case filesAndFolders
        case screenCapture
        case accessibility
        case automation
        case localNetwork
        case calendar
        case reminders
        case contacts
        case notifications

        var anchor: String {
            switch self {
            case .microphone: return "Privacy_Microphone"
            case .camera: return "Privacy_Camera"
            case .bluetooth: return "Privacy_Bluetooth"
            case .filesAndFolders: return "Privacy_FilesAndFolders"
            case .screenCapture: return "Privacy_ScreenCapture"
            case .accessibility: return "Privacy_Accessibility"
            case .automation: return "Privacy_Automation"
            case .localNetwork: return "Privacy_LocalNetwork"
            case .calendar: return "Privacy_Calendars"
            case .reminders: return "Privacy_Reminders"
            case .contacts: return "Privacy_Contacts"
            case .notifications: return "Notifications"
            }
        }
    }

    /// Открывает точную панель конфиденциальности/уведомлений с учётом версии macOS (12 Monterey vs 13+ Ventura/Sonoma/Sequoia/Tahoe).
    static func openSystemSettings(for pane: PrivacyPane) {
        let primary: String
        let fallback: String
        if pane == .notifications {
            if #available(macOS 13.0, *) {
                primary = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
                fallback = "x-apple.systempreferences:com.apple.preference.notifications"
            } else {
                primary = "x-apple.systempreferences:com.apple.preference.notifications"
                fallback = "x-apple.systempreferences:com.apple.preference.security"
            }
        } else if #available(macOS 13.0, *) {
            primary = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane.anchor)"
            fallback = "x-apple.systempreferences:com.apple.preference.security?\(pane.anchor)"
        } else {
            primary = "x-apple.systempreferences:com.apple.preference.security?\(pane.anchor)"
            fallback = "x-apple.systempreferences:com.apple.preference.security"
        }
        if let url = URL(string: primary), NSWorkspace.shared.open(url) {
            return
        }
        if let url = URL(string: fallback) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Честная проверка статуса Automation (Apple Events) для System Events без показа диалога.
    static var automationPermissionStatus: MacPermissionStatus {
        guard !isSandboxed else { return .denied }
        var target = AEDesc()
        let bundleID = "com.apple.systemevents"
        let createErr = bundleID.withCString { cstr in
            AECreateDesc(DescType(typeApplicationBundleID), cstr, strlen(cstr), &target)
        }
        guard createErr == noErr else { return .notDetermined }
        defer { AEDisposeDesc(&target) }
        let status = AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false)
        switch status {
        case noErr:
            return .granted
        case OSStatus(errAEEventNotPermitted):
            return .denied
        default:
            // -1744 (errAEEventWouldRequireUserConsent) или -600 (procNotFound)
            return .notDetermined
        }
    }

    /// Запрос разрешения Automation (Apple Events) для System Events; при отказе вызывает completion(.denied).
    static func requestAutomationAccess(completion: @escaping (MacPermissionStatus) -> Void) {
        guard !isSandboxed else {
            DispatchQueue.main.async { completion(.denied) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var target = AEDesc()
            let bundleID = "com.apple.systemevents"
            let createErr = bundleID.withCString { cstr in
                AECreateDesc(DescType(typeApplicationBundleID), cstr, strlen(cstr), &target)
            }
            guard createErr == noErr else {
                DispatchQueue.main.async { completion(.notDetermined) }
                return
            }
            defer { AEDisposeDesc(&target) }
            // Убеждаемся, что System Events запущен (иначе AEDeterminePermissionToAutomateTarget может вернуть procNotFound)
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: nil)
                Thread.sleep(forTimeInterval: 0.4)
            }
            let status = AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, true)
            let mapped: MacPermissionStatus
            switch status {
            case noErr: mapped = .granted
            case OSStatus(errAEEventNotPermitted): mapped = .denied
            default: mapped = .notDetermined
            }
            DispatchQueue.main.async { completion(mapped) }
        }
    }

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

    /// Делает одно фото с веб-камеры Mac (`AVCaptureSession` + `AVCapturePhotoOutput`),
    /// сжимает в JPEG (≤ 1.8 МБ) и возвращает данные для отправки Muse.
    static func captureCameraPhotoJPEG(completion: @escaping (Result<Data, Error>) -> Void) {
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        switch auth {
        case .denied, .restricted:
            completion(.failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "camera_permission_denied"])))
            return
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.captureCameraPhotoJPEG(completion: completion)
                } else {
                    completion(.failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "camera_permission_denied"])))
                }
            }
            return
        case .authorized:
            break
        @unknown default:
            break
        }
        MacCameraSnapSession.capture(completion: completion)
    }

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
        let standardized = url.resolvingSymlinksInPath().standardizedFileURL
        do {
            let options: URL.BookmarkCreationOptions = MacNativeCapabilities.isSandboxed ? [.withSecurityScope] : []
            // Создаём bookmark именно из оригинального URL от NSOpenPanel (он несёт powerbox security-scope токен).
            let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
            lock.lock()
            bookmarks[standardized.path] = data
            persistBookmarksLocked()
            lock.unlock()
            return true
        } catch {
            return false
        }
    }

    /// Реальный домашний каталог пользователя (например /Users/exrector), даже внутри App Sandbox,
    /// где NSHomeDirectory() указывает внутрь ~/Library/Containers/.../Data.
    var hasGrantedDownloadsBookmark: Bool {
        let target = normalizeForComparison(
            URL(fileURLWithPath: Self.realUserHomeDirectory())
                .appendingPathComponent("Downloads", isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
                .path
        )
        return grantedFolderPaths().contains { path in
            let norm = normalizeForComparison(
                URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
            )
            return norm == target || target.hasPrefix(norm + "/")
        }
    }

    static func realUserHomeDirectory() -> String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir)
        }
        return NSHomeDirectory()
    }

    private func realUserHomeDirectory() -> String {
        Self.realUserHomeDirectory()
    }

    private func expandRealTilde(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("file://"),
           let fileURL = URL(string: trimmed),
           fileURL.isFileURL {
            return fileURL.path
        }
        if trimmed == "~" {
            return realUserHomeDirectory()
        }
        if trimmed.hasPrefix("~/") {
            return realUserHomeDirectory() + String(trimmed.dropFirst(1))
        }
        return (trimmed as NSString).expandingTildeInPath
    }

    /// Нормализация пути для кросс-языкового и регистронезависимого сравнения (APFS NFC/NFD, кириллица, CJK, диакритика).
    private func normalizeForComparison(_ path: String) -> String {
        var s = path.precomposedStringWithCanonicalMapping
        while s.count > 1 && s.hasSuffix("/") {
            s.removeLast()
        }
        return s.lowercased()
    }

    private func isPath(_ target: String, inside root: String) -> Bool {
        let t = normalizeForComparison(target)
        let r = normalizeForComparison(root)
        if r == "/" { return t.hasPrefix("/") }
        return t == r || t.hasPrefix(r + "/")
    }

    func removeFolder(path: String) {
        lock.lock()
        bookmarks.removeValue(forKey: path)
        persistBookmarksLocked()
        lock.unlock()
    }

    /// Реальный путь к папке Downloads пользователя (с раскрытием симлинка контейнера App Sandbox).
    func resolvedDownloadsURL() -> URL? {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?
            .resolvingSymlinksInPath()
            .standardizedFileURL
    }

    /// Разрешённые корни: все выбранные пользователем папки + ~/Downloads (без дублей, с локализованным display_name).
    func allAllowedRoots() -> [[String: Any]] {
        var result: [[String: Any]] = []
        var seen: Set<String> = []
        for path in grantedFolderPaths() {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            let key = normalizeForComparison(resolved.path)
            if seen.insert(key).inserted {
                result.append([
                    "path": resolved.path,
                    "name": resolved.lastPathComponent,
                    "display_name": FileManager.default.displayName(atPath: resolved.path),
                    "builtin": false
                ])
            }
        }
        if let dl = resolvedDownloadsURL() {
            let key = normalizeForComparison(dl.path)
            if seen.insert(key).inserted {
                result.append([
                    "path": dl.path,
                    "name": dl.lastPathComponent,
                    "display_name": FileManager.default.displayName(atPath: dl.path),
                    "builtin": true
                ])
            }
        }
        return result
    }

    /// Выполняет блок с доступом к папке Downloads: сначала через Security-Scoped Bookmark (если пользователь выдал её в настройках), затем через встроенный entitlement.
    func withDownloadsAccess<T>(_ work: (URL) throws -> T) -> Result<T, Error> {
        guard let rawDL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            return .failure(NSError(domain: "PalMacAgain", code: 404, userInfo: [NSLocalizedDescriptionKey: "downloads_unavailable"]))
        }
        let resolvedDL = rawDL.resolvingSymlinksInPath().standardizedFileURL
        if let res = tryWithBookmark(for: resolvedDL, work) {
            return res
        }
        do {
            return .success(try work(resolvedDL))
        } catch {
            return .failure(error)
        }
    }

    private func tryWithBookmark<T>(for resolvedTarget: URL, _ work: (URL) throws -> T) -> Result<T, Error>? {
        let targetPath = resolvedTarget.path
        lock.lock()
        let snapshot = bookmarks
        lock.unlock()

        let match = snapshot
            .map { (URL(fileURLWithPath: $0.key).resolvingSymlinksInPath().standardizedFileURL.path, $0.value) }
            .sorted { $0.0.count > $1.0.count }
            .first { isPath(targetPath, inside: $0.0) }

        guard let (_, data) = match else { return nil }
        do {
            var stale = false
            let options: URL.BookmarkResolutionOptions = MacNativeCapabilities.isSandboxed ? [.withSecurityScope] : []
            let rootURL = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
            let accessed = rootURL.startAccessingSecurityScopedResource()
            defer { if accessed { rootURL.stopAccessingSecurityScopedResource() } }
            if stale {
                _ = addFolder(rootURL)
            }
            // Если запрашивается сам корень — передаём именно resolved rootURL с активным scope.
            let rootResolvedPath = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
            let effectiveURL = (normalizeForComparison(targetPath) == normalizeForComparison(rootResolvedPath)) ? rootURL : resolvedTarget
            return .success(try work(effectiveURL))
        } catch {
            return .failure(error)
        }
    }

    /// Выполняет блок с активным security-scoped доступом для указанного пути (если он внутри выданной папки или Downloads).
    func withAccess<T>(to rawPath: String, _ work: (URL) throws -> T) -> Result<T, Error> {
        let expanded = expandRealTilde(rawPath)
        let targetURL = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL
        let targetPath = targetURL.path

        // 1. Сначала ищем подходящий Security-Scoped Bookmark (работает для любых папок, языков, дисков и ~/Downloads)
        if let bookmarkedResult = tryWithBookmark(for: targetURL, work) {
            return bookmarkedResult
        }

        // 2. Затем проверяем встроенную папку Downloads
        if let dl = resolvedDownloadsURL(), isPath(targetPath, inside: dl.path) {
            do {
                return .success(try work(targetURL))
            } catch {
                return .failure(error)
            }
        }

        return .failure(NSError(
            domain: "PalMacAgain",
            code: 403,
            userInfo: [NSLocalizedDescriptionKey: "folder_not_authorized: ask the user to add this folder in Pal Again Settings -> Folder access"]
        ))
    }
}

/// Временное хранилище больших файлов (любых расширений и размеров), перетащенных на орб,
/// для передачи на Muse VM без потерь чанками через команду `file.read_chunk` (≤ 160 КБ/чанк,
/// чтобы укладываться в лимит 256 КБ на один `link.result` в протоколе Muse).
final class MacDroppedTransferStore {
    struct Entry {
        let id: String
        let filename: String
        let mimeType: String
        let localURL: URL
        let totalBytes: Int
        let sha256: String
        let createdAt: Date
    }

    static let shared = MacDroppedTransferStore()
    static let maxChunkBytes = 163_840 // 160 KB raw -> ~218 KB base64 (< 256 KB MAX_CONTROL_MESSAGE_BYTES)
    static let defaultChunkBytes = 131_072 // 128 KB raw

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var counter = 0

    private init() {}

    func register(sourceURL: URL) throws -> Entry {
        let filename = sourceURL.lastPathComponent
        let extType = UTType(filenameExtension: sourceURL.pathExtension)
        let mimeType = extType?.preferredMIMEType ?? "application/octet-stream"

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PalTransfers", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        lock.lock()
        counter += 1
        let id = "drop-\(counter)"
        lock.unlock()

        let destURL = dir.appendingPathComponent("\(id)-\(filename)")
        if FileManager.default.fileExists(atPath: destURL.path) {
            try? FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        // Потоковый подсчёт SHA-256 и размера (не грузим 100 МБ файл целиком в RAM)
        let handle = try FileHandle(forReadingFrom: destURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total = 0
        while true {
            let chunk = try handle.read(upToCount: 512 * 1024) ?? Data()
            if chunk.isEmpty { break }
            total += chunk.count
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()

        let entry = Entry(
            id: id,
            filename: filename,
            mimeType: mimeType,
            localURL: destURL,
            totalBytes: total,
            sha256: digest,
            createdAt: Date()
        )

        lock.lock()
        entries[id] = entry
        order.append(id)
        // Храним максимум 8 последних больших файлов, чтобы не копить мусор в tmp
        while order.count > 8 {
            let oldest = order.removeFirst()
            if let removed = entries.removeValue(forKey: oldest) {
                try? FileManager.default.removeItem(at: removed.localURL)
            }
        }
        lock.unlock()
        return entry
    }

    func listTransfers() -> [[String: Any]] {
        lock.lock()
        let snapshot = order.compactMap { entries[$0] }
        lock.unlock()
        let fmt = ISO8601DateFormatter()
        return snapshot.map { e in
            [
                "transfer_id": e.id,
                "filename": e.filename,
                "mime_type": e.mimeType,
                "total_bytes": e.totalBytes,
                "sha256": e.sha256,
                "created_at": fmt.string(from: e.createdAt),
            ]
        }
    }

    func readChunk(transferID: String, offset: Int, length: Int) -> Result<[String: Any], Error> {
        lock.lock()
        let entry = entries[transferID]
        lock.unlock()
        guard let entry else {
            return .failure(NSError(domain: "PalMacAgain", code: 404, userInfo: [NSLocalizedDescriptionKey: "transfer_not_found"]))
        }
        let safeOffset = max(0, min(offset, entry.totalBytes))
        let safeLen = max(1, min(Self.maxChunkBytes, length))
        do {
            let handle = try FileHandle(forReadingFrom: entry.localURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(safeOffset))
            let data = try handle.read(upToCount: safeLen) ?? Data()
            let nextOffset = safeOffset + data.count
            return .success([
                "transfer_id": entry.id,
                "filename": entry.filename,
                "mime_type": entry.mimeType,
                "offset": safeOffset,
                "read_bytes": data.count,
                "next_offset": nextOffset,
                "total_bytes": entry.totalBytes,
                "has_more": nextOffset < entry.totalBytes,
                "sha256": entry.sha256,
                "data_b64": data.base64EncodedString(),
            ])
        } catch {
            return .failure(error)
        }
    }
}

/// Одноразовая безопасная сессия снимка с веб-камеры Mac (`camera.capture`), совместимая с App Sandbox.
private final class MacCameraSnapSession: NSObject, AVCapturePhotoCaptureDelegate {
    private static let queue = DispatchQueue(label: "com.exrector.PalAgain.cameraSnap")
    private static var active: MacCameraSnapSession?

    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var completion: ((Result<Data, Error>) -> Void)?
    private var finished = false

    static func capture(completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            if active != nil {
                completion(.failure(NSError(domain: "PalMacAgain", code: 409, userInfo: [NSLocalizedDescriptionKey: "camera_busy"])))
                return
            }
            let snap = MacCameraSnapSession(completion: completion)
            active = snap
            snap.start()
        }
    }

    private init(completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
    }

    private func start() {
        guard let device = AVCaptureDevice.default(for: .video) else {
            finish(.failure(NSError(domain: "PalMacAgain", code: 404, userInfo: [NSLocalizedDescriptionKey: "camera_unavailable"])))
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration()
                finish(.failure(NSError(domain: "PalMacAgain", code: 500, userInfo: [NSLocalizedDescriptionKey: "camera_session_failed"])))
                return
            }
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()

            // Небольшая пауза 0.45 с на автоэкспозицию веб-камеры, чтобы кадр не был чёрным
            Self.queue.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, !self.finished else { return }
                let settings = AVCapturePhotoSettings()
                self.output.capturePhoto(with: settings, delegate: self)
            }
            // Страховочный таймаут 8 с
            Self.queue.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                guard let self, !self.finished else { return }
                self.finish(.failure(NSError(domain: "PalMacAgain", code: 408, userInfo: [NSLocalizedDescriptionKey: "camera_timeout"])))
            }
        } catch {
            finish(.failure(error))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        Self.queue.async { [weak self] in
            guard let self else { return }
            if let error {
                self.finish(.failure(error))
                return
            }
            guard let rawData = photo.fileDataRepresentation(),
                  let jpeg = Self.compressToJPEG(rawData, maxBytes: 1_800_000) else {
                self.finish(.failure(NSError(domain: "PalMacAgain", code: 500, userInfo: [NSLocalizedDescriptionKey: "camera_encode_failed"])))
                return
            }
            self.finish(.success(jpeg))
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        guard !finished else { return }
        finished = true
        if session.isRunning {
            session.stopRunning()
        }
        let cb = completion
        completion = nil
        Self.active = nil
        cb?(result)
    }

    private static func compressToJPEG(_ data: Data, maxBytes: Int) -> Data? {
        guard let img = NSImage(data: data),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let srcW = CGFloat(cg.width)
        let srcH = CGFloat(cg.height)
        let scale = min(1.0, 1600.0 / max(srcW, srcH))
        let dstW = max(1, Int((srcW * scale).rounded()))
        let dstH = max(1, Int((srcH * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: dstW, pixelsHigh: dstH,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: dstW, height: dstH), from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        for q in [0.82, 0.65, 0.45] {
            if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: q]),
               jpeg.count <= maxBytes {
                return jpeg
            }
        }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.35])
    }
}

// MARK: - Extended macOS Native Capabilities (App Store Sandbox + GitHub Direct)

extension MacNativeCapabilities {
    /// Список запущенных пользовательских приложений (`app.list` — работает в App Sandbox).
    static func listRunningApps() -> [[String: Any]] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            .map { app in
                [
                    "name": app.localizedName ?? "",
                    "bundle_id": app.bundleIdentifier ?? "",
                    "pid": app.processIdentifier,
                    "is_active": app.isActive,
                    "is_hidden": app.isHidden,
                ]
            }
    }

    /// Открыть или активировать приложение по имени или bundle ID (`app.open` — работает в App Sandbox).
    static func openApp(nameOrBundleID: String, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        let query = nameOrBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            completion(.failure(NSError(domain: "PalMacAgain", code: 400, userInfo: [NSLocalizedDescriptionKey: "missing_app_name"])))
            return
        }
        DispatchQueue.main.async {
            // 1. Проверяем уже запущенные приложения (активируем мгновенно)
            let lower = query.lowercased()
            if let running = NSWorkspace.shared.runningApplications.first(where: {
                ($0.bundleIdentifier?.lowercased() == lower)
                    || ($0.localizedName?.lowercased() == lower)
            }) {
                running.unhide()
                let ok = running.activate(options: [.activateIgnoringOtherApps])
                completion(.success([
                    "opened": ok,
                    "already_running": true,
                    "name": running.localizedName ?? query,
                    "bundle_id": running.bundleIdentifier ?? ""
                ]))
                return
            }

            // 2. Ищем URL приложения по bundle ID или в стандартных папках Applications
            var targetURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query)
            if targetURL == nil {
                let candidateNames = query.hasSuffix(".app") ? [query] : ["\(query).app"]
                let searchDirs = [
                    "/Applications",
                    "/System/Applications",
                    "/System/Applications/Utilities",
                    (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
                ]
                outer: for dir in searchDirs {
                    for appName in candidateNames {
                        let path = (dir as NSString).appendingPathComponent(appName)
                        if FileManager.default.fileExists(atPath: path) {
                            targetURL = URL(fileURLWithPath: path)
                            break outer
                        }
                    }
                }
            }

            guard let appURL = targetURL else {
                completion(.failure(NSError(domain: "PalMacAgain", code: 404, userInfo: [NSLocalizedDescriptionKey: "app_not_found: \(query)"])))
                return
            }

            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { app, error in
                if let error {
                    completion(.failure(error))
                } else {
                    completion(.success([
                        "opened": true,
                        "name": app?.localizedName ?? appURL.deletingPathExtension().lastPathComponent,
                        "bundle_id": app?.bundleIdentifier ?? ""
                    ]))
                }
            }
        }
    }

    /// Корректно закрыть приложение (`app.quit` — только Direct Edition).
    static func quitApp(nameOrBundleID: String) -> Result<[String: Any], Error> {
        guard !isSandboxed else {
            return .failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "direct_edition_only"]))
        }
        let lower = nameOrBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else {
            return .failure(NSError(domain: "PalMacAgain", code: 400, userInfo: [NSLocalizedDescriptionKey: "missing_app_name"]))
        }
        guard let target = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && (
                ($0.bundleIdentifier?.lowercased() == lower)
                || ($0.localizedName?.lowercased() == lower)
            )
        }) else {
            return .failure(NSError(domain: "PalMacAgain", code: 404, userInfo: [NSLocalizedDescriptionKey: "app_not_running: \(nameOrBundleID)"]))
        }
        let ok = target.terminate()
        return .success(["terminated": ok, "name": target.localizedName ?? nameOrBundleID, "bundle_id": target.bundleIdentifier ?? ""])
    }

    /// Информация о подключённых мониторах (`display.info` — работает в App Sandbox).
    static func displayInfo() -> [String: Any] {
        let mainScreen = NSScreen.main
        let screens: [[String: Any]] = NSScreen.screens.enumerated().map { idx, s in
            [
                "index": idx,
                "name": s.localizedName,
                "is_main": s == mainScreen,
                "width": Int(s.frame.width),
                "height": Int(s.frame.height),
                "visible_width": Int(s.visibleFrame.width),
                "visible_height": Int(s.visibleFrame.height),
                "scale": s.backingScaleFactor
            ]
        }
        return ["count": screens.count, "displays": screens]
    }

    /// Список аудиоустройств ввода/вывода и активные по умолчанию (`audio.devices` — CoreAudio, работает в App Sandbox).
    static func audioDevicesInfo() -> [String: Any] {
        var propAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize) == noErr else {
            return ["inputs": [], "outputs": []]
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propAddress, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return ["inputs": [], "outputs": []]
        }

        let defaultInput = defaultAudioDeviceID(isInput: true)
        let defaultOutput = defaultAudioDeviceID(isInput: false)

        var inputs: [[String: Any]] = []
        var outputs: [[String: Any]] = []

        for id in deviceIDs {
            let name = audioDeviceName(id) ?? "Device \(id)"
            let inCh = audioChannelCount(id, isInput: true)
            let outCh = audioChannelCount(id, isInput: false)
            if inCh > 0 {
                inputs.append(["id": id, "name": name, "channels": inCh, "is_default": id == defaultInput])
            }
            if outCh > 0 {
                outputs.append(["id": id, "name": name, "channels": outCh, "is_default": id == defaultOutput])
            }
        }
        return ["inputs": inputs, "outputs": outputs]
    }

    private static func defaultAudioDeviceID(isInput: Bool) -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        return devID
    }

    private static func audioDeviceName(_ id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr else { return nil }
        return name as String
    }

    private static func audioChannelCount(_ id: AudioDeviceID, isInput: Bool) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = raw.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// Список видимых окон на экране (`window.list` — только Direct Edition).
    static func listVisibleWindows(limit: Int = 30) -> Result<[[String: Any]], Error> {
        guard !isSandboxed else {
            return .failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "direct_edition_only"]))
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return .success([])
        }
        var result: [[String: Any]] = []
        for win in list {
            let layer = (win[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }
            let owner = (win[kCGWindowOwnerName as String] as? String) ?? ""
            let title = (win[kCGWindowName as String] as? String) ?? ""
            let bounds = win[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let w = (bounds["Width"] as? Double) ?? 0
            let h = (bounds["Height"] as? Double) ?? 0
            guard w >= 50, h >= 50 else { continue }
            result.append([
                "app": owner,
                "title": title,
                "width": Int(w),
                "height": Int(h)
            ])
            if result.count >= limit { break }
        }
        return .success(result)
    }

    /// Выполнение AppleScript через `osascript` с подтверждением пользователя (`applescript.run` — только Direct Edition).
    static func runAppleScript(_ script: String, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard !isSandboxed else {
            completion(.failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "direct_edition_only"])))
            return
        }
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(.failure(NSError(domain: "PalMacAgain", code: 400, userInfo: [NSLocalizedDescriptionKey: "empty_script"])))
            return
        }
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "AppleScript (Muse)"
            alert.informativeText = String(trimmed.prefix(500))
            alert.addButton(withTitle: PalL10n.text("mac.system_run.allow_once"))
            alert.addButton(withTitle: PalL10n.text("mac.system_run.deny"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else {
                completion(.failure(NSError(domain: "PalMacAgain", code: 403, userInfo: [NSLocalizedDescriptionKey: "user_denied"])))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", trimmed]
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    completion(.success([
                        "exit_code": proc.terminationStatus,
                        "stdout": String(stdout.prefix(16_384)),
                        "stderr": String(stderr.prefix(8_192))
                    ]))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }
}

/// Менеджер локальных таймеров macOS (`timer.set`, `timer.list`, `timer.cancel` — работает в App Sandbox).
final class MacTimerManager {
    static let shared = MacTimerManager()

    struct ActiveTimer {
        let id: String
        let label: String
        let firesAt: Date
        let workItem: DispatchWorkItem
    }

    private let lock = NSLock()
    private var timers: [String: ActiveTimer] = [:]
    var onTimerFired: ((_ label: String) -> Void)?

    private init() {}

    func setTimer(seconds: Int, label: String) -> [String: Any] {
        let clamped = max(1, min(86_400, seconds))
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Timer" : label
        let id = "tmr-\(UUID().uuidString.prefix(6).lowercased())"
        let firesAt = Date().addingTimeInterval(TimeInterval(clamped))

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let expired = self.timers.removeValue(forKey: id)
            self.lock.unlock()
            guard let expired else { return }
            DispatchQueue.main.async {
                NSSound(named: NSSound.Name("Glass"))?.play()
                MacNativeCapabilities.sendNotification(title: "Pal Again", body: "⏰ \(expired.label)", subtitle: nil) { _, _ in }
                self.onTimerFired?(expired.label)
            }
        }

        lock.lock()
        timers[id] = ActiveTimer(id: id, label: cleanLabel, firesAt: firesAt, workItem: item)
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + TimeInterval(clamped), execute: item)
        return [
            "id": id,
            "label": cleanLabel,
            "seconds": clamped,
            "fires_at": ISO8601DateFormatter().string(from: firesAt)
        ]
    }

    func listTimers() -> [[String: Any]] {
        let now = Date()
        let fmt = ISO8601DateFormatter()
        lock.lock()
        let snapshot = Array(timers.values).sorted { $0.firesAt < $1.firesAt }
        lock.unlock()
        return snapshot.map { t in
            [
                "id": t.id,
                "label": t.label,
                "remaining_seconds": max(0, Int(t.firesAt.timeIntervalSince(now).rounded())),
                "fires_at": fmt.string(from: t.firesAt)
            ]
        }
    }

    func cancelTimer(id: String) -> Bool {
        lock.lock()
        let removed = timers.removeValue(forKey: id)
        lock.unlock()
        removed?.workItem.cancel()
        return removed != nil
    }
}
