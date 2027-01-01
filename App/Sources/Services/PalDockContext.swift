import AVFoundation
import CryptoKit
#if DEBUG
import ARKit
#endif
import CoreMotion
import CoreLocation
import UIKit
import SwiftUI

// Read-only input for future local consumers. Intentionally not Codable, published,
// logged, or returned by the Muse command registry.
struct PalDockTelemetry {
    enum Stream: Hashable { case connection, motion, limits, battery, events, subjects, vision }

    enum Availability: Equatable {
        case waiting, receiving, paused, unsupported, ended
        case failed(String)
    }

    struct Identity: Equatable {
        let id: UUID
        let category: String
        let name: String
        let model: String?
        let firmware: String?
    }

    struct AxisValues: Equatable {
        let yaw: Double?
        let pitch: Double?
        let roll: Double?

        init(yaw: Double, pitch: Double, roll: Double) {
            self.yaw = yaw.isFinite ? yaw : nil
            self.pitch = pitch.isFinite ? pitch : nil
            self.roll = roll.isFinite ? roll : nil
        }
    }

    struct Motion {
        let radians: AxisValues
        let radiansPerSecond: AxisValues
        let sourceTimestamp: TimeInterval
        let receivedAtUptime: TimeInterval
        let error: String?
    }

    struct Limit {
        let radians: Range<Double>
        let maximumRadiansPerSecond: Double
    }

    struct Limits {
        let yaw: Limit?
        let pitch: Limit?
        let roll: Limit?
    }

    enum Charge: Equatable { case charging, notCharging, notChargeable, unknown }

    struct Battery {
        let name: String
        let level: Double?
        let low: Bool
        let charge: Charge
        let receivedAtUptime: TimeInterval
    }

    enum Input: Equatable {
        case button(id: Int, pressed: Bool)
        case cameraShutter, cameraFlip, cameraZoom(factor: Double), unknown
    }

    struct Event {
        let input: Input
        let receivedAtUptime: TimeInterval
    }

    struct Subject {
        enum Kind { case person, object }
        let kind: Kind
        let sessionID: UUID
        let rect: CGRect
        let saliencyRank: Int?
        let speakingConfidence: Double?
        let lookingAtCameraConfidence: Double?
    }

    struct Tracking {
        let timestamp: Date
        let subjects: [Subject]
    }

    struct VisionFaces {
        struct Face {
            let bounds: CGRect
            let angles: AxisValues
            let confidence: Double
            let hasEyes: Bool
            let hasLips: Bool
        }
        let receivedAtUptime: TimeInterval
        let faces: [Face]
    }

    struct Configuration {
        let systemTrackingEnabled: Bool
        let framingMode: String
        let regionOfInterest: CGRect
    }

    var identity: Identity?
    var docked: Bool?
    var trackingButtonEnabled: Bool?
    var motion: Motion?
    var limits: Limits?
    private(set) var batteries: [String: Battery] = [:]
    private(set) var recentEvents: [Event] = []
    var tracking: Tracking?
    var visionFaces: VisionFaces?
    var configuration: Configuration?
    var streams: [Stream: Availability] = [:]

    mutating func record(_ event: Event) {
        recentEvents.append(event)
        if recentEvents.count > 32 { recentEvents.removeFirst(recentEvents.count - 32) }
    }

    mutating func record(_ battery: Battery) {
        if batteries[battery.name] == nil, batteries.count >= 8,
           let oldest = batteries.min(by: { $0.value.receivedAtUptime < $1.value.receivedAtUptime })?.key {
            batteries.removeValue(forKey: oldest)
        }
        batteries[battery.name] = battery
    }

    mutating func clearAccessory() {
        let connection = streams[.connection]
        self = PalDockTelemetry()
        docked = false
        streams[.connection] = connection
    }
}

// A short in-memory window, independent from the Debug USB file. It can only
// be populated after the local user allows Muse to read stand telemetry.
enum PalStandHealth {
    static func state(connected: Bool, ready: Bool, tracking: Bool, motionAge: Double,
                      frameAge: Double, motionError: Bool, ended: Bool) -> String {
        if !connected { return "disconnected" }
        if !ready { return "paused" }
        if motionError { return "motion_error" }
        if ended { return "motion_ended" }
        if !motionAge.isFinite || motionAge >= 3 { return "no_recent_motion_sample" }
        if tracking && (!frameAge.isFinite || frameAge >= 3) { return "no_recent_camera_frame" }
        return "receiving"
    }
}

/// Bounded, non-image receipt journal. The terminal motor outcome remains
/// readable after voice/tool output is lost or after tracking changes pose.
struct PalDockMotionReceipts {
    private(set) var rows: [[String: Any]] = []
    private var sequence = 0
    private var session = UUID().uuidString
    var latest: [String: Any]? { rows.last }
    mutating func reset() { self = Self() }

    static let outcomeKeys: Set<String> = [
        "error", "result", "observed", "delta_deg", "requested_offsets_deg",
        "measured_offsets_deg", "applied_leg_seconds", "stopping", "orientation", "changed",
        "physical_confirmation", "tracking_ready", "completed_legs", "elapsed_ms",
        "failed_step", "mode", "axis", "target_deg", "requested_deg_s", "peak_deg_s",
        "measured_deg", "absolute_error_deg", "motion_ms", "braking_ms", "rest_verified",
        "command_sent", "stop_sent", "tracking_was_following", "tracking_restored",
        "controller", "started_seq", "latest_seq", "job_id", "start_pose", "end_pose",
        "face_return_handoff","route_cancelled_for_follow","completion_reason","face_return_ms",
        "control_handed_to_follow","rest_verification","measurement_phase"
    ]

    mutating func record(command: String, result: CommandResult, now: Double) -> [String: Any] {
        sequence += 1
        var outcome = result.value.filter { Self.outcomeKeys.contains($0.key) }
        if !JSONSerialization.isValidJSONObject(outcome) ||
            ((try? JSONSerialization.data(withJSONObject: outcome).count) ?? Int.max) > 1536 {
            outcome = ["error": "receipt_metrics_unavailable"]
        }
        let accepted = result.success && result.value["accepted"] as? Bool == true
        let receipt: [String: Any] = [
            "receipt_id": "\(session):\(sequence)", "command": command,
            "phase": accepted ? "accepted" : result.success ? ((result.value["control_handed_to_follow"] as? Bool == true || result.value["route_cancelled_for_follow"] as? Bool == true) ? "handed_to_follow" : "finished") : "failed",
            "ok": result.success, "uptime_s": now, "outcome": outcome
        ]
        rows.append(receipt)
        if rows.count > 6 { rows.removeFirst(rows.count - 6) }
        return receipt
    }
}

/// Latest-state export, no camera/voice/chat payload, never a control channel.
/// A bounded recent receipt list survives lost intermediate snapshots.
enum PalDockVMSnapshot {
    static func path(node: String) -> String? {
        guard !node.isEmpty, node.utf8.count <= 80,
              node.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }) else { return nil }
        return "pal-again-documents/dock-feed/\(node).json"
    }
    static let keys: Set<String> = [
        "mode","ready","following","tracking_button","latest_seq","last_result","fault",
        "age_ms","yaw_deg","pitch_deg","roll_deg","yaw_deg_s","pitch_deg_s","roll_deg_s",
        "pose_unavailable","battery","charge","model","firmware","cursor","uptime_s","step"
    ]
    static func packet(frame: [String: Any], receipts: [[String: Any]], unix: Double, sequence: Int) -> [String: Any] {
        ["schema": 1, "sequence": sequence, "captured_utc_s": unix, "freshness_s": 25,
         "state": frame.filter { keys.contains($0.key) }, "receipts": Array(receipts.suffix(4))]
    }
}

/// Reconcile app-owned command metadata, never user content or executable
/// instructions. The revision identifies the actual live catalog, not merely
/// the App Store version. The app writes the authoritative snapshot itself.
enum PalStartupManifest {
    static func path(node: String) -> String? {
        guard PalDockVMSnapshot.path(node: node) != nil else { return nil }
        return "pal-again-documents/device-manifests/\(node).json"
    }

    enum Reconciliation: Equatable { case unchanged, write, retry, stop }

    static func reconcile(_ existing: Result<Data, Error>, desired: Data) -> Reconciliation {
        switch existing {
        case .success(let data): return data == desired ? .unchanged : .write
        case .failure(MuseVMFileError.status(404)), .failure(MuseRuntimeError.requestFailed(404)): return .write
        case .failure(let error): return retryable(error) ? .retry : .stop
        }
    }

    static func retryable(_ error: Error) -> Bool {
        switch error {
        case MuseRuntimeError.requestTimedOut, MuseRuntimeError.connectionEnded, MuseRuntimeError.notConnected: return true
        case MuseRuntimeError.requestFailed(let code), MuseVMFileError.status(let code):
            return code == 0 || code == 408 || code == 429 || (500...599).contains(code)
        default: return false
        }
    }

    static func retryDelay(failures: Int) -> UInt64 {
        UInt64(min(30, 1 << min(5, max(0, failures - 1)))) * 1_000_000_000
    }

    struct Document {
        let revision: String
        let data: Data
    }

    static func make(node: String, version: String, build: String, guide: String,
                     specs: [String: Any], examples: [[String: String]], initialization: [String: Any] = [:]) -> Document? {
        guard path(node: node) != nil, !specs.isEmpty else { return nil }
        let catalog: [String: Any] = ["device_guide": guide, "commands_v2": specs,
                                     "command_examples": examples.sorted { ($0["id"] ?? "") < ($1["id"] ?? "") }]
        guard let canonical = try? JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys]) else { return nil }
        let revision = SHA256.hash(data: canonical).map { String(format: "%02x", Int($0)) }.joined()
        let envelope: [String: Any] = ["schema": 1, "device_id": node, "version": version, "build": build,
            "revision": revision, "catalog": catalog, "initialization": initialization,
            "sync": ["operation":"catalog_snapshot",
                "revision":revision, "execution":"data_only", "requires_agent_turn":false]]
        guard let data = try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys]),
              data.count <= 256 * 1024 else { return nil }
        return .init(revision: revision, data: data)
    }
}

struct PalDockVMFeedGate {
    private var lastAt = -Double.infinity
    private var lastState = ""
    private var lastReceipt = ""
    private var nextAttempt = -Double.infinity
    private var failures = 0
    mutating func shouldSend(mode: String, receipt: String, now: Double) -> Bool {
        guard now >= nextAttempt else { return false }
        let changed = mode != lastState || receipt != lastReceipt
        let interval = mode.contains("moving") ? 1.0 : 10.0
        guard changed || now - lastAt >= interval else { return false }
        lastAt = now; lastState = mode; lastReceipt = receipt
        return true
    }
    mutating func finish(success: Bool, now: Double) {
        failures = success ? 0 : min(4, failures + 1)
        nextAttempt = success ? now : now + min(30, pow(2.0, Double(failures)) * 2)
        if !success { lastState = ""; lastReceipt = "" }
    }
}

struct PalDockLiveTelemetry {
    private struct Event {
        let sequence: Int
        let uptime: TimeInterval
        let kind: String
        let data: [String: Any]
    }

    private(set) var enabled = false
    private var session = UUID().uuidString
    private var sequence = 0
    var nextSequence: Int { sequence + 1 }
    private var events: [Event] = []
    private var latest: [String: Event] = [:]

    // Only the already filtered telemetry rows may cross the command boundary.
    // Frame children belong to the latest matching frame, never to a stale face.
    func liveFrame(now: Double) -> [String: Any]? {
        guard enabled else { return nil }
        var out: [String: Any] = ["cursor": "\(session):\(sequence)", "uptime_s": now]
        for (kind, event) in latest {
            let age = now - event.uptime
            guard age >= 0, age <= (kind == "accessory_event" ? 10 : 2) else { continue }
            var data = event.data
            data["age_ms"] = Int(age * 1000)
            out[kind] = data
        }
        return out
    }

    func recentMotorSamples(now: Double) -> [[String: Any]] {
        guard enabled else { return [] }
        return events.filter { $0.kind == "motion" && (0...3).contains(now - $0.uptime) }.suffix(16).map {
            var row = $0.data.filter { ["positions_rad","velocities_rad_s","sdk_utc_epoch_s"].contains($0.key) }
            row["seq"] = $0.sequence
            row["uptime_s"] = $0.uptime
            return row
        }
    }

    mutating func clearFrame() { latest.removeAll() }

    private static let retention: TimeInterval = 60
    private static let capacity = 4_096
    private static let pageSize = 48
    private static let recentSize = 12
    // Budget is deliberately much smaller than the link.result transport ceiling.
    private static let rowBudget = 5_000
    private static let maxRowBytes = 2_000
    private static let allowed: Set<String> = [
        "connection", "limits", "motion", "battery", "accessory_event", "flow_sample",
        "stream_error", "motion_intent", "motion_result", "motion_step", "tracking", "tracking_subject", "vision", "vision_face", "vision_people", "vision_person", "stand_health"
    ]

    mutating func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        session = UUID().uuidString
        sequence = 0
        clearFrame()
        events.removeAll()
    }

    mutating func record(_ kind: String, payload: [String: Any], now: TimeInterval) {
        guard enabled, Self.allowed.contains(kind) else { return }
        var data = payload
        let visualFields: [String: Set<String>] = [
            "vision_people": ["frame_uptime_s", "count", "camera", "image_exif_orientation"],
            "vision_person": ["frame_seq", "frame_uptime_s", "person_index", "rect", "confidence"],
            "stand_health": ["connected", "ready", "button", "system_tracking", "busy", "motion_age_s",
                             "frame_age_s", "thermal", "low_power", "gravity_x", "gravity_y", "gravity_z",
                             "imu_age_s", "pitch_rad", "yaw_rad", "roll_rad", "imu_pitch_rad", "imu_roll_rad",
                             "state", "motion_error", "motion_ended", "battery_low", "app_state", "gap_s"],
            "tracking": ["sdk_utc_epoch_s", "subject_count"],
            "tracking_subject": ["tracking_seq", "subject_index", "type", "rect", "rank",
                                 "speaking_confidence", "looking_confidence"],
            "vision": ["frame_uptime_s", "face_count", "camera", "image_exif_orientation"],
            "vision_face": ["frame_seq", "frame_uptime_s", "face_index", "rect", "confidence",
                            "yaw_rad", "pitch_rad", "roll_rad", "eye_landmarks_available", "lip_landmarks_available"]
        ]
        if let fields = visualFields[kind] {
            data = data.filter { fields.contains($0.key) }
            if let rect = data["rect"] as? [String: Any] {
                data["rect"] = rect.filter { ["x", "y", "width", "height"].contains($0.key) }
            }
        }
        // SDK diagnostics can contain paths or device descriptions. Share only
        // domain/code, not localized diagnostic text or unknown event payloads.
        if var error = data["error"] as? [String: Any] {
            error = error.filter { $0.key == "domain" || $0.key == "code" }
            data["error"] = error
        }
        data.removeValue(forKey: "sdk_value")
        prune(now)
        if events.count == Self.capacity { events.removeFirst() }
        sequence += 1
        let event = Event(sequence: sequence, uptime: now, kind: kind, data: data)
        events.append(event)
        switch kind {
        case "tracking": latest.removeValue(forKey: "tracking_subject")
        case "vision": latest.removeValue(forKey: "vision_face")
        case "vision_people": latest.removeValue(forKey: "vision_person")
        case "tracking_subject", "vision_face", "vision_person":
            let parent = kind == "tracking_subject" ? "tracking" : (kind == "vision_face" ? "vision" : "vision_people")
            guard let tick = latest[parent]?.sequence,
                  data[kind == "tracking_subject" ? "tracking_seq" : "frame_seq"] as? Int == tick,
                  latest[kind] == nil else { return }
        case "stand_health", "accessory_event", "flow_sample": break
        default: return
        }
        latest[kind] = event
    }

    mutating func page(after supplied: String?, now: TimeInterval) -> CommandResult {
        guard enabled else { return CommandResult(success: false, value: ["error": "dock_telemetry_not_allowed"]) }
        prune(now)
        let first = events.first?.sequence ?? (sequence + 1)
        let after: Int
        let requested: Int
        if supplied == "oldest" {
            requested = 0
            after = first - 1
        } else if let supplied {
            let pieces = supplied.split(separator: ":", omittingEmptySubsequences: false)
            guard pieces.count == 2, pieces[0] == session, let value = Int(pieces[1]),
                  (0...sequence).contains(value) else {
                return CommandResult(success: false, value: ["error": "dock_telemetry_cursor_expired",
                                                              "retry_without_cursor": true])
            }
            requested = value
            after = max(first - 1, value)
        } else {
            requested = 0
            after = max(first - 1, sequence - Self.recentSize)
        }
        let lost = max(0, first - 1 - requested)
        let skipped = supplied == nil ? max(0, after - (first - 1)) : 0
        var last = after
        var rowBytes = 0
        var rows: [[String: Any]] = []
        for item in events where item.sequence > after {
            guard rows.count < Self.pageSize else { break }
            var row: [String: Any] = ["seq": item.sequence, "uptime_s": item.uptime,
                                      "type": item.kind, "data": item.data]
            var encoded = try? JSONSerialization.data(withJSONObject: row)
            if (encoded?.count ?? Int.max) > Self.maxRowBytes {
                row["data"] = ["unavailable": "row_not_exportable"]
                encoded = try? JSONSerialization.data(withJSONObject: row)
            }
            guard let encoded, rowBytes + encoded.count + 1 <= Self.rowBudget else { break }
            rowBytes += encoded.count + 1
            rows.append(row)
            last = item.sequence
        }
        return CommandResult(success: true, value: [
            "schema": 2, "cursor": "\(session):\(last)", "more": last < sequence, "truncated": lost > 0 || skipped > 0,
            "evicted_before_cursor": lost, "skipped_by_recent_view": skipped,
            "first_available_seq": first, "latest_seq": sequence, "window_s": Self.retention,
            "first_available_uptime_s": events.first.map { $0.uptime as Any } ?? NSNull(),
            "latest_sample_uptime_s": events.last.map { $0.uptime as Any } ?? NSNull(),
            "read_uptime_s": now,
            "units": "motion XYZ: pitch, yaw, roll in rad and rad/s; tracking rect: DockKit coordinates; vision rect: normalized bottom-left after rotation; uptime_s: phone monotonic",
            "events": rows
        ])
    }

    private mutating func prune(_ now: TimeInterval) {
        let firstFresh = events.firstIndex { now - $0.uptime <= Self.retention } ?? events.endIndex
        if firstFresh > 0 { events.removeFirst(firstFresh) }
    }
}

// Diagnostics only: capture DockKit callbacks before application filtering. A launch flag
// enables a single bounded local trace; ordinary launches never create it.
enum PalDockUSBTrace {
    static func record(_ kind: String, _ payload: @autoclosure () -> [String: Any]) {
        #if DEBUG
        let full = recorder
        let captureFull = full.map { ProcessInfo.processInfo.systemUptime < $0.deadline } ?? false
        let captureMotor = motorKinds.contains(kind)
        guard captureFull || captureMotor else { return }
        let value = payload()
        if captureMotor, let projected = motorProjection(kind, value) {
            motorRecorder?.append(kind, projected)
        }
        if captureFull { full?.append(kind, value) }
        #endif
    }

    #if DEBUG
    // Debug motor-only trace for independent inspection while a normal Muse
    // session stays running. No request/reply bodies, vision or BLE identities.
    private static let motorKinds: Set<String> = [
        "motion", "motion_step", "motor", "progress_end", "route_error", "guard_stop",
        "reaction_start", "reaction_end", "reaction_motion_edge",
        "dock_velocity_start", "dock_velocity_sample", "dock_velocity_reverse",
        "dock_velocity_refresh", "dock_velocity_stop", "dock_velocity_neutral_repeat",
        "dock_velocity_sensor_error", "dock_velocity_result", "dock_pitch_envelope_stop",
        "velocity_tracking_gate", "velocity_tracking_vision_live",
        "velocity_empty_track_probe", "velocity_empty_track_probe_reply",
        "velocity_empty_track_probe_brake", "velocity_empty_track_probe_continued",
        "velocity_track_brake_request","velocity_track_brake_accepted","velocity_track_brake_face","velocity_track_brake_fallback",
        "velocity_natural_gate_open","velocity_natural_frame","velocity_natural_frame_reply","velocity_natural_gate_safety_stop",
        "velocity_cruise_detected","velocity_face_return_cancel","velocity_immediate_follow_handoff","velocity_phase_frame_gate","velocity_phase_acceleration_conflict",
        "native_metadata_capabilities","velocity_native_presence","velocity_first_face_forward",
        "pitch_velocity_trim_failed", "yaw_velocity_trim_failed",
        "flow_roll", "flow_command", "flow_dwell", "flow_result", "flow_speed_sample", "flow_early_write", "roll_status", "roll_origin", "flow_center",
        "body_lab_start", "body_lab_sample", "body_lab_event", "body_lab_stop"
    ]
    private static let numericMotorFields: Set<String> = [
        "in_call", "start", "seq", "ms", "t_ms", "step", "age_ms", "yaw_deg", "pitch_deg", "yaw_deg_s", "pitch_deg_s",
        "target_yaw_deg", "target_pitch_deg", "imu_pitch_deg", "imu_yaw_deg", "command_pitch_deg",
        "command_yaw_deg", "pitch_observed", "yaw_observed", "progress_finished",
        "yaw", "pitch", "roll", "duration", "imu_yaw", "finished", "measured", "target",
        "sdk_utc_epoch_s", "interface_orientation", "target_deg", "request_deg_s", "stop_lead_deg",
        "gesture", "independent_worker", "angle_deg", "speed_deg_s", "waypoint", "requested_deg_s",
        "age_s", "invalid", "absolute_pitch_deg", "command_sent", "stop_sent", "rest_verified",
        "peak_deg_s", "measured_deg", "absolute_error_deg", "requested_angle_deg", "effective_angle_deg",
        "original_requested_deg_s", "pitch_rate_qualified_deg_s", "stroke_measured_deg",
        "pitch_trim_verified", "pitch_trim_ms", "yaw_trim_verified", "yaw_trim_ms", "pitch_recovery_verified",
        "amplitude_deg", "minimum_deg", "maximum_deg", "reversals_sent", "motion_ms", "braking_ms",
        "roll_deg", "roll_deg_s", "flow_setpoint_deg", "phone_deg", "pitch_delta_deg", "yaw_delta_deg",
        "target_roll_deg", "requested_dwell_s", "verified_dwell_s", "returned", "peak_roll_deg_s",
        "motor_ms", "sign_changed", "observed_motion", "travel_deg", "landscape", "time", "angle", "gravity", "horizon_error_deg",
        "acceleration_g", "rotation_rad_s", "sample_uptime_s", "window_s", "duration_s",
        "gated", "follow_selected", "motor_tracking_allowed", "frame_uptime_s", "face_count",
        "tracking_was_following", "tracking_restored", "control_handed_to_follow", "ok", "elapsed_ms",
        "track_brake_sent","track_face_sent","track_brake_fallback","natural_frame_sent","cruise_stable","route_cancelled_for_follow","face_return_handoff","face_return_ms","phase_id","phase_acceleration_conflict",
        "face_supported","body_supported","full_body_supported","salient_supported","face_body_grouped",
        "body_count","full_body_count","salient_count"
    ]
    static func motorProjection(_ kind: String, _ fields: [String: Any]) -> [String: Any]? {
        guard motorKinds.contains(kind) else { return nil }
        var result = fields.filter { numericMotorFields.contains($0.key) && $0.value is NSNumber }
        // A narrow status vocabulary preserves diagnostics without storing
        // any arbitrary request text, localized error text, or identity.
        let states: Set<String> = ["stroke_feedback","stroke_unconfirmed","stroke","arrived","planned","planning",
            "begin","correcting","pitch_trim","yaw_velocity_trim","yaw_velocity_trimmed",
            "pitch_velocity_trim","pitch_velocity_trimmed","finished","hold","rest_verified",
            "not_settled","inconsistent_motion","motor_timeout","interrupted","at_limit","motor_error",
            "roll_sample","speed_sample","tracking_range_paused","tracking_range_resumed"]
        if let state = fields["state"] as? String, states.contains(state) { result["state"] = state }
        if let axis = fields["axis"] as? String, ["yaw","pitch"].contains(axis) { result["axis"] = axis }
        if kind.hasPrefix("body_lab_") {
            if let drive = fields["drive"] as? String, ["commanded","tracking","holdNoCommand","noObservedDock","unknown"].contains(drive) { result["drive"] = drive }
            if let state = fields["state"] as? String, ["unknown","stationary","moving"].contains(state) { result["state"] = state }
            if let event = fields["event"] as? String, ["motionStarted","motionStopped","impact"].contains(event) { result["event"] = event }
            if let reason = fields["reason"] as? String, ["user","restarted","stop_button","behavior_run","gate_closed","motion_unavailable","deadline","background","call"].contains(reason) { result["reason"] = reason }
            if kind == "body_lab_sample" {
                for (key, components) in [("attitude_q", ["x","y","z","w"]),
                                          ("gravity_g", ["x","y","z"]),
                                          ("rotation_xyz_rad_s", ["x","y","z"])] {
                    guard let raw = fields[key] as? [String: Any] else { continue }
                    let valid = raw.filter { components.contains($0.key) && ($0.value as? NSNumber)?.doubleValue.isFinite == true }
                    if valid.count == components.count { result[key] = valid }
                }
            }
        }
        for key in ["positions_rad","velocities_rad_s"] {
            if let raw = fields[key] as? [String:Any] {
                result[key] = raw.filter { ["x","y","z"].contains($0.key) && $0.value is NSNumber }
            }
        }
        if let error = fields["error"] { result["has_error"] = !(error is NSNull) }
        if kind == "route_error" || kind.hasSuffix("_failed") { result["has_error"] = true }
        return result
    }

    private static let motorRecorder = MotorRecorder()
    private final class MotorRecorder: @unchecked Sendable {
        private let queue = DispatchQueue(label:"PalAgain.DockKit.MotorTrace",qos:.utility)
        private let url: URL
        private let previous: URL
        private var handle: FileHandle?
        private var count = 0
        private let maxBytes = 2 * 1024 * 1024
        init?() {
            guard let dir = try? FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,
                    appropriateFor:nil,create:true) else { return nil }
            url = dir.appendingPathComponent("PalDockMotorTrace.jsonl")
            previous = dir.appendingPathComponent("PalDockMotorTrace.previous.jsonl")
        }
        func append(_ kind: String, _ data: [String:Any]) {
            let row: [String:Any] = ["kind":kind,"utc_epoch_s":Date().timeIntervalSince1970,
                                     "uptime_s":ProcessInfo.processInfo.systemUptime,"data":data]
            guard var bytes = try? JSONSerialization.data(withJSONObject:row) else { return }
            bytes.append(0x0a)
            queue.async { [self, bytes] in
                do {
                    if handle == nil {
                        if !FileManager.default.fileExists(atPath:url.path) {
                            guard FileManager.default.createFile(atPath:url.path,contents:nil) else { return }
                        }
                        handle = try FileHandle(forWritingTo:url)
                        count = Int(try handle?.seekToEnd() ?? 0)
                    }
                    if count + bytes.count > maxBytes {
                        try handle?.close()
                        handle = nil
                        if FileManager.default.fileExists(atPath:previous.path) {
                            try FileManager.default.removeItem(at:previous)
                        }
                        try FileManager.default.moveItem(at:url,to:previous)
                        guard FileManager.default.createFile(atPath:url.path,contents:nil) else { return }
                        handle = try FileHandle(forWritingTo:url)
                        count = 0
                    }
                    try handle?.write(contentsOf:bytes)
                    count += bytes.count
                } catch {
                    try? handle?.close()
                    handle = nil
                }
            }
        }
    }

    private static let recorder: Recorder? = {
        guard ProcessInfo.processInfo.arguments.contains("--pal-dock-usb-trace") else { return nil }
        return Recorder()
    }()

    private final class Recorder: @unchecked Sendable {
        private static var traceWindow: Double {
            if ProcessInfo.processInfo.arguments.contains("--pal-flow-barrel-matrix-trace") { return 900 }
            return ProcessInfo.processInfo.arguments.contains("--pal-flow-hardware-event-test") ? 350 : 120
        }
        let deadline = ProcessInfo.processInfo.systemUptime + traceWindow
        private let queue = DispatchQueue(label: "PalAgain.DockKit.USBTrace", qos: .utility)
        private var file: FileHandle?
        private var sequence = 0
        private let limit = ProcessInfo.processInfo.arguments.contains("--pal-flow-barrel-matrix-trace") ? 80_000 : 16_000

        init?() {
            guard let directory = try? FileManager.default.url(for: .cachesDirectory,
                        in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
            let url = directory.appendingPathComponent("PalDockRaw.jsonl")
            guard (try? Data().write(to: url, options: .atomic)) != nil,
                  let handle = try? FileHandle(forWritingTo: url) else { return nil }
            file = handle
            append("trace_start", ["schema": 1, "window_s": Self.traceWindow, "max_records": limit,
                                  "os": ProcessInfo.processInfo.operatingSystemVersionString,
                                  "app_build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"])
            queue.asyncAfter(deadline: .now() + Self.traceWindow) { [self] in
                finish(reason: "time_limit")
            }
        }

        func append(_ kind: String, _ payload: [String: Any]) {
            let now = Date().timeIntervalSince1970
            let uptime = ProcessInfo.processInfo.systemUptime
            queue.async { [self] in
                guard file != nil else { return }
                if sequence >= limit { finish(reason: "record_limit"); return }
                write(kind, payload, now: now, uptime: uptime)
            }
        }

        private func finish(reason: String) {
            guard file != nil else { return }
            write("trace_end", ["reason": reason], now: Date().timeIntervalSince1970,
                  uptime: ProcessInfo.processInfo.systemUptime)
            try? file?.synchronize()
            try? file?.close()
            file = nil
        }

        private func write(_ kind: String, _ payload: [String: Any], now: Double, uptime: Double) {
            sequence += 1
            let row: [String: Any] = ["seq": sequence, "kind": kind, "utc_epoch_s": now,
                                      "uptime_s": uptime, "data": payload]
            guard var bytes = try? JSONSerialization.data(withJSONObject: row) else { return }
            bytes.append(0x0A)
            if ["flow_candidate","reply","request","motor","motion_step","progress_end","flow_roll","flow_center","lab_start","lab_end","flow_vendor_identity_verified","flow_job","flow_early_request","flow_early_write","flow_early_result","flow_speed_sample","dock_velocity_start","dock_velocity_sample","dock_velocity_sensor_error","dock_velocity_refresh","dock_velocity_reverse","dock_velocity_neutral_repeat","dock_velocity_stop","dock_velocity_result","dock_velocity_lab_reply","guard_stop","flow_ble_probe_end","flow_ble_probe_connected","flow_gatt_probe_services","flow_gatt_probe_start","flow_gatt_probe_characteristic","gyro","motion","route_error"].contains(kind),
               let text = String(data:bytes,encoding:.utf8) { print("LAB64"+text, terminator:""); fflush(stdout) }
            try? file?.write(contentsOf: bytes)
        }
    }
    #endif

    static func finite(_ value: Double) -> Any {
        if value.isFinite { return value }
        if value.isNaN { return "NaN" }
        return value.sign == .minus ? "-Infinity" : "Infinity"
    }
}

// Passive projection for the local monitor. Never includes accessory/subject UUIDs,
// images, audio, chat contents, or pairing information.
enum PalDockDiagnosticReport {
    static let maximumSamples = 90
    static let fileName = "PalDockTelemetryReport.txt"

    static func field(_ value: Double?, scale: Double = 1) -> String {
        guard let value else { return "—" }
        let scaled = value * scale
        guard scaled.isFinite else { return "—" }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), scaled)
    }

    static func describe(_ snapshot: PalDockTelemetry?, now: TimeInterval) -> String {
        guard let t = snapshot else { return "Нет данных контроллера. Включи «Слежение подставки DockKit»." }
        func flag(_ value: Bool?) -> String { value.map { $0 ? "ON" : "OFF" } ?? "—" }
        func limits(_ limit: PalDockTelemetry.Limit?) -> String {
            guard let limit else { return "—" }
            let range = limit.radians
            let rangeText = abs(range.lowerBound) > 10_000 || abs(range.upperBound) > 10_000
                ? "без конечного предела в SDK"
                : "\(field(range.lowerBound, scale: 180 / .pi))…\(field(range.upperBound, scale: 180 / .pi))°"
            return "\(rangeText); предел скорости \(field(limit.maximumRadiansPerSecond, scale: 180 / .pi))°/с"
        }
        func axis(_ position: Double?, _ velocity: Double?, _ limit: PalDockTelemetry.Limit?) -> String {
            "\(field(position, scale: 180 / .pi))° / \(field(velocity, scale: 180 / .pi))°/с · \(limits(limit))"
        }
        func describeStream(_ state: PalDockTelemetry.Availability?) -> String {
            switch state {
            case .waiting: return "ждём данных"
            case .receiving: return "данные приходили"
            case .paused: return "приостановлен"
            case .unsupported: return "не поддерживается"
            case .ended: return "поток завершился"
            case .failed(let error): return "ошибка: " + error
            case nil: return "нет данных"
            }
        }
        func rect(_ rect: CGRect) -> String {
            [rect.minX, rect.minY, rect.width, rect.height].map { field(Double($0)) }.joined(separator: ", ")
        }

        let m = t.motion
        var lines = [
            "Модель: \(t.identity?.model ?? "—") · прошивка \(t.identity?.firmware ?? "—")",
            "Имя: \(t.identity?.name ?? "—") · категория \(t.identity?.category ?? "—")",
            "Подключена: \(flag(t.docked)) · физическая кнопка: \(flag(t.trackingButtonEnabled))",
            "Системное слежение: \(flag(t.configuration?.systemTrackingEnabled))",
            "Кадрирование: \(t.configuration?.framingMode ?? "—")",
            "Область кадра (x, y, ширина, высота): \(t.configuration.map { rect($0.regionOfInterest) } ?? "—")",
            "",
            "Оси: положение / скорость · пределы",
            "Yaw: \(axis(m?.radians.yaw, m?.radiansPerSecond.yaw, t.limits?.yaw))",
            "Pitch: \(axis(m?.radians.pitch, m?.radiansPerSecond.pitch, t.limits?.pitch))",
            "Roll: \(axis(m?.radians.roll, m?.radiansPerSecond.roll, t.limits?.roll))",
            "Замер SDK: \(field(m?.sourceTimestamp)); возраст \(field(m.map { max(0, now - $0.receivedAtUptime) })) с",
            "Ошибка замера: \(m?.error ?? "—")",
            "",
            "Питание"
        ]
        if t.batteries.isEmpty { lines.append("Нет данных о питании") }
        for b in t.batteries.values.sorted(by: { $0.name < $1.name }) {
            lines.append("\(b.name): \(field(b.level, scale: 100))%; \(String(describing: b.charge)); низкий заряд \(flag(b.low)); возраст \(field(max(0, now - b.receivedAtUptime))) с")
        }
        lines += ["", "Потоки DockKit"]
        let streams: [(String, PalDockTelemetry.Stream)] = [
            ("Подключение", .connection), ("Углы и скорости", .motion), ("Пределы осей", .limits),
            ("Питание", .battery), ("Аппаратные события", .events), ("Трекинг", .subjects), ("Лицо (Vision)", .vision)
        ]
        for (label, stream) in streams {
            lines.append("\(label): \(describeStream(t.streams[stream]))")
        }

        lines += ["", "Люди и объекты: \(t.tracking.map { String($0.subjects.count) } ?? "—")"]
        if let tracking = t.tracking {
            lines.append("Время наблюдения: \(ISO8601DateFormatter().string(from: tracking.timestamp))")
            for subject in tracking.subjects.prefix(24) {
                lines.append("\(subject.kind == .person ? "Человек" : "Объект"): рамка \(rect(subject.rect)); ранг \(subject.saliencyRank.map(String.init) ?? "—"); речь \(field(subject.speakingConfidence)); взгляд \(field(subject.lookingAtCameraConfidence))")
            }
            if tracking.subjects.count > 24 { lines.append("Показаны первые 24 наблюдения.") }
        }

        if let vision = t.visionFaces {
            let age = max(0, now - vision.receivedAtUptime)
            lines += ["", "Лица Vision: \(vision.faces.count), возраст \(field(age)) с"]
            if age <= 2 {
                for face in vision.faces {
                    let a = face.angles
                    lines.append("Yaw \(field(a.yaw, scale: 180 / .pi))° · pitch \(field(a.pitch, scale: 180 / .pi))° · roll \(field(a.roll, scale: 180 / .pi))°; рамка \(rect(face.bounds))")
                }
            }
        }

        lines += ["", "Входящие аппаратные события (последние 32)"]
        if t.recentEvents.isEmpty { lines.append("Событий пока нет") }
        for event in t.recentEvents.reversed() {
            let name: String
            switch event.input {
            case .button(let id, let pressed): name = "button #\(id) \(pressed ? "down" : "up")"
            case .cameraShutter: name = "cameraShutter"
            case .cameraFlip: name = "cameraFlip"
            case .cameraZoom(let factor): name = "cameraZoom \(field(factor))"
            case .unknown: name = "неизвестное событие"
            }
            lines.append("\(field(event.receivedAtUptime)) с после запуска устройства · \(name)")
        }
        lines += ["", "Исходящие возможности (без пробного движения)",
                  "Поворот/наклон/roll: см. пределы осей. Остальные команды не объявляются рабочими без отдельной проверки.",
                  "DockKit API: положение, скорость, программные пределы, жесты, кадрирование и выбор цели.",
                  "Pal Again: статус, hold/follow, поворот, поиск, наблюдение, выбор цели, жесты, метки, глубина и снимок по запросу."]
        return lines.joined(separator: "\n")
    }

    static func document(samples: [String], app: String, os: String) -> String {
        (["DockKit · локальная диагностика", "Pal Again \(app) · \(os)",
          "До 90 замеров с интервалом около секунды. Снимки экрана, аудио и идентификаторы не сохраняются.", ""]
         + Array(samples.suffix(maximumSamples))).joined(separator: "\n\n")
    }
}

// All text used by device.commands, the in-app reference and the model's tool descriptions.
enum PalCommandBook {
    struct Entry: Identifiable {
        let id: String
        let first: String
        let second: String
        let purpose: String
        var search: String { [id, first, second, purpose].joined(separator: " ").lowercased() }
    }

    static let entries: [Entry] = """
debug.precall_context_canary|Проверь тестовый маркер|Прочитай синтетический контекст в звонке|Только Debug с явным запуском; один синтетический маркер после challenge владельца, без аудио и без истории чата.
device.guide|Что ты умеешь?|Покажи возможности гаджета|Объясняет модели доступные функции и ограничения.
device.health|Как себя чувствует телефон?|Проверь заряд и нагрев|Показывает батарею, память, доступы, сеть и статус звонка.
device.chat_identity|Какой чат принадлежит устройству?|Сообщи собственный ID чата|Возвращает точную привязку своего гаджета к чату без содержимого переписки.
chat.catalog.submit|Обнови каталог чатов|Передай список чатов приложению|Принимает только ответ на активный запрос владельца, без публикации JSON в чат.
dock.distance|Как далеко предмет перед тобой?|Измерь расстояние по центру|Однократное измерение глубины по центру через TrueDepth спереди или LiDAR сзади. Фото не создаётся.
device.sensors|Какие датчики доступны?|Проверь сенсоры и систему|Показывает возможности этого iPhone и состояние системы без запроса новых разрешений.
device.commands|Как попросить тебя повернуться?|Найди команду по слову|Ищет по русским примерам, названиям и назначению доступных команд.
dock.status|Куда ты смотришь?|Сколько лиц видно и светло ли там?|Режим, углы, события и последняя квитанция last_motion_receipt. Если ответа движения не видно, читать квитанцию, не повторять движение.
dock.capabilities|Какие команды есть у подставки?|Что умеет эта подставка?|Доступные операции и условия, без движения.
dock.flow_snapshot|Прочитай сырые данные Insta360|Какие три угла и режим у Flow?|live=yes: углы и скорости без паузы DockKit; extended=yes добавляет настройки. Без live — полный снимок статуса с паузой слежения. raw=yes: проверенные сырые ответы. Не двигает мотор.
dock.velocity_lab|Повернись резко через DockKit|Резко мотни головой|Debug: быстрый yaw 360° turn, Follow остаётся активным; управление моторами трекинга возобновляется после покоя. Один вызов, измеренный угол и покой. При просьбе молчать — без реплик.
dock.flow_lab|Покажи результаты испытаний Flow|Проверь отклик двигателя Flow|Debug: reports читает замеры; pulse только по явному запросу в hold, с ограничениями и возвратом.
dock.recenter|Выровняй горизонт|Верни подставку в центр|Центрирование Flow только из подтверждённой неподвижной безопасной позы. По умолчанию hold. Ошибка блокирует повтор до проверки покоя; не повторять вслепую.
dock.orientation|Поверни телефон в портрет|Переключи держатель в альбом|Физический поворот Flow 2 Pro, target=portrait или landscape. Только по явной просьбе.
dock.recipe|Придумай и запомни новый кивок|Повтори сохранённый жест|Научиться означает реально выполнить движение и проверить углы. Можно повторить, перечислить или забыть жесты.
dock.telemetry|Прочитай сырые показания подставки|Какие углы и скорость были только что?|Читает ограниченную историю датчиков подставки, только если разрешено в настройках.
dock.watch|Сообщи, если кто-то появится|Подожди, изменилось ли что-нибудь|Ждёт изменения до 12 секунд. Для непрерывного наблюдения нужен новый запрос после ответа.
dock.look|Посмотри вправо|Поверни голову налево|Поворачивает без фотографии и удерживает положение. Вверх, вниз, замри и следи за мной управляют этой же командой.
dock.library|Покажи мои движения|Сохрани новый маршрут|Хранит составленные Muse движения на iPhone. Для запуска вставь шаг use в dock.sequence.
perception.status|Кого ты видишь?|Есть ли рядом человек или рука?|Локальная видимость, расстояние и журнал событий при разрешённом наблюдении; без фото, личности и движения.
behavior.catalog|Покажи мой репертуар|Сохрани или отредактируй поведение|Версионный каталог сценариев. Не двигает робота.
behavior.run|Запусти сохранённое поведение|Исполни наш сценарий|Выполняет ровно одну сохранённую программу со всеми заданными параметрами.
dock.sequence|Оглянись по точкам и вернись|Повернись вправо, кивни и снова следи|Цепочка поворотов, меток, пауз и жестов. Быстрый одиночный yaw 360° выбирает проверенный velocity-контроллер при допустимых условиях; медленные/точные движения — позиционные. Для простого жеста async=false.
dock.inspect|Что справа от меня?|Посмотри влево, сфотографируй и вернись|Делает один кадр при явной просьбе, возвращает его Muse и восстанавливает прежний режим.
dock.gesture|Кивни мне|Покачай головой|Один жест. Kapow — удивление без настройки, не полный оборот. Амплитуда/темп только для да/нет.
dock.place|Запомни, где дверь|Посмотри на дверь|Запоминает текущее направление под именем, показывает список, возвращается или забывает. Метки действуют до отключения.
dock.find|Найди меня|Оглянись, кто рядом|Ищет лицо только фронтальной камерой в ограниченном секторе, отдаёт результат и углы без снимка. Не определяет личность.
dock.focus|Следи за говорящим|Переведи взгляд на человека слева|Выбирает наблюдаемого человека по положению или признаку речи Apple, когда он доступен.
display.set_caption|Покажи подпись|Выведи текст на экран|Помещает короткую надпись на экране.
display.set_brightness|Приглуши экран|Сделай дисплей ярче|Меняет яркость дисплея. Освещённость комнаты измеряется отдельно.
display.show_card|Покажи карточку|Выведи таймер|Отображает структурированную карточку или таймер.
display.clear_card|Убери карточку|Спрячь надпись|Снимает карточку или подпись.
display.set_name|Поменяй имя аватара|Назовись по-другому|Меняет отображаемое имя.
display.set_avatar|Добавь ролик поворота|Сохрани свою анимацию|Кэширует беззвучный MP4 из VM под отдельным именем; не заменяет официальный аватар.
display.list_animations|Какие реакции готовы|Покажи установленные клипы|Список локально закэшированных пользовательских роликов.
display.play_avatar|Проиграй анимацию поворота|Покажи свою реакцию|Один ролик поверх обычного аватара или живого видео; без движения и без звука.
display.stop_avatar|Останови анимацию|Верни живой аватар|Убирает пользовательский ролик.
display.set_state_animation|Установи длинную петлю бездействия|Замени локальную анимацию состояния|Явно привязывает копию готовой реакции к idle/listening/thinking/speaking и выбранной теме; официальный аватар и звонок не меняются.
display.clear_state_animation|Верни штатную анимацию состояния|Сними локальную замену|Удаляет только локальную петлю данного состояния и темы; возвращает оригинальную анимацию.
display.draw_file|Покажи картинку из файла|Выведи схему на дисплей|Показывает изображение из рабочего пространства.
display.clear_image|Спрячь картинку|Убери изображение|Снимает показанное изображение.
audio.speak|Прочитай вслух|Озвучь этот текст|Использует локальный синтез речи.
voice.configure|Настрой громкость речи|Сделай озвучку тише|Регулирует громкость синтеза речи.
voice.record|Запиши голосовую заметку|Запиши короткий звук|Возвращает короткую аудиозапись при разрешённом микрофоне.
call.start|Позвони мне|Начни разговор|Запускает живой вызов с текущими настройками.
call.hangup|Положи трубку|Заверши разговор|Заканчивает активный вызов.
call.status|Мы сейчас на связи?|Какой режим звонка?|Показывает фазу разговора, звук и состояние подставки.
call.mute|Выключи микрофон|Отключи мой звук|Заглушает микрофон звонка, сохраняя выбор Hey Muse.
call.unmute|Включи микрофон|Верни мой голос|Возвращает передачу звука микрофона в звонке.
camera.capture|Сделай снимок|Сфотографируй на фронтальную камеру|По умолчанию снимает со стороны экрана. «Сними задней камерой» выбирает заднюю на один кадр. Передаёт снимок Muse.
torch.set|Включи фонарик|Погаси вспышку|Управляет фонариком при наличии вспышки.
haptics.impact|Дай вибросигнал|Тихонько вибрируй|Короткий тактильный отклик.
haptics.play|Сыграй ритм вибрацией|Дай серию импульсов|Воспроизводит заданный тактильный рисунок.
motion.environment|Какие показания инерциальных датчиков?|Проверь движение, магнитное поле и высоту|За две секунды запрашивает акселерометр, гироскоп, магнитометр, тип движения и доступную абсолютную высоту.
motion.snapshot|Как наклонён телефон?|Измерь движение сейчас|Возвращает ориентацию, ускорения, гравитацию и вращение телефона.
motion.sample|Запиши колебания|Измерь вибрацию за секунду|Измеряет короткую серию движений.
motion.steps|Посчитай шаги|Измерь пройденные шаги|Получает шаги за интервал с разрешения владельца.
motion.barometer|Какое давление воздуха?|Проверь барометр|Получает давление и относительную высоту при поддержке устройства.
location.current|Где я нахожусь?|Узнай координаты телефона|Читает геопозицию с разрешения владельца. Это не координаты в комнате.
clipboard.set|Скопируй в буфер|Положи туда этот текст|Записывает текст в буфер обмена.
shortcuts.list|Какие быстрые команды разрешены?|Покажи доступные сценарии|Выводит одобренные команды Apple.
shortcuts.run|Запусти быструю команду|Выполни мой сценарий|Запускает выбранную команду после требуемого одобрения.
lan.discover|Что видно в локальной сети?|Найди сетевые устройства|Ищет объявленные сервисы в локальной сети.
lan.request|Запроси данные у домашнего сервера|Обратись к локальному устройству|Выполняет разрешённый запрос к локальному адресу.
calendar.list|Что в календаре?|Какие встречи сегодня?|Читает события за выбранный период.
calendar.create|Добавь встречу|Запиши событие в календарь|Создаёт событие.
reminder.list|Какие дела запланированы?|Покажи напоминания|Читает список напоминаний.
reminder.create|Напомни мне|Создай задачу|Добавляет напоминание.
reminder.complete|Отметь дело выполненным|Закрой задачу|Помечает выбранное напоминание выполненным.
reminder.delete|Удали напоминание|Убери эту задачу из списка|Удаляет указанное напоминание.
notification.list|Какие уведомления запланированы?|Покажи ожидающие уведомления|Перечисляет локальные уведомления приложения.
notification.schedule|Пришли уведомление через час|Запланируй оповещение|Создаёт локальное уведомление.
notification.cancel|Отмени уведомление|Сними оповещение|Отменяет выбранное локальное уведомление.
home.inventory|Что есть в умном доме?|Перечисли комнаты и устройства|Показывает доступные объекты Apple Home.
home.read|Горит ли свет на кухне?|Проверь состояние домашнего устройства|Читает выбранное свойство HomeKit.
home.control|Включи свет в комнате|Измени состояние устройства дома|Меняет разрешённое свойство HomeKit.
home.scene|Запусти сцену дома|Активируй сценарий освещения|Выполняет выбранную сцену Apple Home.
home.automation|Покажи автоматизации дома|Настрой автоматизацию HomeKit|Управляет поддерживаемыми правилами Apple Home в рамках разрешений.
health.summary|Покажи сводку здоровья|Собери показатели за день|Возвращает сводку доступных данных Apple Health.
health.activity|Какова моя активность?|Сколько я двигался?|Читает показатели движения и активности.
health.sleep|Как я спал?|Сколько длился сон?|Читает записи о сне.
health.heart_rate|Какой пульс записан?|Проверь историю сердцебиения|Читает доступные измерения пульса.
health.body|Какие у меня замеры тела?|Покажи динамику веса|Читает массу тела и доступные замеры.
health.vitals|Покажи жизненные показатели|Какие измерения есть в Здоровье?|Читает доступные измерения из Apple Health.
health.workouts|Покажи тренировки|Когда я тренировался?|Получает записи тренировок.
health.profile|Покажи профиль здоровья|Какие данные профиля доступны?|Читает разрешённые поля профиля.
health.log|Запиши показатель здоровья|Добавь измерение в Здоровье|Сохраняет заданное значение поддерживаемого типа.
health.log_blood_pressure|Запиши давление|Добавь замер артериального давления|Сохраняет пару значений давления.
health.log_workout|Запиши тренировку|Добавь занятие спортом|Создаёт запись тренировки.
health.log_sleep|Запиши сон|Отметь время сна|Сохраняет указанный интервал сна.
health.delete|Удали мою запись из Pal Again|Отмени добавленный замер|Удаляет только записи, созданные этим приложением.
""".split(separator: "\n").map { line in
        let parts = line.components(separatedBy: "|")
        return Entry(id: parts[0], first: parts[1], second: parts[2], purpose: parts[3])
    }

    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static func matching(_ text: String, names: Set<String>) -> [Entry] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { names.contains($0.id) && (query.isEmpty || $0.search.contains(query)) }
    }
}

struct PalCommandBrowser: View {
    let registry: IOSCommandRegistry
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            List(PalCommandBook.matching(text, names: Set(registry.names))) { entry in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.purpose)
                        Text("«\(entry.second)»").foregroundColor(.secondary)
                        Text(entry.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if let definition = registry.commandSpecs[entry.id] as? [String: Any] {
                            ForEach(["required", "optional"], id: \.self) { key in
                                if let fields = definition[key] as? [String: [String: String]], !fields.isEmpty {
                                    Text((key == "required" ? "Параметры · " : "По желанию · ") + fields.keys.sorted().joined(separator: ", "))
                                        .font(.caption)
                                }
                            }
                        }
                    }.padding(.vertical, 6)
                } label: { Text(entry.first) }
            }
            .navigationTitle("Команды Muse")
            .searchable(text: $text, prompt: "Поворот, датчики, здоровье…")
            .toolbar { Button("Готово") { dismiss() } }
        }.navigationViewStyle(.stack)
    }
}

extension MuseDockDirection {
    static func parse(_ input: String) -> Self? {
        let key = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if let value = Self(rawValue: key) { return value }
        switch key {
        case "направо", "вправо", "справа", "посмотри вправо", "повернись направо": return .right
        case "налево", "влево", "слева", "посмотри влево", "повернись налево": return .left
        case "вверх", "выше", "подними голову", "наверх": return .up
        case "вниз", "ниже", "опусти голову": return .down
        case "замри", "стой", "стоп", "зафиксируйся": return .hold
        case "следи за мной", "смотри на меня", "следуй за мной", "вернись ко мне": return .follow
        default: return nil
        }
    }
}

struct PalScene {
    private(set) var faces: Int?
    private var candidate: Int?
    private var since = 0.0
    private(set) var light: String?
    private var lightCandidate: String?
    private var lightSince = 0.0
    private var sample = -Double.infinity
    private(set) var version = 0
    private var history: [[String: Any]] = []
    private let session = UUID().uuidString
    var cursor: String { "\(session)-\(version)" }
    func watchBaseline(_ suppliedCursor: String?) -> String { suppliedCursor ?? cursor }
    func changed(since baseline: String) -> Bool { cursor != baseline }

    static func lightBand(ev: Double) -> String {
        ev < 3 ? "dim" : ev < 8 ? "indoor" : "bright"
    }

    mutating func note(_ event: String, at now: Double) {
        version += 1
        history.append(["event": event, "index": version, "uptime_s": now])
        history = Array(history.suffix(12))
    }

    mutating func suspend() {
        faces = nil
        candidate = nil
        light = nil
        lightCandidate = nil
        sample = -.infinity
    }

    mutating func observe(count: Int, ev: Double?, now: Double) {
        if now - sample > 2 { suspend() }
        sample = now
        if candidate != count { candidate = count; since = now }
        if faces != count && now - since >= (count == 0 ? 3 : 0.8) {
            let old = faces
            faces = count
            let event = old == nil ? "initial" : count == 0 ? "left_view" : old == 0 ? "entered_view" : "count_changed"
            note("\(event):\(count)", at: now)
        }
        if let ev, ev.isFinite {
            let band = Self.lightBand(ev: ev)
            if band != lightCandidate { lightCandidate = band; lightSince = now }
            if light != band && now - lightSince >= 1.5 {
                light = band
                note("light:\(band)", at: now)
            }
        }
    }

    func read(at now: Double) -> [String: Any] {
        var value: [String: Any] = ["cursor": cursor, "events": history, "uptime_s": now,
                                    "visibility": "unknown", "light_estimate": "unknown"]
        guard now - sample < 2 else { return value }
        if let faces {
            value["faces_in_view"] = faces
            value["visibility"] = faces == 0 ? "none_in_view" : faces == 1 ? "one_in_view" : "multiple_in_view"
        }
        if let light { value["light_estimate"] = light }
        return value
    }
}

/// Independent of DockKit and network state. Never replay suppressed edges.
struct PalPowerReactions {
    private var connected: Bool?
    private var low = false
    private var lastPlay = -Double.infinity

    mutating func update(plugged: Bool?, level: Float, uptime: Double,
                         allowed: Bool, clips: Set<String>) -> String? {
        guard let plugged else { return nil }
        let previous = connected
        connected = plugged
        let wasLow = low
        if level >= 0 && level <= 1 {
            if level <= 0.2 { low = true }
            if level >= 0.25 { low = false }
        }
        guard allowed, let previous, uptime - lastPlay >= 30 else { return nil }
        let name: String
        if plugged && !previous { name = "charging" }
        else if !plugged && !wasLow && low { name = "low_battery" }
        else { return nil }
        guard clips.contains(name) else { return nil }
        lastPlay = uptime
        return name
    }
}

enum PalPhoneSensors {
    static func trackingCamera(age: Double) -> [String: Any] {
        let fresh = age.isFinite && age >= 0 && age < 2
        var report: [String: Any] = ["search_lens": "front", "follow_lens": "front",
                                    "capture_default": MuseCameraLens.front.rawValue,
                                    "observed_lens": fresh ? "front" : "unknown",
                                    "frames_fresh": fresh]
        if age.isFinite && age >= 0 { report["frame_age_s"] = age }
        return report
    }

    static func describe() -> [String: Any] {
        let m = CMMotionManager()
        let audio = AVAudioSession.sharedInstance()
        let device = UIDevice.current
        let screen = UIScreen.main
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInTelephotoCamera,
            .builtInUltraWideCamera, .builtInTrueDepthCamera, .builtInTripleCamera,
            .builtInDualCamera, .builtInDualWideCamera]
        if #available(iOS 15.4, *) { types.append(.builtInLiDARDepthCamera) }
        let cameras = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        let optics: [[String: Any]] = cameras.map { camera in
            ["type": camera.deviceType.rawValue, "front": camera.position == .front,
             "position": camera.position == .front ? "front" : camera.position == .back ? "back" : "unspecified",
             "virtual": camera.isVirtualDevice,
             "constituents": camera.constituentDevices.map { $0.deviceType.rawValue },
             "hdr_format": camera.activeFormat.isVideoHDRSupported,
             "focus_point": camera.isFocusPointOfInterestSupported,
             "exposure_point": camera.isExposurePointOfInterestSupported,
             "depth_formats": camera.formats.contains { !$0.supportedDepthDataFormats.isEmpty },
             "torch": camera.hasTorch, "flash": camera.hasFlash,
             "fov_degrees": camera.activeFormat.videoFieldOfView]
        }
        var value: [String: Any] = [
            "accelerometer": m.isAccelerometerAvailable, "gyro": m.isGyroAvailable,
            "magnetometer": m.isMagnetometerAvailable, "device_motion": m.isDeviceMotionAvailable,
            "activity": CMMotionActivityManager.isActivityAvailable(), "steps": CMPedometer.isStepCountingAvailable(),
            "floors": CMPedometer.isFloorCountingAvailable(), "distance": CMPedometer.isDistanceAvailable(),
            "pace": CMPedometer.isPaceAvailable(), "cadence": CMPedometer.isCadenceAvailable(),
            "barometer": CMAltimeter.isRelativeAltitudeAvailable(), "absolute_altitude": CMAltimeter.isAbsoluteAltitudeAvailable(),
            "heading": CLLocationManager.headingAvailable(), "significant_location_changes_supported": CLLocationManager.significantLocationChangeMonitoringAvailable(),
            "cameras": optics, "proximity_enabled": device.isProximityMonitoringEnabled,
            "orientation": device.orientation.rawValue, "screen_hz_max": screen.maximumFramesPerSecond,
            "audio_input_available": audio.isInputAvailable, "audio_rate_hz": audio.sampleRate,
            "audio_inputs": audio.currentRoute.inputs.map { $0.portType.rawValue },
            "audio_outputs": audio.currentRoute.outputs.map { $0.portType.rawValue },
            "output_volume": audio.outputVolume, "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled,
            "thermal_state": ProcessInfo.processInfo.thermalState.rawValue,
            "reduce_motion": UIAccessibility.isReduceMotionEnabled, "ios": device.systemVersion,
            "live_readings": ["device.health","motion.environment","motion.snapshot","motion.sample","motion.steps","motion.barometer","location.current","dock.status"]
        ]
        value["camera_access"] = AVCaptureDevice.authorizationStatus(for: .video).rawValue
        value["multi_camera_supported"] = AVCaptureMultiCamSession.isMultiCamSupported
        // Research-only capability inventory; no ARKit session is shipped.
        #if DEBUG
        value["ar_supported"] = [
            "face_tracking": ARFaceTrackingConfiguration.isSupported,
            "body_tracking": ARBodyTrackingConfiguration.isSupported,
            "world_tracking": ARWorldTrackingConfiguration.isSupported,
            "scene_depth": ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth),
            "smoothed_depth": ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth),
            "people_depth": ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth),
            "mesh": ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        ]
        #endif
        value["motion_access"] = CMMotionActivityManager.authorizationStatus().rawValue
        value["pedometer_access"] = CMPedometer.authorizationStatus().rawValue
        value["altimeter_access"] = CMAltimeter.authorizationStatus().rawValue
        value["attitude_reference_frames"] = CMMotionManager.availableAttitudeReferenceFrames().rawValue
        if device.isProximityMonitoringEnabled { value["near"] = device.proximityState }
        return value
    }
}

extension MuseDockPose {
    var bounded: Self {
        let pitchStep = 8 * Double.pi / 180
        let yawStep = 18 * Double.pi / 180
        return Self(pitch: min(pitchStep, max(-pitchStep, pitch)), yaw: min(yawStep, max(-yawStep, yaw)))
    }
}

enum PalSearch {
    static func sector(origin: MuseDockPose, hint: MuseDockPose?) -> [MuseDockPose] {
        let center = hint ?? origin
        let reach = 36 * Double.pi / 180
        return [center, MuseDockPose(pitch: center.pitch, yaw: center.yaw + reach),
                MuseDockPose(pitch: center.pitch, yaw: center.yaw - reach), center]
    }
}

// One depth sample. Never create a photo or return a depth map. Work is serial on the capture queue.
final class PalDepthReader: NSObject, AVCaptureDepthDataOutputDelegate {
    private let queue = DispatchQueue(label: "PalAgain.depth")
    private let session = AVCaptureSession()
    private let output = AVCaptureDepthDataOutput()
    private var reply: ((CommandResult) -> Void)?
    private var frames = 0
    private var cancelled = false

    func cancel() {
        queue.async {
            self.cancelled = true
            self.finish(CommandResult(success: false, value: ["error":"interrupted"]))
        }
    }

    func sample(front: Bool, completion: @escaping (CommandResult) -> Void) {
        queue.async {
            self.reply = completion
            guard !self.cancelled, #available(iOS 15.4, *),
                  let camera = AVCaptureDevice.default(front ? .builtInTrueDepthCamera : .builtInLiDARDepthCamera,
                                                       for: .video, position: front ? .front : .back),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(input) else { self.fail(); return }
            self.session.addInput(input)
            guard self.session.canAddOutput(self.output) else { self.fail(); return }
            self.session.addOutput(self.output)
            let pairs: [(AVCaptureDevice.Format, AVCaptureDevice.Format)] = camera.formats.flatMap { video in
                video.supportedDepthDataFormats.filter { depth in
                    let type = CMFormatDescriptionGetMediaSubType(depth.formatDescription)
                    return type == kCVPixelFormatType_DepthFloat16 || type == kCVPixelFormatType_DepthFloat32
                }.map { (video, $0) }
            }
            guard let (video, depth) = pairs.first(where: {
                CMVideoFormatDescriptionGetDimensions($0.1.formatDescription).width >= 160
            }) ?? pairs.first else { self.fail(); return }
            do {
                try camera.lockForConfiguration()
                defer { camera.unlockForConfiguration() }
                camera.activeFormat = video
                camera.activeDepthDataFormat = depth
            } catch { self.fail(); return }
            self.output.setDelegate(self, callbackQueue: self.queue)
            self.session.startRunning()
            self.queue.asyncAfter(deadline: .now() + 4) { self.fail() }
        }
    }

    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData,
                         timestamp: CMTime, connection: AVCaptureConnection) {
        guard reply != nil else { return }
        frames += 1
        guard frames > 3, depthData.depthDataAccuracy == .absolute else { return }
        let depth = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = depth.depthDataMap
        guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard let raw = CVPixelBufferGetBaseAddress(map), min(w,h) > 16 else { return }
        var values = [Float]()
        for row in h/2-5...h/2+5 {
            let line = raw.advanced(by: row * CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(to: Float.self)
            for x in w/2-5...w/2+5 where line[x].isFinite && line[x] > 0 { values.append(line[x]) }
        }
        guard values.count >= 60 else { return }
        let distance = values.sorted()[values.count/2]
        queue.async { self.finish(CommandResult(success: true, value: ["center_m":distance,"samples":values.count])) }
    }

    private func fail() { finish(CommandResult(success: false, value: ["error":"depth_unavailable"])) }
    private func finish(_ result: CommandResult) {
        guard let done = reply else { return }
        reply = nil
        output.setDelegate(nil, callbackQueue: nil)
        if session.isRunning { session.stopRunning() }
        DispatchQueue.main.async { done(result) }
    }
}

// Single, short sample with no recording or historical activity query.
final class PalMotionEnvironment {
    private let motion = CMMotionManager()
    private let activity = CMMotionActivityManager()
    private let altitude = CMAltimeter()
    private var active = false
    func read(_ done: @escaping (CommandResult) -> Void) {
        guard !active else { done(CommandResult(success: false, value: ["error":"busy"])); return }
        active = true
        var values: [String:Any] = [:]
        if motion.isAccelerometerAvailable { motion.startAccelerometerUpdates() }
        if motion.isGyroAvailable { motion.startGyroUpdates() }
        if motion.isMagnetometerAvailable { motion.startMagnetometerUpdates() }
        if CMMotionActivityManager.isActivityAvailable() {
            activity.startActivityUpdates(to: .main) { sample in
                guard let sample else { return }
                values["activity"] = ["stationary": sample.stationary, "walking": sample.walking,
                    "running": sample.running, "cycling": sample.cycling, "vehicle": sample.automotive, "unknown":sample.unknown]
                values["confidence"] = sample.confidence.rawValue
            }
        }
        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altitude.startAbsoluteAltitudeUpdates(to: .main) { sample, _ in
                guard let sample, sample.accuracy >= 0, sample.altitude.isFinite else { return }
                values["altitude_m"] = sample.altitude
                values["accuracy_m"] = sample.accuracy
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            if let a = motion.accelerometerData?.acceleration { values["accel_g"] = [a.x,a.y,a.z] }
            if let g = motion.gyroData?.rotationRate { values["gyro_rad_s"] = [g.x,g.y,g.z] }
            if let m = motion.magnetometerData?.magneticField { values["magnetic_uT"] = [m.x,m.y,m.z] }
            motion.stopAccelerometerUpdates()
            motion.stopGyroUpdates()
            motion.stopMagnetometerUpdates()
            activity.stopActivityUpdates()
            altitude.stopAbsoluteAltitudeUpdates()
            active = false
            guard UIApplication.shared.applicationState == .active, !values.isEmpty,
                  JSONSerialization.isValidJSONObject(values) else {
                done(CommandResult(success:false, value:["error":"unavailable"])); return
            }
            done(CommandResult(success:true, value:values))
        }
    }
}

// Versioned, data-only repertoire. No default behaviors are compiled into the
// application. Scope is the existing paired-VM cache key, not an account name.
struct PalBehaviorEntry: Codable, Identifiable {
    var id: String
    var title: String
    var description: String
    var revision: String
    var modifiedMS: Int64
    var deleted: Bool
    var script: Data?
    /// Optional for backward-compatible decoding of existing catalogs.
    /// Metadata only: target behavior is never executed just because it is saved.
    var perceptionTriggers:[PalPerceptionEvent.Kind]? = nil
    var voiceAliases: [String]? = nil

    var program: [String: Any]? {
        guard let script else { return nil }
        return (try? JSONSerialization.jsonObject(with: script)) as? [String: Any]
    }

    func payload(includeScript: Bool = false) -> [String: Any] {
        var row: [String: Any] = [
            "id": id, "title": title, "description": description, "revision": revision,
            "modified_ms": modifiedMS, "deleted": deleted,
            "perception_triggers": (perceptionTriggers ?? []).map(\.rawValue),
            "voice_aliases": voiceAliases ?? []
        ]
        if let program {
            row["command"] = program["command"]
            if let args = program["arguments"] as? [String: Any] {
                if let count = (args["steps"] as? [[String: Any]])?.count { row["step_count"] = count }
                if let clip = args["animation"] ?? (program["command"] as? String == "display.play_avatar" ? args["name"] : nil) {
                    row["animation"] = clip
                }
            }
            if includeScript { row["script"] = program }
        }
        return row
    }
}

final class PalBehaviorCatalog {
    enum Failure: String, Error {
        case invalid_scope, invalid_id, invalid_metadata, invalid_script, unknown_behavior,
             revision_conflict, catalog_full, storage_failed
    }
    private let root: URL
    init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Pal Again Repertoire", isDirectory: true)) { self.root = root }

    static func validID(_ id: String) -> Bool {
        id.range(of: "^[a-z0-9_-]{1,64}$", options: .regularExpression) == id.startIndex..<id.endIndex
    }
    private func url(_ scope: String) throws -> URL {
        guard scope.count == 64, scope.allSatisfy(\.isHexDigit) else { throw Failure.invalid_scope }
        return root.appendingPathComponent(scope).appendingPathExtension("json")
    }
    func entries(scope: String) throws -> [PalBehaviorEntry] {
        let file = try url(scope)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        do {
            let data = try Data(contentsOf: file)
            guard data.count <= 16 * 1024 * 1024 else { throw Failure.storage_failed }
            return try JSONDecoder().decode([PalBehaviorEntry].self, from: data).sorted { $0.id < $1.id }
        } catch { throw Failure.storage_failed }
    }
    func entry(scope: String, id: String) throws -> PalBehaviorEntry {
        guard Self.validID(id) else { throw Failure.invalid_id }
        guard let value = try entries(scope: scope).first(where: { $0.id == id }), !value.deleted else {
            throw Failure.unknown_behavior
        }
        return value
    }
    private func publish(_ rows: [PalBehaviorEntry], scope: String) throws {
        let file = try url(scope)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(rows)
            guard data.count <= 16 * 1024 * 1024 else { throw Failure.catalog_full }
            try data.write(to: file, options: .atomic)
            NotificationCenter.default.post(name: .palRepertoireChanged, object: nil)
        } catch let error as Failure { throw error }
        catch { throw Failure.storage_failed }
    }
    // Main-thread caller serializes changes from settings and gadget commands.
    @discardableResult
    func save(scope: String, id: String, title: String, description: String,
              script: [String: Any], expectedRevision: String?, perceptionTriggers:[PalPerceptionEvent.Kind]?=nil, voiceAliases: [String]? = nil) throws -> PalBehaviorEntry {
        guard Self.validID(id) else { throw Failure.invalid_id }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, trimmedTitle.utf8.count <= 160,
              !trimmedDescription.isEmpty, trimmedDescription.utf8.count <= 2000 else { throw Failure.invalid_metadata }
        guard JSONSerialization.isValidJSONObject(script),
              let data = try? JSONSerialization.data(withJSONObject: script, options: [.sortedKeys]),
              data.count <= 65_536 else { throw Failure.invalid_script }
        var rows = try entries(scope: scope)
        let index = rows.firstIndex { $0.id == id }
        if let index {
            guard expectedRevision == rows[index].revision else { throw Failure.revision_conflict }
        } else {
            guard expectedRevision == nil else { throw Failure.revision_conflict }
            guard rows.count < 256 else { throw Failure.catalog_full }
        }
        let triggers = perceptionTriggers ?? index.flatMap { rows[$0].perceptionTriggers } ?? []
        guard Set(triggers.map(\.rawValue)).count == triggers.count else { throw Failure.invalid_metadata }
        let aliases = try PalLocalVoicePreview.validatedAliases(voiceAliases ?? index.flatMap { rows[$0].voiceAliases } ?? [])
        let value = PalBehaviorEntry(id: id, title: trimmedTitle, description: trimmedDescription,
                    revision: UUID().uuidString, modifiedMS: Int64(Date().timeIntervalSince1970 * 1000),
                    deleted: false, script: data, perceptionTriggers:triggers, voiceAliases: aliases)
        if let index { rows[index] = value } else { rows.append(value) }
        try publish(rows, scope: scope)
        return value
    }
    @discardableResult
    func delete(scope: String, id: String, expectedRevision: String) throws -> PalBehaviorEntry {
        var rows = try entries(scope: scope)
        guard let i = rows.firstIndex(where: { $0.id == id }), !rows[i].deleted else { throw Failure.unknown_behavior }
        guard rows[i].revision == expectedRevision else { throw Failure.revision_conflict }
        rows[i].revision = UUID().uuidString
        rows[i].modifiedMS = Int64(Date().timeIntervalSince1970 * 1000)
        rows[i].deleted = true
        rows[i].script = nil
        rows[i].perceptionTriggers = []
        rows[i].voiceAliases = []
        try publish(rows, scope: scope)
        return rows[i]
    }
}

extension Notification.Name {
    static let palRepertoireChanged = Notification.Name("PalAgain.repertoireChanged")
}

// MARK: - Standalone robot: local perception, no network or model dependency

/// This describes the state of the drive, not a claim about who touched the phone.
/// Tracking can move without a command, so it must remain ambiguous.
enum PalLocalDriveState: String, Codable, Equatable {
    case commanded, tracking, holdNoCommand, noObservedDock, unknown
}

struct PalLocalBodySample: Equatable {
    let uptime: TimeInterval
    let accelerationG: Double
    let rotationRadiansPerSecond: Double
    let drive: PalLocalDriveState
}

struct PalLocalBodyEvent: Equatable, Codable {
    enum Kind: String, Codable, CaseIterable { case motionStarted, motionStopped, impact }
    let kind: Kind
    let uptime: TimeInterval
    let drive: PalLocalDriveState
}

/// A deterministic, orientation-independent first-stage proprioception detector.
/// Thresholds are hypotheses to calibrate on hardware, not servo constraints.
/// Never commands a motor or uploads sensor data. A hold with no commanded movement allows us to
/// consider unexpected movement; tracking/unknown do not prove an external touch.
struct PalLocalBodyPolicy {
    enum State: String, Equatable { case unknown, stationary, moving }
    private(set) var state: State = .unknown
    private var previousTime: TimeInterval?
    private var movingSince: TimeInterval?
    private var quietSince: TimeInterval?
    private var lastImpact = -Double.infinity

    mutating func reset() { self = Self() }

    mutating func observe(_ sample: PalLocalBodySample) -> [PalLocalBodyEvent] {
        let t = sample.uptime
        guard t.isFinite, t >= 0, sample.accelerationG.isFinite,
              sample.accelerationG >= 0, sample.rotationRadiansPerSecond.isFinite,
              sample.rotationRadiansPerSecond >= 0 else { reset(); return [] }
        if let previousTime {
            guard t > previousTime else { return [] }
            if t - previousTime > 0.35 { reset() }
        }
        let hasPrevious = previousTime != nil
        previousTime = t
        var events: [PalLocalBodyEvent] = []
        func event(_ kind: PalLocalBodyEvent.Kind) -> PalLocalBodyEvent {
            .init(kind: kind, uptime: t, drive: sample.drive)
        }
        if hasPrevious, sample.accelerationG >= 0.8, t - lastImpact >= 0.8 {
            events.append(event(.impact)); lastImpact = t
        }
        let moving = sample.accelerationG >= 0.16 || sample.rotationRadiansPerSecond >= 0.35
        let quiet = sample.accelerationG <= 0.06 && sample.rotationRadiansPerSecond <= 0.12
        if moving {
            quietSince = nil
            if movingSince == nil { movingSince = t }
            if state != .moving, t - (movingSince ?? t) >= 0.15 {
                state = .moving
                events.append(event(.motionStarted))
            }
        } else if quiet {
            movingSince = nil
            if quietSince == nil { quietSince = t }
            if t - (quietSince ?? t) >= 0.65, state != .stationary {
                let wasMoving = state == .moving
                state = .stationary
                if wasMoving { events.append(event(.motionStopped)) }
            }
        } else {
            // Hysteresis band: preserve the state; require continuous evidence for a transition.
            movingSince = nil; quietSince = nil
        }
        return events
    }
}

// BEGIN PURE PAL PERCEPTION POLICY
/// Sensor events are observations, not automatic movement or claims about a person's identity.
struct PalPerceptionEvent: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case personVisible = "person.visible"
        case personOutOfView = "person.out_of_view"
        case personApproaching = "person.approaching"
        case personReceding = "person.receding"
        case handVisible = "hand.visible"
        case handOutOfView = "hand.out_of_view"
    }
    let kind:Kind
    let uptime:Double
    let distanceMeters:Double?
}

struct PalPerceptionObservation {
    let uptime:Double
    /// nil is unobserved (not a negative detection).
    let faces:Int?
    let bodies:Int?
    let hands:Int?
    /// Only a valid absolute, aligned, fresh depth for a single detected face.
    let faceDistanceMeters:Double?
}

struct PalPerceptionPolicy {
    struct Config: Codable, Equatable {
        var acquireSeconds=0.4
        var loseSeconds=0.8
        var maxSampleGapSeconds=1.8
        var trendDeltaMeters=0.12
        var stableDeltaMeters=0.035
        var stableSeconds=1.5
        var trendConfirmationSamples=2
    }
    enum Visibility:String,Codable { case unknown, visible, outOfView }
    private struct VisibilityState {
        var state:Visibility = .unknown
        var candidate:Bool?
        var since:Double?
        var count=0
        var lastEvidence:Double?
        mutating func observe(_ value:Bool?,_ now:Double,config:Config)->Visibility?{
            if let lastEvidence,now-lastEvidence>config.maxSampleGapSeconds {self=Self()}
            guard let value else{return nil}
            lastEvidence=now
            let desired:Visibility=value ? .visible:.outOfView
            if state == desired {candidate=nil;since=nil;count=0;return nil}
            if candidate != value {candidate=value;since=now;count=1;return nil}
            count+=1
            let required=value ? config.acquireSeconds:config.loseSeconds
            guard count>=2,now-(since ?? now)>=required else{return nil}
            let before=state;state=desired;candidate=nil;since=nil;count=0
            // Baseline absence is not a departure event.
            return before == .unknown && desired == .outOfView ? nil:desired
        }
    }
    private enum Trend {case approaching,receding}
    let config:Config
    private var person=VisibilityState(),hand=VisibilityState()
    private var lastTime:Double?
    private var lastRangeTime:Double?
    private var distances=[Double]()
    private var anchor:Double?
    private var latest:Double?
    private var stableAnchor:Double?
    private var stableSince:Double?
    private var trend:Trend?
    private var candidateTrend:Trend?
    private var candidateCount=0
    var personVisibility:Visibility {person.state}
    var handVisibility:Visibility {hand.state}
    var rangeMeters:Double? {latest}
    init(config:Config=Config()){self.config=config}
    mutating func reset(){self=Self(config:config)}
    private mutating func resetRange(){
        lastRangeTime=nil;distances=[];anchor=nil;latest=nil;stableAnchor=nil;stableSince=nil;trend=nil;candidateTrend=nil;candidateCount=0
    }
    mutating func observe(_ o:PalPerceptionObservation)->[PalPerceptionEvent]{
        let t=o.uptime
        guard t.isFinite,t>=0 else{return []}
        if let lastTime{
            guard t>lastTime else{return []}
            if t-lastTime>config.maxSampleGapSeconds {reset()}
        }
        lastTime=t
        var events=[PalPerceptionEvent]()
        func event(_ k:PalPerceptionEvent.Kind,_ distance:Double?=nil)->PalPerceptionEvent{.init(kind:k,uptime:t,distanceMeters:distance)}
        let personEvidence:Bool?
        if (o.faces ?? 0)>0 || (o.bodies ?? 0)>0 {personEvidence=true}
        else if o.faces==0 && o.bodies==0 {personEvidence=false}
        else{personEvidence=nil}
        if let transition=person.observe(personEvidence,t,config:config){
            events.append(event(transition == .visible ? .personVisible:.personOutOfView))
        }
        if let transition=hand.observe(o.hands.map{$0>0},t,config:config){
            events.append(event(transition == .visible ? .handVisible:.handOutOfView))
        }
        guard o.faces==1,let distance=o.faceDistanceMeters,distance.isFinite,distance>0 else{
            // Lost/multiple faces invalidate continuity. Never infer departure from a missing range.
            resetRange();return events
        }
        if let previous=lastRangeTime,t-previous>config.maxSampleGapSeconds{resetRange()}
        lastRangeTime=t
        distances.append(distance);if distances.count>3{distances.removeFirst()}
        let sorted=distances.sorted()
        let filtered=sorted.count==2 ? (sorted[0]+sorted[1])/2:sorted[sorted.count/2]
        latest=filtered
        if anchor==nil{anchor=filtered;stableAnchor=filtered;stableSince=t;return events}
        guard let a=anchor else{return events}
        if let stableAnchor,abs(filtered-stableAnchor)<=config.stableDeltaMeters{
            if trend != nil,let stableSince,t-stableSince>=config.stableSeconds{
                // Do not erase the baseline before a first trend: slow cumulative approach is real.
                trend=nil;anchor=filtered;candidateTrend=nil;candidateCount=0;self.stableSince=t
            }
        }else{stableAnchor=filtered;stableSince=t}
        guard let ref=anchor else{return events}
        let delta=filtered-ref
        let proposed:Trend?=delta <= -config.trendDeltaMeters ? .approaching:delta >= config.trendDeltaMeters ? .receding:nil
        if let proposed,proposed != trend{
            if candidateTrend==proposed{candidateCount+=1}else{candidateTrend=proposed;candidateCount=1}
            if candidateCount>=max(2,config.trendConfirmationSamples),person.state == .visible{
                trend=proposed;anchor=filtered;candidateTrend=nil;candidateCount=0
                events.append(event(proposed == .approaching ? .personApproaching:.personReceding,filtered))
            }
        }else{
            candidateTrend=nil;candidateCount=0
            if trend == .approaching && filtered<a{anchor=filtered}
            else if trend == .receding && filtered>a{anchor=filtered}
        }
        return events
    }
}
// END PURE PAL PERCEPTION POLICY

/// All future autonomous and spoken triggers reference the same Muse-authored
/// repertoire. A trigger is data, not an implementation of a named gesture.
struct PalLocalBehaviorReference: Codable, Equatable, Hashable {
    let id: String
    let revision: String
    init(id: String, revision: String) { self.id = id; self.revision = revision }
    init(_ entry: PalBehaviorEntry) { self.init(id: entry.id, revision: entry.revision) }
}

struct PalLocalTriggerBinding: Codable, Equatable {
    enum Trigger: Codable, Equatable {
        case spokenPhrase(String)
        case bodyEvent(PalLocalBodyEvent.Kind)
        case perceptionEvent(PalPerceptionEvent.Kind)
    }
    let trigger: Trigger
    let behavior: PalLocalBehaviorReference
}

enum PalLocalTriggerResolution: Equatable {
    case matched(PalLocalBehaviorReference)
    case noMatch, ambiguous, staleRevision
}

/// No AI, no substring matching ("don't spin" must never match "spin").
/// Accept the exact entry title/ID or a user-selected phrase, never an invented action.
enum PalLocalTriggerRouter {
    static func phrase(_ text: String, entries: [PalBehaviorEntry], bindings: [PalLocalTriggerBinding] = []) -> PalLocalTriggerResolution {
        let key = normalized(text)
        guard !key.isEmpty, text.utf8.count <= 512 else { return .noMatch }
        let direct = entries.filter { !$0.deleted && $0.program != nil &&
            (normalized($0.title) == key || normalized($0.id) == key) }.map(PalLocalBehaviorReference.init)
        let bound = bindings.compactMap { binding -> PalLocalBehaviorReference? in
            guard case let .spokenPhrase(value) = binding.trigger, normalized(value) == key else { return nil }
            return binding.behavior
        }
        return resolve(direct + bound, entries: entries)
    }

    static func bodyEvent(_ event: PalLocalBodyEvent.Kind, entries: [PalBehaviorEntry], bindings: [PalLocalTriggerBinding]) -> PalLocalTriggerResolution {
        resolve(bindings.filter { $0.trigger == .bodyEvent(event) }.map(\.behavior), entries: entries)
    }

    static func perceptionEvent(_ event:PalPerceptionEvent.Kind,entries:[PalBehaviorEntry],bindings:[PalLocalTriggerBinding])->PalLocalTriggerResolution {
        let catalog=entries.filter{!$0.deleted && $0.program != nil && ($0.perceptionTriggers ?? []).contains(event)}.map(PalLocalBehaviorReference.init)
        return resolve(catalog+bindings.filter{$0.trigger == .perceptionEvent(event)}.map(\.behavior),entries:entries)
    }

    private static func resolve(_ references: [PalLocalBehaviorReference], entries: [PalBehaviorEntry]) -> PalLocalTriggerResolution {
        let unique = Set(references)
        guard !unique.isEmpty else { return .noMatch }
        guard unique.count == 1, let reference = unique.first else { return .ambiguous }
        guard let entry = entries.first(where: { $0.id == reference.id && !$0.deleted && $0.program != nil }),
              entry.revision == reference.revision else { return .staleRevision }
        return .matched(reference)
    }

    static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?…"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Shared precondition for local standalone interactions. It deliberately does
/// not consult Hey Muse, network reachability or the telemetry-sharing toggle.
enum PalStandaloneGate {
    static func permits(foreground: Bool, callActive: Bool, callUIOpen: Bool, recording: Bool) -> Bool {
        foreground && !callActive && !callUIOpen && !recording
    }
}

#if DEBUG
/// Opt-in local diagnostic owned by the app model rather than its changing UI.
/// A separate CoreMotion consumer is bounded to 20 Hz / 300 seconds, stops on
/// lifecycle/permission changes, and emits only bounded local numeric events.
@MainActor
final class PalLocalBodyMonitor: ObservableObject {
    @Published private(set) var state: PalLocalBodyPolicy.State = .unknown
    @Published private(set) var sample: PalLocalBodySample?
    @Published private(set) var events: [PalLocalBodyEvent] = []
    @Published private(set) var active = false
    @Published private(set) var error: String?
    private let motion = CMMotionManager()
    private var detector = PalLocalBodyPolicy()
    private var generation = UUID()
    private var lastPublish = -Double.infinity
    private var startedAt = 0.0
    static let maximumWindow: TimeInterval = 300
    @Published private(set) var lastStopReason: StopReason?
    var elapsedSeconds: Int {
        guard startedAt > 0 else { return 0 }
        let last = active ? ProcessInfo.processInfo.systemUptime : (stoppedAt ?? startedAt)
        return max(0, Int(min(Self.maximumWindow, last - startedAt)))
    }
    private var stoppedAt: Double?

    enum StopReason: String { case stopButton = "stop_button", behaviorRun = "behavior_run", gateClosed = "gate_closed", motionUnavailable = "motion_unavailable", deadline, background, call }

    func start(allowed: @escaping @MainActor () -> Bool, drive: @escaping @MainActor () -> PalLocalDriveState) {
        // The Start button is idempotent, including repeated activations during re-render.
        guard !active else { return }
        error = nil; sample = nil; events = []; state = .unknown
        lastStopReason = nil; stoppedAt = nil; startedAt = 0
        guard allowed(), CMMotionActivityManager.authorizationStatus() == .authorized else {
            error = "Motion permission or standalone mode unavailable"; return
        }
        guard motion.isDeviceMotionAvailable else { error = "Device motion unavailable"; return }
        let run = UUID(); generation = run
        active = true; lastPublish = -.infinity; startedAt = ProcessInfo.processInfo.systemUptime
        PalDockUSBTrace.record("body_lab_start", ["window_s":Self.maximumWindow,"drive":drive().rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.maximumWindow) { [weak self] in
            guard let self, self.active, self.generation == run else { return }
            self.stop(reason: .deadline)
        }
        motion.deviceMotionUpdateInterval = 0.05
        // An inertial reference fixed to gravity, independent of the dock radio.
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, error in
            // OperationQueue.main makes ordering and detector state deterministic.
            MainActor.assumeIsolated {
                guard let self, self.active, self.generation == run else { return }
                guard allowed(), CMMotionActivityManager.authorizationStatus() == .authorized else { self.stop(reason: .gateClosed); return }
                guard error == nil, let motion else { self.stop(reason: .motionUnavailable); self.error = "Device motion unavailable"; return }
                let now = ProcessInfo.processInfo.systemUptime
                guard (0...0.3).contains(now - motion.timestamp) else { self.detector.reset(); self.state = .unknown; self.sample = nil; return }
                let a = motion.userAcceleration, r = motion.rotationRate
                let fresh = PalLocalBodySample(uptime: motion.timestamp,
                    accelerationG: hypot(hypot(a.x,a.y),a.z),
                    rotationRadiansPerSecond: hypot(hypot(r.x,r.y),r.z), drive: drive())
                let incoming = self.detector.observe(fresh)
                if !incoming.isEmpty {
                    self.events = Array((self.events + incoming).suffix(20))
                    for event in incoming {
                        PalDockUSBTrace.record("body_lab_event", [
                            "event":event.kind.rawValue,"drive":event.drive.rawValue,"state":self.detector.state.rawValue,
                            "sample_uptime_s":event.uptime,"acceleration_g":fresh.accelerationG,
                            "rotation_rad_s":fresh.rotationRadiansPerSecond])
                    }
                }
                if !incoming.isEmpty || now - self.lastPublish >= 0.2 {
                    self.sample = fresh; self.state = self.detector.state; self.lastPublish = now
                    let q = motion.attitude.quaternion, g = motion.gravity
                    PalDockUSBTrace.record("body_lab_sample", [
                        "drive":fresh.drive.rawValue,"state":self.state.rawValue,"sample_uptime_s":fresh.uptime,
                        "acceleration_g":fresh.accelerationG,"rotation_rad_s":fresh.rotationRadiansPerSecond,
                        "attitude_q":["x":q.x,"y":q.y,"z":q.z,"w":q.w],
                        "gravity_g":["x":g.x,"y":g.y,"z":g.z],
                        "rotation_xyz_rad_s":["x":r.x,"y":r.y,"z":r.z]])
                }
            }
        }
    }

    func stop(reason: StopReason) {
        guard active else { return }
        let now = ProcessInfo.processInfo.systemUptime
        stoppedAt = now
        lastStopReason = reason
        PalDockUSBTrace.record("body_lab_stop", ["state": state.rawValue,
            "reason":reason.rawValue,"duration_s":max(0,now-startedAt)])
        generation = UUID(); motion.stopDeviceMotionUpdates(); detector.reset()
        // Preserve the last measured state and sample for reviewing the completed test.
        active = false
    }

    deinit { motion.stopDeviceMotionUpdates() }
}
#endif


/// Preview-only policy. A complete, explicitly addressed utterance may resolve a
/// catalog revision, never invoke it. Titles/IDs are NOT implicit spoken aliases.
enum PalLocalVoicePreview {
    static let prefixes = ["pal locally ", "pal локально ", "пал локально "]

    static func validatedAliases(_ aliases: [String]) throws -> [String] {
        guard aliases.count <= 16 else { throw PalBehaviorCatalog.Failure.invalid_metadata }
        let clean = aliases.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let keys = clean.map(PalLocalTriggerRouter.normalized)
        guard clean.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 160 && !$0.contains(where: { $0.isNewline }) }),
              keys.allSatisfy({ key in !key.isEmpty && !key.contains(where: { $0.isNewline }) &&
                  !key.contains("hey muse") && !prefixes.contains(where: key.hasPrefix) }),
              Set(keys).count == keys.count else { throw PalBehaviorCatalog.Failure.invalid_metadata }
        return clean
    }

    /// Caller must supply a complete utterance, not a partial TinyASR commit.
    static func resolve(_ text: String, entries: [PalBehaviorEntry], enabled: Bool,
                        explicitlyArmed: Bool, finalUtterance: Bool, callActive: Bool) -> PalLocalTriggerResolution {
        guard enabled, explicitlyArmed, finalUtterance, !callActive, text.utf8.count <= 512 else { return .noMatch }
        let normalized = PalLocalTriggerRouter.normalized(text)
        guard let prefix = prefixes.first(where: normalized.hasPrefix) else { return .noMatch }
        let alias = String(normalized.dropFirst(prefix.count))
        guard !alias.isEmpty else { return .noMatch }
        let matches = entries.filter { !$0.deleted && $0.program != nil &&
            ($0.voiceAliases ?? []).contains { PalLocalTriggerRouter.normalized($0) == alias }
        }
        guard matches.count == 1 else { return matches.isEmpty ? .noMatch : .ambiguous }
        return .matched(.init(matches[0]))
    }

    /// Adapter for synthetic or explicitly bounded final words from shared TinyASR.
    /// Mixed sessions, invalid timing/order, or partial events fail closed.
    static func resolveFinalWords(_ words: [MusePrecallTextRing.Word], entries: [PalBehaviorEntry],
                                  enabled: Bool, explicitlyArmed: Bool, finalUtterance: Bool,
                                  callActive: Bool) -> PalLocalTriggerResolution {
        guard let first = words.first, words.count <= 40 else { return .noMatch }
        var previousEnd = first.start
        var text = ""
        for word in words {
            guard word.session == first.session, word.start.isFinite, word.end.isFinite,
                  word.start >= previousEnd, word.end >= word.start,
                  word.start - previousEnd <= 2, word.end - first.start <= 12,
                  !word.text.isEmpty, word.text.utf8.count <= 160 else { return .noMatch }
            if !text.isEmpty && !word.join { text += " " }
            text += word.text
            previousEnd = word.end
        }
        return resolve(text, entries: entries, enabled: enabled, explicitlyArmed: explicitlyArmed,
                       finalUtterance: finalUtterance, callActive: callActive)
    }
}
