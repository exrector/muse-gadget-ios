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

Pal Again is an iOS Muse gadget. Use only listed commands. Use device.commands for Russian examples and paraphrases.

## What it is for

The call avatar is not camera input. Find and follow on front only. Never use a photo for presence. Rear capture or rear depth requires explicit user intent. During calls use the same tools. Check dock.status for observations, dock.watch for changes. Face counts are not identity or proof of who is in a room. Never assume vision without an explicit photo.

## Using it

- It works only while Pal Again is open on screen; background commands fail with `foreground_required` (ask the owner to open the app rather than retrying).
- Protected features require prior iOS permission; commands fail with `permission_required` without showing a prompt.
- `display.set_caption` / `display.show_card` show text until `display.clear_card` (`timer` rings, notifies, and messages chat at zero). Send workspace files (`![title](sandbox:/workspace/...)` or `[name](sandbox:/workspace/...)`) for inline chat media, or `display.draw_file` to pin an image.
- `camera.capture` returns JPEG to Muse only; save to `/workspace/...` and send to chat (or `display.draw_file`) to show the owner.
- `notification.*`, `calendar.*`, and `reminder.*` work natively without Shortcuts.
- Avatar syncs from the Gadget API; use `display.set_name` only when asked. For custom silent MP4 reactions keep the manifest on your VM, install with `display.set_avatar {name,path}`, list cached clips with `display.list_animations`, play once over either mode using `display.play_avatar {name}`. This never moves the stand. Use `display.stop_avatar` to stop. Original Muse voice continues during calls.
- Use the live call voice for all call replies. Never use local speech for stand actions. Voice recording and calls are separate.
- `motion.snapshot/sample/barometer/steps` read motion and pressure; `haptics.impact/play` trigger haptics.
- `shortcuts.run` runs an approved Shortcut (`shortcuts.list`); prefer built-in native commands when available.
- `lan.discover` lists local devices; `lan.request` sends one HTTP/HTTPS request to private IPv4 or `.local` (first request per device needs owner's tap).
- For Apple Home (iOS 16.2+), call `home.inventory` first; never report a HomeKit failure as completed.
- For Apple Health, `health.summary/activity/sleep/heart_rate/body/vitals/workouts/profile` read data, `health.log*` save entries, and `health.delete` deletes Pal Again entries.
- Follow normally. Social gestures: reference:person, relative steps, home:start, finish:restore. Unknown attention: wait/find; never substitute stand zero. Honor explicit hold and recenter.
- Compose physical actions yourself in one dock.sequence. Join steps continuously, save_as reusable programs and combine with use. Use behavior.catalog to save/list/edit named scripts, and behavior.run to execute them. Use async=true for nonblocking routes. For Flow job_id read dock.status flow_jobs; otherwise use since_seq for events. Check every successful reply for optional dock_live. Use fresh yaw_deg, pitch_deg, rates, age_ms and events to plan the next move. If absent or stale, request dock.status only when needed. During requested monitoring, use since_seq with latest_seq, slow down at rest and stop when done. A snapshot is not a live stream. Never infer sight from motion. Use dock.inspect only for requested photos.

## Hardware differences

- iPads have no vibration motor: `haptics.impact` returns `haptics_unavailable`.
- Devices without a flash return `torch_unavailable` from `torch.set`.
- `device.health` reports battery, thermal state, storage, permissions, the app version and recent connection events.

## Limits

- No shell, no files outside the app's own folder, no reading the owner's photos, messages or other apps.
- Up to four commands run at once; more are refused with `device busy`.
- If the gadget stops answering, the owner reopens Pal Again; it reconnects by itself.
"""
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
    func saveBehavior(id: String, title: String, description: String, script: [String: Any], revision: String?) throws -> PalBehaviorEntry {
        guard let scope = repertoireScope?() else { throw PalBehaviorCatalog.Failure.invalid_scope }
        return try repertoire.save(scope: scope, id: id, title: title, description: description,
                                   script: normalizedBehavior(script), expectedRevision: revision)
    }
    @discardableResult
    func deleteBehavior(id: String, revision: String) throws -> PalBehaviorEntry {
        guard let scope = repertoireScope?() else { throw PalBehaviorCatalog.Failure.invalid_scope }
        return try repertoire.delete(scope: scope, id: id, expectedRevision: revision)
    }
    private func registerRepertoire() {
        register(CommandDefinition(name: "behavior.catalog",
            summary: "Manage the paired VM's versioned local repertoire, without moving. list includes deletion tombstones; get returns script. save creates (omit expected_revision) or updates (supply current expected_revision); delete requires current revision. Mirror entries to your VM manifest; conflict means reread, never overwrite blindly.",
            parameters: ["action": ["type":"string", "description":"list, get, save, delete"]],
            optional: [
                "id": ["type":"string","description":"Stable id, lower-case letters/digits/hyphen/underscore, required except list."],
                "title": ["type":"string","description":"Human-readable name on save."],
                "description": ["type":"string","description":"Meaning and when to play, required on save."],
                "script": ["type":"object","description":"On save: {command: dock.sequence|dock.velocity_lab|display.play_avatar, arguments: the existing command's parameters}. Motion-only is allowed. Choose dock.sequence for arbitrary motor steps; velocity_lab supports a synchronized named animation on qualified Debug yaw turns."],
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
                        result = ["entry": try self.saveBehavior(id:id,title:title,description:description,script:script,
                                                                  revision: args["expected_revision"] as? String).payload(includeScript: true)]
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
            ("dock.gesture", "name", "yes, no, full_yes, wakeup, kapow", "Perform one physical expression. Use person-relative dock.sequence for social gestures and restore tracking. full_yes (полное согласие) cycles twice through both safe pitch extremes then levels. For yes/no, optionally choose amplitude and tempo per request. No photo."),
            ("dock.focus", "target", "speaker, left, right", "Select a subject using Apple tracking data. No identity inference."),
            ("dock.place", "action", "save, go, list, forget", "Go turns directly to a saved session position. Use name for save/go/forget. Save only on request. Relative to this stand."),
            ("dock.find", "", "", "Search locally with the front camera: level, pan right then left in a sector up to 120 degrees. Stop on a visible person or via hold. A fully searched empty sector returns to forward zero. No identification or photos. Найди меня, оглянись, потерял меня, ищи."),
            ("dock.telemetry", "", "", "Read stand motion, phone gravity, stream health, subject tracking, Vision people and face angles separately, plus limits, power, hardware and command events. Follow cursor while more=true; evicted history cannot be read. No images, audio or subject IDs."),
            ("dock.watch", "", "", "Wait up to 12s for a change since scene.cursor from dock.status. Read events after your previous index. Renew only while monitoring is requested.")
        ]
        #if DEBUG
        extras.append(("dock.recipe", "action", "learn, run, list, forget",
            "Compose a relative gesture. On user request learn physically executes once and saves only after each waypoint is measured. Run moves again. Use list first. No automatic retries."))
        extras.append(("dock.capabilities", "", "", "Discover available stand tools and current requirements. Does not move or open a Bluetooth session."))
        extras.append(("dock.velocity_lab","action","turn or shake",
            "Experimental native DockKit velocity, no vendor BLE. Only on explicit request, level portrait or landscape in hold, telemetry enabled. axis yaw or pitch, signed degrees for turn, amplitude for shake, optional speed_deg_s as strings; yaw can use reported maximum, pitch uses separately qualified safe rate and clamps amplitude to the live safe range. Measured result includes extrema, residual and verified rest. Stop with dock.look hold. Do not retry uncertain moves."))
        extras.append(("dock.flow_lab","action","reports, pulse","Flow diagnostics in foreground with telemetry. reports reads recent results. pulse sends 96/2 yaw rate steps only on explicit request in level portrait or landscape hold. rate is a positive 1–40 deg/s for a pair or signed CSV for up to 8 steps, ms 100–500 per step, total excursion within ±15°. Returns to origin. Check observed_motion, sign_changed, speed_samples. Do not retry failures."))
        extras.append(("dock.flow_snapshot", "", "", "Read Flow 2 Pro vendor status and all three angles using a brief dedicated BLE session that pauses tracking. Requires telemetry permission. raw=yes returns only validated status and angle replies, not arbitrary Bluetooth traffic. No motor movement."))
        extras.append(("dock.recenter", "", "", "Flow 2 Pro hardware center. Level roll, pitch and yaw using the stand reference even after a failed roll. Requires telemetry; preserves portrait or landscape. Pauses tracking. Default hold. Wait for reconnection and rest before moving. Never repeat on error."))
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
            if name == "dock.flow_snapshot" { optional["raw"] = ["type":"string", "description":"yes or no; include known status/angle response frames"] }
            if name == "dock.telemetry" {
                optional["wait_ms"] = ["type":"string", "description":"With cursor, wait 0–12000 ms for the next telemetry batch. Returns immediately on fresh data. Renew with the returned cursor while monitoring."]
                optional["cursor"] = ["type":"string", "description":"Previous cursor, or oldest to start at earliest retained event. Omit for a short recent view."]
            }
            if name == "dock.gesture" { optional = MuseDockTuning.commandSpecs }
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
                if name == "dock.flow_snapshot", let raw = args["raw"] as? String, !["yes", "no"].contains(raw) {
                    done(CommandResult(success: false, value: ["error": "invalid_arguments"])); return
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
        register(CommandDefinition(name: "device.commands", summary: "Find commands by id, purpose or Russian wording. Empty query lists this build.", parameters: [:],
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
            summary: "Non-blocking stand snapshot: connection, mode, angles, limits, framing, saved places with coordinates, and autonomous motion_log (edges + 1 Hz snapshots while moving, silent at rest). Pass since_seq for incremental log delta; prefer this over blocking dock.watch during calls. No image.",
            parameters: [:],
            optional: [
                "since_seq": ["type": "integer", "description": "Return only motion_log events with seq > since_seq."]
            ])) { [weak self] args, cancellation, done in
            guard Set(args.keys).isSubset(of: ["since_seq"]) else {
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
            if let sinceSeq {
                DispatchQueue.main.async { [weak self] in
                    guard !cancellation.isCancelled else { done(CommandResult(success: false, value: ["error": "interrupted"])); return }
                    if let statusHandler = self?.dockStatusHandler {
                        statusHandler(sinceSeq, done)
                    } else {
                        perform(nil, .defaultValues, cancellation, done)
                    }
                }
                return
            }
            perform(nil, .defaultValues, cancellation, done)
        }
        registerDock(CommandDefinition(name: "dock.inspect",
            summary: "Only on explicit request to see something: turn, take one front-camera JPEG for Muse, return to the starting pose, then restore prior tracking. Do not combine with dock.look or camera.capture.",
            parameters: ["direction": ["type": "string", "description": "right, left, up or down from the viewer's perspective"]])) { [weak self] args, cancellation, done in
            guard args.count == 1, let raw = args["direction"] as? String,
                  let direction = MuseDockDirection.parse(raw), direction.degrees != 0 else {
                done(CommandResult(success: false, value: ["error": "invalid_direction"]))
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard !cancellation.isCancelled else { done(CommandResult(success: false, value: ["error": "interrupted"])); return }
                guard let handler = self?.dockInspectHandler else {
                    done(CommandResult(success: false, value: ["error": "foreground_required"]))
                    return
                }
                handler(direction, cancellation, done)
            }
        }
        registerDock(CommandDefinition(name: "dock.look",
            summary: "Single one-way turn that leaves the stand in hold, or hold/follow toggle. After motor_timeout or inconsistent_motion use hold (or requested follow) once to verify rest and clear the fault. Do not retry failed motion automatically. For ANY turn-and-return, multi-step motion, or turn-then-follow, ALWAYS use dock.sequence in one call instead. No photo.",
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
        #if DEBUG
        let rollGuide = " Flow 2 Pro BLE roll pauses DockKit for several seconds. Use only on request, portrait or landscape, telemetry enabled, relative steps, no timing overrides. Cumulative offsets roll ±40°, pitch ±10°, yaw ±30°. For потряси ушами use roll +20 then roll -40 then home:start. Continuous crosses level without pausing. Insert wait_s after an angle to dwell there. Automatic return to start. Async acceptance returns a job_id; use dock.status flow_jobs for completion. The next motor request waits for safe reconnection."
        #else
        let rollGuide = ""
        #endif
        registerDock(CommandDefinition(
            name: "dock.sequence",
            summary: "Compose freely in one continuous call. For emphatic agreement use gesture full_yes. For disagreement use one gesture no, never split at center. Example [{\"yaw\":180},{\"home\":\"start\"}]. Tracking pauses during turns. Stop with dock.look hold. Use normal Muse voice only. No audio or photos." + rollGuide,
            parameters: [
                "steps": [
                    "type": "array",
                    "description": "1-128 steps including saved fragments {\"use\":\"name\"}. Use step objects (omit speed_deg_s/duration_s for max stand speed): relative move {\"yaw\": -360..360, \"pitch\": -90..90, \"roll\": -90..90, \"speed_deg_s\"|\"duration_s\"}, exact stand pose {\"to_yaw\", \"to_pitch\"}, offset from start {\"from_start_yaw\", \"from_start_pitch\"}, angular velocity {\"yaw_deg_s\", \"pitch_deg_s\", \"duration_s\": 0.05..10}, return {\"home\": \"start\"|\"zero\"}, waypoint {\"save\": \"name\"} | {\"go\": \"name\"} | {\"forget\": \"name\"}, gesture {\"gesture\": \"yes\"|\"no\"|\"wakeup\"|\"kapow\", \"degrees\", \"speed_deg_s\"|\"duration_s\"}, framing {\"framing\": \"automatic\"|\"center\"|\"left\"|\"right\"}, ROI {\"roi\": [x,y,w,h]}, focus {\"focus\": \"speaker\"|\"left\"|\"right\"} | {\"focus_x\": 0..1, \"focus_y\": 0..1}, tracking {\"track\": \"follow\"|\"hold\"}, pause {\"wait_s\": 0.01..10}, or immediately after track follow wait locally for {\"wait_for\":\"face\"|\"empty\"|\"speaker\",\"timeout_s\":0.1..30} (timeout stops route)."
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
                    "description": "Return accepted immediately, not completion. Read dock.status with since_seq=started_seq (DockKit) or flow_jobs with job_id (Flow BLE). Follow-up movement waits for safe readiness."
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
        registry.repertoireScope = { [weak images] in images?.repertoireScope }
        registry.registerRepertoire()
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
            summary: "This device's usage guide (Markdown): what it is, its controls and limits.",
            parameters: [:],
            timeoutMS: 5_000
        )) { _, completion in
            DispatchQueue.main.async {
                completion(CommandResult(success: true, value: [
                    "format": "markdown",
                    "guide": MuseDeviceDescription.guide,
                    "capabilities": nativeServices.deviceCapabilities()
                ]))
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
        registry.register(CommandDefinition(
            name: "camera.capture",
            summary: "Capture a compact JPEG from the back or front camera while the app is visible and camera access is granted. Returns JPEG data to Muse only; does not display the photo in chat or on screen automatically—to show it to the owner, save it under /workspace/... and send it as a chat file/presentation (or call display.draw_file).",
            parameters: [:],
            optional: [
                "camera": ["type": "string", "description": "Camera to use: front (default, avatar side). Use back only on explicit rear request. One shot, no tracking switch."]
            ]
        )) { arguments, completion in
            guard let lens = MuseCameraLens(arguments: arguments) else {
                completion(CommandResult(success: false, value: ["error": "invalid_arguments"]))
                return
            }
            nativeServices.capturePhoto(lens: lens, maxBytes: 96 * 1024, maxDimension: 800, completion: completion)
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
                if let frame = self?.liveDockFrame?(), value["dock_live"] == nil,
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

