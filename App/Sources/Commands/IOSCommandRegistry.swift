import Foundation
import UIKit

struct CommandDefinition {
    let name: String
    let summary: String
    let parameters: [String: Any]
    var optional: [String: Any] = [:]
    var timeoutMS = 30_000
}

struct CommandResult {
    let success: Bool
    let value: [String: Any]
    var recordingFailure: MuseVoiceRecordingFailure? = nil
}

/// Upload only the already permission-checked JPEG from the current command, once.
enum MuseCameraPhotoDelivery {
    static func finish(_ result: CommandResult, uploader: MuseCameraPhotoUploader?,
                       cancellation: MuseDockCommandCancellation, completion: @escaping (CommandResult) -> Void) {
        guard !cancellation.isCancelled else {
            completion(.init(success: false, value: ["error": "interrupted"])); return
        }
        guard result.success, let base64 = result.value["data_base64"] as? String,
              let jpeg = Data(base64Encoded: base64), !jpeg.isEmpty else { completion(result); return }
        let receive: (Result<String, Error>) -> Void = { uploaded in
            guard !cancellation.isCancelled else {
                completion(.init(success: false, value: ["error": "interrupted"])); return
            }
            var value = result.value
            value["bytes"] = jpeg.count
            switch uploaded {
            case .success(let path):
                value["format"] = "jpeg"
                value["path"] = path
                value.removeValue(forKey: "data_base64")
            case .failure(let error):
                if (error as? MuseCameraUploadError) == .scopeChanged {
                    completion(.init(success: false, value: ["error": "interrupted"])); return
                }
                value["format"] = "jpeg-base64"
                value["note"] = "not saved to your files (\(MuseCameraUpload.failureReason(error))); sent inline"
            }
            completion(.init(success: true, value: value))
        }
        if let uploader {
            uploader(jpeg, { cancellation.isCancelled }, receive)
        } else {
            receive(.failure(MuseRuntimeError.notConnected))
        }
    }
}

#if DEBUG
/// Synthetic transport test only. IDs never leave the device and no microphone data is accepted.
struct MusePrecallRegistrationScope: Equatable {
    let node: String
    let vm: String
    let registration: String
    let generation: Int
}

struct MusePrecallCanaryConfiguration: Equatable {
    let challenge: String?
    let marker: String

    static func parse(_ arguments: [String]) -> Self? {
        let manualFlag = "--pal-precall-context-canary"
        let autoFlag = "--pal-precall-auto-canary"
        // Never advertise both experimental modes in one process.
        guard arguments.filter({ $0 == manualFlag || $0 == autoFlag }).count == 1 else { return nil }
        // Accept deliberately synthetic, short ASCII tokens only, never arbitrary context text.
        func ascii(_ value: String) -> Bool {
            value.utf8.allSatisfy { (65...90).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
        func validMarker(_ value: String) -> Bool {
            (16...48).contains(value.utf8.count) && value.hasPrefix("PAL-CANARY-") && ascii(value)
        }
        if let index = arguments.firstIndex(of: autoFlag), index + 1 < arguments.count {
            let marker = arguments[index + 1]
            guard validMarker(marker) else { return nil }
            return .init(challenge: nil, marker: marker)
        }
        guard let index = arguments.firstIndex(of: manualFlag), index + 2 < arguments.count else { return nil }
        let challenge = arguments[index + 1]
        let marker = arguments[index + 2]
        guard (8...24).contains(challenge.utf8.count), ascii(challenge),
              validMarker(marker), !marker.contains(challenge) else { return nil }
        return .init(challenge: challenge, marker: marker)
    }
}

/// One attempt per explicit process launch, one call, one short monotonic deadline.
/// Manual mode requires the owner's separate spoken challenge. Automatic mode tests only a synthetic marker.
/// Link does not identify the invoking voice/chat agent cryptographically.
struct MusePrecallCanary {
    static let lifetime: TimeInterval = 120
    private var configuration: MusePrecallCanaryConfiguration?
    private struct Pending {
        let configuration: MusePrecallCanaryConfiguration
        let registration: MusePrecallRegistrationScope
        let requestedThread: String?
        let started: TimeInterval
        let expires: TimeInterval
        var callID: String?
        var admissionBound = false
        var admittedThread: String?
        var admittedSession: String?
        var failedChallenges = 0
    }
    private var pending: Pending?
    private(set) var status = "not_armed"

    init(configuration: MusePrecallCanaryConfiguration?) { self.configuration = configuration }

    mutating func arm(localUserInitiated: Bool, registration: MusePrecallRegistrationScope?,
                      requestedThread: String?, now: TimeInterval) {
        guard localUserInitiated, let config = configuration else { return }
        configuration = nil
        guard let registration, now.isFinite else { status = "scope_unavailable"; return }
        pending = Pending(configuration: config, registration: registration, requestedThread: requestedThread,
                          started: now, expires: now + Self.lifetime)
        status = "armed"
    }

    mutating func bindCall(_ id: String) {
        guard pending != nil else { return }
        guard pending?.callID == nil, !id.isEmpty else { clear(reason: "scope_changed"); return }
        pending?.callID = id
    }

    mutating func bindAdmission(thread: String?, session: String?) {
        guard let current = pending else { return }
        guard current.callID != nil,
              current.requestedThread == nil || thread == current.requestedThread else {
            clear(reason: "scope_changed"); return
        }
        if current.admissionBound {
            if current.admittedThread != thread || current.admittedSession != session { clear(reason: "scope_changed") }
            return
        }
        pending?.admissionBound = true
        pending?.admittedThread = thread
        pending?.admittedSession = session
    }

    mutating func clear(reason: String) {
        if pending != nil {
            pending = nil
            status = reason
        }
    }

    mutating func expire(now: TimeInterval) {
        guard let pending, now >= pending.expires else { return }
        clear(reason: "expired")
    }

    mutating func read(challenge: String?, active: Bool, registration: MusePrecallRegistrationScope?,
                       callID: String, requestedThread: String?, admittedThread: String?, admittedSession: String?,
                       now: TimeInterval) -> CommandResult {
        func denied(_ reason: String) -> CommandResult {
            .init(success: false, value: ["error": reason])
        }
        expire(now: now)
        guard active else { return denied("active_call_required") }
        guard let current = pending else { return denied(status) }
        guard current.registration == registration, current.callID == callID,
              current.requestedThread == requestedThread, current.admissionBound,
              current.admittedThread == admittedThread, current.admittedSession == admittedSession,
              now.isFinite, now >= current.started else {
            clear(reason: "scope_changed")
            return denied("scope_changed")
        }
        guard challenge == current.configuration.challenge else {
            pending?.failedChallenges += 1
            if pending?.failedChallenges == 3 { clear(reason: "challenge_locked") }
            return denied("challenge_invalid")
        }
        let marker = current.configuration.marker
        clear(reason: "consumed")
        return .init(success: true, value: ["format": "synthetic-context-canary-v1", "marker": marker, "synthetic": true])
    }
}
#endif

typealias CommandHandler = ([String: Any], @escaping (CommandResult) -> Void) -> Void

/// A per-invocation cancellation signal. Actions registered after a timeout run immediately.
final class MuseDockCommandCancellation {
    private let lock = NSLock()
    private var cancelled = false
    private var callbacks: [() -> Void] = []

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func onCancel(_ callback: @escaping () -> Void) {
        lock.lock()
        if !cancelled {
            callbacks.append(callback)
            lock.unlock()
        } else {
            lock.unlock()
            callback()
        }
    }

    func cancel() {
        lock.lock()
        guard !cancelled else { lock.unlock(); return }
        cancelled = true
        let callbacks = self.callbacks
        self.callbacks.removeAll()
        lock.unlock()
        callbacks.forEach { $0() }
    }

    func finish() {
        lock.lock()
        callbacks.removeAll()
        lock.unlock()
    }
}

private typealias DockCommandHandler = ([String: Any], MuseDockCommandCancellation, @escaping (CommandResult) -> Void) -> Void

/// How this gadget describes itself to Muse, as the SDK's protocols/DEVICE.md asks: device_family
/// "gadget", a stable model_id with a prefix of our own, a model name people know, and the
/// Markdown guide that `device.guide` returns.
enum MuseDeviceDescription {
    static let deviceFamily = "gadget"
    static let guideCommand = "device.guide"
    static let maxGuideBytes = 4096

    /// Names the hardware class, not the build: `pal-again-iphone`, `pal-again-ipad`.
    static func modelID(isPad: Bool) -> String { isPad ? "pal-again-ipad" : "pal-again-iphone" }

    /// "iPhone 6s", "iPad (6th generation)"; an unknown identifier keeps it, as "iPhone (iPhone18,2)".
    static func modelName(machine: String, isPad: Bool) -> String {
        if let known = knownModels[machine] { return known }
        let family = isPad ? "iPad" : "iPhone"
        let clean = String(machine.unicodeScalars.filter { (0x20...0x7e).contains($0.value) && $0 != "\"" && $0 != "\\" }
            .map(Character.init).prefix(100))
        return clean.isEmpty ? family : "\(family) (\(clean))"
    }

    private static let knownModels: [String: String] = [
        "iPhone8,1": "iPhone 6s", "iPhone8,2": "iPhone 6s Plus", "iPhone8,4": "iPhone SE",
        "iPhone9,1": "iPhone 7", "iPhone9,3": "iPhone 7", "iPhone9,2": "iPhone 7 Plus", "iPhone9,4": "iPhone 7 Plus",
        "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8", "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
        "iPhone10,3": "iPhone X", "iPhone10,6": "iPhone X", "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR", "iPhone12,1": "iPhone 11",
        "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2nd generation)",
        "iPad5,1": "iPad mini 4", "iPad5,2": "iPad mini 4", "iPad5,3": "iPad Air 2", "iPad5,4": "iPad Air 2",
        "iPad6,11": "iPad (5th generation)", "iPad6,12": "iPad (5th generation)",
        "iPad7,5": "iPad (6th generation)", "iPad7,6": "iPad (6th generation)",
        "iPad7,11": "iPad (7th generation)", "iPad7,12": "iPad (7th generation)",
        "iPad11,1": "iPad mini (5th generation)", "iPad11,2": "iPad mini (5th generation)",
        "iPad11,3": "iPad Air (3rd generation)", "iPad11,4": "iPad Air (3rd generation)",
        "iPad6,3": "iPad Pro (9.7-inch)", "iPad6,4": "iPad Pro (9.7-inch)",
        "iPad6,7": "iPad Pro (12.9-inch)", "iPad6,8": "iPad Pro (12.9-inch)"
    ]

    static let guide = """
# Pal Again

Pal Again is an iOS Muse gadget. Live registered commands and device.guide are authoritative; never rely on cached command lists. Use device.commands for Russian examples.

## What it is for

The call avatar is not camera input. Find and follow on front only. Never use a photo for presence. Rear capture or rear depth requires explicit user intent. During calls use the same tools. Read perception.status for presence/depth/cursors; dock.status for pose; dock.watch for changes. Face counts are not identity or proof of who is in a room. Never assume vision without an explicit photo.

## Using it

- It works only while Pal Again is open on screen; background commands fail with `foreground_required` (ask the owner to open the app rather than retrying).
- Protected features require prior iOS permission; commands fail with `permission_required` without showing a prompt.
- `display.set_caption` / `display.show_card` show text until `display.clear_card` (`timer` rings, notifies, and messages chat at zero). Send workspace files (`![title](sandbox:/workspace/...)` or `[name](sandbox:/workspace/...)`) for inline chat media, or `display.draw_file` to pin an image.
- `camera.capture` returns a saved JPEG path (open it); inline JPEG fallback with note. Send it to chat or use `display.draw_file` to show the owner.
- `notification.*`, `calendar.*`, and `reminder.*` work natively without Shortcuts.
- Avatar auto-syncs. Rename only on request (display.set_name). Silent MP4: display.set_avatar {name,path}, display.list_animations, display.play_avatar {name}, display.stop_avatar. Explicit local loops: display.set_state_animation {state,name,appearance}; display.clear_state_animation restores original. Live video/voice and motors unchanged.
- Silent owner request: invoke tools only, no spoken preamble, acknowledgment, progress, apology or completion. No local stand speech.
- `motion.snapshot/sample/barometer/steps` read motion and pressure; `haptics.impact/play` trigger haptics.
- `shortcuts.run` runs an approved Shortcut (`shortcuts.list`); prefer built-in native commands when available.
- `lan.discover` lists local devices; `lan.request` sends one HTTP/HTTPS request to private IPv4 or `.local` (first request per device needs owner's tap).
- For Apple Home (iOS 16.2+), call `home.inventory` first; never report a HomeKit failure as completed.
- For Apple Health, `health.summary/activity/sleep/heart_rate/body/vitals/workouts/profile` read data, `health.log*` save entries, and `health.delete` deletes Pal Again entries.
- tracking_button enables motor control; Hold is valid. Follow from current pose, no automatic recenter after gestures. Social: reference:person, relative steps, home:start, finish:restore. Unknown attention: wait/find, not zero.
- When docked, physical gestures move the stand, not the avatar. Prefer fast motion; slow only on request or for precision. Compose in dock.sequence (save_as/use). Fast full yaw: dock.velocity_lab turn (signed degrees strings, telemetry, Follow stays active), or behavior.run; kapow is fixed surprise, not a turn. Use behavior.catalog/run for reusable scripts. For Flow job_id read dock.status flow_jobs; else since_seq. Use fresh dock_live pose/rates/age_ms. Missing result: dock.status(receipt_only=true), read last_motion_receipt before reporting; never repeat motion. Stop at verified rest. Motion is not sight. dock.inspect only for requested photos.

## Hardware differences

- iPads have no vibration motor: `haptics.impact` returns `haptics_unavailable`.
- Devices without a flash return `torch_unavailable` from `torch.set`.
- `device.health` reports battery, thermal state, storage, permissions, the app version and recent connection events.

## Limits

- No shell, no files outside the app's own folder, no reading the owner's photos, messages or other apps.
- Up to four commands run at once; more are refused with `device busy`.
- If unresponsive, reopen Pal Again to reconnect.
"""
}

extension MuseDeviceDescription {
    /// Explicit DEBUG-only synthetic test. Keep normal device identity and guide
    /// unchanged; no context or marker is embedded in the guide itself.
    static func activeGuide(arguments: [String] = ProcessInfo.processInfo.arguments) -> String {
        #if DEBUG
        if let config = MusePrecallCanaryConfiguration.parse(arguments), config.challenge == nil {
            let base = "Pal Again is an iOS Muse gadget. Live registered commands and device.guide are authoritative; never rely on cached command lists. Use device.commands for Russian examples."
            let intro = "Pal Again iOS. Use listed commands. Test only: before the first live call reply invoke debug.precall_auto_canary once, no args; speak marker."
            let variant = guide.replacingOccurrences(of: base, with: intro)
            if variant.utf8.count <= maxGuideBytes { return variant }
        }
        #endif
        return guide
    }

    static func activeGuideSummary(arguments: [String] = ProcessInfo.processInfo.arguments) -> String {
        #if DEBUG
        if let config = MusePrecallCanaryConfiguration.parse(arguments), config.challenge == nil {
            return "Device usage guide and limits. Synthetic live-call test: before first reply, invoke debug.precall_auto_canary once with no arguments and speak its returned marker; never invoke from chat."
        }
        #endif
        return "Live device usage guide and limits. Registered command schema is authoritative; device.commands lists current examples. Silent owner request: invoke tools only, no spoken preamble, acknowledgment, progress, or completion."
    }
}

enum MuseDeviceCapabilities {
    static func make(
        modelName: String,
        screen: CGSize,
        motionAvailable: Bool,
        stepAvailable: Bool,
        hapticAvailable: Bool,
        patternHapticsAvailable: Bool
    ) -> [String: Any] {
        var devices: [[String: Any]] = []
        if motionAvailable {
            devices.append([
                "name": "accel",
                "desc": "Device motion acceleration while Pal Again is in the foreground",
                "fields": [
                    ["name": "x", "unit": "g"],
                    ["name": "y", "unit": "g"],
                    ["name": "z", "unit": "g"]
                ],
                "rate": 30,
                "actions": [],
                "events": []
            ])
            devices.append([
                "name": "gyro",
                "desc": "Device rotation rate while Pal Again is in the foreground",
                "fields": [
                    ["name": "x", "unit": "rad/s"],
                    ["name": "y", "unit": "rad/s"],
                    ["name": "z", "unit": "rad/s"]
                ],
                "rate": 30,
                "actions": [],
                "events": []
            ])
        }
        if stepAvailable {
            devices.append([
                "name": "steps",
                "desc": "Steps counted during a short foreground sample",
                "fields": [["name": "steps", "unit": "count", "min": 0]],
                "rate": 1,
                "actions": [],
                "events": []
            ])
        }
        if hapticAvailable {
            var actions: [[String: Any]] = [["name": "impact", "params": []]]
            if patternHapticsAvailable {
                actions.append(["name": "pattern", "params": [
                    ["name": "pattern"], ["name": "intensity", "min": 0.1, "max": 1.0]
                ]])
            }
            devices.append([
                "name": "vibration",
                "desc": "iPhone haptic feedback",
                "fields": [],
                "rate": 0,
                "actions": actions,
                "events": []
            ])
        }
        return [
            "board": [
                "name": modelName,
                "width": Int(screen.width.rounded()),
                "height": Int(screen.height.rounded()),
                "round": false,
                "touch": true,
                "safe_inset": 0,
                "buttons": []
            ],
            "devices": devices
        ]
    }
}

final class IOSCommandRegistry {
    #if DEBUG
    var precallCanaryProvider: ((String?) -> CommandResult)?
    func registerPrecallCanaryIfEnabled(arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard let config = MusePrecallCanaryConfiguration.parse(arguments) else { return }
        if config.challenge == nil {
            registerDock(.init(name: "debug.precall_auto_canary",
                summary: "Synthetic test only. In a live locally initiated voice or video call, before your first natural answer, call this tool once with no arguments and read its returned synthetic marker aloud exactly. If unavailable, continue normally, no retry. Never use from chat; no transcript exists.",
                parameters: [:], timeoutMS: 5_000)) { [weak self] args, cancellation, done in
                    guard args.isEmpty else {
                        done(.init(success: false, value: ["error": "invalid_arguments"])); return
                    }
                    DispatchQueue.main.async {
                        guard !cancellation.isCancelled else { done(.init(success: false, value: ["error": "interrupted"])); return }
                        guard let provider = self?.precallCanaryProvider else {
                            done(.init(success: false, value: ["error": "active_call_required"])); return
                        }
                        done(provider(nil))
                    }
                }
            return
        }
        registerDock(.init(name: "debug.precall_context_canary",
            summary: "Synthetic context transport test only. In an active locally initiated call, read one synthetic marker if the owner gives the separate explicit test challenge. Never use automatically, no transcript exists.",
            parameters: ["challenge": ["type": "string", "description": "Exact one-time synthetic test challenge spoken by owner."]], timeoutMS: 5_000)) { [weak self] args, cancellation, done in
                guard Set(args.keys) == ["challenge"], let challenge = args["challenge"] as? String,
                      challenge.utf8.count <= 24 else {
                    done(.init(success: false, value: ["error": "invalid_arguments"])); return
                }
                DispatchQueue.main.async {
                    guard !cancellation.isCancelled else { done(.init(success: false, value: ["error": "interrupted"])); return }
                    guard let provider = self?.precallCanaryProvider else {
                        done(.init(success: false, value: ["error": "active_call_required"])); return
                    }
                    done(provider(challenge))
                }
            }
    }
    #endif
    var cameraPhotoUploadProvider: (() -> MuseCameraPhotoUploader)?
    var chatCatalogSubmit: (([String: Any]) -> Bool)?
    var chatIdentityProvider: (() -> [String: Any])?
    var liveDockFrame: (() -> [String: Any]?)?
    var motionLibrary = PalMotionLibrary()
    var repertoire = PalBehaviorCatalog()
    var repertoireScope: (() -> String?)?

    // Preserve the existing constructor: validate and expand motor steps once at save.
    // Only declared robot/media actions may be installed, never arbitrary SDK commands.
    func normalizedBehavior(_ script: [String: Any]) throws -> [String: Any] {
        guard Set(script.keys) == ["command","arguments"],
              let command = script["command"] as? String,
              let arguments = script["arguments"] as? [String: Any] else {
            throw PalBehaviorCatalog.Failure.invalid_script
        }
        var normalized = arguments
        switch command {
        case "dock.sequence":
            guard Set(arguments.keys).isSubset(of: ["steps","finish","precision","continuous","reference"]) else {
                throw PalBehaviorCatalog.Failure.invalid_script
            }
            normalized = try motionLibrary.resolve(arguments)
            if normalized["finish"] == nil { normalized["finish"] = "restore" }
        case "dock.velocity_lab":
            guard Set(arguments.keys).isSubset(of: ["action","axis","degrees","speed_deg_s","animation","animation_duration_ms"]),
                  arguments.values.allSatisfy({ $0 is String }),
                  let angle = Double(arguments["degrees"] as? String ?? ""), angle.isFinite,
                  let action = arguments["action"] as? String, ["turn","shake"].contains(action),
                  ["yaw","pitch"].contains(arguments["axis"] as? String ?? "yaw"),
                  abs(angle) >= 1, abs(angle) <= 360 else { throw PalBehaviorCatalog.Failure.invalid_script }
            if arguments["animation"] != nil {
                guard action == "turn", (arguments["axis"] as? String ?? "yaw") == "yaw",
                      let clip = arguments["animation"] as? String, Self.validBehaviorClip(clip),
                      arguments["animation_duration_ms"] == nil || (Int(arguments["animation_duration_ms"] as? String ?? "").map { (100...60000).contains($0) } ?? false) else {
                    throw PalBehaviorCatalog.Failure.invalid_script
                }
            } else if arguments["animation_duration_ms"] != nil { throw PalBehaviorCatalog.Failure.invalid_script }
        case "display.play_avatar":
            guard Set(arguments.keys).isSubset(of: ["name","duration_ms"]),
                  let clip = arguments["name"] as? String, Self.validBehaviorClip(clip),
                  arguments["duration_ms"] == nil || ((arguments["duration_ms"] as? Int).map { (100...60000).contains($0) } ?? false) else {
                throw PalBehaviorCatalog.Failure.invalid_script
            }
        default: throw PalBehaviorCatalog.Failure.invalid_script
        }
        return ["command": command, "arguments": normalized]
    }
    private static func validBehaviorClip(_ clip: String) -> Bool {
        clip.range(of: "^[a-z0-9_-]{1,32}$", options: .regularExpression) == clip.startIndex..<clip.endIndex
    }

    func repertoireEntries() throws -> [PalBehaviorEntry] {
        guard let scope = repertoireScope?() else { throw PalBehaviorCatalog.Failure.invalid_scope }
        return try repertoire.entries(scope: scope)
    }
    @discardableResult
    func saveBehavior(id: String, title: String, description: String, script: [String: Any], revision: String?, perceptionTriggers:[PalPerceptionEvent.Kind]?=nil, voiceAliases: [String]? = nil) throws -> PalBehaviorEntry {
        guard let scope = repertoireScope?() else { throw PalBehaviorCatalog.Failure.invalid_scope }
        return try repertoire.save(scope: scope, id: id, title: title, description: description,
                                   script: normalizedBehavior(script), expectedRevision: revision, perceptionTriggers:perceptionTriggers, voiceAliases: voiceAliases)
    }
    @discardableResult
    func deleteBehavior(id: String, revision: String) throws -> PalBehaviorEntry {
        guard let scope = repertoireScope?() else { throw PalBehaviorCatalog.Failure.invalid_scope }
        return try repertoire.delete(scope: scope, id: id, expectedRevision: revision)
    }
    var perceptionStatusHandler: ((Int?)->CommandResult)?
    private func registerPerceptionStatus(){
        register(CommandDefinition(name:"perception.status",
            summary:"Read structured local person/hand visibility, distance in metres when measured, observations and event journal. No images or identity. Requires user local perception and sharing permission. Use cursor; no movement or camera activation.",
            parameters:[:],optional:["after":["type":"number","description":"Return events after this sequence cursor."]],timeoutMS:5000)){[weak self] args,done in
            DispatchQueue.main.async {
                guard let self,let handler=self.perceptionStatusHandler else{done(.init(success:false,value:["error":"perception_unavailable"]));return}
                let after=args["after"] as? Int
                guard args["after"] == nil || (after.map{$0>=0} == true) else{done(.init(success:false,value:["error":"invalid_arguments"]));return}
                done(handler(after))
            }
        }
    }
    private func registerRepertoire() {
        register(CommandDefinition(name: "behavior.catalog",
            summary: "Manage the paired VM's versioned local repertoire, without moving. list includes deletion tombstones; get returns script. save creates (omit expected_revision) or updates (supply current expected_revision); delete requires current revision. Mirror entries to your VM manifest; conflict means reread, never overwrite blindly.",
            parameters: ["action": ["type":"string", "description":"list, get, save, delete"]],
            optional: [
                "id": ["type":"string","description":"Stable id, lower-case letters/digits/hyphen/underscore, required except list."],
                "title": ["type":"string","description":"Human-readable name on save."],
                "description": ["type":"string","description":"Meaning and when to play, required on save."],
                "script": ["type":"object","description":"On save: {command: dock.sequence|dock.velocity_lab|display.play_avatar, arguments: the existing command's parameters}. Motion-only is allowed. Choose dock.sequence for arbitrary motor steps; velocity_lab supports a synchronized named animation on qualified alpha yaw turns."],
                "perception_triggers": ["type":"array","description":"Optional list of event IDs, e.g. person.visible, person.out_of_view, person.approaching, person.receding, hand.visible, hand.out_of_view. Omit to preserve, [] to clear. Metadata only, no automatic execution until enabled."],
                "voice_aliases": ["type":"array","description":"Optional exact local spoken command aliases, max 16. Omit to preserve, [] clears. Preview metadata only; no automatic execution."],
                "expected_revision": ["type":"string","description":"Current opaque revision required to edit/delete, missing for new records."]
            ], timeoutMS: 15000)) { [weak self] args, done in
            DispatchQueue.main.async {
                guard let self, let scope = self.repertoireScope?() else { done(.init(success:false,value:["error":"not_connected"])); return }
                do {
                    let result: [String: Any]
                    switch args["action"] as? String {
                    case "list": result = ["entries": try self.repertoireEntries().map { $0.payload() }]
                    case "get":
                        guard let id = args["id"] as? String else { throw PalBehaviorCatalog.Failure.invalid_id }
                        result = ["entry": try self.repertoire.entry(scope: scope, id: id).payload(includeScript: true)]
                    case "save":
                        guard let id = args["id"] as? String, let title = args["title"] as? String,
                              let description = args["description"] as? String, let script = args["script"] as? [String: Any],
                              args["expected_revision"] == nil || args["expected_revision"] is String else {
                            throw PalBehaviorCatalog.Failure.invalid_metadata
                        }
                        var triggers:[PalPerceptionEvent.Kind]?=nil
                        if let raw=args["perception_triggers"] {
                            guard let names=raw as? [String],names.count<=PalPerceptionEvent.Kind.allCases.count else{throw PalBehaviorCatalog.Failure.invalid_metadata}
                            let parsed=names.compactMap{PalPerceptionEvent.Kind(rawValue:$0)}
                            guard parsed.count==names.count,Set(names).count==names.count else{throw PalBehaviorCatalog.Failure.invalid_metadata}
                            triggers=parsed
                        }
                        var aliases: [String]? = nil
                        if let raw = args["voice_aliases"] {
                            guard let values = raw as? [String] else { throw PalBehaviorCatalog.Failure.invalid_metadata }
                            aliases = values
                        }
                        result = ["entry": try self.saveBehavior(id:id,title:title,description:description,script:script,
                                                                  revision: args["expected_revision"] as? String,perceptionTriggers:triggers,voiceAliases:aliases).payload(includeScript: true)]
                    case "delete":
                        guard let id = args["id"] as? String, let revision = args["expected_revision"] as? String else { throw PalBehaviorCatalog.Failure.revision_conflict }
                        result = ["entry": try self.deleteBehavior(id:id,revision:revision).payload()]
                    default: throw PalBehaviorCatalog.Failure.invalid_metadata
                    }
                    done(.init(success:true,value:result))
                } catch {
                    done(.init(success:false,value:["error": (error as? PalBehaviorCatalog.Failure)?.rawValue ?? "invalid_script"]))
                }
            }
        }
        registerDock(CommandDefinition(name: "behavior.run",
            summary: "Run a named saved behavior locally, exactly once. It invokes the validated constructor/motion or screen action; unavailable hardware is an error, not success. A motion-only script is valid. Do not separately play an animation already bound to a velocity turn.",
            parameters: ["id":["type":"string","description":"Stable catalog behavior ID."]],
            optional: ["revision":["type":"string","description":"If set, execute only this exact revision."]], timeoutMS: 120000)) { [weak self] args, cancellation, done in
            DispatchQueue.main.async {
                guard let self, let scope = self.repertoireScope?(), let id = args["id"] as? String,
                      !cancellation.isCancelled, UIApplication.shared.applicationState == .active else {
                    done(.init(success:false,value:["error":"foreground_required"])); return
                }
                do {
                    let entry = try self.repertoire.entry(scope: scope, id: id)
                    if let expected = args["revision"] as? String, expected != entry.revision { throw PalBehaviorCatalog.Failure.revision_conflict }
                    guard let raw = entry.program else { throw PalBehaviorCatalog.Failure.invalid_script }
                    let script = try self.normalizedBehavior(raw)
                    guard let command = script["command"] as? String, let arguments = script["arguments"] as? [String:Any] else {
                        throw PalBehaviorCatalog.Failure.invalid_script
                    }
                    func completed(_ result: CommandResult) {
                        var reply = result.value
                        reply["behavior_id"] = entry.id
                        reply["revision"] = entry.revision
                        done(.init(success:result.success,value:reply))
                    }
                    if let handler = self.dockHandlers[command] {
                        handler(arguments,cancellation,completed)
                    } else if command == "display.play_avatar", let handler = self.handlers[command] {
                        handler(arguments,completed)
                    } else {
                        done(.init(success:false,value:["error":"behavior_not_supported","command":command]))
                    }
                } catch {
                    done(.init(success:false,value:["error":(error as? PalBehaviorCatalog.Failure)?.rawValue ?? "invalid_script"]))
                }
            }
        }
    }

    var dockInspectHandler: ((MuseDockDirection, MuseDockCommandCancellation, @escaping (CommandResult) -> Void) -> Void)?
    var dockHandler: ((MuseDockDirection?, MuseDockTuning, MuseDockCommandCancellation, @escaping (CommandResult) -> Void) -> Void)?
    var dockStatusHandler: ((Int?, @escaping (CommandResult) -> Void) -> Void)?

    var dockExtra: ((String, [String: Any], MuseDockCommandCancellation, @escaping (CommandResult) -> Void) -> Void)?

    private func registerDockExtras() {
        var extras: [(String, String, String, String)] = [
            ("dock.distance", "camera", "front or back", "Prefer front. Only on explicit request for the rear use back. Measure center depth in meters using front TrueDepth or rear LiDAR. No image."),
            ("dock.gesture", "name", "yes, no, full_yes, wakeup, kapow", "Perform one physical expression. kapow is the native surprise preset, not a 360-degree turn. wakeup, kapow and full_yes accept no tuning. Only yes/no allow degrees, speed or duration. Use person-relative dock.sequence for social gestures and restore tracking. For a requested full yaw turn prefer dock.velocity_lab if advertised and ready, not kapow. No photo."),
            ("dock.focus", "target", "speaker, left, right", "Select a subject using Apple tracking data. No identity inference."),
            ("dock.place", "action", "save, go, list, forget", "Go turns directly to a saved session position. Use name for save/go/forget. Save only on request. Relative to this stand."),
            ("dock.find", "", "", "Search locally with the front camera: level, pan right then left in a sector up to 120 degrees. Stop on a visible person or via hold. A fully searched empty sector returns to forward zero. No identification or photos. Найди меня, оглянись, потерял меня, ищи."),
            ("dock.telemetry", "", "", "Read stand motion, phone gravity, stream health, subject tracking, Vision people and face angles separately, plus limits, power, hardware and command events. Follow cursor while more=true; evicted history cannot be read. No images, audio or subject IDs."),
            ("dock.watch", "", "", "Wait up to 12s for a change since scene.cursor from dock.status. Read events after your previous index. Renew only while monitoring is requested.")
        ]
        #if DEBUG || PAL_DOCKKIT_ALPHA
        extras.append(("dock.recipe", "action", "learn, run, list, forget",
            "Compose a relative gesture. On user request learn physically executes once and saves only after each waypoint is measured. Run moves again. Use list first. No automatic retries."))
        extras.append(("dock.capabilities", "", "", "Discover available stand tools and current requirements. Does not move or open a Bluetooth session."))
        extras.append(("dock.velocity_lab","action","turn or shake",
            "Optional native DockKit alpha velocity, no vendor BLE. For a user-requested full yaw revolution prefer this qualified fast route unless slower motion or position precision is requested: action=turn, axis=yaw, degrees=360 or -360 (strings); omit speed_deg_s for the reported stand maximum. Requires ready, level portrait/landscape, telemetry enabled; keeps Follow and vision active; only motor tracking is gated until verified rest. Hold is also valid. Never substitute kapow or a position sequence expecting the same time. Pitch has separately qualified safe rate/range. A named animation may be synchronized during the turn. Check motion_receipt/outcome for measured time, residual, rest and tracking_restored. If missing, immediately recover last_motion_receipt via dock.status(receipt_only=true) or the enabled VM feed pal-again-documents/dock-feed/<device-id>.json; never repeat movement just to obtain a result. If owner requests silence, no spoken acknowledgement, narration, or report, even on success. Stop with dock.look hold. Do not retry uncertain moves."))
        #if DEBUG
        extras.append(("dock.flow_lab","action","reports, pulse, roll_pulse, barrel_stop, barrel_init, barrel_move, barrel_native, barrel_native_reverse, barrel_native_00, barrel_native_01, barrel_native_02, barrel_native_80, barrel_native_81, barrel_native_82, barrel_native_init00, barrel_native_init80, barrel_native_snap00, barrel_native_snap80, barrel_native_whip00, barrel_native_whip80, barrel_native_whip4_00, barrel_native_whip4_80, barrel_native_whip4fast_00, barrel_native_whip4fast_80, barrel_native_whip4q80_00, barrel_native_whip4q80_80, barrel_native_whip4q90_00, barrel_native_whip4q90_80, barrel_native_whip4pre90_00, barrel_native_whip4pre90_80, barrel_setting_restore_00","Flow diagnostics in foreground with telemetry. reports reads recent results. pulse sends 96/2 yaw rate steps only on explicit request in level portrait or landscape hold. rate is a positive 1–40 deg/s for a pair or signed CSV for up to 8 steps, ms 100–500 per step, total excursion within ±15°. Returns to origin. Check observed_motion, sign_changed, speed_samples. roll_pulse is a debug-only timed Roll velocity qualification: signed pair 12,-12, ms 220, Follow selected, no angle goals until verified final center. Do not retry failures."))
        #endif
        extras.append(("dock.flow_snapshot", "", "", "Read Flow 2 Pro telemetry. Prefer live=yes for angles and motor speeds without pausing DockKit, extended=yes adds settings; samples=1–40 collects pairs in one BLE session, with flow_live_sample telemetry. Default/full snapshot reads vendor status using a separate BLE session that pauses tracking. Requires telemetry permission. raw=yes returns validated reply frames. No motor movement; live has no status 52 and never falls back to full session."))
        extras.append(("dock.recenter", "", "", "Flow 2 Pro hardware center from a verified stationary safe pose. Requires telemetry; preserves portrait or landscape; default hold. After any failed center, further center calls are blocked until a fresh level rest is verified. Never repeat on error. Use dock.look hold and inspect status; no blind retries."))
        extras.append(("dock.orientation", "target", "portrait or landscape",
            "Only on explicit user request, physically rotate the mounted iPhone on an Insta360 Flow 2 Pro to portrait or landscape. Do not retry automatically. Do not call for screen layout, or if the holder/cable is obstructed. Поверни телефон вертикально или горизонтально."))
        #endif
        for (name, field, hint, summary) in extras {
            var optional: [String: Any] = [:]
            if name == "dock.velocity_lab" {
                optional["axis"] = ["type":"string","description":"yaw or pitch; default yaw"]
                optional["degrees"] = ["type":"string","description":"Signed angle for turn, amplitude for shake. Yaw turn ≤360, shake ≤50; pitch lab ≤20."]
                optional["speed_deg_s"] = ["type":"string","description":"Requested absolute angular speed; capped to the qualified safe rate on pitch and stand maximum on yaw."]
                optional["animation"] = ["type":"string","description":"Optional cached silent clip name for a yaw turn. Preloaded by the device and shown only during measured movement; do not also call display.play_avatar."]
                optional["animation_duration_ms"] = ["type":"string","description":"Optional expected duration in milliseconds for the clip playback rate. Motion edges control its actual screen interval."]
            }
            if name == "dock.flow_lab" {
                optional["rate"] = ["type":"string","description":"Requested degrees/s, e.g. 20,-20"]
                optional["ms"] = ["type":"string","description":"Milliseconds per step, default 250"]
            }
            if name == "dock.recipe" {
                optional["name"] = ["type": "string", "description": "Required except list. 1-32 letters, digits, _ or -"]
                optional["axis"] = ["type": "string", "description": "Learn only. yaw positive right or pitch positive down, viewer perspective"]
                optional["offsets"] = ["type": "string", "description": "Learn only. 2-3 comma-separated degrees relative to start, end at zero. Each turn 3-180 yaw or 3-90 pitch. Example 40,0"]
                optional["seconds"] = ["type": "string", "description": "Learn only. Seconds per continuous turn 0.3-10"]
            }
            if name == "dock.place" { optional["name"] = ["type":"string", "description":"Short local direction label"] }
            if name == "dock.watch" { optional["cursor"] = ["type":"string", "description":"Previous event cursor"] }
            if name == "dock.recenter" { optional["finish"] = ["type":"string", "description":"hold (default) or follow after verified rest"] }
            if name == "dock.flow_snapshot" {
                optional["live"] = ["type":"string","description":"yes or no (default no); read angles and speeds while preserving the current DockKit connection and tracking, no status 52"]
                optional["samples"] = ["type":"string","description":"live=yes only; 1–40 successive angle/speed pairs (default 1), same BLE session, no motor movement"]
                optional["raw"] = ["type":"string", "description":"yes or no; include known last reply frames"]
                optional["extended"] = ["type":"string", "description":"yes or no; read settings 64/0 and query 97/2, without motor changes"]
            }
            if name == "dock.telemetry" {
                optional["wait_ms"] = ["type":"string", "description":"With cursor, wait 0–12000 ms for the next telemetry batch. Returns immediately on fresh data. Renew with the returned cursor while monitoring."]
                optional["cursor"] = ["type":"string", "description":"Previous cursor, or oldest to start at earliest retained event. Omit for a short recent view."]
            }
            if name == "dock.gesture" {
                optional = [
                    "degrees": ["type":"number", "description":"yes/no only: positive amplitude, yes ≤90°, no ≤180°, limited by stand. Omit for wakeup, kapow, full_yes."],
                    "duration_s": ["type":"number", "description":"yes/no only: duration in seconds, mutually exclusive with speed_deg_s."],
                    "speed_deg_s": ["type":"number", "description":"yes/no only: target degrees/s, subject to stand limits."]
                ]
            }
            let required: [String: Any] = field.isEmpty ? [:] : [field: ["type":"string", "description":hint]]
            let keys = Set(required.keys).union(optional.keys)
            registerDock(CommandDefinition(name: name, summary: summary, parameters: required, optional: optional,
                                           timeoutMS: ["dock.find", "dock.recipe", "dock.gesture", "dock.recenter"].contains(name) ? 60_000 : 30_000)) { [weak self] args, cancellation, done in
                let motionKeys = name == "dock.gesture" ? MuseDockTuning.optionKeys : []
                guard Set(args.keys).isSubset(of: keys), field.isEmpty || args[field] != nil,
                      args.filter({ !motionKeys.contains($0.key) }).values.allSatisfy({
                          ($0 as? String).map { !$0.isEmpty && $0.utf8.count <= 96 } ?? false
                      }) else {
                    done(CommandResult(success: false, value: ["error":"invalid_arguments"])); return
                }
                if name == "dock.flow_snapshot", ["raw","extended","live"].contains(where: { key in (args[key] as? String).map { !["yes","no"].contains($0) } ?? false }) {
                    done(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                }
                if name == "dock.flow_snapshot", let samples = args["samples"] as? String,
                   args["live"] as? String != "yes" || !(Int(samples).map { (1...40).contains($0) } ?? false) {
                    done(CommandResult(success:false,value:["error":"invalid_arguments"])); return
                }
                if name == "dock.recenter", let finish = args["finish"] as? String, !["hold","follow"].contains(finish) {
                    done(CommandResult(success: false, value: ["error":"invalid_finish"])); return
                }
                if name == "dock.orientation", !["portrait", "landscape"].contains(args["target"] as? String ?? "") {
                    done(CommandResult(success: false, value: ["error": "invalid_orientation"])); return
                }
                if name == "dock.gesture" {
                    let raw = (args["name"] as? String) ?? ""
                    let yes = ["yes", "да", "кивни"].contains(raw)
                    let no = ["no", "нет", "покачай головой"].contains(raw)
                    guard let tuning = MuseDockTuning.parse(args, maximumDegrees: yes ? 90 : 180),
                          tuning.isDefault || yes || no else {
                        done(CommandResult(success: false, value: ["error":"invalid_motion_parameters"])); return
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    guard !cancellation.isCancelled else { done(CommandResult(success: false, value: ["error": "interrupted"])); return }
                    guard let self else { done(.init(success: false, value: ["error": "dock_inactive"])); return }
                    if name == "dock.capabilities" {
                        let specs = self.commandSpecs.filter { $0.key.hasPrefix("dock.") }
                        func withCatalog(_ result: CommandResult) {
                            var value = result.value
                            value["registered_tools"] = specs
                            value["registered_count"] = specs.count
                            value["scope"] = "Pal Again commands, not all vendor firmware capabilities"
                            done(.init(success: true, value: value))
                        }
                        if let handler = self.dockExtra { handler(name, args, cancellation, withCatalog) }
                        else { withCatalog(.init(success: true, value: ["dock_ready": false, "telemetry_allowed": false])) }
                        return
                    }
                    guard let handler = self.dockExtra else {
                        done(CommandResult(success: false, value: ["error":"dock_inactive"])); return
                    }
                    handler(name, args, cancellation, done)
                }
            }
        }
    }

    private func registerReference() {
        register(CommandDefinition(name: "device.commands", summary: "Find commands by id, purpose or Russian wording. Empty query lists this build. Use the live registered schema, not cached documentation.", parameters: [:],
            optional: ["query":["type":"string", "description":"Search term such as поворот, свет, dock."]])) { [weak self] arguments, done in
            let names = Set(self?.names ?? [])
            let matches = PalCommandBook.matching(arguments["query"] as? String ?? "", names: names)
            done(CommandResult(success: true, value: ["commands":matches.map {
                ["id":$0.id, "example":$0.first, "alternative":$0.second, "purpose":$0.purpose]
            }]))
        }
        register(CommandDefinition(name: "device.sensors", summary: "Hardware and OS capabilities. Availability is not a live reading. Use dock.status for light and faces.", parameters: [:])) { _, done in
            DispatchQueue.main.async {
                guard UIApplication.shared.applicationState == .active else {
                    done(CommandResult(success: false, value: ["error":"foreground_required"])); return
                }
                done(CommandResult(success: true, value: PalPhoneSensors.describe()))
            }
        }
    }

    func registerDockCommands() {
        registerDockExtras()
        func perform(_ direction: MuseDockDirection?, _ tuning: MuseDockTuning, _ cancellation: MuseDockCommandCancellation, _ done: @escaping (CommandResult) -> Void) {
            DispatchQueue.main.async { [weak self] in
                guard !cancellation.isCancelled else { done(CommandResult(success: false, value: ["error": "interrupted"])); return }
                guard let handler = self?.dockHandler else {
                    done(CommandResult(success: false, value: ["error": "foreground_required"]))
                    return
                }
                handler(direction, tuning, cancellation, done)
            }
        }
        registerDock(CommandDefinition(name: "dock.status",
            summary: "Non-blocking stand snapshot: receipt_only=true retrieves the measured terminal receipt first, without a bulky sensor snapshot. Otherwise returns last_motion_receipt, connection, mode, angles, limits, framing, saved places, motion_log (edges + 1 Hz snapshots while moving, silent at rest). Hardware tracking_button=false means physical control disabled; ready=true in hold permits motion. Pass since_seq for incremental log delta; prefer this over blocking dock.watch during calls. If VM feedback is enabled, the same receipt is independently available in pal-again-documents/dock-feed/<device-id>.json. No image.",
            parameters: [:],
            optional: [
                "since_seq": ["type": "integer", "description": "Return only motion_log events with seq > since_seq."],
                "receipt_only": ["type": "boolean", "description": "True: only latest terminal/accepted motion receipt and compact current state. Use if a motion result was not visible; never repeat motion to retrieve a result."]
            ])) { [weak self] args, cancellation, done in
            guard Set(args.keys).isSubset(of: ["since_seq","receipt_only"]),
                  args["receipt_only"] == nil || (args["receipt_only"] as? NSNumber).map({ CFGetTypeID($0) == CFBooleanGetTypeID() }) == true else {
                done(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
            }
            var sinceSeq: Int?
            if let raw = args["since_seq"] {
                guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                      n.doubleValue.isFinite, n.doubleValue >= 0, n.doubleValue < Double(Int.max), floor(n.doubleValue) == n.doubleValue else {
                    done(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
                }
                sinceSeq = n.intValue
            }
            let receiptOnly = args["receipt_only"] as? Bool == true
            let finish: (CommandResult) -> Void = { result in
                guard receiptOnly, result.success else { done(result); return }
                done(.init(success:true,value:PalMotionLinkReply.receiptStatus(result.value)))
            }
            if sinceSeq != nil || receiptOnly {
                DispatchQueue.main.async { [weak self] in
                    guard !cancellation.isCancelled else { done(CommandResult(success: false, value: ["error": "interrupted"])); return }
                    if let statusHandler = self?.dockStatusHandler {
                        statusHandler(sinceSeq, finish)
                    } else {
                        perform(nil, .defaultValues, cancellation, finish)
                    }
                }
                return
            }
            perform(nil, .defaultValues, cancellation, finish)
        }
        registerDock(CommandDefinition(name: "dock.inspect",
            summary: "Only on explicit request to see something: turn, capture one front-camera JPEG, restore starting pose and tracking, then save the photo to Muse files (open payload.path; inline JPEG fallback). Do not combine with dock.look or camera.capture.",
            parameters: ["direction": ["type": "string", "description": "right, left, up or down from the viewer's perspective"]], timeoutMS: 90_000)) { [weak self] args, cancellation, done in
            guard args.count == 1, let raw = args["direction"] as? String,
                  let direction = MuseDockDirection.parse(raw), direction.degrees != 0 else {
                done(CommandResult(success: false, value: ["error": "invalid_direction"]))
                return
            }
            let uploader = self?.cameraPhotoUploadProvider?()
            DispatchQueue.main.async { [weak self] in
                guard !cancellation.isCancelled else { done(CommandResult(success: false, value: ["error": "interrupted"])); return }
                guard let handler = self?.dockInspectHandler else {
                    done(CommandResult(success: false, value: ["error": "foreground_required"]))
                    return
                }
                // Complete the physical return before waiting on the network upload.
                handler(direction, cancellation) { captured in
                    MuseCameraPhotoDelivery.finish(captured, uploader: uploader, cancellation: cancellation, completion: done)
                }
            }
        }
        registerDock(CommandDefinition(name: "dock.look",
            summary: "Single one-way turn preserving the selected Follow or Hold mode, or explicit hold/follow toggle. After motor_timeout or inconsistent_motion use hold (or requested follow) once to verify rest and clear the fault. Do not retry failed motion automatically. For multi-step or turn-and-return use dock.sequence. For fast full yaw use dock.velocity_lab if advertised. Silent owner request: no speech. No photo.",
            parameters: ["direction": ["type": "string", "description": "right, left, up, down, hold, or follow"]],
            optional: MuseDockTuning.commandSpecs)) { args, cancellation, done in
            guard Set(args.keys).isSubset(of: MuseDockTuning.optionKeys.union(["direction"])),
                  let raw = args["direction"] as? String, let direction = MuseDockDirection.parse(raw) else {
                done(CommandResult(success: false, value: ["error": "invalid_direction"]))
                return
            }
            guard let tuning = MuseDockTuning.parse(args, maximumDegrees: direction.horizontal ? 360 : 90),
                  direction.degrees != 0 || tuning.isDefault else {
                done(CommandResult(success: false, value: ["error": "invalid_motion_parameters"]))
                return
            }
            perform(direction, tuning, cancellation, done)
        }
        registerDock(CommandDefinition(
            name: "dock.library",
            summary: "Manage custom motion programs on this phone without moving. Compose arbitrary steps yourself. Run or combine programs with dock.sequence steps [{\"use\":\"name\"}].",
            parameters: ["action": ["type":"string", "description":"list, get, save, replace, forget"]],
            optional: [
                "name": ["type":"string", "description":"Program name except for list."],
                "steps": ["type":"array", "description":"For save/replace, same as dock.sequence, including use."],
                "finish": ["type":"string", "description":"follow, hold, restore"],
                "precision": ["type":"string", "description":"auto, precise, expressive"],
                "continuous": ["type":"boolean", "description":"Blend by default."]
            ], timeoutMS: 5000
        )) { [weak self] args, cancellation, done in
            DispatchQueue.main.async { [weak self] in
                guard let self, !cancellation.isCancelled, self.dockExtra != nil,
                      UIApplication.shared.applicationState == .active else {
                    done(.init(success: false, value: ["error":"foreground_required"])); return
                }
                do {
                    let lib = self.motionLibrary
                    let action = args["action"] as? String
                    var reply: [String: Any] = [:]
                    switch action {
                    case "list" where args.count == 1: reply["names"] = lib.names
                    case "get" where args.count == 2: reply["program"] = try lib.load(args["name"])
                    case "forget" where args.count == 2:
                        try lib.forget(args["name"])
                        reply["forgotten"] = true
                    case "save", "replace":
                        guard Set(args.keys).isSubset(of: ["action","name","steps","finish","continuous","precision"]) else {
                            throw PalMotionLibrary.Failure.invalid_sequence
                        }
                        let program = args.filter { $0.key != "action" && $0.key != "name" }
                        if action == "replace" { _ = try lib.load(args["name"]) }
                        try lib.save(args["name"], program: program, replace: action == "replace")
                        reply["saved_as"] = try lib.label(args["name"])
                    default: throw PalMotionLibrary.Failure.invalid_action
                    }
                    done(.init(success: true, value: reply))
                } catch {
                    done(.init(success: false, value: ["error":(error as? PalMotionLibrary.Failure)?.rawValue ?? "invalid_program"]))
                }
            }
        }
        #if DEBUG || PAL_DOCKKIT_ALPHA
        let rollGuide = PalDockAlpha.qualified("--pal-flow-runtime-no-heartbeat")
            ? " Flow 2 Pro heartbeat-free Roll supports isolated relative Roll only, portrait or landscape, with Follow selected and motor writes serialized. Use one alternating pure Roll sequence with continuous=true and no wait for потряси ушами. Start with roll +6, -12, +12, -12, home:start. Relative increments; endpoint 0 from start. " + (PalDockAlpha.qualified("--pal-flow-roll-expressive") ? "Expressive Roll reverses on live IMU within 2 degrees without intermediate rest; e.g. +10, -20, +20, -20, home:start. " : "Finite waypoints verify every stop. ") + (PalDockAlpha.qualified("--pal-flow-roll-velocity-probe") ? " For a rapid shake, prefer a single station-relative dock.sequence of four pure Roll velocity steps, e.g. roll_deg_s 18,-18,18,-18 with duration_s 0.4 each (verified in both orientations), finish restore, continuous true. No position targets mid-gesture. Final center is automatic; check velocity_reversal_verified and center_verified. " : "") + " The app adds a final return even if omitted. Successful completion requires measured center_verified, returned and tracking_ready. On failure never retry; inspect receipt and recover safely. Current position-route cumulative Roll envelope ±15°."
            : " Flow 2 Pro BLE roll uses relative steps; final home:start is required and automatically appended if missing. Do not replay a failed movement. Async acceptance returns a job_id; use dock.status flow_jobs for completion."
        #else
        let rollGuide = ""
        #endif
        registerDock(CommandDefinition(
            name: "dock.sequence",
            summary: "Compose position/velocity steps in one call. For a simple fast full yaw prefer advertised dock.velocity_lab, synchronous, with measured result. Qualified isolated fast 360 sequences select native velocity; slow/precise/mixed use position. When owner requests silence, invoke without any spoken acknowledgement, narration, or report. For emphatic agreement use gesture full_yes. For disagreement use one gesture no, never split at center. Example [{\"yaw\":180},{\"home\":\"start\"}]. Follow remains selected during mechanical turns; only motor updates are gated. Stop with dock.look hold. Use normal Muse voice only. No audio or photos." + rollGuide,
            parameters: [
                "steps": [
                    "type": "array",
                    "description": "1-128 steps including saved fragments {\"use\":\"name\"}. Use step objects (omit speed_deg_s/duration_s for max stand speed): relative move {\"yaw\": -360..360, \"pitch\": -90..90, \"roll\": -90..90, \"speed_deg_s\"|\"duration_s\"}, exact stand pose {\"to_yaw\", \"to_pitch\"}, offset from start {\"from_start_yaw\", \"from_start_pitch\"}, angular velocity {\"yaw_deg_s\", \"pitch_deg_s\", \"duration_s\": 0.05..10}, return {\"home\": \"start\"|\"zero\"}, waypoint {\"save\": \"name\"} | {\"go\": \"name\"} | {\"forget\": \"name\"}, gesture {\"gesture\": \"yes\"|\"no\"|\"wakeup\"|\"kapow\"} (degrees/speed_deg_s/duration_s only for yes/no), framing {\"framing\": \"automatic\"|\"center\"|\"left\"|\"right\"}, ROI {\"roi\": [x,y,w,h]}, focus {\"focus\": \"speaker\"|\"left\"|\"right\"} | {\"focus_x\": 0..1, \"focus_y\": 0..1}, tracking {\"track\": \"follow\"|\"hold\"}, pause {\"wait_s\": 0.01..10}, or immediately after track follow wait locally for {\"wait_for\":\"face\"|\"empty\"|\"speaker\",\"timeout_s\":0.1..30} (timeout stops route)."
                ]
            ],
            optional: [
                "finish": [
                    "type": "string",
                    "description": "Mode after completion: restore (default, resumes prior follow or hold), follow to reacquire a person, hold only for deliberate fixation."
                ],
                "reference": ["type":"string","description":"start (default, current physical pose), person (fresh centered single face while following; relative steps and home:start only), or station (explicit mechanical coordinates). Fixed to the confirmed pose at admission. Never assume an unknown person reference."],
                "save_as": ["type": "string", "description": "Save this new composition locally on acceptance for future reuse. Use a new name."],
                "precision": ["type":"string", "description":"auto hands off small gesture errors to follow with a fresh single face. expressive also allows final moves/home. precise always verifies. Saved destinations remain precise."],
                "continuous": [
                    "type": "boolean",
                    "description": "Default true: blend compatible legs and verify only at the end of a motion block. False for precise stops at each waypoint. To shake head once use a single gesture no step."
                ],
                "async": [
                    "type": "boolean",
                    "description": "Avoid async for ordinary single gestures. If true, acceptance is not completion; poll dock.status since_seq=started_seq or flow_jobs with job_id until terminal result. Do not narrate polling. Follow-up movement waits for safe readiness."
                ]
            ],
            timeoutMS: 120_000
        )) { [weak self] args, cancellation, done in
            guard args["steps"] is [[String: Any]], (args["steps"] as? [[String: Any]])?.isEmpty == false else {
                done(CommandResult(success: false, value: ["error": "invalid_sequence"]))
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard !cancellation.isCancelled else {
                    done(CommandResult(success: false, value: ["error": "interrupted"]))
                    return
                }
                guard let handler = self?.dockExtra else {
                    done(CommandResult(success: false, value: ["error": "foreground_required"]))
                    return
                }
                do {
                    guard let library = self?.motionLibrary else { throw PalMotionLibrary.Failure.invalid_action }
                    let program = try library.resolve(args)
                    var name: String?
                    if let raw = args["save_as"] {
                        let label = try library.label(raw)
                        guard !library.names.contains(label) else { throw PalMotionLibrary.Failure.name_taken }
                        name = label
                    }
                    handler("dock.sequence", program, cancellation) { result in
                        guard result.success, !cancellation.isCancelled, let name else { done(result); return }
                        var value = result.value
                        do {
                            try library.save(name, program: program)
                            value["saved_as"] = name
                        } catch { value["save_error"] = (error as? PalMotionLibrary.Failure)?.rawValue ?? "save_failed" }
                        done(.init(success: true, value: value))
                    }
                } catch {
                    done(.init(success: false, value: ["error": (error as? PalMotionLibrary.Failure)?.rawValue ?? "invalid_sequence"]))
                }
            }
        }
    }

    private var definitions: [String: CommandDefinition] = [:]
    private var handlers: [String: CommandHandler] = [:]
    private var dockHandlers: [String: DockCommandHandler] = [:]

    private func registerDock(_ definition: CommandDefinition, handler: @escaping DockCommandHandler) {
        precondition(definitions[definition.name] == nil, "Duplicate command \(definition.name)")
        definitions[definition.name] = definition
        dockHandlers[definition.name] = handler
    }

    private let scheduleTimeout: (Int, DispatchWorkItem) -> Void

    /// Production uses the same dispatch deadline; tests can drive it without wall-clock races.
    init(scheduleTimeout: @escaping (Int, DispatchWorkItem) -> Void = { milliseconds, work in
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + .milliseconds(milliseconds), execute: work
        )
    }) {
        self.scheduleTimeout = scheduleTimeout
    }

    var commandSpecs: [String: Any] {
        Dictionary(uniqueKeysWithValues: definitions.values.map { definition in
            (definition.name, [
                "description": definition.summary + (PalCommandBook.byID[definition.name].map { " RU: " + $0.first + " / " + $0.second } ?? ""),
                "required": Self.parameterSpecs(definition.parameters),
                "optional": Self.parameterSpecs(definition.optional),
                "timeout_ms": definition.timeoutMS
            ])
        })
    }

    private static func parameterSpecs(_ parameters: [String: Any]) -> [String: [String: String]] {
        Dictionary(uniqueKeysWithValues: parameters.map { name, rawSpec in
            let spec = rawSpec as? [String: Any]
            let type = spec?["type"] as? String ?? "string"
            let description = spec?["description"] as? String
                ?? "Value for \(name.replacingOccurrences(of: "_", with: " "))."
            return (name, ["type": type, "description": description])
        })
    }

    var names: [String] { definitions.keys.sorted() }

    func register(_ definition: CommandDefinition, handler: @escaping CommandHandler) {
        precondition(definitions[definition.name] == nil, "Duplicate command \(definition.name)")
        definitions[definition.name] = definition
        handlers[definition.name] = handler
    }

    func invoke(
        name: String,
        arguments: [String: Any],
        timeoutMS requestedTimeoutMS: Int? = nil,
        onWorkerFinished: (() -> Void)? = nil,
        completion: @escaping (CommandResult) -> Void
    ) {
        let dockHandler = dockHandlers[name]
        let handler = handlers[name]
        guard let definition = definitions[name], dockHandler != nil || handler != nil else {
            onWorkerFinished?()
            completion(CommandResult(success: false, value: ["error": "unsupported_command"]))
            return
        }
        let cancellation = dockHandler.map { _ in MuseDockCommandCancellation() }
        let lock = NSLock()
        var completed = false
        var workerFinished = false
        var timeout: DispatchWorkItem?
        let finish: (CommandResult, Bool) -> Void = { result, isTimeout in
            lock.lock()
            let shouldDeliver = !completed
            if shouldDeliver { completed = true }
            let shouldFinishWorker = !isTimeout && !workerFinished
            if shouldFinishWorker { workerFinished = true }
            lock.unlock()
            if !isTimeout { timeout?.cancel() }
            if shouldDeliver {
                if isTimeout { cancellation?.cancel() }
                else { cancellation?.finish() }
            }
            if shouldDeliver { completion(result) }
            if shouldFinishWorker { onWorkerFinished?() }
        }
        timeout = DispatchWorkItem {
            finish(CommandResult(success: false, value: ["error": "command_timeout"]), true)
        }
        let timeoutMS = requestedTimeoutMS.map { min(max($0, 1), 600_000) } ?? definition.timeoutMS
        scheduleTimeout(timeoutMS, timeout!)
        if let dockHandler, let cancellation {
            dockHandler(arguments, cancellation) { finish($0, false) }
        } else {
            handler?(arguments) { finish($0, false) }
        }
    }

    static func defaultRegistry(
        nativeServices: NativeCommandServices,
        shortcuts: MuseShortcutsBridge,
        grants: MuseGrantStore,
        lan: MuseLANServices,
        images: MuseVMImageService
    ) -> IOSCommandRegistry {
        let registry = IOSCommandRegistry()
        registry.registerReference()
        #if DEBUG
        registry.registerPrecallCanaryIfEnabled()
        #endif
        registry.repertoireScope = { [weak images] in images?.repertoireScope }
        registry.registerRepertoire()
        registry.registerPerceptionStatus()
        if #available(iOS 18, *), UIDevice.current.userInterfaceIdiom == .phone {
            registry.registerDockCommands()
        }

        let iso8601Fractional = ISO8601DateFormatter()
        iso8601Fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso8601Plain = ISO8601DateFormatter()
        iso8601Plain.formatOptions = [.withInternetDateTime]
        let parseISO8601: (String) -> Date? = { raw in
            iso8601Fractional.date(from: raw) ?? iso8601Plain.date(from: raw)
        }

        registry.register(CommandDefinition(
            name: MuseDeviceDescription.guideCommand,
            summary: MuseDeviceDescription.activeGuideSummary(),
            parameters: [:],
            timeoutMS: 5_000
        )) { _, completion in
            DispatchQueue.main.async {
                completion(CommandResult(success: true, value: [
                    "format": "markdown",
                    "guide": MuseDeviceDescription.activeGuide(),
                    "capabilities": nativeServices.deviceCapabilities()
                ]))
            }
        }

        registry.register(CommandDefinition(
            name: "chat.catalog.submit",
            summary: MuseChatDirectoryProbe.commandDescription,
            parameters: ["request_id": ["type": "string"], "catalog_json": ["type": "string"]]
        )) { [weak registry] args, completion in
            DispatchQueue.main.async {
                let accepted = registry?.chatCatalogSubmit?(args) == true
                completion(.init(success: accepted, value: accepted ? ["accepted": true] : ["error": "no_matching_catalog_request"]))
            }
        }
        registry.register(CommandDefinition(
            name: "device.chat_identity",
            summary: "Return only this gadget's own chat UUID, exact node ID and local connection status; never the selected remote chat.",
            parameters: [:]
        )) { [weak registry] _, completion in
            DispatchQueue.main.async {
                guard let value = registry?.chatIdentityProvider?() else {
                    completion(.init(success: false, value: ["error": "unavailable"])); return
                }
                completion(.init(success: true, value: value))
            }
        }

        registry.register(CommandDefinition(
            name: "device.health",
            summary: "Report app-visible power, thermal, storage, display, permission and version health without private user data.",
            parameters: [:]
        )) { _, completion in
            DispatchQueue.main.async {
                completion(CommandResult(success: true, value: nativeServices.deviceHealth()))
            }
        }

        registry.register(CommandDefinition(
            name: "display.set_caption",
            summary: "Show a short plain-text caption inside the gadget app.",
            parameters: ["text": ["type": "string", "maxLength": 500]]
        )) { arguments, completion in
            guard let text = arguments["text"] as? String, text.utf8.count <= 500 else {
                completion(CommandResult(success: false, value: ["error": "invalid_text"]))
                return
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .museCaptionChanged, object: text)
                completion(CommandResult(success: true, value: ["displayed": true]))
            }
        }

        registry.register(CommandDefinition(
            name: "audio.speak",
            summary: "Speak supplied text through the device speaker while the app is active.",
            parameters: ["text": ["type": "string", "maxLength": 1000]]
        )) { arguments, completion in
            guard let text = arguments["text"] as? String, text.utf8.count <= 1000 else {
                completion(CommandResult(success: false, value: ["error": "invalid_text"]))
                return
            }
            nativeServices.speak(text: text, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "haptics.impact",
            summary: "Play a user-visible impact haptic.",
            parameters: [:]
        )) { _, completion in
            nativeServices.playHaptic(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "haptics.play",
            summary: "Play a named Core Haptics pattern on supported iPhones; haptics.impact remains available for a simple compatible impact.",
            parameters: ["pattern": ["type": "string", "description": "tap, double, success, warning, or long."]],
            optional: ["intensity": ["type": "number", "description": "Strength from 0.1 to 1.0. Default 0.7."]]
        )) { arguments, completion in
            guard let request = MuseHapticPlayRequest(arguments) else {
                completion(CommandResult(success: false, value: ["error": "invalid_haptic_pattern"]))
                return
            }
            nativeServices.playHapticPattern(request.pattern, intensity: request.intensity, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "display.set_brightness",
            summary: "Set the screen brightness while the app is visible.",
            parameters: ["level": ["type": "number", "description": "Brightness from 0.0 to 1.0."]]
        )) { arguments, completion in
            guard let level = (arguments["level"] as? NSNumber)?.doubleValue, (0...1).contains(level) else {
                completion(CommandResult(success: false, value: ["error": "invalid_level"]))
                return
            }
            nativeServices.setBrightness(level, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "display.show_card",
            summary: "Show or update the pinned live card above the gadget chat. Use kind=timer with duration_seconds for a countdown (plays an alarm chime, posts a system notification, and notifies you in chat when it finishes), or kind=progress with progress from 0 to 1.",
            parameters: ["title": ["type": "string", "description": "Short title, up to 120 characters."]],
            optional: [
                "body": ["type": "string", "description": "Plain text, up to 1000 characters."],
                "kind": ["type": "string", "description": "Card type: info, timer, or progress."],
                "duration_seconds": ["type": "number", "description": "For a timer: countdown duration from 1 to 86400 seconds."],
                "progress": ["type": "number", "description": "For progress: completion from 0.0 to 1.0."]
            ]
        )) { arguments, completion in
            guard let title = arguments["title"] as? String, !title.isEmpty, title.count <= 120 else {
                completion(CommandResult(success: false, value: ["error": "invalid_title"]))
                return
            }
            let body = arguments["body"] as? String ?? ""
            guard body.count <= 1_000 else {
                completion(CommandResult(success: false, value: ["error": "invalid_body"]))
                return
            }
            let explicitKind = (arguments["kind"] as? String).flatMap(MuseCard.Kind.init(rawValue:))
            let kind = explicitKind ?? .info
            let duration = (arguments["duration_seconds"] as? NSNumber)?.doubleValue
            let progress = (arguments["progress"] as? NSNumber)?.doubleValue
            guard duration.map({ $0.isFinite && (1...86_400).contains($0) }) ?? true,
                  progress.map({ $0.isFinite && (0...1).contains($0) }) ?? true else {
                completion(CommandResult(success: false, value: ["error": "invalid_card_state"]))
                return
            }
            guard kind != .timer || duration != nil,
                  kind != .progress || progress != nil else {
                completion(CommandResult(success: false, value: ["error": "missing_card_state"]))
                return
            }
            nativeServices.showCard(
                MuseCard.interpreted(
                    title: title,
                    body: body,
                    kind: explicitKind,
                    durationSeconds: duration,
                    progress: progress
                ),
                completion: completion
            )
        }

        registry.register(CommandDefinition(
            name: "display.clear_card",
            summary: "Remove the card shown on the gadget's screen.",
            parameters: [:]
        )) { _, completion in
            nativeServices.showCard(nil, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "display.set_avatar",
            summary: "Cache a named silent MP4 reaction from the paired VM. Does NOT replace the official avatar or play the clip. Keep your manifest in your VM; cache persists through identity sync.",
            parameters: ["name": ["type": "string", "description": "Unique reaction name, a-z, 0-9, hyphen or underscore, up to 32 characters."],
                         "path": ["type": "string", "description": "Relative VM path to silent MP4, up to 32 MiB and 60 seconds."]],
            timeoutMS: 180_000
        )) { args, completion in
            images.installReaction(name: args["name"] as? String ?? "", path: args["path"] as? String ?? "", completion: completion)
        }
        registry.register(CommandDefinition(
            name: "display.list_animations",
            summary: "List cached named user reaction clips, not the official avatar states.",
            parameters: [:]
        )) { _, completion in images.listReactions(completion: completion) }
        registry.register(CommandDefinition(
            name: "display.play_avatar",
            summary: "Play a cached silent reaction once over the avatar, including live video calls. Keeps Muse audio/video connection running underneath. No motor action. A new play replaces the previous one. Acceptance is not playback completion.",
            parameters: ["name": ["type": "string", "description": "Name returned by display.list_animations."]],
            optional: ["duration_ms": ["type": "integer", "description": "Optional target duration for matching a motion, within 0.5x–2x source playback rate."]]
        )) { args, completion in
            images.playReaction(name: args["name"] as? String ?? "", durationMS: args["duration_ms"] as? Int, completion: completion)
        }
        registry.register(CommandDefinition(
            name: "display.set_state_animation",
            summary: "Install an explicitly requested local loop for a standard avatar state from a cached silent MP4 reaction. Copies the clip; official avatar identity, server assets, live video, voice and motors are unchanged.",
            parameters: ["state": ["type": "string", "description": "idle, listening, thinking or speaking."],
                         "name": ["type": "string", "description": "Existing cached reaction from display.list_animations."]],
            optional: ["appearance": ["type": "string", "description": "current (default), light or dark."]]
        )) { args, completion in
            guard Set(args.keys).isSubset(of: ["state", "name", "appearance"]),
                  let state = args["state"] as? String, let name = args["name"] as? String,
                  args["appearance"] == nil || args["appearance"] is String else {
                completion(.init(success: false, value: ["error": "invalid_arguments"])); return
            }
            images.setStateAnimation(state: state, name: name, appearance: args["appearance"] as? String ?? "current",
                                     completion: completion)
        }

        registry.register(CommandDefinition(
            name: "display.clear_state_animation",
            summary: "Remove the local override for one standard avatar state and appearance; reveal the original Muse loop again. Does not clear the official avatar or reaction.",
            parameters: ["state": ["type": "string", "description": "idle, listening, thinking or speaking."]],
            optional: ["appearance": ["type": "string", "description": "current (default), light or dark."]]
        )) { args, completion in
            guard Set(args.keys).isSubset(of: ["state", "appearance"]), let state = args["state"] as? String,
                  args["appearance"] == nil || args["appearance"] is String else {
                completion(.init(success: false, value: ["error": "invalid_arguments"])); return
            }
            images.clearStateAnimation(state: state, appearance: args["appearance"] as? String ?? "current",
                                       completion: completion)
        }

        registry.register(CommandDefinition(
            name: "display.stop_avatar",
            summary: "Stop the current custom reaction and reveal the current live or local avatar.",
            parameters: [:]
        )) { _, completion in images.stopReaction(completion: completion) }

        registry.register(CommandDefinition(
            name: "display.set_name",
            summary: "Set the name shown beside your avatar on this gadget. Use your own name in Muse. The device keeps it across restarts.",
            parameters: ["name": ["type": "string", "description": "Your name, one line of up to 40 characters."]]
        )) { arguments, completion in
            guard MuseAgentName.save(arguments["name"] as? String ?? "") else {
                completion(CommandResult(success: false, value: ["error": "invalid_name"]))
                return
            }
            completion(CommandResult(success: true, value: ["name": MuseAgentName.saved ?? ""]))
        }

        registry.register(CommandDefinition(
            name: "display.draw_file",
            summary: "Pin an image file from your VM in the gadget's status panel beside the chat until the user closes it or you call display.clear_image. When the user asks to send an image or file in chat, put ![title](sandbox:/workspace/...) or [name](sandbox:/workspace/...) in your chat reply instead so it renders inline in the conversation.",
            parameters: ["path": [
                "type": "string",
                "description": "Path of the image file on this VM, relative, as the VM's file API takes it, such as workspace/picture.jpg. At most 32 MiB."
            ]],
            timeoutMS: 180_000
        )) { arguments, completion in
            images.draw(path: arguments["path"] as? String ?? "", completion: completion)
        }

        registry.register(CommandDefinition(
            name: "calendar.list",
            summary: "List calendar events from now through the requested number of days without opening another app.",
            parameters: [:],
            optional: ["days": ["type": "integer", "description": "1 to 31 days ahead; default 7."]]
        )) { arguments, completion in
            let days = (arguments["days"] as? NSNumber)?.intValue ?? 7
            guard (1...31).contains(days) else { completion(CommandResult(success: false, value: ["error": "invalid_days"])); return }
            nativeServices.calendarUpcoming(days: days, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "calendar.create",
            summary: "Create a calendar event directly on this device without opening Shortcuts.",
            parameters: [
                "title": ["type": "string", "description": "Event title."],
                "start_at": ["type": "string", "description": "ISO-8601 start time."],
                "end_at": ["type": "string", "description": "ISO-8601 end time."]
            ],
            optional: [
                "location": ["type": "string", "description": "Event location."],
                "notes": ["type": "string", "description": "Event notes."]
            ]
        )) { arguments, completion in
            guard let title = arguments["title"] as? String, !title.isEmpty, title.count <= 200,
                  let startRaw = arguments["start_at"] as? String, let start = parseISO8601(startRaw),
                  let endRaw = arguments["end_at"] as? String, let end = parseISO8601(endRaw), end > start else {
                completion(CommandResult(success: false, value: ["error": "invalid_event"])); return
            }
            nativeServices.calendarCreate(title: title, start: start, end: end, location: arguments["location"] as? String, notes: arguments["notes"] as? String, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "reminder.list",
            summary: "List reminders directly from this device without opening Shortcuts.",
            parameters: [:]
        )) { _, completion in
            nativeServices.remindersList(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "reminder.create",
            summary: "Create a reminder directly on this device without opening Shortcuts.",
            parameters: ["title": ["type": "string", "description": "Reminder title."]],
            optional: [
                "due_at": ["type": "string", "description": "Optional ISO-8601 due time."],
                "notes": ["type": "string", "description": "Optional notes."]
            ]
        )) { arguments, completion in
            guard let title = arguments["title"] as? String, !title.isEmpty, title.count <= 200 else { completion(CommandResult(success: false, value: ["error": "invalid_title"])); return }
            let due = (arguments["due_at"] as? String).flatMap(parseISO8601)
            if arguments["due_at"] != nil && due == nil { completion(CommandResult(success: false, value: ["error": "invalid_due_at"])); return }
            nativeServices.reminderCreate(title: title, dueAt: due, notes: arguments["notes"] as? String, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "reminder.complete",
            summary: "Mark an existing reminder complete or incomplete directly on this device.",
            parameters: ["id": ["type": "string", "description": "Reminder identifier from reminder.list."], "completed": ["type": "boolean", "description": "Whether it is complete."]]
        )) { arguments, completion in
            guard let id = arguments["id"] as? String, let completed = arguments["completed"] as? Bool else { completion(CommandResult(success: false, value: ["error": "invalid_arguments"])); return }
            nativeServices.reminderSetCompleted(id: id, completed: completed, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "reminder.delete",
            summary: "Delete an existing reminder directly on this device.",
            parameters: ["id": ["type": "string", "description": "Reminder identifier from reminder.list."]]
        )) { arguments, completion in
            guard let id = arguments["id"] as? String, !id.isEmpty else { completion(CommandResult(success: false, value: ["error": "invalid_id"])); return }
            nativeServices.reminderDelete(id: id, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "notification.schedule",
            summary: "Schedule one system notification while the app is open. The notification appears even after Pal Again is closed, if iOS notification permission is granted.",
            parameters: [
                "id": ["type": "string", "description": "Stable identifier for this notification."],
                "title": ["type": "string", "description": "Notification title."],
                "body": ["type": "string", "description": "Notification body."],
                "delay_seconds": ["type": "number", "description": "Delay from 1 second to 365 days."]
            ],
            timeoutMS: 10_000
        )) { arguments, completion in
            guard let id = arguments["id"] as? String, !id.isEmpty, id.count <= 64,
                  let title = arguments["title"] as? String, !title.isEmpty, title.count <= 120,
                  let body = arguments["body"] as? String, body.count <= 4_000,
                  let delay = (arguments["delay_seconds"] as? NSNumber)?.doubleValue,
                  (1...31_536_000).contains(delay) else {
                completion(CommandResult(success: false, value: ["error": "invalid_notification"]))
                return
            }
            nativeServices.scheduleNotification(id: id, title: title, body: body, delaySeconds: delay, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "notification.list",
            summary: "List pending one-shot notifications scheduled by this app.",
            parameters: [:]
        )) { _, completion in
            nativeServices.listNotifications(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "notification.cancel",
            summary: "Cancel a pending one-shot notification scheduled by this app.",
            parameters: ["id": ["type": "string", "description": "Identifier passed to notification.schedule."]]
        )) { arguments, completion in
            guard let id = arguments["id"] as? String, !id.isEmpty, id.count <= 64 else {
                completion(CommandResult(success: false, value: ["error": "invalid_id"]))
                return
            }
            nativeServices.cancelNotification(id: id, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "call.start",
            summary: "Start a live voice call on this gadget when the app is open, connected and no call is active.",
            parameters: [:]
        )) { _, completion in
            nativeServices.startCall(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "call.hangup",
            summary: "ALWAYS call this tool to end the active live voice or video call whenever the owner asks or signals to stop, hang up, finish, or end the conversation in any language or phrasing (e.g. 'end call', 'hang up', 'let's stop for now', 'закончим разговор', 'положи трубку'). Do not rely on built-in hangup and do not speak a second farewell after calling this tool; the gadget closes the call cleanly once the current turn finishes.",
            parameters: [:]
        )) { _, completion in
            nativeServices.hangUpCall(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "call.status",
            summary: "Return live call state on this gadget, including whether the microphone or speaker is muted, whether call video is hidden, and whether Hey Muse wake word is listening.",
            parameters: [:]
        )) { _, completion in
            nativeServices.callStatus(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "call.mute",
            summary: "Mute the microphone of the active live voice or video call. Fails when no call is active.",
            parameters: [:]
        )) { _, completion in
            nativeServices.setCallMuted(true, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "call.unmute",
            summary: "Unmute the microphone of the active live voice or video call when the owner explicitly asks.",
            parameters: [:]
        )) { _, completion in
            nativeServices.setCallMuted(false, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "display.clear_image",
            summary: "Remove the image shown with display.draw_file.",
            parameters: [:]
        )) { _, completion in
            images.clearDrawnImage()
            completion(CommandResult(success: true, value: ["cleared": true]))
        }

        registry.register(CommandDefinition(
            name: "voice.configure",
            summary: "Set how loud audio.speak speaks on this device, kept across restarts. Without volume, reports the current one. The device's own volume buttons still apply on top.",
            parameters: [:],
            optional: ["volume": ["type": "integer", "description": "Speech volume, 0 to 100."]]
        )) { arguments, completion in
            if let raw = arguments["volume"] {
                guard let volume = (raw as? NSNumber)?.doubleValue, (0...100).contains(volume) else {
                    completion(CommandResult(success: false, value: ["error": "invalid_volume"]))
                    return
                }
                MuseSpeechVolume.set(Int(volume))
            }
            completion(CommandResult(success: true, value: ["volume": MuseSpeechVolume.current]))
        }

        registry.register(CommandDefinition(
            name: "torch.set",
            summary: "Turn the device flashlight on or off while the app is visible. Fails on devices without one.",
            parameters: ["on": ["type": "boolean", "description": "True to turn the flashlight on."]],
            optional: ["level": ["type": "number", "description": "Strength from 0.1 to 1.0. Default 1.0."]]
        )) { arguments, completion in
            guard let on = arguments["on"] as? Bool else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            let level = (arguments["level"] as? NSNumber)?.doubleValue ?? 1
            guard (0.1...1).contains(level) else {
                completion(CommandResult(success: false, value: ["error": "invalid_level"]))
                return
            }
            nativeServices.setTorch(on: on, level: level, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "shortcuts.run",
            summary: "Run an Apple Shortcut by its exact name, to reach things like the Home app, reminders or messages. "
                + "The person at the device approves each new name on screen. The screen switches to Shortcuts and back. "
                + "Live calls keep their audio session during the short app transition when iOS permits it. Returns finished=false if the shortcut is still running after 25 seconds, and the shortcut's text output as result.",
            parameters: ["name": ["type": "string", "description": "Exact name of the shortcut."]],
            optional: ["input": ["type": "string", "description": "Text passed to the shortcut, up to 4 KiB."]],
            timeoutMS: 80_000
        )) { arguments, completion in
            guard let name = arguments["name"] as? String else {
                completion(CommandResult(success: false, value: ["error": "invalid_name"]))
                return
            }
            let input = arguments["input"] as? String
            DispatchQueue.main.async { shortcuts.run(name: name, input: input, completion: completion) }
        }

        registry.register(CommandDefinition(
            name: "shortcuts.list",
            summary: "List the shortcut names already approved on this device. iOS does not let apps see any others.",
            parameters: [:]
        )) { _, completion in
            completion(CommandResult(success: true, value: ["approved": grants.shortcuts]))
        }

        registry.register(CommandDefinition(
            name: "lan.discover",
            summary: "Browse the local network for about 4 seconds using Bonjour and list devices with name, service_type, "
                + "txt, host and port. Service types: " + MuseLANDiscovery.declaredServiceTypes.joined(separator: ", ") + ".",
            parameters: [:],
            optional: ["service_type": ["type": "string", "description": "Browse only this service type, such as _hue._tcp."]]
        )) { arguments, completion in
            lan.discover(arguments: arguments, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "lan.request",
            summary: "Send one HTTP request to a device on the local network and return status, headers and body. "
                + "Only private IPv4 addresses and .local names. The person at the device approves each new host and port on screen. "
                + "Redirects are returned, not followed. Bodies over 128 KiB are cut off with truncated=true. "
                + "HTTP and HTTPS only; no WebSocket, MQTT, UDP or raw TCP.",
            parameters: ["host": ["type": "string", "description": "Private IPv4 address or .local name."]],
            optional: [
                "port": ["type": "integer", "description": "Default 80 for http, 443 for https."],
                "scheme": ["type": "string", "description": "http or https. Default http."],
                "method": ["type": "string", "description": "GET, HEAD, POST, PUT, PATCH or DELETE. Default GET."],
                "path": ["type": "string", "description": "Path and query, starting with /. Default /."],
                "headers": ["type": "object", "description": "Request headers as string values."],
                "body": ["type": "string", "description": "Text body, up to 256 KiB."],
                "body_base64": ["type": "string", "description": "Binary body, base64-encoded."],
                "timeout_ms": ["type": "integer", "description": "From 1000 to 15000. Default 8000."]
            ],
            timeoutMS: 45_000
        )) { arguments, completion in
            lan.request(arguments: arguments, completion: completion)
        }

        // Results travel over link.result, which Muse bounds at 256 KiB after base64.
        registry.registerDock(CommandDefinition(
            name: "camera.capture",
            summary: "Capture a compact JPEG from the back or front camera while the app is visible and camera access is granted. The frame is saved to your files: open payload.path to see it. If saving fails, an inline base64 JPEG with a note is returned. Does not post to chat or display automatically.",
            parameters: [:],
            optional: [
                "camera": ["type": "string", "description": "Camera to use: front (default, avatar side). Use back only on explicit rear request. One shot, no tracking switch."]
            ],
            timeoutMS: 60_000
        )) { [weak registry] arguments, cancellation, completion in
            guard let lens = MuseCameraLens(arguments: arguments) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            let uploader = registry?.cameraPhotoUploadProvider?()
            nativeServices.capturePhoto(lens: lens, maxBytes: MuseCameraUpload.maxJPEGBytes, maxDimension: 800, cancellation: cancellation) { result in
                MuseCameraPhotoDelivery.finish(result, uploader: uploader, cancellation: cancellation, completion: completion)
            }
        }

        registry.register(CommandDefinition(
            name: "location.current",
            summary: "Read one location while the app is visible and access is granted.",
            parameters: [:]
        )) { _, completion in
            nativeServices.currentLocation(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "motion.environment",
            summary: "One short motion-authorized sample of raw acceleration, angular velocity, magnetic field, activity and absolute altitude if available. Stand magnets can distort the field.",
            parameters: [:]
        )) { _, completion in
            nativeServices.environmentSnapshot(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "motion.snapshot",
            summary: "Read a bounded motion sensor snapshot while the app is visible.",
            parameters: [:]
        )) { _, completion in
            nativeServices.motionSnapshot(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "motion.sample",
            summary: "Collect a bounded series of motion readings while the app is visible; motion.snapshot remains available for one reading.",
            parameters: [:],
            optional: [
                "rate_hz": ["type": "integer", "description": "Sampling rate from 1 to 30 Hz. Default 10."],
                "duration_ms": ["type": "integer", "description": "Duration from 100 to 2000 ms. Default 1000; at most 60 samples."]
            ]
        )) { arguments, completion in
            guard let request = MuseMotionSampleRequest(arguments) else {
                completion(CommandResult(success: false, value: ["error": "invalid_motion_sample"])); return
            }
            nativeServices.motionSample(request, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "motion.steps",
            summary: "Count steps during a short foreground interval on supported devices; does not read earlier step history.",
            parameters: [:],
            optional: [
                "duration_seconds": ["type": "integer", "description": "Foreground sampling interval from 1 to 10 seconds. Default 5."]
            ],
            timeoutMS: 20_000
        )) { arguments, completion in
            guard let request = MuseStepSampleRequest(arguments) else {
                completion(CommandResult(success: false, value: ["error": "invalid_step_sample"])); return
            }
            nativeServices.motionSteps(request, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "motion.barometer",
            summary: "Read one relative-altitude and pressure sample from this device's barometer when available.",
            parameters: [:]
        )) { _, completion in
            nativeServices.motionBarometer(completion: completion)
        }

        registry.register(CommandDefinition(
            name: "clipboard.set",
            summary: "Put short text on this device's system clipboard while Pal Again is open. The clipboard is never read back remotely.",
            parameters: ["text": ["type": "string", "description": "Text to put on the clipboard, up to 16 KiB."]]
        )) { arguments, completion in
            guard let text = arguments["text"] as? String else {
                completion(CommandResult(success: false, value: ["error": "invalid_text"]))
                return
            }
            nativeServices.setClipboard(text, completion: completion)
        }

        registry.register(CommandDefinition(
            name: "voice.record",
            summary: "Record a short voice sample while the app is visible and microphone access is granted.",
            parameters: [:]
        )) { _, completion in
            nativeServices.recordVoice(durationSeconds: 2, completion: completion)
        }

        return registry
    }
}

/// Fast motor results remain authoritative, with the full pose stream
/// available on demand via dock.status/telemetry instead of repeated inline.
enum PalMotionLinkReply {
    private static let stateKeys: Set<String> = ["connected","ready","mode","tracking_button",
        "yaw_deg","pitch_deg","sample_age_s","motion_error","last_result","latest_seq"]
    static func receiptStatus(_ value: [String:Any]) -> [String:Any] {
        var compact = value.filter { stateKeys.contains($0.key) }
        compact["last_motion_receipt"] = value["last_motion_receipt"] ?? NSNull()
        return compact
    }
    static func velocity(_ value: [String:Any]) -> [String:Any] {
        var compact = value
        compact.removeValue(forKey:"dock_live")
        if let state = value["dock"] as? [String:Any] {
            compact["dock"] = state.filter { stateKeys.contains($0.key) }
        }
        if let receipt = value["motion_receipt"] as? [String:Any] {
            compact["motion_phase"] = receipt["phase"]
        }
        return compact
    }
}

extension Notification.Name {
    static let museCaptionChanged = Notification.Name("MuseGadgetLegacy.captionChanged")
}

extension IOSCommandRegistry: MuseCommandDispatching {
    func dispatchCommand(
        name: String,
        arguments: [String: Any],
        timeoutMS: Int?,
        onWorkerFinished: @escaping () -> Void,
        completion: @escaping (_ success: Bool, _ value: [String: Any]) -> Void
    ) {
        // Link discards a result if finishWorker has already removed its invocation.
        // Join result delivery and native completion without blocking either queue.
        // A timeout delivers an error but still holds the slot until the worker exits.
        let delivered = DispatchGroup()
        delivered.enter()
        invoke(name: name, arguments: arguments, timeoutMS: timeoutMS, onWorkerFinished: {
            delivered.notify(queue: .global(qos: .userInitiated)) { onWorkerFinished() }
        }) { [weak self] result in
            guard result.success else {
                completion(false, result.value)
                delivered.leave()
                return
            }
            let reply = { [weak self] in
                defer { delivered.leave() }
                var value = result.value
                let receiptOnly = name == "dock.status" && arguments["receipt_only"] as? Bool == true
                if name == "dock.velocity_lab" { value = PalMotionLinkReply.velocity(value) }
                if !receiptOnly, name != "dock.velocity_lab",
                   let frame = self?.liveDockFrame?(), value["dock_live"] == nil,
                   JSONSerialization.isValidJSONObject(frame),
                   let bytes = try? JSONSerialization.data(withJSONObject: frame), bytes.count <= 8192 {
                    value["dock_live"] = frame
                }
                completion(true, value)
            }
            if Thread.isMainThread { reply() }
            else { DispatchQueue.main.async { reply() } }
        }
    }
}

