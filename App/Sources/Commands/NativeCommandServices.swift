import AudioToolbox
@preconcurrency import AVFoundation
import CoreHaptics
import CoreLocation
import CoreMotion
import EventKit
import Darwin
import Foundation
import ImageIO
import UIKit
import UserNotifications

/// Retained, bounded implementations for commands that touch native iOS services.
/// Permission prompts remain an explicit UI responsibility; remote invocations fail closed.
final class NativeCommandServices {
    /// The newest connection events, for `device.health`.
    var connectivityEvents: (() -> [[String: Any]])?
    var connectivityHistory: (() -> [String: Any])?
    private let permissions: PermissionCenter
    /// Call state is owned by MuseAppModel. These closures let protocol commands use
    /// the same live call instance as the UI and Hey Muse.
    var onRemoteStartCall: (() -> Bool)?
    var onRemoteHangUp: (() -> Bool)?
    var onRemoteSetCallMuted: ((Bool) -> Bool)?
    var callStatusProvider: (() -> [String: Any])?
    /// Called on the main queue with the captured JPEG when `camera.capture` succeeds.
    var onCameraPhotoCaptured: ((Data) -> Void)?
    var prepareLocalPhotoCapture: ((@escaping (@escaping ()->Void)->Void)->Void)?
    private let speech: NativeSpeechService
    private let museSpeech: NativeMuseSpeechService
    /// Parked until the server supports dependable multilingual synthesis.
    /// Keep the transport and playback implementation for future validation,
    /// but never invoke it or substitute a different voice while disabled.
    static let nativeMuseVoiceEnabled = false
    var museSpeechProvider: ((String, @escaping (Result<Data, Error>) -> Void) -> Void)?
    private let haptics = NativeHapticService()
    private let location = NativeLocationService()
    private let motion = NativeMotionService()
    private let barometer = NativeBarometerService()
    private let pedometer = NativePedometerService()
    private let camera = NativeCameraService()
    private let recorder: NativeVoiceRecorderService
    private let eventStore = EKEventStore()

    init(permissions: PermissionCenter) {
        self.permissions = permissions
        let audioActivity = NativeAudioActivity()
        speech = NativeSpeechService(activity: audioActivity)
        museSpeech = NativeMuseSpeechService(activity: audioActivity)
        recorder = NativeVoiceRecorderService(activity: audioActivity)
    }

    /// A bounded, privacy-safe health report. iOS does not expose processes, arbitrary files,
    /// SMART data or the other host-wide diagnostics available to the Linux gadget.
    func deviceHealth() -> [String: Any] {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let batteryLevel = UIDevice.current.batteryLevel
        let fileSystem = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        let process = ProcessInfo.processInfo
        let permissions = Dictionary(uniqueKeysWithValues: AppPermission.allCases.map {
            ($0.healthKey, self.permissions.status(for: $0).healthValue)
        })
        let brightness = min(max(Double(UIScreen.main.brightness), 0), 1)
        return [
            "system": UIDevice.current.systemName,
            "system_version": UIDevice.current.systemVersion,
            "model": UIDevice.current.model,
            "model_identifier": Self.modelIdentifier(),
            "battery_percent": batteryLevel < 0 ? NSNull() : Int((batteryLevel * 100).rounded()),
            "battery_state": Self.batteryState(UIDevice.current.batteryState),
            "charging": Self.charging(UIDevice.current.batteryState),
            "low_power_mode": process.isLowPowerModeEnabled,
            "thermal_state": Self.thermalState(process.thermalState),
            "device_uptime_seconds": Int(process.systemUptime),
            "storage_free_bytes": fileSystem?[.systemFreeSize] as? Int64 ?? NSNull(),
            "storage_total_bytes": fileSystem?[.systemSize] as? Int64 ?? NSNull(),
            "screen_brightness_percent": Int((brightness * 100).rounded()),
            "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            "app_build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            "foreground": UIApplication.shared.applicationState == .active,
            "permissions": permissions,
            "call": callStatusProvider?() ?? ["in_call": false],
            "connectivity_events": connectivityEvents?() ?? [],
            "connectivity_history": connectivityHistory?() ?? [:]
        ]
    }

    private static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        var machine = info.machine
        let byteCount = MemoryLayout.size(ofValue: machine)
        return withUnsafePointer(to: &machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: byteCount) {
                String(cString: $0)
            }
        }
    }

    private static func batteryState(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .unknown: return "unknown"
        case .unplugged: return "unplugged"
        case .charging: return "charging"
        case .full: return "full"
        @unknown default: return "unknown"
        }
    }

    private static func charging(_ state: UIDevice.BatteryState) -> Any {
        switch state {
        case .charging, .full: return true
        case .unplugged: return false
        case .unknown: return NSNull()
        @unknown default: return NSNull()
        }
    }

    private static func thermalState(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func locationFailure(_ error: Error) -> CommandResult {
        let failure = error as NSError
        return CommandResult(success: false, value: [
            "error": "location_failed",
            "error_domain": failure.domain,
            "error_code": failure.code
        ])
    }

    func speak(text: String, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            self.speech.speak(text: text, completion: completion)
        }
    }

    /// A separate native Muse-voice path. No chat turn and no Apple synthesis
    /// fallback. The caller owns the explicit user request and its lifecycle.
    func playMuseVoice(text: String, id: UUID, progress: @escaping (String) -> Void,
                       completion: @escaping (CommandResult) -> Void) {
        playMuseVoice(parts: [text], id: id, progress: progress, completion: completion)
    }

    /// Preload all requested parts before starting any audio, then play them
    /// on one device clock. Used only by the explicit comparison experiment.
    func playMuseVoice(parts: [String], id: UUID, progress: @escaping (String) -> Void,
                       completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.nativeMuseVoiceEnabled else {
                Self.deliver(.failure("muse_voice_unavailable"), to: completion)
                return
            }
            guard Self.requireForeground(completion) else { return }
            guard let provider = self.museSpeechProvider else {
                Self.deliver(.failure("muse_voice_unavailable"), to: completion); return
            }
            self.museSpeech.start(parts: parts, id: id, allowed: { [weak self] in
                guard let self else { return false }
                return UIApplication.shared.applicationState == .active &&
                    self.callStatusProvider?()["in_call"] as? Bool != true &&
                    MuseAudioSessionCoordinator.shared.activeHighestLease != .call
            }, provider: provider, progress: progress, completion: completion)
        }
    }

    func stopMuseVoice(id: UUID) {
        onMain { self.museSpeech.stop(id: id) }
    }

    func cancelMuseVoiceForCall() {
        onMain { self.museSpeech.cancelForCall() }
    }

    /// Stops only the specific locally requested utterance, never a later command's speech.
    func stopSpeech(id: String) {
        onMain { self.speech.stop(id: id) }
    }

    func setBrightness(_ level: Double, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            let previous = Double(UIScreen.main.brightness)
            UIScreen.main.brightness = CGFloat(level)
            NotificationCenter.default.post(name: .museBrightnessChanged, object: nil)
            completion(CommandResult(success: true, value: ["level": level, "previous_level": previous]))
        }
    }

    func showCard(_ card: MuseCard?, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            NotificationCenter.default.post(name: .museCardChanged, object: card)
            completion(CommandResult(success: true, value: ["displayed": card != nil]))
        }
    }

    func setTorch(on: Bool, level: Double, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            guard let device = AVCaptureDevice.default(for: .video), device.hasTorch, device.isTorchAvailable else {
                completion(.failure("torch_unavailable"))
                return
            }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if on {
                    try device.setTorchModeOn(level: Float(level))
                } else {
                    device.torchMode = .off
                }
                completion(CommandResult(success: true, value: ["on": on]))
            } catch {
                completion(.failure("torch_failed"))
            }
        }
    }

    func playHaptic(completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            switch MuseHapticRoute.current {
            case .impactGenerator:
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                completion(CommandResult(success: true, value: ["played": true, "method": "impact_generator"]))
            case .systemVibration:
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                completion(CommandResult(success: true, value: ["played": true, "method": "system_vibration"]))
            case .unavailable:
                completion(.failure("haptics_unavailable"))
            }
        }
    }

    func playHapticPattern(
        _ pattern: MuseHapticPattern,
        intensity: Double,
        completion: @escaping (CommandResult) -> Void
    ) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            self.haptics.play(pattern, intensity: intensity, completion: completion)
        }
    }

    func currentLocation(completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.location, completion: completion) else { return }
            self.location.request(completion: completion)
        }
    }

    private let motionEnvironment = PalMotionEnvironment()
    func environmentSnapshot(completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.motion, completion: completion) else { return }
            self.motionEnvironment.read(completion)
        }
    }

    func motionSnapshot(completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.motion, completion: completion) else { return }
            self.motion.snapshot(completion: completion)
        }
    }

    func motionSample(_ request: MuseMotionSampleRequest, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.motion, completion: completion) else { return }
            self.motion.sample(request, completion: completion)
        }
    }

    func motionSteps(_ request: MuseStepSampleRequest, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.motion, completion: completion) else { return }
            self.pedometer.sample(request, completion: completion)
        }
    }

    func motionBarometer(completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            self.barometer.snapshot(completion: completion)
        }
    }

    func setClipboard(_ text: String, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            guard !text.isEmpty, text.count <= 16_384 else {
                completion(.failure("invalid_text"))
                return
            }
            UIPasteboard.general.string = text
            completion(CommandResult(success: true, value: ["set": true, "characters": text.count]))
        }
    }

    func scheduleNotification(id: String, title: String, body: String, delaySeconds: TimeInterval, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion) else { return }
            guard self.permissions.status(for: .notifications) == .granted else {
                completion(.failure("permission_required"))
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delaySeconds, repeats: false)
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                DispatchQueue.main.async {
                    if error != nil { completion(.failure("notification_failed")) }
                    else { completion(CommandResult(success: true, value: ["scheduled": true, "id": id, "delay_seconds": delaySeconds])) }
                }
            }
        }
    }

    func calendarUpcoming(days: Int, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion), self.requirePermission(.calendar, completion: completion) else { return }
            let start = Date()
            let end = Calendar.current.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(86_400)
            let predicate = self.eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
            let events = self.eventStore.events(matching: predicate).sorted { $0.startDate < $1.startDate }.prefix(100).map {
                self.eventValue($0)
            }
            completion(CommandResult(success: true, value: ["events": Array(events), "from": Self.iso8601(start), "to": Self.iso8601(end)]))
        }
    }

    func calendarCreate(title: String, start: Date, end: Date, location: String?, notes: String?, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion), self.requirePermission(.calendar, completion: completion) else { return }
            guard end > start, let calendar = self.eventStore.defaultCalendarForNewEvents else {
                completion(.failure("calendar_unavailable")); return
            }
            let event = EKEvent(eventStore: self.eventStore)
            event.title = title
            event.startDate = start
            event.endDate = end
            event.calendar = calendar
            event.location = location
            event.notes = notes
            do {
                try self.eventStore.save(event, span: .thisEvent)
                completion(CommandResult(success: true, value: ["created": true, "id": event.eventIdentifier ?? "", "event": self.eventValue(event)]))
            } catch { completion(.failure("calendar_save_failed")) }
        }
    }

    func remindersList(completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion), self.requirePermission(.reminders, completion: completion) else { return }
            let predicate = self.eventStore.predicateForReminders(in: nil)
            self.eventStore.fetchReminders(matching: predicate) { reminders in
                let values = (reminders ?? []).prefix(200).map { self.reminderValue($0) }
                Self.deliver(CommandResult(success: true, value: ["reminders": Array(values)]), to: completion)
            }
        }
    }

    func reminderCreate(title: String, dueAt: Date?, notes: String?, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion), self.requirePermission(.reminders, completion: completion) else { return }
            guard let calendar = self.eventStore.defaultCalendarForNewReminders() else {
                completion(.failure("reminders_unavailable")); return
            }
            let reminder = EKReminder(eventStore: self.eventStore)
            reminder.title = title
            reminder.notes = notes
            reminder.calendar = calendar
            if let dueAt {
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueAt)
            }
            do {
                try self.eventStore.save(reminder, commit: true)
                completion(CommandResult(success: true, value: ["created": true, "id": reminder.calendarItemIdentifier, "reminder": self.reminderValue(reminder)]))
            } catch { completion(.failure("reminder_save_failed")) }
        }
    }

    func reminderSetCompleted(id: String, completed: Bool, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion), self.requirePermission(.reminders, completion: completion) else { return }
            guard let reminder = self.eventStore.calendarItem(withIdentifier: id) as? EKReminder else {
                completion(.failure("reminder_not_found")); return
            }
            reminder.isCompleted = completed
            do {
                try self.eventStore.save(reminder, commit: true)
                completion(CommandResult(success: true, value: ["updated": true, "id": id, "completed": completed]))
            } catch { completion(.failure("reminder_save_failed")) }
        }
    }

    func reminderDelete(id: String, completion: @escaping (CommandResult) -> Void) {
        onMain {
            guard Self.requireForeground(completion), self.requirePermission(.reminders, completion: completion) else { return }
            guard let reminder = self.eventStore.calendarItem(withIdentifier: id) as? EKReminder else {
                completion(.failure("reminder_not_found")); return
            }
            do {
                try self.eventStore.remove(reminder, commit: true)
                completion(CommandResult(success: true, value: ["deleted": true, "id": id]))
            } catch { completion(.failure("reminder_delete_failed")) }
        }
    }

    private func eventValue(_ event: EKEvent) -> [String: Any] {
        ["id": event.eventIdentifier ?? "", "title": event.title ?? "", "start": Self.iso8601(event.startDate), "end": Self.iso8601(event.endDate), "location": event.location ?? "", "notes": event.notes ?? "", "calendar": event.calendar?.title ?? ""]
    }

    private func reminderValue(_ reminder: EKReminder) -> [String: Any] {
        var value: [String: Any] = ["id": reminder.calendarItemIdentifier, "title": reminder.title ?? "", "completed": reminder.isCompleted, "notes": reminder.notes ?? "", "list": reminder.calendar?.title ?? ""]
        if let components = reminder.dueDateComponents, let date = Calendar.current.date(from: components) { value["due_at"] = Self.iso8601(date) }
        return value
    }

    private static func iso8601(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    func listNotifications(completion: @escaping (CommandResult) -> Void) {
        onMain {
            UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
                let values: [[String: Any]] = requests.map { request in
                    ["id": request.identifier, "title": request.content.title, "body": request.content.body]
                }
                Self.deliver(CommandResult(success: true, value: ["notifications": values]), to: completion)
            }
        }
    }

    func cancelNotification(id: String, completion: @escaping (CommandResult) -> Void) {
        onMain {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
            Self.deliver(CommandResult(success: true, value: ["cancelled": true, "id": id]), to: completion)
        }
    }

    func deviceCapabilities() -> [String: Any] {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        return MuseDeviceCapabilities.make(
            modelName: MuseDeviceDescription.modelName(machine: Self.modelIdentifier(), isPad: isPad),
            screen: UIScreen.main.bounds.size,
            motionAvailable: motion.isAvailable,
            stepAvailable: pedometer.isAvailable,
            hapticAvailable: MuseHapticRoute.current != .unavailable,
            patternHapticsAvailable: CHHapticEngine.capabilitiesForHardware().supportsHaptics
        )
    }

    func hangUpCall(completion: @escaping (CommandResult) -> Void) {
        onMain {
            if self.onRemoteHangUp?() == true {
                Self.deliver(CommandResult(success: true, value: ["ended": true]), to: completion)
            } else {
                Self.deliver(.failure("no_active_call"), to: completion)
            }
        }
    }

    func startCall(completion: @escaping (CommandResult) -> Void) {
        onMain {
            if self.onRemoteStartCall?() == true {
                Self.deliver(CommandResult(success: true, value: ["started": true]), to: completion)
            } else {
                Self.deliver(.failure("call_unavailable"), to: completion)
            }
        }
    }

    func setCallMuted(_ muted: Bool, completion: @escaping (CommandResult) -> Void) {
        onMain {
            if self.onRemoteSetCallMuted?(muted) == true {
                Self.deliver(CommandResult(success: true, value: ["muted": muted]), to: completion)
            } else {
                Self.deliver(.failure("no_active_call"), to: completion)
            }
        }
    }

    func callStatus(completion: @escaping (CommandResult) -> Void) {
        onMain {
            let status = self.callStatusProvider?() ?? [
                "in_call": false,
                "call_phase": "idle",
                "mic_muted": false,
                "speaker_muted": false,
                "video_hidden": false,
            ]
            Self.deliver(CommandResult(success: true, value: status), to: completion)
        }
    }

    func capturePhoto(
        lens: MuseCameraLens = .front,
        maxBytes: Int = 1_048_576,
        maxDimension: Int = 1_600,
        cancellation: MuseDockCommandCancellation? = nil,
        completion: @escaping (CommandResult) -> Void
    ) {
        onMain { [weak self] in
            guard let self else { return }
            guard cancellation?.isCancelled != true else { completion(.failure("interrupted")); return }
            guard Self.requireForeground(completion),
                  self.requirePermission(.camera, completion: completion) else { return }
            let bytes = min(max(maxBytes, 64 * 1024), 2 * 1024 * 1024)
            let dimension = min(max(maxDimension, 320), 1_600)
            let capture: (@escaping ()->Void)->Void = { [weak self] release in
                guard let self,cancellation?.isCancelled != true else{release();completion(.failure("interrupted"));return}
                guard Self.requireForeground(completion),self.requirePermission(.camera,completion:completion) else{release();return}
                self.camera.capture(lens:lens,maxBytes:bytes,maxDimension:dimension,cancellation:cancellation){[weak self] result in
                    release()
                    guard cancellation?.isCancelled != true else { completion(.failure("interrupted")); return }
                    if result.success,
                       let base64=result.value["data_base64"] as? String,
                       let jpeg=Data(base64Encoded:base64),!jpeg.isEmpty{
                        DispatchQueue.main.async{
                            guard cancellation?.isCancelled != true else{return}
                            self?.onCameraPhotoCaptured?(jpeg)
                        }
                    }
                    completion(result)
                }
            }
            if let lease=self.prepareLocalPhotoCapture{lease(capture)}else{capture({})}
        }
    }

    func recordVoice(
        durationSeconds: TimeInterval = 10,
        completion: @escaping (CommandResult) -> Void
    ) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.microphone, completion: completion) else { return }
            guard durationSeconds.isFinite, durationSeconds > 0 else {
                Self.deliver(.failure("invalid_arguments"), to: completion)
                return
            }
            NotificationCenter.default.post(name: .museDeviceAudioChanged, object: MuseDeviceAudio.listening)
            self.recorder.record(
                durationSeconds: min(durationSeconds, 15),
                maxBytes: 2 * 1024 * 1024
            ) { result in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .museDeviceAudioChanged, object: nil)
                }
                completion(result)
            }
        }
    }

    /// User-started voice note; ends at `maxDuration` or on `stopVoiceRecording()`.
    func recordVoiceNote(
        maxDuration: TimeInterval = 40,
        completion: @escaping (CommandResult) -> Void
    ) {
        onMain {
            guard Self.requireForeground(completion),
                  self.requirePermission(.microphone, completion: completion) else { return }
            self.recorder.record(
                durationSeconds: maxDuration,
                maxBytes: 2 * 1024 * 1024,
                completion: completion
            )
        }
    }

    func stopVoiceRecording() {
        onMain { self.recorder.stop() }
    }

    private func requirePermission(
        _ permission: AppPermission,
        completion: @escaping (CommandResult) -> Void
    ) -> Bool {
        let state = permissions.status(for: permission)
        switch state {
        case .granted:
            return true
        case .unavailable:
            Self.deliver(.failure("unavailable"), to: completion)
        case .notDetermined, .denied, .restricted:
            Self.deliver(CommandResult(success: false, value: [
                "error": "permission_required",
                "permission": permission.title,
                "permission_state": state.rawValue
            ]), to: completion)
        }
        return false
    }

    private static func requireForeground(_ completion: @escaping (CommandResult) -> Void) -> Bool {
        guard UIApplication.shared.applicationState == .active else {
            deliver(.failure("foreground_required"), to: completion)
            return false
        }
        return true
    }

    fileprivate static func deliver(
        _ result: CommandResult,
        to completion: @escaping (CommandResult) -> Void
    ) {
        if Thread.isMainThread { completion(result) }
        else { DispatchQueue.main.async { completion(result) } }
    }
}

private extension AppPermission {
    var healthKey: String {
        switch self {
        case .bluetooth: return "bluetooth"
        case .localNetwork: return "local_network"
        case .notifications: return "notifications"
        case .camera: return "camera"
        case .microphone: return "microphone"
        case .location: return "location"
        case .motion: return "motion"
        case .calendar: return "calendar"
        case .reminders: return "reminders"
        }
    }
}

private extension PermissionState {
    var healthValue: String {
        switch self {
        case .notDetermined: return "not_determined"
        case .granted: return "granted"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .unavailable: return "unavailable"
        }
    }
}

struct MuseCard: Equatable, Identifiable, Codable {
    private enum CodingKeys: String, CodingKey {
        case title, body, kind, durationSeconds, progress, shownAt
    }

    private static let storageKey = "pinnedCard"

    /// The card outlives the app: what it stands for, such as a timer, goes on running on the VM.
    static func loadPinned() -> MuseCard? {
        UserDefaults.standard.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(MuseCard.self, from: $0) }
    }

    static func savePinned(_ card: MuseCard?) {
        if let card, let data = try? JSONEncoder().encode(card) {
            UserDefaults.standard.set(data, forKey: storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: storageKey)
        }
    }

    let id = UUID()
    let title: String
    let body: String
    let kind: Kind
    let durationSeconds: TimeInterval?
    let progress: Double?
    let shownAt: Date

    enum Kind: String, Equatable, Codable {
        case info
        case timer
        case progress
    }

    init(
        title: String,
        body: String,
        kind: Kind = .info,
        durationSeconds: TimeInterval? = nil,
        progress: Double? = nil,
        shownAt: Date = Date()
    ) {
        self.title = title
        self.body = body
        self.kind = kind
        self.durationSeconds = durationSeconds
        self.progress = progress
        self.shownAt = shownAt
    }

    static func interpreted(
        title: String,
        body: String,
        kind explicitKind: Kind?,
        durationSeconds explicitDuration: TimeInterval?,
        progress: Double?,
        shownAt: Date = Date()
    ) -> MuseCard {
        var kind = explicitKind ?? .info
        var duration = explicitDuration
        if explicitKind == nil,
           duration == nil,
           (title + " " + body).lowercased().range(of: #"(timer|таймер)"#, options: .regularExpression) != nil,
           let inferred = inferredDuration(from: title + " " + body) {
            kind = .timer
            duration = inferred
        }
        return MuseCard(
            title: title,
            body: body,
            kind: kind,
            durationSeconds: duration,
            progress: progress,
            shownAt: shownAt
        )
    }

    private static func inferredDuration(from text: String) -> TimeInterval? {
        let pattern = #"([0-9]+(?:[.,][0-9]+)?)\s*(seconds?|secs?|секунд[а-я]*|сек|minutes?|mins?|минут[а-я]*|мин|hours?|hrs?|час[а-я]*)"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text),
              let number = Double(text[numberRange].replacingOccurrences(of: ",", with: ".")) else { return nil }
        let unit = text[unitRange].lowercased()
        let multiplier: Double
        if unit.hasPrefix("h") || unit.hasPrefix("час") { multiplier = 3_600 }
        else if unit.hasPrefix("m") || unit.hasPrefix("мин") { multiplier = 60 }
        else { multiplier = 1 }
        let duration = number * multiplier
        return duration.isFinite && (1...86_400).contains(duration) ? duration : nil
    }

    var timerSignature: String? {
        guard kind == .timer, let duration = durationSeconds else { return nil }
        let shownMS = Int64((shownAt.timeIntervalSince1970 * 1_000).rounded())
        let durationMS = Int64((duration * 1_000).rounded())
        return "\(shownMS)|\(durationMS)|\(title)"
    }

    func remainingTimerSeconds(at date: Date = Date()) -> TimeInterval? {
        guard kind == .timer, let duration = durationSeconds else { return nil }
        return duration - date.timeIntervalSince(shownAt)
    }

    static func == (lhs: MuseCard, rhs: MuseCard) -> Bool {
        lhs.title == rhs.title
            && lhs.body == rhs.body
            && lhs.kind == rhs.kind
            && lhs.durationSeconds == rhs.durationSeconds
            && lhs.progress == rhs.progress
            && lhs.shownAt == rhs.shownAt
    }
}

final class MuseTimerChime {
    static let shared = MuseTimerChime()
    private var player: AVAudioPlayer?
    private lazy var wavData: Data = Self.makeChimeWAV()

    func play() {
        dispatchPrecondition(condition: .onQueue(.main))
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        if let next = try? AVAudioPlayer(data: wavData) {
            next.volume = max(0.45, min(1.0, Float(MuseSpeechVolume.current) / 100.0))
            next.prepareToPlay()
            next.play()
            player = next
        }
        if UIDevice.current.userInterfaceIdiom == .phone {
            let feedback = UINotificationFeedbackGenerator()
            feedback.notificationOccurred(.success)
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
    }

    /// Two clear ascending chime phrases (C5-E5-G5-C6) in 16-bit 44.1 kHz mono WAV.
    static func makeChimeWAV() -> Data {
        let sampleRate = 44_100
        let notes: [(start: Double, duration: Double, hz: Double)] = [
            (0.00, 0.22, 523.25),
            (0.14, 0.22, 659.25),
            (0.28, 0.24, 783.99),
            (0.42, 0.42, 1_046.50),
            (0.92, 0.22, 523.25),
            (1.06, 0.22, 659.25),
            (1.20, 0.24, 783.99),
            (1.34, 0.48, 1_046.50)
        ]
        let totalSeconds = 1.85
        let sampleCount = Int(Double(sampleRate) * totalSeconds)
        var pcm = [Int16](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let t = Double(i) / Double(sampleRate)
            var mixed = 0.0
            for note in notes where t >= note.start && t < note.start + note.duration {
                let dt = t - note.start
                let attack = min(1.0, dt / 0.008)
                let decay = exp(-dt * 6.5)
                let fundamental = sin(2.0 * .pi * note.hz * dt)
                let overtone = 0.28 * sin(2.0 * .pi * (note.hz * 2.0) * dt) * exp(-dt * 10.0)
                mixed += (fundamental + overtone) * attack * decay * 0.42
            }
            let clamped = max(-0.95, min(0.95, mixed))
            pcm[i] = Int16((clamped * Double(Int16.max)).rounded())
        }

        let dataBytes = sampleCount * 2
        var wav = Data(capacity: 44 + dataBytes)
        wav.append("RIFF".data(using: .ascii)!)
        var chunkSize = UInt32(36 + dataBytes).littleEndian
        withUnsafeBytes(of: &chunkSize) { wav.append(contentsOf: $0) }
        wav.append("WAVEfmt ".data(using: .ascii)!)
        var fmtSize = UInt32(16).littleEndian
        var audioFormat = UInt16(1).littleEndian
        var channels = UInt16(1).littleEndian
        var rate = UInt32(sampleRate).littleEndian
        var byteRate = UInt32(sampleRate * 2).littleEndian
        var blockAlign = UInt16(2).littleEndian
        var bitsPerSample = UInt16(16).littleEndian
        withUnsafeBytes(of: &fmtSize) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: &audioFormat) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: &channels) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: &rate) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: &byteRate) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: &blockAlign) { wav.append(contentsOf: $0) }
        withUnsafeBytes(of: &bitsPerSample) { wav.append(contentsOf: $0) }
        wav.append("data".data(using: .ascii)!)
        var subchunk2Size = UInt32(dataBytes).littleEndian
        withUnsafeBytes(of: &subchunk2Size) { wav.append(contentsOf: $0) }
        pcm.withUnsafeBufferPointer { buffer in
            wav.append(UnsafeBufferPointer(
                start: UnsafeRawPointer(buffer.baseAddress)?.assumingMemoryBound(to: UInt8.self),
                count: dataBytes
            ))
        }
        return wav
    }
}

enum MuseTimerNotificationScheduler {
    static let requestIdentifier = "MuseGadgetLegacy.cardTimer"

    static func scheduleOrCancel(for card: MuseCard?, notificationTitle: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
        guard let card, card.kind == .timer,
              let remaining = card.remainingTimerSeconds(),
              remaining > 0.5 else { return }

        let targetDate = card.shownAt.addingTimeInterval(card.durationSeconds ?? remaining)
        let enqueue: () -> Void = {
            let interval = targetDate.timeIntervalSinceNow
            guard interval > 0.25 else { return }
            let content = UNMutableNotificationContent()
            content.title = notificationTitle
            content.body = card.body.isEmpty ? card.title : "\(card.title) — \(card.body)"
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, interval), repeats: false)
            let request = UNNotificationRequest(identifier: requestIdentifier, content: content, trigger: trigger)
            center.add(request, withCompletionHandler: nil)
        }

        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                enqueue()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { enqueue() }
                }
            default:
                break
            }
        }
    }

    static func clearDeliveredAndPending() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
    }
}

/// What the speaker or microphone is doing because of a command, so the screen can say so.
enum MuseDeviceAudio {
    case speaking
    case listening
}

enum MuseSpeechVolume {
    private static let key = "speechVolume"

    /// 0 to 100. A missing value reads as full volume.
    static var current: Int {
        guard let stored = UserDefaults.standard.object(forKey: key) as? Int else { return 100 }
        return min(max(stored, 0), 100)
    }

    static func set(_ volume: Int) {
        UserDefaults.standard.set(min(max(volume, 0), 100), forKey: key)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .museSpeechVolumeChanged, object: nil)
        }
    }
}

extension Notification.Name {
    static let museDeviceAudioChanged = Notification.Name("MuseGadgetLegacy.deviceAudioChanged")
    static let museSpeechVolumeChanged = Notification.Name("MuseGadgetLegacy.speechVolumeChanged")
    static let museBrightnessChanged = Notification.Name("MuseGadgetLegacy.brightnessChanged")
    static let museCardChanged = Notification.Name("MuseGadgetLegacy.cardChanged")
}

/// `UIImpactFeedbackGenerator` silently does nothing before iPhone 7 while still looking successful,
/// so iPhone 6s and older use the system vibration, and devices without a vibration motor say so.
enum MuseHapticRoute: Equatable {
    case impactGenerator
    case systemVibration
    case unavailable

    static var current: MuseHapticRoute {
        route(machine: machineIdentifier)
    }

    static func route(machine: String) -> MuseHapticRoute {
        let prefix = "iPhone"
        guard machine.hasPrefix(prefix),
              let major = Int(machine.dropFirst(prefix.count).prefix(while: \.isNumber)) else {
            return .unavailable
        }
        return major >= 9 ? .impactGenerator : .systemVibration
    }

    static var machineIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}

enum MuseHapticPattern: String, CaseIterable {
    case tap
    case double
    case success
    case warning
    case long
}

struct MuseHapticPlayRequest: Equatable {
    let pattern: MuseHapticPattern
    let intensity: Double

    init?(_ arguments: [String: Any]) {
        guard let rawPattern = arguments["pattern"] as? String,
              let pattern = MuseHapticPattern(rawValue: rawPattern) else { return nil }
        let intensity: Double
        if let raw = arguments["intensity"] {
            guard let number = raw as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            intensity = number.doubleValue
        } else {
            intensity = 0.7
        }
        guard intensity.isFinite, (0.1...1).contains(intensity) else { return nil }
        self.pattern = pattern
        self.intensity = intensity
    }
}

private final class NativeHapticService {
    private var engine: CHHapticEngine?

    func play(_ pattern: MuseHapticPattern, intensity: Double, completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            completion(.failure("haptics_unavailable"))
            return
        }
        do {
            let engine: CHHapticEngine
            if let existing = self.engine {
                engine = existing
            } else {
                engine = try CHHapticEngine()
                engine.isAutoShutdownEnabled = true
                self.engine = engine
            }
            try engine.start()
            let strength = Float(min(max(intensity, 0.1), 1))
            let events = Self.events(for: pattern, intensity: strength)
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
            completion(CommandResult(success: true, value: [
                "played": true,
                "method": "core_haptics",
                "pattern": pattern.rawValue,
                "intensity": Double(strength)
            ]))
        } catch {
            completion(.failure("haptics_failed"))
        }
    }

    private static func events(for pattern: MuseHapticPattern, intensity: Float) -> [CHHapticEvent] {
        let sharp = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
        func transient(_ time: TimeInterval, _ scale: Float = 1) -> CHHapticEvent {
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * scale),
                    sharp
                ],
                relativeTime: time
            )
        }
        switch pattern {
        case .tap:
            return [transient(0)]
        case .double:
            return [transient(0), transient(0.12)]
        case .success:
            return [transient(0, 0.55), transient(0.10, 0.8), transient(0.22)]
        case .warning:
            return [transient(0), transient(0.18, 0.75)]
        case .long:
            return [CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.25)
                ],
                relativeTime: 0,
                duration: 0.45
            )]
        }
    }
}

struct MuseMotionSampleRequest: Equatable {
    let rateHz: Int
    let durationMS: Int

    init?(_ arguments: [String: Any]) {
        guard let rate = Self.integer(arguments["rate_hz"], default: 10, range: 1...30),
              let duration = Self.integer(arguments["duration_ms"], default: 1_000, range: 100...2_000) else { return nil }
        rateHz = rate
        durationMS = duration
    }

    var sampleLimit: Int { min(60, max(1, Int(ceil(Double(rateHz * durationMS) / 1_000)))) }

    private static func integer(_ raw: Any?, default fallback: Int, range: ClosedRange<Int>) -> Int? {
        guard let raw else { return fallback }
        guard let number = raw as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value.rounded() == value,
              value >= Double(range.lowerBound), value <= Double(range.upperBound) else { return nil }
        return Int(value)
    }
}

struct MuseStepSampleRequest: Equatable {
    let durationSeconds: Int

    init?(_ arguments: [String: Any]) {
        guard let duration = Self.integer(arguments["duration_seconds"], default: 5) else { return nil }
        durationSeconds = duration
    }

    private static func integer(_ raw: Any?, default fallback: Int) -> Int? {
        guard let raw else { return fallback }
        guard let number = raw as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value.rounded() == value, value >= 1, value <= 10 else { return nil }
        return Int(value)
    }
}

enum MuseVoiceRecordingFailure: String {
    case audioSession = "audio_session"
    case recorderSetup = "recorder_setup"
    case recorderStart = "recorder_start"
    case recorderUnsuccessful = "recorder_finished_unsuccessfully"
    case encoding
    case unreadableFile = "unreadable_file"
    case emptyFile = "empty_file"
}

private extension CommandResult {
    static func failure(_ code: String, recordingFailure: MuseVoiceRecordingFailure? = nil) -> CommandResult {
        CommandResult(success: false, value: ["error": code], recordingFailure: recordingFailure)
    }
}

private final class NativeCompletionGate {
    private let lock = NSLock()
    private var completed = false
    private let completion: (CommandResult) -> Void

    init(_ completion: @escaping (CommandResult) -> Void) {
        self.completion = completion
    }

    @discardableResult
    func finish(_ result: CommandResult) -> Bool {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return false
        }
        completed = true
        lock.unlock()
        NativeCommandServices.deliver(result, to: completion)
        return true
    }
}

private final class NativeAudioActivity {
    private let lock = NSLock()
    private var active = false

    func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !active else { return false }
        active = true
        return true
    }

    func end() {
        lock.lock()
        active = false
        lock.unlock()
    }
}

/// Delegate callbacks and all mutation are confined to the main thread.
private final class NativeSpeechService: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private let activity: NativeAudioActivity
    private var speechID: String?
    private var activeUtterance: AVSpeechUtterance?
    private let audioLeaseID = UUID()
    private var ownsAudioSession = false

    init(activity: NativeAudioActivity) {
        self.activity = activity
        super.init()
        synthesizer.delegate = self
    }

    func speak(text: String, completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 1_000 else {
            NativeCommandServices.deliver(.failure("invalid_text"), to: completion)
            return
        }
        guard !synthesizer.isSpeaking else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard activity.begin() else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }

        let activeLease = MuseAudioSessionCoordinator.shared.activeHighestLease
        if activeLease == .call {
            activity.end()
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        // Only reconfigure and later deactivate AVAudioSession when Hey Muse is not holding it.
        // Switching .playAndRecord -> .playback and calling setActive(false) killed Hey Muse
        // and caused Session activation failed / -10868 errors seen in D1 telemetry.
        if activeLease == .wakeWord {
            ownsAudioSession = false
        } else {
            do {
                try MuseAudioSessionCoordinator.shared.acquire(id: audioLeaseID, kind: .speech, activate: true) {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                }
                ownsAudioSession = true
            } catch {
                activity.end()
                NativeCommandServices.deliver(.failure("audio_session_failed"), to: completion)
                return
            }
        }

        let identifier = UUID().uuidString.lowercased()
        speechID = identifier
        let utterance = AVSpeechUtterance(string: value)
        utterance.volume = Float(MuseSpeechVolume.current) / 100
        activeUtterance = utterance
        synthesizer.speak(utterance)
        NotificationCenter.default.post(name: .museDeviceAudioChanged, object: MuseDeviceAudio.speaking)
        NativeCommandServices.deliver(CommandResult(success: true, value: [
            "accepted": true,
            "speaking": true,
            "speech_id": identifier
        ]), to: completion)
    }

    func stop(id: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard speechID == id else { return }
        synthesizer.stopSpeaking(at: .immediate)
        if speechID == id { finishAudioSession() }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard activeUtterance === utterance else { return }
        finishAudioSession()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard activeUtterance === utterance else { return }
        finishAudioSession()
    }

    private func finishAudioSession() {
        activeUtterance = nil
        speechID = nil
        NotificationCenter.default.post(name: .museDeviceAudioChanged, object: nil)
        if ownsAudioSession {
            ownsAudioSession = false
            MuseAudioSessionCoordinator.shared.release(id: audioLeaseID, deactivateIfLast: true)
        }
        activity.end()
    }
}

/// One request at a time. Fetch does not acquire the audio session; the
/// player only starts after rechecking call/foreground state. A late network
/// response after Stop is ignored by request identity.
private final class NativeMuseSpeechService: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let activity: NativeAudioActivity
    private let leaseID = UUID()
    private var activeID: UUID?
    private var players: [AVAudioPlayer] = []
    private var finishedPlayers = Set<ObjectIdentifier>()
    private var totalDuration: TimeInterval = 0
    private var ownsLease = false
    private var announcedSpeaking = false
    private var pendingCompletion: ((CommandResult) -> Void)?
    private var guardTimer: Timer?
    private var interruption: NSObjectProtocol?
    private var background: NSObjectProtocol?

    init(activity: NativeAudioActivity) {
        self.activity = activity
        super.init()
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
            object: nil, queue: .main) { [weak self] note in
            guard let self, note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ==
                AVAudioSession.InterruptionType.began.rawValue else { return }
            self.finish(.failure("audio_interrupted"))
        }
        background = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.finish(.failure("foreground_required")) }
    }

    deinit {
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if let background { NotificationCenter.default.removeObserver(background) }
        guardTimer?.invalidate()
    }

    func start(parts: [String], id: UUID, allowed: @escaping () -> Bool,
               provider: @escaping (String, @escaping (Result<Data, Error>) -> Void) -> Void,
               progress: @escaping (String) -> Void, completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !parts.isEmpty, parts.count <= 4, parts.reduce(0, { $0 + $1.utf8.count }) <= 1000,
              parts.allSatisfy({ MuseNativeGadgetAPI.speechBody($0, format: .mp3) != nil }) else {
            completion(.failure("invalid_text")); return
        }
        guard activeID == nil, allowed(), activity.begin() else {
            completion(.failure("busy_or_call_active")); return
        }
        activeID = id
        pendingCompletion = completion
        progress("requesting")
        let began = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, self.activeID == id else { return }
            if !allowed() { self.finish(.failure("busy_or_call_active")) }
            else if self.players.isEmpty && ProcessInfo.processInfo.systemUptime - began > 20 {
                self.finish(.failure("muse_voice_timeout"))
            }
        }
        guardTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        var received = [Int: Data]()
        for (index, part) in parts.enumerated() {
            provider(part) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.activeID == id else { return }
                    guard allowed() else { self.finish(.failure("busy_or_call_active")); return }
                    switch result {
                    case .failure(let error):
                        if let runtimeError = error as? MuseRuntimeError,
                           case let .requestFailed(status) = runtimeError {
                            self.finish(.failure("Muse HTTP " + String(status)))
                        } else { self.finish(.failure("muse_voice_failed")) }
                    case .success(let mp3):
                        received[index] = mp3
                        guard received.count == parts.count else { return }
                        do {
                            let audios = try parts.indices.map { index in
                                try AVAudioPlayer(data: received[index]!, fileTypeHint: AVFileType.mp3.rawValue)
                            }
                            let duration = audios.reduce(0.0) { $0 + $1.duration }
                            guard audios.allSatisfy({ $0.duration > 0 }), duration <= 60 else {
                                self.finish(.failure("invalid_audio_duration")); return
                            }
                            let highest = MuseAudioSessionCoordinator.shared.activeHighestLease
                            guard highest != .call else { self.finish(.failure("busy_or_call_active")); return }
                            if highest != .wakeWord {
                                try MuseAudioSessionCoordinator.shared.acquire(id: self.leaseID, kind: .speech, activate: true) {
                                    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                                }
                                self.ownsLease = MuseAudioSessionCoordinator.shared.hasLease(id: self.leaseID)
                            }
                            guard allowed() else { self.finish(.failure("busy_or_call_active")); return }
                            self.players = audios
                            self.totalDuration = duration
                            for audio in audios {
                                audio.delegate = self
                                audio.volume = Float(MuseSpeechVolume.current) / 100
                                guard audio.prepareToPlay() else { self.finish(.failure("playback_failed")); return }
                            }
                            if audios.count == 1 {
                                guard audios[0].play() else { self.finish(.failure("playback_failed")); return }
                            } else {
                                var start = audios[0].deviceCurrentTime + 0.12
                                for audio in audios {
                                    guard audio.play(atTime: start) else { self.finish(.failure("playback_failed")); return }
                                    start += audio.duration
                                }
                            }
                            self.announcedSpeaking = true
                            NotificationCenter.default.post(name: .museDeviceAudioChanged, object: MuseDeviceAudio.speaking)
                            progress("playing")
                            NSLog("[MuseVoiceLab] MP3 playback started, parts %d, duration %.3f s", audios.count, duration)
                        } catch {
                            self.ownsLease = MuseAudioSessionCoordinator.shared.hasLease(id: self.leaseID)
                            self.finish(.failure("audio_session_or_decode_failed"))
                        }
                    }
                }
            }
        }
    }

    func stop(id: UUID) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard activeID == id else { return }
        finish(.failure("cancelled"))
    }

    func cancelForCall() {
        dispatchPrecondition(condition: .onQueue(.main))
        finish(.failure("busy_or_call_active"))
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self, weak player] in
            guard let self, let player, self.players.contains(where: { $0 === player }) else { return }
            if flag {
                self.finishedPlayers.insert(ObjectIdentifier(player))
                guard self.finishedPlayers.count == self.players.count else { return }
                NSLog("[MuseVoiceLab] MP3 playback finished, parts %d", self.players.count)
                self.finish(CommandResult(success: true, value: ["played": true, "voice": "muse", "duration_s": self.totalDuration, "parts": self.players.count]))
            } else { self.finish(.failure("playback_failed")) }
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async { [weak self, weak player] in
            guard let self, let player, self.players.contains(where: { $0 === player }) else { return }
            self.finish(.failure("decode_failed"))
        }
    }

    private func finish(_ result: CommandResult) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard activeID != nil else { return }
        activeID = nil
        guardTimer?.invalidate(); guardTimer = nil
        for player in players { player.delegate = nil; player.stop() }
        players.removeAll(); finishedPlayers.removeAll(); totalDuration = 0
        if !result.success { NSLog("[MuseVoiceLab] stopped: %@", result.value["error"] as? String ?? "unknown") }
        if announcedSpeaking {
            announcedSpeaking = false
            NotificationCenter.default.post(name: .museDeviceAudioChanged, object: nil)
        }
        if ownsLease {
            ownsLease = false
            MuseAudioSessionCoordinator.shared.release(id: leaseID, deactivateIfLast: true)
        }
        activity.end()
        let callback = pendingCompletion; pendingCompletion = nil
        callback?(result)
    }
}

private final class NativeLocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var gate: NativeCompletionGate?
    private var timeout: DispatchWorkItem?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func request(completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard gate == nil else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard CLLocationManager.locationServicesEnabled() else {
            NativeCommandServices.deliver(.failure("unavailable"), to: completion)
            return
        }

        gate = NativeCompletionGate(completion)
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure("timeout")) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last(where: {
            $0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < 30
        }) else {
            finish(.failure("unavailable"))
            return
        }
        var payload: [String: Any] = [
            "latitude": location.coordinate.latitude,
            "longitude": location.coordinate.longitude,
            "horizontal_accuracy_m": location.horizontalAccuracy,
            "timestamp": ISO8601DateFormatter().string(from: location.timestamp)
        ]
        if location.speed >= 0 { payload["speed_m_s"] = location.speed }
        if location.course >= 0 { payload["course_deg"] = location.course }
        if let floor = location.floor { payload["floor"] = floor.level }
        if location.verticalAccuracy >= 0 {
            payload["altitude_m"] = location.altitude
            payload["vertical_accuracy_m"] = location.verticalAccuracy
        }
        finish(CommandResult(success: true, value: payload))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(NativeCommandServices.locationFailure(error))
    }

    private func finish(_ result: CommandResult) {
        guard let gate else { return }
        timeout?.cancel()
        timeout = nil
        self.gate = nil
        gate.finish(result)
    }
}

private final class NativeMotionService {
    private let manager = CMMotionManager()
    private var gate: NativeCompletionGate?
    private var timeout: DispatchWorkItem?
    private var samples = 0

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func snapshot(completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard gate == nil else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard manager.isDeviceMotionAvailable else {
            NativeCommandServices.deliver(.failure("unavailable"), to: completion)
            return
        }

        gate = NativeCompletionGate(completion)
        samples = 0
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure("timeout")) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
        let frame: CMAttitudeReferenceFrame = CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
            ? .xMagneticNorthZVertical : .xArbitraryZVertical
        manager.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] data, error in
            guard let self else { return }
            if error != nil {
                self.finish(.failure("motion_failed"))
                return
            }
            guard let data else { return }
            self.samples += 1
            guard self.samples >= 3 else { return }
            let attitude = data.attitude
            self.finish(CommandResult(success: true, value: [
                "timestamp_s": data.timestamp,
                "magnetic_accuracy": data.magneticField.accuracy.rawValue,
                "magnetic_field_uT": data.magneticField.accuracy == .uncalibrated ? [] : [
                    data.magneticField.field.x, data.magneticField.field.y, data.magneticField.field.z
                ],
                "heading_deg": data.heading >= 0 ? data.heading : -1.0,
                "gravity": Self.vector(data.gravity),
                "user_acceleration": Self.vector(data.userAcceleration),
                "rotation_rate": Self.vector(data.rotationRate),
                "attitude": [
                    "roll": attitude.roll,
                    "pitch": attitude.pitch,
                    "yaw": attitude.yaw,
                    "quaternion": [
                        "x": attitude.quaternion.x,
                        "y": attitude.quaternion.y,
                        "z": attitude.quaternion.z,
                        "w": attitude.quaternion.w
                    ]
                ]
            ]))
        }
    }

    func sample(_ request: MuseMotionSampleRequest, completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard gate == nil else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard manager.isDeviceMotionAvailable else {
            NativeCommandServices.deliver(.failure("unavailable"), to: completion)
            return
        }

        gate = NativeCompletionGate(completion)
        var readings: [[String: Any]] = []
        manager.deviceMotionUpdateInterval = 1.0 / Double(request.rateHz)
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure("timeout")) }
        timeout = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(request.durationMS + 1_000),
            execute: work
        )
        manager.startDeviceMotionUpdates(to: .main) { [weak self] data, error in
            guard let self else { return }
            if error != nil {
                self.finish(.failure("motion_failed"))
                return
            }
            guard let data else { return }
            readings.append([
                "timestamp_s": data.timestamp,
                "gravity": Self.vector(data.gravity),
                "user_acceleration": Self.vector(data.userAcceleration),
                "rotation_rate": Self.vector(data.rotationRate)
            ])
            guard readings.count >= request.sampleLimit else { return }
            self.finish(CommandResult(success: true, value: [
                "rate_hz": request.rateHz,
                "duration_ms": request.durationMS,
                "samples": readings
            ]))
        }
    }

    private static func vector(_ value: CMAcceleration) -> [String: Double] {
        ["x": value.x, "y": value.y, "z": value.z]
    }

    private static func vector(_ value: CMRotationRate) -> [String: Double] {
        ["x": value.x, "y": value.y, "z": value.z]
    }

    private func finish(_ result: CommandResult) {
        guard let gate else { return }
        manager.stopDeviceMotionUpdates()
        timeout?.cancel()
        timeout = nil
        self.gate = nil
        gate.finish(result)
    }
}

private final class NativeBarometerService {
    private let altimeter = CMAltimeter()
    private var gate: NativeCompletionGate?
    private var timeout: DispatchWorkItem?

    func snapshot(completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard gate == nil else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            NativeCommandServices.deliver(.failure("unavailable"), to: completion)
            return
        }

        gate = NativeCompletionGate(completion)
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure("timeout")) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, error in
            guard let self else { return }
            if error != nil {
                self.finish(.failure("barometer_failed"))
                return
            }
            guard let data else { return }
            self.finish(CommandResult(success: true, value: [
                "relative_altitude_m": data.relativeAltitude.doubleValue,
                "pressure_kpa": data.pressure.doubleValue,
                "timestamp_s": data.timestamp
            ]))
        }
    }

    private func finish(_ result: CommandResult) {
        guard let gate else { return }
        altimeter.stopRelativeAltitudeUpdates()
        timeout?.cancel()
        timeout = nil
        self.gate = nil
        gate.finish(result)
    }
}

private final class NativePedometerService {
    private let pedometer = CMPedometer()
    private var gate: NativeCompletionGate?
    private var queryWork: DispatchWorkItem?
    private var timeout: DispatchWorkItem?

    var isAvailable: Bool { CMPedometer.isStepCountingAvailable() }

    func sample(_ request: MuseStepSampleRequest, completion: @escaping (CommandResult) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard gate == nil else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard isAvailable else {
            NativeCommandServices.deliver(.failure("unavailable"), to: completion)
            return
        }

        gate = NativeCompletionGate(completion)
        let start = Date()
        let end = start.addingTimeInterval(TimeInterval(request.durationSeconds))
        let query = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pedometer.queryPedometerData(from: start, to: end) { [weak self] data, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if error != nil {
                        self.finish(.failure("steps_failed"))
                        return
                    }
                    guard let data else {
                        self.finish(.failure("steps_unavailable"))
                        return
                    }
                    var value: [String: Any] = [
                        "duration_seconds": request.durationSeconds,
                        "steps": data.numberOfSteps.intValue
                    ]
                    if let pace = data.averageActivePace { value["pace_s_per_m"] = pace.doubleValue }
                    if let cadence = data.currentCadence { value["cadence_steps_s"] = cadence.doubleValue }
                    if let distance = data.distance { value["distance_m"] = distance.doubleValue }
                    if let floors = data.floorsAscended { value["floors_ascended"] = floors.intValue }
                    if let floors = data.floorsDescended { value["floors_descended"] = floors.intValue }
                    self.finish(CommandResult(success: true, value: value))
                }
            }
        }
        queryWork = query
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(request.durationSeconds), execute: query)

        let timeout = DispatchWorkItem { [weak self] in self?.finish(.failure("timeout")) }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(request.durationSeconds + 5), execute: timeout)
    }

    private func finish(_ result: CommandResult) {
        guard let gate else { return }
        queryWork?.cancel()
        timeout?.cancel()
        queryWork = nil
        timeout = nil
        self.gate = nil
        gate.finish(result)
    }
}

enum MuseJPEG {
    static func bounded(_ data: Data, maxBytes: Int, maxDimension: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else { return nil }

        let dimensions = [maxDimension, 1_280, 1_024, 800, 640]
            .filter { $0 <= maxDimension }
        for dimension in dimensions {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: dimension,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
                continue
            }
            for quality in [0.82, 0.70, 0.58, 0.46, 0.35] {
                let encoded = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(
                    encoded,
                    "public.jpeg" as CFString,
                    1,
                    nil
                ) else { continue }
                CGImageDestinationAddImage(destination, image, [
                    kCGImageDestinationLossyCompressionQuality: quality
                ] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else { continue }
                let result = encoded as Data
                if result.count <= maxBytes { return result }
            }
        }
        return nil
    }
}

enum MuseCameraOrientation {
    static func videoOrientation(
        deviceOrientation: UIDeviceOrientation,
        interfaceOrientation: UIInterfaceOrientation
    ) -> AVCaptureVideoOrientation {
        switch deviceOrientation {
        case .portrait:
            return .portrait
        case .portraitUpsideDown:
            return .portraitUpsideDown
        case .landscapeLeft:
            // Device top is on the left, so the charging port is on the right.
            return .landscapeRight
        case .landscapeRight:
            // Device top is on the right, so the charging port is on the left.
            return .landscapeLeft
        default:
            switch interfaceOrientation {
            case .portraitUpsideDown:
                return .portraitUpsideDown
            case .landscapeLeft:
                return .landscapeLeft
            case .landscapeRight:
                return .landscapeRight
            default:
                return .portrait
            }
        }
    }

    static func activeInterfaceOrientation() -> UIInterfaceOrientation {
        dispatchPrecondition(condition: .onQueue(.main))
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }) {
            return active.interfaceOrientation
        }
        return scenes.first?.interfaceOrientation ?? .portrait
    }
}

private final class NativeCameraService: NSObject, AVCapturePhotoCaptureDelegate {
    private let sessionQueue = DispatchQueue(label: "MuseGadgetLegacy.camera")
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var activeInput: AVCaptureDeviceInput?
    private var configuredLens: MuseCameraLens?
    private var rotationCoordinator: AnyObject?
    private var isTrackingOrientation = false
    private var outputAdded = false
    private var gate: NativeCompletionGate?
    private var photoID: Int64?
    private var timeout: DispatchWorkItem?
    private var maxBytes = 1_048_576
    private var maxDimension = 1_600

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationEnteredBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func capture(
        lens: MuseCameraLens,
        maxBytes: Int,
        maxDimension: Int,
        cancellation: MuseDockCommandCancellation? = nil,
        completion: @escaping (CommandResult) -> Void
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard UIApplication.shared.applicationState == .active else {
            NativeCommandServices.deliver(.failure("foreground_required"), to: completion)
            return
        }
        beginOrientationTrackingIfNeeded()
        sessionQueue.async { [self] in
            guard self.gate == nil else {
                DispatchQueue.main.async { self.endOrientationTrackingIfNeeded() }
                NativeCommandServices.deliver(.failure("busy"), to: completion)
                return
            }

            guard cancellation?.isCancelled != true else {
                DispatchQueue.main.async { self.endOrientationTrackingIfNeeded() }
                NativeCommandServices.deliver(.failure("interrupted"), to: completion)
                return
            }
            let gate = NativeCompletionGate(completion)
            self.gate = gate
            cancellation?.onCancel { [weak self, weak gate] in
                guard let self, let gate else { return }
                self.sessionQueue.async { self.finish(.failure("interrupted"), gate: gate) }
            }
            self.maxBytes = maxBytes
            self.maxDimension = maxDimension
            do {
                try self.configureIfNeeded(lens: lens)
                guard cancellation?.isCancelled != true else {
                    self.finish(.failure("interrupted"), gate: gate)
                    return
                }
                self.session.startRunning()
                guard self.session.isRunning else { throw NativeServiceError.unavailable }
                let settings: AVCapturePhotoSettings
                if self.output.availablePhotoCodecTypes.contains(.jpeg) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.flashMode = .off
                let work = DispatchWorkItem { [weak self, weak gate] in
                    guard let self, let gate else { return }
                    self.finish(.failure("timeout"), gate: gate)
                }
                self.timeout = work
                self.sessionQueue.asyncAfter(deadline: .now() + 12, execute: work)
                // Exposure and orientation sensors need a moment after starting.
                self.sessionQueue.asyncAfter(deadline: .now() + 0.7) { [weak self, weak gate] in
                    guard let self, let gate, self.gate === gate else { return }
                    DispatchQueue.main.async { [weak self, weak gate] in
                        guard let self, let gate else { return }
                        let deviceOrientation = UIDevice.current.orientation
                        let interfaceOrientation = MuseCameraOrientation.activeInterfaceOrientation()
                        let fallbackOrientation = MuseCameraOrientation.videoOrientation(
                            deviceOrientation: deviceOrientation,
                            interfaceOrientation: interfaceOrientation
                        )
                        var horizonAngle: CGFloat?
                        if #available(iOS 17.0, *),
                           deviceOrientation.isValidInterfaceOrientation,
                           let coordinator = self.rotationCoordinator as? AVCaptureDevice.RotationCoordinator {
                            horizonAngle = coordinator.videoRotationAngleForHorizonLevelCapture
                        }
                        self.sessionQueue.async { [weak self, weak gate] in
                            guard let self, let gate, self.gate === gate else { return }
                            guard cancellation?.isCancelled != true else {
                                self.finish(.failure("interrupted"), gate: gate)
                                return
                            }
                            self.applyCaptureOrientation(
                                horizonAngle: horizonAngle,
                                fallbackOrientation: fallbackOrientation
                            )
                            self.photoID = settings.uniqueID
                            self.output.capturePhoto(with: settings, delegate: self)
                        }
                    }
                }
            } catch {
                self.finish(.failure("unavailable"), gate: gate)
            }
        }
    }

    private func applyCaptureOrientation(
        horizonAngle: CGFloat?,
        fallbackOrientation: AVCaptureVideoOrientation
    ) {
        guard let connection = output.connection(with: .video) else { return }
        if #available(iOS 17.0, *),
           let angle = horizonAngle,
           connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
            return
        }
        if connection.isVideoOrientationSupported {
            connection.videoOrientation = fallbackOrientation
        }
    }

    private func configureIfNeeded(lens: MuseCameraLens) throws {
        if configuredLens == lens, activeInput != nil, outputAdded { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: lens.avPosition) else {
            throw NativeServiceError.unavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if let previous = activeInput {
            session.removeInput(previous)
            activeInput = nil
            configuredLens = nil
        }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else {
            throw NativeServiceError.unavailable
        }
        session.addInput(input)
        if !outputAdded {
            guard session.canAddOutput(output) else {
                session.removeInput(input)
                throw NativeServiceError.unavailable
            }
            session.addOutput(output)
            outputAdded = true
        }
        activeInput = input
        configuredLens = lens
        if #available(iOS 17.0, *) {
            DispatchQueue.main.async { [weak self] in
                self?.rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            }
        }
    }

    private func beginOrientationTrackingIfNeeded() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isTrackingOrientation else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        isTrackingOrientation = true
    }

    private func endOrientationTrackingIfNeeded() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isTrackingOrientation else { return }
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        isTrackingOrientation = false
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        sessionQueue.async {
            guard let gate = self.gate, self.photoID == photo.resolvedSettings.uniqueID else { return }
            guard error == nil, let original = photo.fileDataRepresentation(),
                  let encoded = MuseJPEG.bounded(
                    original,
                    maxBytes: self.maxBytes,
                    maxDimension: self.maxDimension
                  ), let source = CGImageSourceCreateWithData(encoded as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
                self.finish(.failure("capture_failed"), gate: gate)
                return
            }
            self.finish(CommandResult(success: true, value: [
                "mime_type": "image/jpeg",
                "data_base64": encoded.base64EncodedString(),
                "byte_count": encoded.count,
                "width": width.intValue,
                "height": height.intValue,
                "camera": (self.configuredLens ?? .back).rawValue,
                "captured_at": ISO8601DateFormatter().string(from: Date())
            ]), gate: gate)
        }
    }

    private func finish(_ result: CommandResult, gate: NativeCompletionGate) {
        guard self.gate === gate else { return }
        timeout?.cancel()
        timeout = nil
        if session.isRunning { session.stopRunning() }
        self.gate = nil
        photoID = nil
        DispatchQueue.main.async { [weak self] in
            self?.endOrientationTrackingIfNeeded()
        }
        gate.finish(result)
    }

    @objc private func applicationEnteredBackground() {
        sessionQueue.async {
            guard let gate = self.gate else { return }
            self.finish(.failure("foreground_required"), gate: gate)
        }
    }
}

private final class NativeVoiceRecorderService: NSObject, AVAudioRecorderDelegate {
    private let activity: NativeAudioActivity
    private var recorder: AVAudioRecorder?
    private var gate: NativeCompletionGate?
    private var timeout: DispatchWorkItem?
    private var fileURL: URL?
    private var maxBytes = 2 * 1024 * 1024

    init(activity: NativeAudioActivity) {
        self.activity = activity
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationEnteredBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func record(
        durationSeconds: TimeInterval,
        maxBytes: Int,
        completion: @escaping (CommandResult) -> Void
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard gate == nil else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }
        guard activity.begin() else {
            NativeCommandServices.deliver(.failure("busy"), to: completion)
            return
        }

        let gate = NativeCompletionGate(completion)
        self.gate = gate
        self.maxBytes = maxBytes
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("muse-voice-\(UUID().uuidString.lowercased()).wav")
        fileURL = url

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            finish(.failure("recording_failed", recordingFailure: .audioSession), gate: gate)
            return
        }
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.delegate = self
            self.recorder = recorder
            guard recorder.prepareToRecord(), recorder.record(forDuration: durationSeconds) else {
                finish(.failure("recording_failed", recordingFailure: .recorderStart), gate: gate)
                return
            }
            let work = DispatchWorkItem { [weak self, weak gate] in
                guard let self, let gate else { return }
                self.finish(.failure("timeout"), gate: gate)
            }
            timeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + durationSeconds + 2, execute: work)
        } catch {
            finish(.failure("recording_failed", recordingFailure: .recorderSetup), gate: gate)
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        recorder?.stop()
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        guard recorder === self.recorder, let gate else { return }
        guard flag else {
            finish(.failure("recording_failed", recordingFailure: .recorderUnsuccessful), gate: gate)
            return
        }
        guard let url = fileURL, let data = try? Data(contentsOf: url) else {
            finish(.failure("payload_too_large", recordingFailure: .unreadableFile), gate: gate)
            return
        }
        guard !data.isEmpty else {
            finish(.failure("payload_too_large", recordingFailure: .emptyFile), gate: gate)
            return
        }
        guard data.count <= maxBytes else {
            finish(.failure("payload_too_large"), gate: gate)
            return
        }
        finish(CommandResult(success: true, value: [
            "mime_type": "audio/wav",
            "data_base64": data.base64EncodedString(),
            "byte_count": data.count,
            "duration_ms": data.count * 1_000 / 48_000,
            "sample_rate": 24_000,
            "channels": 1
        ]), gate: gate)
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        guard recorder === self.recorder, let gate else { return }
        finish(.failure("recording_failed", recordingFailure: .encoding), gate: gate)
    }

    private func finish(_ result: CommandResult, gate: NativeCompletionGate) {
        guard self.gate === gate else { return }
        timeout?.cancel()
        timeout = nil
        self.gate = nil
        recorder?.stop()
        recorder = nil
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        fileURL = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        activity.end()
        gate.finish(result)
    }

    @objc private func applicationEnteredBackground() {
        guard let gate else { return }
        finish(.failure("foreground_required"), gate: gate)
    }
}

enum MuseCameraLens: String {
    case back
    case front

    var avPosition: AVCaptureDevice.Position {
        switch self {
        case .back: return .back
        case .front: return .front
        }
    }

    init?(arguments: [String: Any]) {
        guard Set(arguments.keys).isSubset(of: ["camera"]) else { return nil }
        guard let raw = arguments["camera"] else {
            self = .front
            return
        }
        guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return nil
        }
        switch text {
        case "back", "rear", "environment", "задняя", "основная": self = .back
        case "", "front", "selfie", "user", "передняя", "фронтальная", "селфи": self = .front
        default: return nil
        }
    }
}

private enum NativeServiceError: Error {
    case unavailable
}

private func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread { work() }
    else { DispatchQueue.main.async(execute: work) }
}
