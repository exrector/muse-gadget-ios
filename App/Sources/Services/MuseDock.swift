import AVFoundation
import Foundation
import CoreFoundation
import CoreMotion
import os
import UIKit
import Vision
import ImageIO
#if DEBUG
import CoreBluetooth
#endif
#if canImport(DockKit)
import DockKit
import Spatial
#endif

/// Waiting mode on a motorized stand: presence transitions become one-shot avatar reactions.
/// Reactions use only clips already available from the Gadget API.
struct MuseDockWaitingPolicy {
    /// A face returning after at least this much absence is greeted once.
    static let waveAfterAbsence: TimeInterval = 10
    /// Continuous absence this long puts the avatar to sleep once per absence.
    static let sleepyAfterAbsence: TimeInterval = 120
    /// Never fire two reactions closer than this.
    static let reactionCooldown: TimeInterval = 30

    private var previousCount: Int?
    private var previousLight: String?
    private var lastFaceSeen: Date?
    private var lastReaction: Date?
    private var sleptThisAbsence = false

    mutating func reset() {
        previousCount = nil
        previousLight = nil
        lastFaceSeen = nil
        lastReaction = nil
        sleptThisAbsence = false
    }

    // Local edges only. Consume changes during calls and cooldowns without replay.
    mutating func observe(count: Int, light: String?, inCall: Bool, now: Date, available: Set<String>) -> String? {
        defer { previousCount = count; previousLight = light }
        if let reaction = update(facePresent: count > 0, inCall: inCall, now: now, available: available) {
            return reaction
        }
        guard !inCall, count > 0, let previousCount, previousCount > 0,
              now.timeIntervalSince(lastReaction ?? .distantPast) >= Self.reactionCooldown else { return nil }
        var options: [String] = []
        if previousCount == 1 && count > 1 { options.append("group_greeting") }
        if let previousLight, let light, previousLight != light {
            if light == "dim" { options.append("lights_dim") }
            if light == "bright" { options.append("lights_bright") }
        }
        guard let name = options.first(where: available.contains) else { return nil }
        lastReaction = now
        return name
    }

    /// Returns a movement to play once, or nil. `available` are animation names stored on device.
    mutating func update(facePresent: Bool, inCall: Bool, now: Date, available: Set<String>) -> String? {
        if facePresent {
            let absence = lastFaceSeen.map { now.timeIntervalSince($0) } ?? .infinity
            lastFaceSeen = now
            sleptThisAbsence = false
            guard !inCall, absence >= Self.waveAfterAbsence,
                  now.timeIntervalSince(lastReaction ?? .distantPast) >= Self.reactionCooldown,
                  available.contains("wave") else { return nil }
            lastReaction = now
            return "wave"
        }
        guard !inCall, let last = lastFaceSeen,
              now.timeIntervalSince(last) >= Self.sleepyAfterAbsence, !sleptThisAbsence,
              now.timeIntervalSince(lastReaction ?? .distantPast) >= Self.reactionCooldown,
              available.contains("sleepy") else { return nil }
        sleptThisAbsence = true
        lastReaction = now
        return "sleepy"
    }
}

// Bounded relative movements only. The reference frame is the person facing the screen.
enum MuseDockDirection: String, CaseIterable {
    case right, left, up, down, follow, hold
    var horizontal: Bool { self == .right || self == .left }
    var degrees: Double {
        switch self {
        case .right: return 15
        case .left: return -15
        case .up: return -8
        case .down: return 8
        case .follow, .hold: return 0
        }
    }

    static func reaction(_ name: String) -> Self? { name == "look_up" ? .up : nil }

    // Ignore wraparound at the yaw seam and never claim an unobserved displacement.
    func measuredDegrees(from start: Double, to end: Double) -> Double? {
        guard start.isFinite, end.isFinite, self != .follow else { return nil }
        let radians = end - start
        let degrees = atan2(sin(radians), cos(radians)) * 180 / Double.pi
        return degrees.isFinite ? degrees : nil
    }

    func displacement(position: Double, range: Range<Double>) -> Double? {
        let margin = Double.pi / 180
        let clearance = horizontal ? margin : min(7 * margin, (range.upperBound - range.lowerBound) / 4)
        let target = min(range.upperBound - clearance, max(range.lowerBound + clearance, position + degrees * margin))
        let step = target - position
        guard position.isFinite, step.isFinite, abs(step) >= margin,
              step * degrees > 0, abs(step) <= abs(degrees) * margin + 1e-8 else { return nil }
        return step
    }
}

/// Per-command, temporary motion choices. Mechanical limits still belong to the local controller.
struct PalMotionRecipe {
    let axis: String
    let degrees: [Double]
    let seconds: Double
    var fields: [String: String] {
        ["axis": axis, "offsets": degrees.map { String($0) }.joined(separator: ","), "seconds": String(seconds)]
    }

    init?(_ fields: [String: String]) {
        guard let axis = fields["axis"], ["yaw", "pitch"].contains(axis),
              let raw = fields["offsets"], raw.utf8.count <= 96,
              let duration = Double(fields["seconds"] ?? "0.95"), (0.3...10.0).contains(duration) else { return nil }
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        let points = parts.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard (2...3).contains(points.count), parts.count == points.count, points.last == 0 else { return nil }
        let limit = axis == "yaw" ? 180.0 : 90.0
        var previous = 0.0
        for point in points {
            guard point.isFinite, abs(point) <= limit, (3...limit).contains(abs(point - previous)) else { return nil }
            previous = point
        }
        self.axis = axis
        degrees = points
        seconds = duration
    }

    func verified(_ result: CommandResult) -> Bool {
        guard result.success, result.value["observed"] as? Bool == true,
              let measured = result.value["measured_offsets_deg"] as? [Double],
              measured.count == degrees.count else { return false }
        return zip(measured, degrees).allSatisfy { abs($0 - $1) <= 2 }
    }
}

struct MuseDockTuning: Equatable {
    let degrees: Double?
    let duration: Double?
    let speed: Double?
    static let optionKeys: Set<String> = ["degrees", "duration_s", "speed_deg_s"]
    static let defaultValues = Self(degrees: nil, duration: nil, speed: nil)
    var isDefault: Bool { self == Self.defaultValues }

    static let commandSpecs: [String: Any] = [
        "degrees": ["type": "number", "description": "Positive turn or gesture amplitude; yaw 1–360°, pitch 1–90°, subject to stand limits."],
        "duration_s": ["type": "number", "description": "Requested seconds for one continuous turn (0.18–15). Omit for maximum stand speed, or use speed_deg_s."],
        "speed_deg_s": ["type": "number", "description": "Target degrees per second (2 or more; automatically clamped to stand max speed). Omit for maximum stand speed."]
    ]

    static func parse(_ arguments: [String: Any], maximumDegrees: Double) -> Self? {
        func number(_ key: String, in range: ClosedRange<Double>) -> (value: Double?, valid: Bool) {
            guard let raw = arguments[key] else { return (nil, true) }
            guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return (nil, false) }
            let v = n.doubleValue
            return v.isFinite && range.contains(v) ? (v, true) : (nil, false)
        }
        let degrees = number("degrees", in: 1...maximumDegrees)
        let duration = number("duration_s", in: 0.18...15)
        let speed = number("speed_deg_s", in: 2...Double.greatestFiniteMagnitude)
        guard degrees.valid, duration.valid, speed.valid, duration.value == nil || speed.value == nil else { return nil }
        return Self(degrees: degrees.value, duration: duration.value, speed: speed.value)
    }

    func durationForLeg(radians: Double, maximumRadiansPerSecond: Double, gesture: Bool = false) -> Double? {
        guard radians.isFinite, maximumRadiansPerSecond.isFinite, maximumRadiansPerSecond > 0 else { return nil }
        let degrees = abs(radians) * 180 / .pi
        if degrees < 0.2 { return 0.18 }
        let fastest = abs(radians) / maximumRadiansPerSecond
        let requested = duration ?? speed.map { degrees / $0 } ?? fastest
        let floor = gesture ? 0.22 : 0.18
        let adjusted = max(floor, requested, fastest)
        return adjusted <= 15 ? adjusted : nil
    }

    /// Absolute relative-to-origin waypoints; no blind accumulation of incremental steps.
    func targets(for direction: MuseDockDirection, gesture: String?) -> [Double] {
        let normal = abs(direction.degrees)
        let magnitude = degrees ?? (gesture == nil ? normal : gesture == "yes" ? 6 : 8)
        let signed = (direction.degrees < 0 ? -magnitude : magnitude) * .pi / 180
        switch gesture {
        case "yes": return [signed, 0]
        case "no": return [signed, 0, -signed, 0]
        default: return [signed]
        }
    }
}

/// Independent of the dock encoder. Project the phone's angular velocity onto
/// gravity so that pitch and display orientation do not change the yaw sign.
struct PalTurnGuard {
    let target: Double
    private(set) var yaw = 0.0
    private var previous: (time: Double, rate: Double)?

    init(target: Double) { self.target = target }

    mutating func accept(time: Double, rate: Double) -> Bool {
        guard rate.isFinite, time.isFinite, target.isFinite else { return false }
        defer { previous = (time, rate) }
        guard let previous else { return true }
        let dt = time - previous.time
        guard (0...0.15).contains(dt) else { return false }
        yaw += dt * (previous.rate + rate) / 2
        let directed = target < 0 ? -yaw : yaw
        return directed >= -6 * .pi / 180 && directed <= abs(target) + 6 * .pi / 180
    }
}

#if DEBUG
/// The pitch axis has physical end stops, unlike continuous yaw. Qualify its
/// direct-speed envelope separately, using the successful 0.8 rad/s trials
/// and the observed overrun at 2 rad/s. Never infer a higher safe pitch rate
/// from its reported maximum or from the yaw experiments.
enum PalYawVelocityTrim {
    static func delta(origin: Double, position: Double, measured: Double, range: Range<Double>) -> Double? {
        let rad = Double.pi / 180
        guard range.contains(origin), range.contains(position), measured.isFinite,
              abs(position - origin - measured) < 3 * rad,
              abs(position - origin) <= 14 * rad else { return nil }
        return origin - position
    }
}

struct PalPitchVelocityEnvelope: Sendable {
    let origin: Double
    let hardware: Range<Double>
    let safe: ClosedRange<Double>
    let degrees: Double
    let rate: Double
    let stopLead: Double

    init?(origin: Double, hardware: Range<Double>, degrees: Double,
          requested: Double, gesture: Bool) {
        let rad = Double.pi / 180
        guard origin.isFinite, hardware.lowerBound.isFinite, hardware.upperBound.isFinite,
              hardware.lowerBound < hardware.upperBound, degrees.isFinite, degrees != 0,
              requested.isFinite, requested > 0 else { return nil }
        // Match the existing 7° safe-pitch margin, then reserve another 2°
        // between the planned extreme and that boundary for sign reversal.
        let reserve = min(7 * rad, (hardware.upperBound - hardware.lowerBound) / 4)
        let lower = hardware.lowerBound + reserve
        let upper = hardware.upperBound - reserve
        guard lower <= origin, origin <= upper else { return nil }
        let planningLower = lower + 2 * rad
        let planningUpper = upper - 2 * rad
        let maxDistance = gesture
            ? min(planningUpper - origin, origin - planningLower)
            : (degrees < 0 ? origin - planningLower : planningUpper - origin)
        let amplitude = min(abs(degrees) * rad, maxDistance)
        guard amplitude >= 5 * rad else { return nil }
        self.origin = origin
        self.hardware = hardware
        self.safe = lower...upper
        self.degrees = (degrees < 0 ? -1 : 1) * amplitude / rad
        // 0.8 rad/s is a physically validated pitch speed, not a yaw or global
        // limit. Raise it only after separate bounded pitch qualification.
        self.rate = min(requested, 0.8)
        self.stopLead = min(amplitude / rad * 0.45, max(4, self.rate / rad * 0.13))
    }

    // A finished sharp gesture may have a small residual. Correct only from
    // agreed, in-range stationary feedback; the target is the starting pitch,
    // not an absolute level that would surprise the caller.
    func returnDelta(position: Double, measured: Double) -> Double? {
        let rad = Double.pi / 180
        guard safe.contains(position), safe.contains(origin),
              measured.isFinite, abs(position - origin - measured) < 3 * rad,
              abs(position - origin) <= 14 * rad else { return nil }
        return origin - position
    }

    func permits(offset: Double, rate: Double) -> Bool {
        guard offset.isFinite, rate.isFinite else { return false }
        let position = origin + offset
        guard safe.contains(position) else { return false }
        // If an outgoing velocity could hit a hard stop before a neutral
        // command takes effect, stop now, even inside the planned envelope.
        let predicted = position + rate * 0.18
        let clearance = 2 * Double.pi / 180
        return predicted >= hardware.lowerBound + clearance &&
               predicted <= hardware.upperBound - clearance
    }
}
#endif

struct MuseDockPose {
    // Allow for dynamic overshoot (4° observed) plus encoder lag.
    func buffered(_ range: Range<Double>?) -> Self {
        guard let range, pitch.isFinite else { return self }
        let reserve = min(7 * Double.pi / 180, (range.upperBound - range.lowerBound) / 4)
        return Self(pitch: min(range.upperBound - reserve, max(range.lowerBound + reserve, pitch)), yaw: yaw)
    }

    let pitch: Double
    let yaw: Double

    func offset(to target: Self) -> Self {
        let angle = target.yaw - yaw
        return Self(pitch: target.pitch - pitch, yaw: atan2(sin(angle), cos(angle)))
    }

    func near(_ target: Self, tolerance: Double = .pi / 90) -> Bool {
        let delta = offset(to: target)
        return abs(delta.pitch) <= tolerance && abs(delta.yaw) <= tolerance
    }

    // Around a half-turn, a small overshoot must not turn a return into another
    // half-turn in the same direction (especially on a corded stand).
    func returning(to target: Self, yawRange: Range<Double>?) -> Self {
        let direct = target.yaw - yaw
        let short = offset(to: target)
        let useDirect = abs(direct) <= .pi + .pi / 12 || yawRange?.contains(yaw + short.yaw) != true
        return Self(pitch: short.pitch, yaw: useDirect ? direct : short.yaw)
    }

    func matches(_ target: Self, horizontal: Bool?, tolerance: Double = .pi / 90) -> Bool {
        let d = offset(to: target)
        return (horizontal == true || abs(d.pitch) <= tolerance)
            && (horizontal == false || abs(d.yaw) <= tolerance)
    }

    var safeReturn: Bool {
        abs(pitch) <= 12 * .pi / 180 && abs(yaw) <= 20 * .pi / 180
    }
}

/// Keep the last two independent, stationary motor reports. These are valid
/// across commands only while both reports are still fresh on the same dock.
struct PalDockRest {
    private var last: (pose: MuseDockPose, time: Double, source: Double)?
    private var stableSince: Double?

    mutating func update(_ pose: MuseDockPose, pitchRate: Double, yawRate: Double, at time: Double, source: Double) {
        stableSince = nil
        guard pose.pitch.isFinite, pose.yaw.isFinite, source.isFinite,
              abs(pitchRate) <= .pi / 45, abs(yawRate) <= .pi / 45 else { last = nil; return }
        if let last, source > last.source, time > last.time, last.pose.near(pose, tolerance: 0.008) {
            stableSince = last.time
        }
        last = (pose, time, source)
    }

    func pose(at now: Double, after start: Double) -> MuseDockPose? {
        guard let stableSince, let last, stableSince > start,
              now - stableSince < 0.75, now - last.time < 0.45 else { return nil }
        return last.pose
    }
}

// The SDK may leave Progress unfinished after overlapping finite turns.
// A stale position or a stationary but missed intermediate target is not arrival.
enum PalStrokeFeedback {
    static func confirmed(_ actual: MuseDockPose?, target: MuseDockPose, pitch: Double,
                          yaw: Double, imuYaw: Double, elapsed: Double, duration: Double) -> Bool {
        guard let actual, elapsed >= max(0.5, duration),
              abs(yaw - imuYaw) < 6 * .pi / 180 else { return false }
        let tolerance = 3 * Double.pi / 180
        return (abs(pitch) < 1e-6 || abs(actual.pitch - target.pitch) <= tolerance)
            && (abs(yaw) < 1e-6 || abs(actual.yaw - target.yaw) <= tolerance)
    }

    /// Independent gravity sample must show the requested endpoint or real
    /// travel before a bounded final correction. A finished SDK Progress alone
    /// cannot turn a skipped stroke into a successful leg.
    static func pitchObserved(start: Double, target: Double, measured: Double,
                              continuing: Bool, final: Bool) -> Bool {
        let rad = Double.pi / 180
        guard start.isFinite, target.isFinite, measured.isFinite else { return false }
        let distance = target - start
        let tolerance = min((continuing ? 5.5 : 4) * rad, max(0.5 * rad, abs(distance) * 0.28))
        if abs(target - measured) <= tolerance { return true }
        guard final, abs(target - measured) < 14 * rad, abs(distance) > tolerance else { return false }
        return (measured - start) / distance >= 0.65
    }

    static func deadline(duration: Double, yaw: Double, pitch: Double) -> Double {
        max(duration * 1.5 + 1.5, abs(yaw) / 0.75 + 1.5, abs(pitch) / 0.30 + 2.2)
    }
}

enum PalStandReference {
    // Only at first activation. Reconnecting after an explicit operation must
    // preserve the requested framing, including deliberate off-centre holds.
    static func offCenter(x: Double, y: Double, pose: MuseDockPose?) -> Bool {
        guard abs(x) > 0.8, abs(y) < 0.06, let pose,
              pose.pitch.isFinite, pose.yaw.isFinite else { return false }
        let yaw = atan2(sin(pose.yaw), cos(pose.yaw))
        return max(abs(yaw), abs(pose.pitch)) > 3 * .pi / 180
    }

    // A small mounting bias is normal. Only a stable landscape roll can
    // trigger automatic leveling. Never infer it from an ambiguous pose.
    static func needsLevel(x: Double, y: Double) -> Bool {
        guard x.isFinite, y.isFinite, abs(x) > 0.72 else { return false }
        let angle = atan2(abs(y), abs(x)) * 180 / Double.pi
        return (2.5...41).contains(angle)
    }
}

// Device axes rotate with the screen; the stand's pan/tilt/roll axes do not.
// Project angular velocity onto the gravity-defined orthonormal basis.
struct PalMotorFrame {
    let horizontalProjection: Double
    let levelDeviation: Double
    let yawRate: Double
    let pitchRate: Double
    let rollRate: Double
    init?(gx: Double, gy: Double, gz: Double, rx: Double = 0, ry: Double = 0, rz: Double = 0) {
        guard [gx,gy,gz,rx,ry,rz].allSatisfy({$0.isFinite}) else { return nil }
        let gravityNorm = sqrt(gx*gx + gy*gy + gz*gz)
        guard gravityNorm > 0.5 else { return nil }
        let x = gx/gravityNorm, y = gy/gravityNorm, z = gz/gravityNorm
        let h = hypot(x,y)
        guard h > 0.01 else { return nil }
        let vertical = x*rx + y*ry + z*rz
        horizontalProjection = h
        levelDeviation = atan2(min(abs(x),abs(y)),max(abs(x),abs(y)))
        yawRate = -vertical
        pitchRate = (ry*x - rx*y)/h
        rollRate = (rz - vertical*z)/h
    }
    var supportsMotion: Bool { horizontalProjection > 0.74 }
    func level(tolerance: Double = 0.035) -> Bool {
        horizontalProjection > 0.8 && levelDeviation <= tolerance
    }
}

enum PalPhysicalOrientation {
    case portrait, upsideDown, left, right
    static func resolve(x: Double, y: Double) -> Self? {
        guard x.isFinite, y.isFinite, max(abs(x),abs(y)) >= 0.65,
              abs(abs(x) - abs(y)) >= 0.12 else { return nil }
        if abs(x) > abs(y) { return x < 0 ? .left : .right }
        return y < 0 ? .portrait : .upsideDown
    }
}

struct PalFollowLock {
    private var subject: Int?
    private var first = 0.0
    private var last = -Double.infinity
    mutating func accept(face: Int, time: Double) -> Bool {
        guard time.isFinite, time > last else { return false }
        if subject != face || time - last > 0.3 {
            first = time
            subject = face
        }
        last = time
        return time - first >= 0.16
    }
}

struct PalRecoveryWindow {
    private var since: Double?
    private var last: Double?
    mutating func observe(time: Double, now: Double, speed: Double) -> Bool {
        guard speed.isFinite, speed >= 0, speed <= 0.035, (0...0.15).contains(now - time) else {
            since = nil; last = nil
            return false
        }
        if let last, time <= last { return false }
        if since == nil || time - (last ?? time) > 0.15 { since = time }
        last = time
        return time - (since ?? time) >= 0.45
    }
}

// Store plain, flattened instructions only. No camera data, executable code,
// place coordinates or references to other mutable programs are persisted.
struct PalMotionLibrary {
    private let defaults: UserDefaults
    private let key = "PalAgain.dockPrograms.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    enum Failure: String, Error { case invalid_name, invalid_sequence, unknown_program, name_taken, invalid_action }
    private var records: [String: Data] { defaults.dictionary(forKey: key) as? [String: Data] ?? [:] }
    var names: [String] { records.keys.sorted() }

    func label(_ raw: Any?) throws -> String {
        guard let text = raw as? String else { throw Failure.invalid_name }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty, name.utf8.count <= 128,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.invalid_name }
        return name
    }

    func load(_ raw: Any?) throws -> [String: Any] {
        let name = try label(raw)
        guard let bytes = records[name],
              let program = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              PalDockSequence(program) != nil else { throw Failure.unknown_program }
        return program
    }

    func resolve(_ args: [String: Any]) throws -> [String: Any] {
        guard let steps = args["steps"] as? [[String: Any]] else { throw Failure.invalid_sequence }
        var expanded = [[String: Any]]()
        var result = args
        for step in steps {
            if let name = step["use"] {
                guard step.count == 1 else { throw Failure.invalid_sequence }
                let program = try load(name)
                guard let body = program["steps"] as? [[String: Any]] else { throw Failure.invalid_sequence }
                if steps.count != 1, let required = program["reference"] as? String,
                   required != "start", args["reference"] as? String != required {
                    throw Failure.invalid_sequence
                }
                expanded += body
                if steps.count == 1 {
                    for k in ["finish", "continuous", "precision", "reference"] where result[k] == nil { result[k] = program[k] }
                }
            } else { expanded.append(step) }
            guard expanded.count <= PalDockSequence.maxSteps else { throw Failure.invalid_sequence }
        }
        result["steps"] = expanded
        result.removeValue(forKey: "save_as")
        guard PalDockSequence(result) != nil else { throw Failure.invalid_sequence }
        return result
    }

    func save(_ raw: Any?, program: [String: Any], replace: Bool = false) throws {
        let name = try label(raw)
        var all = records
        guard replace || all[name] == nil else { throw Failure.name_taken }
        let stored = try resolve(program).filter { $0.key != "async" }
        guard let bytes = try? JSONSerialization.data(withJSONObject: stored), bytes.count <= 65536 else { throw Failure.invalid_sequence }
        all[name] = bytes
        defaults.set(all, forKey: key)
    }

    func forget(_ raw: Any?) throws {
        let name = try label(raw)
        var all = records
        guard all.removeValue(forKey: name) != nil else { throw Failure.unknown_program }
        defaults.set(all, forKey: key)
    }
}

/// Decoded before the first movement. Gives Muse full local composition over DockKit
/// and synchronized gadget feedback in a single zero-round-trip execution.
// Station coordinates are fixed; a person anchor is a recent centered optical
// bearing expressed in that frame, not a measured 3-D location or identity.
struct PalAttentionAnchor {
    let pose: MuseDockPose
    let time: Double

    static func centered(_ bounds: CGRect) -> Bool {
        bounds.midX.isFinite && bounds.midY.isFinite &&
        abs(bounds.midX - 0.5) <= 0.12 && abs(bounds.midY - 0.5) <= 0.12
    }

    func usable(now: Double, current: MuseDockPose) -> Bool {
        (0...0.65).contains(now - time) &&
        pose.near(current, tolerance: 3 * .pi / 180)
    }
}

struct PalDockSequence {
    static let maxSteps = 128
    enum Finish: String { case follow, hold, restore }
    enum Reference: String { case start, person, station }
    enum Trigger: String { case face, empty, speaker }
    enum Framing: String { case automatic, center, left, right }
    enum FocusTarget: Equatable {
        case named(String)
        case point(CGPoint)
    }

    enum Step {
        case move(yaw: Double, pitch: Double, roll: Double, tuning: MuseDockTuning)
        case targetPose(yaw: Double?, pitch: Double?, fromStart: Bool, tuning: MuseDockTuning)
        case velocity(yawRadS: Double, pitchRadS: Double, rollRadS: Double, seconds: Double)
        case home(zero: Bool, MuseDockTuning)
        case placeGo(String, MuseDockTuning)
        case placeSave(String)
        case placeForget(String)
        case gesture(String, MuseDockTuning)
        case framing(Framing)
        case roi(CGRect)
        case focus(FocusTarget)
        case track(follow: Bool)
        case wait(Double)
        case waitFor(Trigger, Double)
    }

    let steps: [Step]
    let finish: Finish
    let reference: Reference
    let isAsync: Bool
    enum Precision: String { case auto, precise, expressive }
    let precision: Precision
    let continuous: Bool

    func mayHandOff(wasFollowing: Bool) -> Bool {
        guard continuous, resolvesToFollow(wasFollowing: wasFollowing), let last = steps.last else { return false }
        switch last {
        case .gesture("yes", _), .gesture("no", _): return precision != .precise
        case .move, .targetPose, .velocity, .home: return precision == .expressive
        default: return false
        }
    }

    static func liveTarget(faceTime: Double, finalStart: Double, now: Double, error: MuseDockPose) -> Bool {
        faceTime >= finalStart && (0...0.25).contains(now - faceTime)
            && abs(error.yaw) <= 8 * .pi / 180 && abs(error.pitch) <= 8 * .pi / 180
    }

    #if DEBUG
    struct FlowPoint {
        var roll = 0.0, pitch = 0.0, yaw = 0.0
        var blend = false
        var dwell = 0.0
        var zero: Bool { roll == 0 && pitch == 0 && yaw == 0 }
    }

    // One vendor frame sets all axes in radians. Validate cumulative relative
    // coordinates before opening BLE, including every expanded library fragment.
    var flowPoints: [FlowPoint]? {
        var points: [FlowPoint] = []
        var p = FlowPoint()
        var hasRoll = false
        for step in steps {
            switch step {
            case let .move(yaw, pitch, roll, tuning) where tuning.isDefault:
                hasRoll = hasRoll || roll != 0
                p.roll += roll
                p.pitch += pitch
                p.yaw += yaw
                p.blend = continuous && precision != .precise
            case let .wait(seconds) where !points.isEmpty:
                points[points.count - 1].blend = false
                points[points.count - 1].dwell += seconds
                continue
            case let .home(false, tuning) where tuning.isDefault && !points.isEmpty:
                p = FlowPoint()
            default: return nil
            }
            let deg = 180 / Double.pi
            guard abs(p.roll) * deg <= 40.001, abs(p.pitch) * deg <= 10.001,
                  abs(p.yaw) * deg <= 30.001 else { return nil }
            if !p.blend, let previous = points.last, previous.roll * p.roll < 0 {
                points.append(FlowPoint(roll: 0, pitch: previous.pitch, yaw: previous.yaw))
            }
            points.append(p)
        }
        guard hasRoll else { return nil }
        if !p.zero { points.append(FlowPoint()) }
        return points
    }
    #endif

    static func joinsMotion(_ step: Step) -> Bool {
        switch step {
        case .move(_, _, let roll, _), .velocity(_, _, let roll, _): return roll == 0
        case .home, .targetPose, .placeGo: return true
        case .gesture(let name, _): return name == "yes" || name == "no"
        default: return false
        }
    }

    init?(_ args: [String: Any]) {
        guard Set(args.keys).isSubset(of: ["steps", "finish", "async", "continuous", "precision", "reference"]),
              let rows = args["steps"] as? [[String: Any]], (1...Self.maxSteps).contains(rows.count),
              let rawFinish = (args["finish"] ?? "restore") as? String,
              let finishMode = Finish(rawValue: rawFinish),
              let rawReference = (args["reference"] ?? "start") as? String,
              let referenceMode = Reference(rawValue: rawReference) else { return nil }
        reference = referenceMode
        if let rawAsync = args["async"] {
            guard let n = rawAsync as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID(), let flag = rawAsync as? Bool else { return nil }
            isAsync = flag
        } else {
            isAsync = false
        }
        if let raw = args["continuous"] {
            guard let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            continuous = n.boolValue
        } else { continuous = true }
        guard let mode = (args["precision"] ?? "auto") as? String,
              let p = Precision(rawValue: mode) else { return nil }
        precision = p
        finish = finishMode
        var parsed: [Step] = []
        let timeKeys: Set<String> = ["speed_deg_s", "duration_s"]

        func validLabel(_ raw: Any?) -> String? {
            guard let s = raw as? String, (1...32).contains(s.count),
                  !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !s.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            return s.lowercased()
        }

        for row in rows {
            let keys = Set(row.keys)
            guard !keys.isEmpty else { return nil }

            if let gesture = row["gesture"] as? String {
                let key = gesture.lowercased()
                if key == "full_yes" || key == "полное согласие" {
                    guard keys == ["gesture"] else { return nil }
                    // Expand into absolute, hardware-buffered pitch targets.
                    for p in [1.0,-1,1,-1,0] {
                        parsed.append(.targetPose(yaw: nil, pitch: p * .pi / 2, fromStart: false, tuning: .defaultValues))
                    }
                    continue
                }
                guard ["yes", "no", "wakeup", "kapow"].contains(key),
                      keys.isSubset(of: timeKeys.union(["gesture", "degrees"])),
                      let tuning = MuseDockTuning.parse(row, maximumDegrees: key == "yes" ? 90 : 180) else { return nil }
                if (key == "wakeup" || key == "kapow") && !tuning.isDefault { return nil }
                parsed.append(.gesture(key, tuning))
            } else if keys.contains("go") {
                guard keys.isSubset(of: timeKeys.union(["go"])), let name = validLabel(row["go"]),
                      let tuning = MuseDockTuning.parse(row, maximumDegrees: 360) else { return nil }
                parsed.append(.placeGo(name, tuning))
            } else if keys == ["save"], let name = validLabel(row["save"]) {
                parsed.append(.placeSave(name))
            } else if keys == ["forget"], let name = validLabel(row["forget"]) {
                parsed.append(.placeForget(name))
            } else if let homeKind = row["home"] as? String {
                guard ["start", "zero"].contains(homeKind), keys.isSubset(of: timeKeys.union(["home"])),
                      let tuning = MuseDockTuning.parse(row, maximumDegrees: 360) else { return nil }
                parsed.append(.home(zero: homeKind == "zero", tuning))
            } else if keys == ["wait_for","timeout_s"], let raw = row["wait_for"] as? String,
                      let trigger = Trigger(rawValue: raw), let timeout = Self.number(row["timeout_s"]),
                      (0.1...30).contains(timeout) {
                guard let last = parsed.last, case .track(true) = last else { return nil }
                parsed.append(.waitFor(trigger, timeout))
            } else if keys == ["wait_s"], let seconds = Self.number(row["wait_s"]), (0.01...10).contains(seconds) {
                parsed.append(.wait(seconds))
            } else if keys.contains("yaw_deg_s") || keys.contains("pitch_deg_s") || keys.contains("roll_deg_s") {
                guard keys.isSubset(of: ["yaw_deg_s", "pitch_deg_s", "roll_deg_s", "duration_s"]),
                      let dur = Self.number(row["duration_s"]), (0.05...10).contains(dur),
                      let vy = Self.number(row["yaw_deg_s"] ?? 0),
                      let vp = Self.number(row["pitch_deg_s"] ?? 0),
                      let vr = Self.number(row["roll_deg_s"] ?? 0),
                      abs(vy) <= 180, abs(vp) <= 120, abs(vr) <= 120,
                      abs(vy * dur) <= 360, abs(vp * dur) <= 90, abs(vr * dur) <= 90,
                      max(abs(vy), abs(vp), abs(vr)) * dur >= 1 else { return nil }
                parsed.append(.velocity(yawRadS: vy * .pi / 180, pitchRadS: vp * .pi / 180,
                                        rollRadS: vr * .pi / 180, seconds: dur))
            } else if keys.contains("to_yaw") || keys.contains("to_pitch") {
                guard keys.isSubset(of: timeKeys.union(["to_yaw", "to_pitch"])),
                      let tuning = MuseDockTuning.parse(row, maximumDegrees: 360) else { return nil }
                let ty = row["to_yaw"] != nil ? Self.number(row["to_yaw"]) : nil
                let tp = row["to_pitch"] != nil ? Self.number(row["to_pitch"]) : nil
                if row["to_yaw"] != nil && ty == nil { return nil }
                if row["to_pitch"] != nil && tp == nil { return nil }
                guard (ty != nil || tp != nil),
                      ty.map({ abs($0) <= 360 }) ?? true,
                      tp.map({ abs($0) <= 90 }) ?? true else { return nil }
                parsed.append(.targetPose(yaw: ty.map { $0 * .pi / 180 }, pitch: tp.map { $0 * .pi / 180 },
                                          fromStart: false, tuning: tuning))
            } else if keys.contains("from_start_yaw") || keys.contains("from_start_pitch") {
                guard keys.isSubset(of: timeKeys.union(["from_start_yaw", "from_start_pitch"])),
                      let tuning = MuseDockTuning.parse(row, maximumDegrees: 360) else { return nil }
                let ty = row["from_start_yaw"] != nil ? Self.number(row["from_start_yaw"]) : nil
                let tp = row["from_start_pitch"] != nil ? Self.number(row["from_start_pitch"]) : nil
                if row["from_start_yaw"] != nil && ty == nil { return nil }
                if row["from_start_pitch"] != nil && tp == nil { return nil }
                guard (ty != nil || tp != nil),
                      ty.map({ abs($0) <= 360 }) ?? true,
                      tp.map({ abs($0) <= 90 }) ?? true else { return nil }
                parsed.append(.targetPose(yaw: ty.map { $0 * .pi / 180 }, pitch: tp.map { $0 * .pi / 180 },
                                          fromStart: true, tuning: tuning))
            } else if keys == ["framing"], let raw = (row["framing"] as? String)?.lowercased(),
                      let mode = Framing(rawValue: raw) {
                parsed.append(.framing(mode))
            } else if keys == ["roi"], let rect = Self.parseROI(row["roi"]) {
                parsed.append(.roi(rect))
            } else if keys == ["focus"], let raw = (row["focus"] as? String)?.lowercased(),
                      ["speaker", "left", "right", "говорящий", "слева", "справа"].contains(raw) {
                parsed.append(.focus(.named(raw)))
            } else if keys == ["focus_x", "focus_y"],
                      let fx = Self.number(row["focus_x"]), let fy = Self.number(row["focus_y"]),
                      (0...1).contains(fx), (0...1).contains(fy) {
                parsed.append(.focus(.point(CGPoint(x: fx, y: fy))))
            } else if keys == ["track"], let raw = (row["track"] as? String)?.lowercased(),
                      ["follow", "hold"].contains(raw) {
                parsed.append(.track(follow: raw == "follow"))
            } else if keys.isSubset(of: timeKeys.union(["yaw", "pitch", "roll"])) {
                guard let tuning = MuseDockTuning.parse(row, maximumDegrees: 360),
                      let y = Self.number(row["yaw"] ?? 0),
                      let p = Self.number(row["pitch"] ?? 0),
                      let r = Self.number(row["roll"] ?? 0),
                      abs(y) <= 360, abs(p) <= 90, abs(r) <= 90,
                      max(abs(y), abs(p), abs(r)) >= 1 else { return nil }
                parsed.append(.move(yaw: y * .pi / 180, pitch: p * .pi / 180, roll: r * .pi / 180, tuning: tuning))
            } else {
                return nil
            }
        }
        guard !parsed.isEmpty, parsed.count <= Self.maxSteps else { return nil }
        if reference == .person {
            // A person-relative behavior cannot silently travel to a stand/world
            // waypoint or switch its anchor in the middle of the gesture.
            guard parsed.allSatisfy({ step in
                switch step {
                case .move, .velocity, .gesture("yes", _), .gesture("no", _),
                     .targetPose(_, _, true, _), .home(false, _), .wait:
                    return true
                default: return false
                }
            }) else { return nil }
        }
        steps = parsed
    }

    func resolvesToFollow(wasFollowing: Bool) -> Bool {
        switch finish {
        case .follow: return true
        case .hold: return false
        case .restore: return wasFollowing
        }
    }

    private static func parseROI(_ raw: Any?) -> CGRect? {
        let vals: [Double]
        if let arr = raw as? [Any], arr.count == 4 {
            let nums = arr.compactMap(number)
            guard nums.count == 4 else { return nil }
            vals = nums
        } else if let dict = raw as? [String: Any], Set(dict.keys) == ["x", "y", "width", "height"],
                  let x = number(dict["x"]), let y = number(dict["y"]),
                  let w = number(dict["width"]), let h = number(dict["height"]) {
            vals = [x, y, w, h]
        } else {
            return nil
        }
        let (x, y, w, h) = (vals[0], vals[1], vals[2], vals[3])
        guard x >= 0, y >= 0, w >= 0.05, h >= 0.05, x + w <= 1.0001, y + h <= 1.0001 else { return nil }
        return CGRect(x: x, y: y, width: min(w, 1 - x), height: min(h, 1 - y))
    }

    private static func number(_ raw: Any?) -> Double? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
}

extension PalDockSequence {
    struct Leg {
        let index: Int
        let action: String
        let target: MuseDockPose?
        let axes: Axes
        let seconds: Double

        enum Axes { case yaw, pitch, both }
    }

    enum Invalid: String, Error { case unknown_place, place_limit, at_limit, route_too_long, unsupported_axis }

    /// Pre-validates static limits, axis availability, saved places (including places saved
    /// earlier in the same sequence), and total route time budget before touching tracking.
    @discardableResult
    func plan(from start: MuseDockPose, places: [String: MuseDockPose],
              limits: PalDockTelemetry.Limits) throws -> [Leg] {
        func clampToLimits(_ pose: MuseDockPose) -> MuseDockPose {
            let eps = 0.005
            let clampedPitch: Double
            if let p = limits.pitch {
                clampedPitch = min(p.radians.upperBound - eps, max(p.radians.lowerBound + eps, pose.pitch))
            } else {
                clampedPitch = pose.pitch
            }
            let clampedYaw: Double
            if let y = limits.yaw {
                clampedYaw = min(y.radians.upperBound - eps, max(y.radians.lowerBound + eps, pose.yaw))
            } else {
                clampedYaw = pose.yaw
            }
            return MuseDockPose(pitch: clampedPitch, yaw: clampedYaw).buffered(limits.pitch?.radians)
        }
        var simPose: MuseDockPose? = start
        var simPlaces = places
        var legs: [Leg] = []
        var estimatedSeconds = 0.0

        func checkMove(from current: MuseDockPose?, to target: MuseDockPose, action: String,
                       axes: Leg.Axes, tuning: MuseDockTuning, directYaw: Bool, isGesture: Bool = false) throws {
            var legSeconds = isGesture ? 0.22 : 0.18
            if let current {
                let delta = directYaw
                    ? MuseDockPose(pitch: target.pitch - current.pitch, yaw: target.yaw - current.yaw)
                    : current.returning(to: target, yawRange: limits.yaw?.radians)
                for (to, distance, axis) in [(target.yaw, delta.yaw, limits.yaw), (target.pitch, delta.pitch, limits.pitch)] where abs(distance) > 1e-6 {
                    guard let axis else { throw Invalid.unsupported_axis }
                    guard axis.radians.contains(to),
                          let dur = tuning.durationForLeg(radians: distance, maximumRadiansPerSecond: axis.maximumRadiansPerSecond, gesture: isGesture)
                    else { throw Invalid.at_limit }
                    legSeconds = max(legSeconds, dur)
                }
            } else {
                if axes != .pitch {
                    guard let yawAxis = limits.yaw, yawAxis.radians.contains(target.yaw) else { throw Invalid.unsupported_axis }
                }
                if axes != .yaw {
                    guard let pitchAxis = limits.pitch, pitchAxis.radians.contains(target.pitch) else { throw Invalid.unsupported_axis }
                }
                legSeconds = tuning.duration ?? 1.5
            }
            legs.append(Leg(index: 0, action: action, target: target, axes: axes, seconds: legSeconds))
            estimatedSeconds += legSeconds + 0.35
        }

        for (n, step) in steps.enumerated() {
            let beforeCount = legs.count
            switch step {
            case let .move(yaw, pitch, roll, tuning):
                if roll != 0 && limits.roll == nil { throw Invalid.unsupported_axis }
                if yaw != 0 && limits.yaw == nil { throw Invalid.unsupported_axis }
                if pitch != 0 && limits.pitch == nil { throw Invalid.unsupported_axis }
                let axes: Leg.Axes = yaw == 0 ? .pitch : (pitch == 0 ? .yaw : .both)
                if let p = simPose {
                    let next = MuseDockPose(pitch: p.pitch + pitch, yaw: p.yaw + yaw).buffered(pitch == 0 ? nil : limits.pitch?.radians)
                    try checkMove(from: p, to: next, action: "move", axes: axes, tuning: tuning, directYaw: true)
                    simPose = next
                } else {
                    legs.append(Leg(index: n, action: "move", target: nil, axes: axes, seconds: tuning.duration ?? 1.2))
                    estimatedSeconds += (tuning.duration ?? 1.2) + 0.35
                }
            case let .targetPose(yaw, pitch, fromStart, tuning):
                if yaw != nil && limits.yaw == nil { throw Invalid.unsupported_axis }
                if pitch != nil && limits.pitch == nil { throw Invalid.unsupported_axis }
                let axes: Leg.Axes = yaw == nil ? .pitch : (pitch == nil ? .yaw : .both)
                let base = fromStart ? start : MuseDockPose(pitch: 0, yaw: 0)
                let ref = simPose ?? start
                let next = MuseDockPose(
                    pitch: pitch.map { base.pitch + $0 } ?? ref.pitch,
                    yaw: yaw.map { base.yaw + $0 } ?? ref.yaw
                ).buffered(pitch == nil ? nil : limits.pitch?.radians)
                try checkMove(from: simPose, to: next, action: fromStart ? "from_start" : "to",
                              axes: axes, tuning: tuning, directYaw: fromStart)
                simPose = next
            case let .velocity(vy, vp, vr, seconds):
                if vy != 0 && limits.yaw == nil { throw Invalid.unsupported_axis }
                if vp != 0 && limits.pitch == nil { throw Invalid.unsupported_axis }
                if vr != 0 && limits.roll == nil { throw Invalid.unsupported_axis }
                legs.append(Leg(index: n, action: "velocity", target: nil, axes: .both, seconds: seconds))
                estimatedSeconds += seconds + 0.15
                simPose = nil
            case let .home(zero, tuning):
                let target = clampToLimits(zero ? MuseDockPose(pitch: 0, yaw: 0) : start)
                try checkMove(from: simPose, to: target, action: zero ? "zero" : "home",
                              axes: .both, tuning: tuning, directYaw: false)
                simPose = target
            case let .placeGo(key, tuning):
                guard let saved = simPlaces[key] else { throw Invalid.unknown_place }
                let target = clampToLimits(saved)
                try checkMove(from: simPose, to: target, action: "go", axes: .both, tuning: tuning, directYaw: false)
                simPose = target
            case let .placeSave(key):
                guard simPlaces.count < 16 || simPlaces[key] != nil else { throw Invalid.place_limit }
                simPlaces[key] = simPose ?? start
                legs.append(Leg(index: n, action: "save", target: nil, axes: .both, seconds: 0))
            case let .placeForget(key):
                simPlaces.removeValue(forKey: key)
                legs.append(Leg(index: n, action: "forget", target: nil, axes: .both, seconds: 0))
            case let .gesture(name, tuning):
                if name == "yes" || name == "no" {
                    let nod = name == "yes"
                    if nod && limits.pitch == nil { throw Invalid.unsupported_axis }
                    if !nod && limits.yaw == nil { throw Invalid.unsupported_axis }
                    if let origin = simPose {
                        for offset in tuning.targets(for: nod ? .up : .right, gesture: name) {
                            let next = MuseDockPose(pitch: origin.pitch + (nod ? offset : 0),
                                                    yaw: origin.yaw + (nod ? 0 : offset)).buffered(nod ? limits.pitch?.radians : nil)
                            try checkMove(from: simPose, to: next, action: name,
                                          axes: nod ? .pitch : .yaw, tuning: tuning, directYaw: true, isGesture: true)
                            simPose = next
                        }
                    } else {
                        let count = nod ? 2 : 4
                        for _ in 0..<count {
                            legs.append(Leg(index: n, action: name, target: nil, axes: nod ? .pitch : .yaw, seconds: 0.25))
                            estimatedSeconds += 0.4
                        }
                    }
                } else {
                    legs.append(Leg(index: n, action: name, target: nil, axes: .both, seconds: 1.4))
                    estimatedSeconds += 1.6
                    simPose = nil
                }
            case let .waitFor(trigger, seconds):
                legs.append(Leg(index: n, action: trigger.rawValue, target: nil, axes: .both, seconds: seconds))
                estimatedSeconds += seconds
            case let .wait(seconds):
                legs.append(Leg(index: n, action: "wait", target: nil, axes: .both, seconds: seconds))
                estimatedSeconds += seconds
            case .framing:
                legs.append(Leg(index: n, action: "framing", target: nil, axes: .both, seconds: 0))
            case .roi:
                legs.append(Leg(index: n, action: "roi", target: nil, axes: .both, seconds: 0))
            case .focus:
                legs.append(Leg(index: n, action: "focus", target: nil, axes: .both, seconds: 0))
            case let .track(follow):
                legs.append(Leg(index: n, action: follow ? "follow" : "hold", target: nil, axes: .both, seconds: 0))
                if follow { simPose = nil }
            }
            for idx in beforeCount..<legs.count {
                let item = legs[idx]
                legs[idx] = Leg(index: n, action: item.action, target: item.target, axes: item.axes, seconds: item.seconds)
            }
        }
        guard estimatedSeconds <= 110 else { throw Invalid.route_too_long }
        return legs
    }
}

// Absolute offsets within one uninterrupted block. Commands with side
// effects (save, pause, tracking, framing, etc.) delimit separate blocks.
struct PalMotionBlock {
    struct Stroke {
        let step: Int
        let target: MuseDockPose
        let seconds: Double
        let tuning: MuseDockTuning
    }
    let origin: MuseDockPose
    private(set) var strokes: [Stroke] = []
    private(set) var horizontal: Bool?
    private var hasAxes = false

    init(origin: MuseDockPose) { self.origin = origin }

    mutating func append(_ target: MuseDockPose, step: Int, seconds: Double,
                         tuning: MuseDockTuning, horizontal axis: Bool?, limits: PalDockTelemetry.Limits) {
        if !hasAxes { horizontal = axis; hasAxes = true }
        else if horizontal != axis { horizontal = nil }
        var duration = seconds
        if let last = strokes.last, last.tuning.speed == tuning.speed,
           (last.tuning.duration == nil) == (tuning.duration == nil) {
            let base = strokes.dropLast().last?.target ?? origin
            let x = last.target.yaw - base.yaw, y = last.target.pitch - base.pitch
            let u = target.yaw - last.target.yaw, v = target.pitch - last.target.pitch
            // Only collapse forward collinear legs. Preserve corners, reversals
            // and a requested change in speed. Never turn a long arc into a shortcut.
            if x*u + y*v > 0, abs(x*v - y*u) < 1e-9, abs(x+u) <= .pi,
               last.seconds + seconds <= 15 {
                duration += last.seconds
                if tuning.duration == nil {
                    let ys = limits.yaw.flatMap { tuning.durationForLeg(radians: x+u, maximumRadiansPerSecond: $0.maximumRadiansPerSecond) }
                    let ps = limits.pitch.flatMap { tuning.durationForLeg(radians: y+v, maximumRadiansPerSecond: $0.maximumRadiansPerSecond) }
                    duration = max(ys ?? 0.18, ps ?? 0.18)
                }
                strokes.removeLast()
            }
        }
        strokes.append(.init(step: step, target: target, seconds: duration, tuning: tuning))
    }
}

enum PalFastSweep {
    static let halfSector = Double.pi / 3
    static let levelTolerance = 3 * Double.pi / 180
    static let trialPitch = 4 * Double.pi / 180
    static let maximumPitchStep = 12 * Double.pi / 180

    static func horizonElevation(gravityZ: Double) -> Double? {
        guard gravityZ.isFinite else { return nil }
        // Device +Z points out through the screen/front camera in both orientations.
        return asin(max(-1, min(1, -gravityZ)))
    }

    static func forwardOffset(yaw: Double) -> Double { atan2(sin(-yaw), cos(-yaw)) }

    static func aligned(yaw: Double, elevation: Double?) -> Bool {
        guard let elevation else { return false }
        return abs(forwardOffset(yaw: yaw)) <= levelTolerance && abs(elevation) <= levelTolerance
    }

    // A recent bearing changes the order only. Never expand the cable-safe sector.
    static func edges(center: Double, range: Range<Double>, hint: Double? = nil, age: Double = .infinity) -> [Double] {
        let right = min(center + halfSector, range.upperBound.nextDown)
        let left = max(center - halfSector, range.lowerBound)
        if let hint, (0...30).contains(age) {
            let bearing = -forwardOffset(yaw: hint - center)
            if bearing < -10 * .pi / 180, bearing >= left - center { return [left, right] }
        }
        return [right, left]
    }

    static func duration(distance: Double, maximumSpeed: Double, scanning: Bool) -> Double? {
        guard distance.isFinite, maximumSpeed.isFinite, maximumSpeed > 0 else { return nil }
        let rate = min(maximumSpeed * 0.65, (scanning ? 45 : 55) * Double.pi / 180)
        return max(0.55, abs(distance) / rate)
    }
}

enum MuseDockGaze: Equatable {
    case follow, fixed, gesture(until: Double)

    func follows(at time: Double) -> Bool {
        switch self {
        case .follow: return true
        case .fixed: return false
        case .gesture(let end): return time >= end
        }
    }

    func allowsFaceUpdate(at time: Double, busy: Bool, ready: Bool) -> Bool {
        ready && !busy && follows(at: time)
    }
}

#if DEBUG
/// Interoperable status layout validated against public protocol notes and our
/// earlier local read. Motor frames are reserved for explicit roll routes.
enum PalFlowStatusProbeFrame {
    static let request = Data([0xa5, 0x34, 0, 0, 0xd9, 0xba])
    static let anglesRequest = Data([0xa5, 0x61, 1, 0, 0x6c, 0x5e])
    static let toggle = Data([0xa5, 0x3b, 1, 0, 0x0b, 0xaa])
    static let handshake0 = Data([0xa5, 0x30, 0, 0x0c, 0x68, 0xf0, 0, 0, 0, 0, 0, 0, 0x80, 0x25, 0, 0, 0xb2, 0xae])
    static let handshake1 = Data([0xa5, 0x30, 1, 0x0c, 0x68, 0xf0, 0, 0, 0, 0, 0, 0, 0x80, 0x25, 0, 0, 0x98, 0xe6])

    private static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xffff
        for byte in bytes + [bytes[1] ^ 0xff] {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0x8408 : 0)
            }
        }
        return crc
    }

    static var recenter: Data {
        let frame: [UInt8] = [0xa5, 54, 0, 0]
        let crc = checksum(frame)
        return Data(frame + [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)])
    }

    static func rollFrame(_ angles: [Double]?, speed: Bool = false) -> Data {
        var frame: [UInt8] = [0xa5, 96, angles == nil ? 0 : (speed ? 2 : 1), 12]
        for angle in angles ?? [0, 0, 0] {
            let bits = Float(angle).bitPattern
            for shift in stride(from: 0, to: 32, by: 8) {
                frame.append(UInt8(truncatingIfNeeded: bits >> shift))
            }
        }
        let crc = checksum(frame)
        return Data(frame + [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)])
    }

    static func heartbeat(nowMS: UInt64) -> Data {
        var frame: [UInt8] = [0xa5, 0xb0, 0, 16]
        frame += (0..<8).map { UInt8(truncatingIfNeeded: nowMS >> ($0 * 8)) }
        frame += [0xff, 0, 0, 0, 0, 0, 0, 0]
        let crc = checksum(frame)
        frame += [UInt8(truncatingIfNeeded: crc), UInt8(crc >> 8)]
        return Data(frame)
    }

    static func isHandshakeACK(_ data: Data) -> Bool {
        let bytes = Array(data)
        guard bytes.count >= 6, bytes[0] == 0xa5, bytes[1] == 0x30,
              bytes[2] == 0x80 || bytes[2] == 0x83, bytes.count == Int(bytes[3]) + 6 else { return false }
        let end = bytes.count - 2
        return checksum(Array(bytes[..<end])) == (UInt16(bytes[end]) | (UInt16(bytes[end + 1]) << 8))
    }

    struct Status: Equatable {
        let battery: UInt8
        let mode: UInt8
        let mounted: Bool
        let landscape: Bool
        let stall: Bool
        let unsafe: Bool
    }

    static func parseAngles(_ data: Data) -> [Double]? {
        let b = Array(data)
        guard b.count == 18, b[0] == 0xa5, b[1] == 0x61, b[2] == 0x80, b[3] == 12,
              checksum(Array(b.prefix(16))) == (UInt16(b[16]) | (UInt16(b[17]) << 8)) else { return nil }
        let radians = stride(from: 4, to: 16, by: 4).map { i -> Double in
            let bits = UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
            return Double(Float(bitPattern: bits))
        }
        guard radians.allSatisfy({ $0.isFinite && abs($0) < 1_000 }) else { return nil }
        return radians // roll, pitch, yaw; rad; relative to gimbal centre, not gravity
    }

    static func statusFields(_ data: Data) -> [String: Any]? {
        let b = Array(data)
        guard b.count == 10, let status = parse(data) else { return nil }
        var result: [String: Any] = ["battery_percent": Int(status.battery), "mode_raw": Int(status.mode),
                                     "mounted": status.mounted, "landscape": status.landscape, "stall": status.stall]
        for (offset, keys) in [(6, ["yaw_at_limit", "stall", "charging", "mounted", "over_temperature", "imbalance", "sport_mode", "sleep"]),
                               (7, ["low_temperature", "pitch_at_limit", "landscape", "motion_type", "roll_mode", "ai_tracker_online"])] {
            for (bit, name) in keys.enumerated() { result[name] = b[offset] & (1 << bit) != 0 }
        }
        return result
    }

    static func parse(_ data: Data) -> Status? {
        let bytes = Array(data)
        guard bytes.count >= 10, bytes[0] == 0xa5, bytes[1] == 0x34,
              bytes.count == Int(bytes[3]) + 6 else { return nil }
        let end = bytes.count - 2
        guard checksum(Array(bytes[..<end])) == (UInt16(bytes[end]) | (UInt16(bytes[end + 1]) << 8)),
              bytes[4] <= 100 else { return nil }
        return .init(battery: bytes[4], mode: bytes[5], mounted: bytes[6] & 8 != 0,
                     landscape: bytes[7] & 4 != 0, stall: bytes[6] & 2 != 0, unsafe: bytes[6] & 0xb2 != 0)
    }
}
#endif

#if DEBUG
/// Foreground lab. The inventory alone never connects. Explicit read-probe flag allows
/// one app-local connection and standard telemetry reads, never writes or subscriptions.
private final class PalBelkinBLEInventory: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = PalBelkinBLEInventory()
    private var manager: CBCentralManager?
    private var ran = false
    private var scanning = false
    private var seen: Set<UUID> = []
    private var matched: Set<UUID> = []
    private var advertisedServices: Set<CBUUID> = []
    private var dockPeripheralID: UUID?
    private var expected = [CBUUID]()
    private var probe: CBPeripheral?
    private var probeDocked = false
    private var probeSessionStarted = false
    private var pendingServices = Set<CBUUID>()
    private let publicReadable = Set(["2A19", "2A24", "2A26", "2A27", "2A29"])
    private var wantsReadProbe: Bool { ProcessInfo.processInfo.arguments.contains("--pal-belkin-read-probe") }

    func noteDock(id: UUID, model: String?) {
        if model?.localizedCaseInsensitiveContains("MMA008") == true {
            dockPeripheralID = id
            probeDocked = true
        }
    }

    func noteUndocked() {
        let wasDocked = probeDocked
        probeDocked = false
        if wasDocked && probe != nil {
            PalDockUSBTrace.record("belkin_read_interrupted", ["reason": "dockkit_undocked"])
            endReadProbe()
        }
    }

    func startIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--pal-belkin-ble-inventory"), args.contains("--pal-dock-usb-trace"),
              UIApplication.shared.applicationState == .active, !ran else { return }
        ran = true
        if let list = args.first(where: { $0.hasPrefix("--pal-belkin-service-uuids=") }) {
            expected = String(list.dropFirst("--pal-belkin-service-uuids=".count))
                .split(separator: ",").prefix(16)
                .compactMap { UUID(uuidString: String($0)).map { CBUUID(nsuuid: $0) } }
        }
        PalDockUSBTrace.record("belkin_ble_requested", ["expected_128bit_count": expected.count])
        manager = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [weak self] in self?.finish() }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        PalDockUSBTrace.record("belkin_ble_state", ["state": central.state.rawValue])
        guard central.state == .poweredOn, !scanning,
              UIApplication.shared.applicationState == .active else { return }
        scanning = true
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func isBelkin(_ value: String?) -> Bool {
        guard let name = value?.lowercased() else { return false }
        return name.contains("belkin") || name.contains("mma008") || name.contains("stand pro")
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard UIApplication.shared.applicationState == .active else { central.stopScan(); return }
        if seen.count < 512 { seen.insert(peripheral.identifier) }
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard isBelkin(advertisedName) || isBelkin(peripheral.name),
              !matched.contains(peripheral.identifier), matched.count < 12 else { return }
        matched.insert(peripheral.identifier)
        let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        advertisedServices.formUnion(uuids.prefix(16))
        PalDockUSBTrace.record("belkin_ble_candidate", [
            "services": uuids.prefix(16).map(\.uuidString),
            "connectable": advertisementData[CBAdvertisementDataIsConnectable] as? Bool ?? false
        ])
    }

    private func finish() {
        guard let central = manager else { return }
        central.stopScan()
        var found: [String: Int] = [:]
        var linked = [UUID: Set<CBUUID>]()
        var candidates = [UUID: CBPeripheral]()
        var serviceMatches = 0
        var matchesDockIdentity = false
        let active = UIApplication.shared.applicationState == .active
        if central.state == .poweredOn && active {
            let publicServices = ["180A", "180F", "1812", "3366"].map(CBUUID.init(string:))
            for service in Set(publicServices).union(advertisedServices).prefix(24) {
                found[service.uuidString] = central.retrieveConnectedPeripherals(withServices: [service])
                    .filter { isBelkin($0.name) || matched.contains($0.identifier) || $0.identifier == dockPeripheralID }.count
            }
            for service in Set(expected) {
                let matches = central.retrieveConnectedPeripherals(withServices: [service])
                if !matches.isEmpty { serviceMatches += 1 }
                for p in matches {
                    linked[p.identifier, default: []].insert(service)
                    candidates[p.identifier] = p
                    if p.identifier == dockPeripheralID { matchesDockIdentity = true }
                }
            }
        }
        PalDockUSBTrace.record("belkin_ble_result", [
            "scan_started": scanning, "foreground_at_end": active, "seen_count": seen.count,
            "named_candidates": matched.count, "connected_named_by_service": found,
            "dockkit_belkin_identity_seen": dockPeripheralID != nil,
            "expected_128bit_count": expected.count, "expected_services_with_matches": serviceMatches,
            "peripheral_service_match_counts": linked.values.map(\.count).sorted(by: >),
            "matches_dockkit_identity": matchesDockIdentity
        ])
        let fullMatches = linked.filter { $0.value.count == Set(expected).count }
        if active, wantsReadProbe, probeDocked, expected.count == 9,
           fullMatches.count == 1, let id = fullMatches.keys.first, let peer = candidates[id] {
            probe = peer
            peer.delegate = self
            PalDockUSBTrace.record("belkin_read_open", ["dockkit_docked": true])
            central.connect(peer, options: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.endReadProbe() }
            return
        }
        manager = nil
    }

    private func endReadProbe() {
        guard let peer = probe else { return }
        PalDockUSBTrace.record("belkin_read_done", [
            "dockkit_docked": probeDocked, "session_started": probeSessionStarted,
            "pending_service_metadata": pendingServices.count
        ])
        probe = nil
        peer.delegate = nil
        manager?.cancelPeripheralConnection(peer)
        manager = nil
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === probe, probeDocked, UIApplication.shared.applicationState == .active else {
            endReadProbe(); return
        }
        probeSessionStarted = true
        PalDockUSBTrace.record("belkin_read_connected", ["dockkit_docked": probeDocked])
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === probe else { return }
        PalDockUSBTrace.record("belkin_read_connection_error", ["code": (error as NSError?)?.code ?? -1])
        endReadProbe()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === probe, probeDocked, UIApplication.shared.applicationState == .active else {
            endReadProbe(); return
        }
        let services = peripheral.services ?? []
        PalDockUSBTrace.record("belkin_read_services", [
            "n": services.count, "expected_visible": services.filter { expected.contains($0.uuid) }.count,
            "standard_device_info": services.contains { $0.uuid.uuidString == "180A" },
            "standard_battery": services.contains { $0.uuid.uuidString == "180F" },
            "error": (error as NSError?)?.code ?? 0
        ])
        guard error == nil else { endReadProbe(); return }
        for service in services.prefix(24) {
            pendingServices.insert(service.uuid)
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === probe, probeDocked, UIApplication.shared.applicationState == .active else {
            endReadProbe(); return
        }
        pendingServices.remove(service.uuid)
        let fields = service.characteristics ?? []
        let standard = ["180A", "180F"].contains(service.uuid.uuidString)
        let reads = fields.filter { $0.properties.contains(.read) }
        PalDockUSBTrace.record("belkin_read_characteristics", [
            "standard_service": standard ? service.uuid.uuidString : "other",
            "known_128bit_service": expected.contains(service.uuid), "characteristic_count": fields.count,
            "readable_count": reads.count,
            "notification_count": fields.filter { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }.count,
            "error": (error as NSError?)?.code ?? 0
        ])
        if standard && error == nil {
            reads.filter { publicReadable.contains($0.uuid.uuidString) }.forEach { peripheral.readValue(for: $0) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === probe, publicReadable.contains(characteristic.uuid.uuidString) else { return }
        PalDockUSBTrace.record("belkin_read_standard_value", [
            "characteristic": characteristic.uuid.uuidString,
            "available": error == nil && characteristic.value?.isEmpty == false,
            "error": (error as NSError?)?.code ?? 0
        ])
    }
}

struct FlowPulse {
    let rates: [Double]
    let seconds: Double

    init?(_ input: String, milliseconds: Int) {
        let parts = input.split(separator: ",", omittingEmptySubsequences: false)
        guard (1...8).contains(parts.count), (100...500).contains(milliseconds) else { return nil }
        let time = Double(milliseconds) / 1000
        var values: [Double] = [], yaw = 0.0
        for part in parts {
            guard let rate = Double(part), rate.isFinite, (1...40).contains(abs(rate)) else { return nil }
            yaw += rate * time
            guard abs(yaw) <= 15 else { return nil }
            values.append(rate)
        }
        rates = values
        seconds = time
    }

    /// A return to the start does not establish that the requested velocity ran.
    func verifiedMotion(minimum: Double, maximum: Double) -> Bool {
        guard minimum.isFinite, maximum.isFinite, minimum <= maximum,
              max(abs(minimum), abs(maximum)) > 1 else { return false }
        let expectsReversal = rates.contains { $0 > 0 } && rates.contains { $0 < 0 }
        return !expectsReversal || (minimum < -1 && maximum > 1)
    }
}

/// DockKit and the vendor link have different advertised names and can have
/// different CoreBluetooth identifiers. Compare the manufacturer's serial suffix.
enum FlowBLEIdentity {
    static func normalized(_ name: String?) -> String {
        (name ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func serial(_ name: String?) -> String? {
        let value = normalized(name)
        let prefixes = ["insta360flow2pro", "flow2pro"]
        guard let prefix = prefixes.first(where: { value.hasPrefix($0) }) else { return nil }
        var suffix = String(value.dropFirst(prefix.count))
        if suffix.hasPrefix("dock") { suffix.removeFirst(4) }
        return suffix.count == 6 ? suffix : nil
    }

    static func isVendorName(_ name: String?) -> Bool {
        let value = normalized(name)
        return (value.hasPrefix("flow2pro") || value.hasPrefix("insta360flow2pro"))
            && !value.hasPrefix("flow2prodock") && !value.hasPrefix("insta360flow2prodock")
    }

    static func matches(_ vendor: String?, dock: String?) -> Bool {
        guard isVendorName(vendor), let a = serial(vendor), let b = serial(dock) else { return false }
        return a == b
    }
}

/// Explicit Flow transactions share one foreground BLE session and its safety checks.
struct PalFlowDwellWindow {
    private(set) var began: Double?
    mutating func reset() { began = nil }
    mutating func observe(atTarget: Bool, now: Double, duration: Double) -> Bool {
        guard atTarget, now.isFinite, duration.isFinite, duration >= 0 else { reset(); return false }
        if let began, now < began { reset() }
        if began == nil { began = now }
        return now - (began ?? now) >= duration
    }
}

private final class PalFlowAdvertisementProbe: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = PalFlowAdvertisementProbe()
    private var commandTarget: Bool?
    private var offsets: [PalDockSequence.FlowPoint]?
    private var origin: [Double]?
    var pulse: FlowPulse?
    var earlyReleaseLab = false
    private var earlyReleaseSubmitted = false
    private var pulsing = false
    private var speedSamples: [[String:Any]] = []
    private var speedTravel = 0.0, speedPeak = 0.0, speedMin = 0.0, speedMax = 0.0
    private var gravityStart = 0.0
    private var dwellWindow = PalFlowDwellWindow()
    private var rollingLandscape: Bool?
    var onSample: (([String:Any]) -> Void)?
    private var peakRate = 0.0
    private var motionStarted = 0.0
    private var leg = 0
    private var legStart = 0.0
    private var lastStatus = 0.0
    private var rollLog: [[String: Any]] = []
    private var missedTarget = false
    private var driving = false
    private var recentering = false
    private var levelSince: Double?
    var rolling: Bool { offsets != nil || recentering }

    private func centerSample(_ angles: [Double], _ imu: CMDeviceMotion, quiet: Bool, now: Double,
                              peripheral: CBPeripheral, ch: CBCharacteristic) {
        let scale = 180 / Double.pi
        let roll = angles[0] * scale, pitch = angles[1] * scale, yaw = angles[2] * scale
        let g = imu.gravity
        guard let frame = PalMotorFrame(gx:g.x,gy:g.y,gz:g.z),
              frame.horizontalProjection > 0.65 else { finish(reason:"center_feedback_unavailable"); return }
        let tilt = frame.levelDeviation * scale
        let row: [String: Any] = ["state": "center_sample", "roll_deg": roll, "pitch_deg": pitch,
            "yaw_deg": yaw, "horizon_error_deg": tilt, "ms": Int(now * 1000)]
        PalDockUSBTrace.record("flow_center", row)
        onSample?(row)
        if !driving {
            guard quiet, abs(roll) < 42, abs(pitch) < 55, abs(yaw) <= 360 else {
                finish(reason: "center_origin_unsafe"); return
            }
            guard peripheral.canSendWriteWithoutResponse else { requestFeedback(peripheral,ch); return }
            rollLog.append(row)
            driving = true
            legStart = now
            // Portrait status/angle snapshot confirmed roll zero is relative
            // to the current mounting mode. Use the same finite zero vector to
            // preserve that mode, not a native command that may reorient it.
            let command = rollingLandscape == false
                ? PalFlowStatusProbeFrame.rollFrame([0,0,0]) : PalFlowStatusProbeFrame.recenter
            peripheral.writeValue(command, for: ch, type: .withoutResponse)
        } else if now - legStart > 6 {
            rollLog.append(row)
            finish(reason: "center_unconfirmed"); return
        } else if quiet, abs(roll) < 1.5, abs(pitch) < 3, abs(yaw) < 3, tilt < 2, abs(g.z) < 0.10 {
            if levelSince == nil { levelSince = now }
            if now - legStart > 0.8, now - (levelSince ?? now) > 0.4 {
                rollLog.append(row)
                finish(reason: "center_verified"); return
            }
        } else { levelSince = nil }
        requestFeedback(peripheral, ch)
    }

    // Direct velocity steps. Only one finite experiment owns the peripheral.
    // No interpolation, no sleep between speeds, no retransmission on loss.
    private func startPulse(_ program: FlowPulse, _ p: CBPeripheral, _ ch: CBCharacteristic, _ base: [Double]) {
        driving = true
        pulsing = true
        let start = motionStarted
        var last = start, index = -1
        func tick() {
            guard !finished, pulsing else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = now - start
            guard UIApplication.shared.applicationState == .active, snapshotAllowed,
                  cancellation?.isCancelled != true, now - last < 0.085, now - lastStatus < 1.1,
                  p.state == .connected, p.canSendWriteWithoutResponse,
                  let imu = motion?.deviceMotion, abs(now-imu.timestamp) < 0.08 else { finish(reason:"speed_feedback_lost"); return }
            let g = imu.gravity, r = imu.rotationRate
            guard let frame = PalMotorFrame(gx:g.x,gy:g.y,gz:g.z,rx:r.x,ry:r.y,rz:r.z),
                  frame.horizontalProjection > 0.82 else { finish(reason:"speed_feedback_lost"); return }
            let speed = frame.yawRate * 180 / Double.pi
            speedTravel += speed * (now-last)
            last = now
            speedPeak = max(speedPeak, abs(speed))
            speedMin = min(speedMin, speed)
            speedMax = max(speedMax, speed)
            guard abs(speedTravel) < 19, max(abs(frame.pitchRate),abs(frame.rollRate)) < 0.45, abs(speed) < 95 else {
                finish(reason:"speed_deviation"); return
            }
            let slot = Int(elapsed/program.seconds)
            if slot != index {
                guard slot == index+1 else { finish(reason:"speed_timing_lost"); return }
                index = slot
                if slot == program.rates.count {
                    p.writeValue(PalFlowStatusProbeFrame.rollFrame(nil), for:ch, type:.withoutResponse)
                    pulsing = false
                    leg = 1
                    legStart = now
                    p.writeValue(PalFlowStatusProbeFrame.rollFrame(base), for:ch, type:.withoutResponse)
                    requestFeedback(p,ch)
                    return
                }
                let rate = program.rates[slot] * .pi / 180
                p.writeValue(PalFlowStatusProbeFrame.rollFrame([0,0,rate],speed:true), for:ch, type:.withoutResponse)
            }
            let row: [String:Any] = ["state":"speed_sample", "step":slot, "t_ms":Int(elapsed*1000),
                "requested_deg_s":program.rates[slot], "yaw_deg_s":speed, "yaw_delta_deg":speedTravel]
            if speedSamples.count % 20 == 10 {
                p.writeValue(PalFlowStatusProbeFrame.request, for:ch, type:.withoutResponse)
            }
            speedSamples.append(row)
            PalDockUSBTrace.record("flow_speed_sample", row)
            if speedSamples.count % 4 == 1 { onSample?(row) }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.01) { tick() }
        }
        tick()
    }

    private func rollSample(_ angles: [Double], _ peripheral: CBPeripheral, _ ch: CBCharacteristic) {
        if pulsing || earlyReleaseSubmitted { return }
        let now = ProcessInfo.processInfo.systemUptime
        let deg = 180 / Double.pi
        guard now - lastStatus < 1.6, let imu = motion?.deviceMotion,
              abs(now - imu.timestamp) < 0.18,
              let frame = PalMotorFrame(gx:imu.gravity.x,gy:imu.gravity.y,gz:imu.gravity.z),
              frame.horizontalProjection > 0.65,
              peripheral.state == .connected, handshakeAcked, handshakeStepsSent,
              UIApplication.shared.applicationState == .active, cancellation?.isCancelled != true else {
            PalDockUSBTrace.record("roll_feedback_lost", ["status_age": now - lastStatus,
                "imu_age": now - (motion?.deviceMotion?.timestamp ?? 0),
                "gravity_x": motion?.deviceMotion?.gravity.x ?? 0, "can_write": peripheral.canSendWriteWithoutResponse])
            finish(reason: "roll_feedback_unavailable"); return
        }
        let gravity = atan2(imu.gravity.y, imu.gravity.x)
        // The vendor's landscape bit and gravity must agree on the current
        // mounting mode; rotation is not part of any ordinary motor script.
        guard let landscape = rollingLandscape,
              (landscape ? abs(imu.gravity.x) > 0.65 : abs(imu.gravity.y) > 0.65) else {
            finish(reason:"roll_orientation_unconfirmed"); return
        }
        let rate = imu.rotationRate
        let quiet = max(abs(rate.x), abs(rate.y), abs(rate.z)) < 0.035
        if recentering {
            centerSample(angles, imu, quiet: quiet, now: now, peripheral: peripheral, ch: ch)
            return
        }
        guard let offsets else { finish(reason: "invalid_roll"); return }
        if origin == nil {
            PalDockUSBTrace.record("roll_origin", ["angle": angles[0]*deg, "gravity": gravity*deg])
            guard offsets.allSatisfy({ abs(angles[1] + $0.pitch) * deg < 25 && abs(angles[2] + $0.yaw) * deg < 150 }),
                  abs(angles[0]) * deg < 3, abs(angles[1]) * deg < 25, abs(angles[2]) * deg < 150,
                  frame.level(tolerance:0.07), quiet else { finish(reason: "roll_origin_unsafe"); return }
            // A packet-credit pause is not a loss of the encoder or IMU.
            // Do not advance a motor program until the next write is possible.
            guard peripheral.canSendWriteWithoutResponse else { requestFeedback(peripheral,ch); return }
            origin = angles
            gravityStart = gravity
            motionStarted = now
            if earlyReleaseLab {
                // Only a tiny finite position target may leave the vendor
                // session before its physical completion. Never do this for
                // streaming velocity, an unknown command, or a large move.
                guard offsets.count == 1, let point = offsets.first,
                      point.roll == 0, point.pitch == 0, abs(point.yaw) <= 5 * .pi / 180,
                      point.yaw != 0, !pulsing, snapshotAllowed,
                      peripheral.canSendWriteWithoutResponse else {
                    finish(reason:"early_release_invalid"); return
                }
                var target = angles
                target[2] += point.yaw
                driving = true
                earlyReleaseSubmitted = true
                peripheral.writeValue(PalFlowStatusProbeFrame.rollFrame(target), for:ch, type:.withoutResponse)
                PalDockUSBTrace.record("flow_early_write", ["target_yaw_deg":point.yaw * deg])
                DispatchQueue.main.asyncAfter(deadline:.now()+0.06) { [weak self] in
                    guard let self, !self.finished else { return }
                    guard self.snapshotAllowed, self.cancellation?.isCancelled != true,
                          UIApplication.shared.applicationState == .active else {
                        self.finish(reason:"interrupted"); return
                    }
                    self.finish(reason:"early_release_submitted")
                }
                return
            }
            if let pulse {
                guard abs(angles[2])*deg < 120, abs(angles[1])*deg < 10, frame.level(tolerance:0.07) else {
                    finish(reason:"speed_origin_unsafe"); return
                }
                startPulse(pulse, peripheral, ch, angles)
                return
            }
        }
        guard let origin else { return }
        let roll = (angles[0] - origin[0]) * deg
        let phone = atan2(sin(gravityStart - gravity), cos(gravityStart - gravity)) * deg
        let pitch = (angles[1] - origin[1]) * deg
        let yaw = (angles[2] - origin[2]) * deg
        peakRate = max(peakRate, abs(rate.z) * deg)
        let sample: [String: Any] = ["step": leg, "state": "roll_sample", "roll_deg": -phone,
                                     "roll_deg_s": -rate.z * deg, "t_ms": Int((now - motionStarted) * 1000),
                                     "flow_setpoint_deg": roll, "phone_deg": phone,
                                     "pitch_delta_deg": pitch, "yaw_delta_deg": yaw, "ms": Int(now * 1000)]
        PalDockUSBTrace.record("flow_roll", sample)
        onSample?(sample)
        if driving {
            let point = offsets[leg - 1]
            let previous = leg == 1 ? PalDockSequence.FlowPoint() : offsets[leg - 2]
            let target = point.roll * deg
            let elapsed = now - legStart
            func onPath(_ actual: Double, _ from: Double, _ to: Double) -> Bool {
                ((min(from,to) * deg - 4)...(max(from,to) * deg + 4)).contains(actual)
            }
            guard max(abs(roll), abs(phone)) <= 41.5,
                  onPath(pitch, previous.pitch, point.pitch), (pulse != nil ? abs(yaw) <= 19 : onPath(yaw, previous.yaw, point.yaw)) else {
                finish(reason: "roll_deviation"); return
            }
            let blend = point.blend && leg < offsets.count && abs(target) >= 2
            let epsilon = blend ? min(1.2, abs(target) * 0.06) : (target == 0 ? 0.35 : min(0.35, abs(target)/2))
            let otherAxes = abs(pitch - point.pitch * deg) < 0.65 && abs(yaw - point.yaw * deg) < 0.65
            let atTarget = elapsed >= (blend ? 0.12 : 0.35) && (blend || quiet) && otherAxes
                && abs(roll - target) < 0.35 && abs(phone + target) < epsilon
            let dwellReady = dwellWindow.observe(atTarget:atTarget,now:now,duration:point.dwell)
            if atTarget {
                if point.dwell > 0 {
                    if !dwellReady {
                        guard elapsed <= 3.0 + point.dwell else { finish(reason:"roll_unconfirmed"); return }
                        requestFeedback(peripheral, ch)
                        return
                    }
                    if leg < offsets.count && !peripheral.canSendWriteWithoutResponse {
                        requestFeedback(peripheral,ch); return
                    }
                    PalDockUSBTrace.record("flow_dwell", [
                        "step":leg, "target_roll_deg":target, "requested_dwell_s":point.dwell,
                        "verified_dwell_s":now - (dwellWindow.began ?? now), "roll_deg":-phone,
                        "roll_deg_s":-rate.z * deg
                    ])
                }
                if leg < offsets.count && !peripheral.canSendWriteWithoutResponse {
                    requestFeedback(peripheral,ch); return
                }
                rollLog.append(sample)
                if leg == offsets.count { finish(reason: "roll_returned"); return }
            } else if !missedTarget, target != 0, now - legStart >= 1.15, quiet,
                      abs(phone + roll) < 0.5, abs(roll - target) > 1 {
                // A finite setpoint can saturate before the requested angle. Never push farther.
                guard peripheral.canSendWriteWithoutResponse else { requestFeedback(peripheral,ch); return }
                missedTarget = true
                rollLog.append(sample)
                PalDockUSBTrace.record("roll_short_return", sample)
                leg = offsets.count - 1
            } else if now - legStart > 3.0 + point.dwell {
                finish(reason: "roll_unconfirmed"); return
            } else {
                requestFeedback(peripheral, ch)
                return
            }
        }
        guard peripheral.canSendWriteWithoutResponse else { requestFeedback(peripheral,ch); return }
        var target = origin
        dwellWindow.reset()
        target[0] += offsets[leg].roll
        target[1] += offsets[leg].pitch
        target[2] += offsets[leg].yaw
        driving = true
        legStart = now
        leg += 1
        PalDockUSBTrace.record("flow_command", [
            "step":leg, "target_roll_deg":offsets[leg-1].roll * deg,
            "target_pitch_deg":offsets[leg-1].pitch * deg, "target_yaw_deg":offsets[leg-1].yaw * deg,
            "requested_dwell_s":offsets[leg-1].dwell
        ])
        peripheral.writeValue(PalFlowStatusProbeFrame.rollFrame(target), for: ch, type: .withoutResponse)
        requestFeedback(peripheral, ch)
    }

    // Only one pending angle read per encoder sample. Status/heartbeat may
    // share the link, but cannot consume every available credit before the
    // angle request. A motor write is never queued or repeated here.
    private var pendingFeedbackCount: Int?
    private var lastStatusQuery = -Double.infinity
    private var lastFeedbackHeartbeat = -Double.infinity
    private func flushFeedback(_ peripheral: CBPeripheral, _ ch: CBCharacteristic) {
        guard !finished, rolling, pendingFeedbackCount == feedbackCount,
              snapshotAllowed, cancellation?.isCancelled != true,
              UIApplication.shared.applicationState == .active,
              peripheral.state == .connected, peripheral.canSendWriteWithoutResponse else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastStatus > 0.85, now - lastStatusQuery > 0.5 {
            lastStatusQuery = now
            peripheral.writeValue(PalFlowStatusProbeFrame.request, for:ch,type:.withoutResponse)
            PalDockUSBTrace.record("flow_read_status", ["step":leg])
        }
        // If the status frame used the last credit, keep the angle pending;
        // peripheralIsReady or the bounded read retry will send it next.
        guard peripheral.canSendWriteWithoutResponse else { return }
        pendingFeedbackCount = nil
        peripheral.writeValue(PalFlowStatusProbeFrame.anglesRequest, for:ch,type:.withoutResponse)
        PalDockUSBTrace.record("flow_read_angles", ["step":leg])
        if peripheral.canSendWriteWithoutResponse, now - lastFeedbackHeartbeat > 0.9 {
            lastFeedbackHeartbeat = now
            let ms = UInt64(Date().timeIntervalSince1970 * 1000)
            peripheral.writeValue(PalFlowStatusProbeFrame.heartbeat(nowMS:ms),for:ch,type:.withoutResponse)
        }
    }

    private func requestFeedback(_ peripheral: CBPeripheral, _ ch: CBCharacteristic) {
        let count = feedbackCount
        func attempt(_ probe: PalFlowAdvertisementProbe) {
            guard !probe.finished, probe.rolling, probe.feedbackCount == count else { return }
            guard probe.snapshotAllowed, probe.cancellation?.isCancelled != true,
                  peripheral.state == .connected,
                  UIApplication.shared.applicationState == .active else { probe.finish(reason:"interrupted"); return }
            probe.pendingFeedbackCount = count
            probe.flushFeedback(peripheral,ch)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.065) { [weak self] in
            if let self { attempt(self) }
        }
        // Dropped notification or temporary credits: retry read frames only.
        for delay in [0.22,0.40,0.62] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
                guard let self, !self.finished, self.feedbackCount == count else { return }
                PalDockUSBTrace.record("roll_read_retry", ["delay":delay])
                attempt(self)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.85) { [weak self] in
            guard let self, !self.finished, self.feedbackCount == count else { return }
            self.finish(reason:"roll_feedback_timeout")
        }
    }
    private var feedbackCount = 0

    private var isSnapshot = false
    private var includeKnownRaw = false
    private var snapshotStatus: [String: Any]?
    private var snapshotAngles: [String: Double]?
    private var statusHex: String?
    private var anglesHex: String?
    private var anglesRequested = false
    private var readConsent: (() -> Bool)?
    private var snapshotAllowed: Bool { !isSnapshot || readConsent?() == true }
    private var isCommand: Bool { commandTarget != nil || isSnapshot }
    private var commandReply: ((CommandResult) -> Void)?
    private var completionResult: CommandResult?
    private var cancellation: MuseDockCommandCancellation?

    private var targetForRun: Bool? { commandTarget ?? Self.targetLandscape }
    private var wantsGATT: Bool { isCommand || flag("--pal-flow-gatt-describe") }
    private var wantsStatus: Bool { isCommand || flag("--pal-flow-gatt-status") }
    private var wantsStatusSession: Bool { isCommand || flag("--pal-flow-gatt-status-session") }
    private func flag(_ value: String) -> Bool { ProcessInfo.processInfo.arguments.contains(value) }

    func startCommand(landscape: Bool, cancellation: MuseDockCommandCancellation?,
                      reply: @escaping (CommandResult) -> Void) {
        commandTarget = landscape
        commandReply = reply
        self.cancellation = cancellation
        guard cancellation?.isCancelled != true else { abortCommand(); return }
        cancellation?.onCancel { [weak self] in DispatchQueue.main.async { self?.abortCommand() } }
        startIfRequested()
    }

    func startSnapshot(includeRaw: Bool, offsets: [PalDockSequence.FlowPoint]? = nil, recenter: Bool = false, consent: @escaping () -> Bool, cancellation: MuseDockCommandCancellation?,
                       reply: @escaping (CommandResult) -> Void) {
        self.offsets = offsets
        recentering = recenter
        isSnapshot = true
        includeKnownRaw = includeRaw
        self.cancellation = cancellation
        commandReply = reply
        readConsent = consent
        guard cancellation?.isCancelled != true else { abortCommand(); return }
        cancellation?.onCancel { [weak self] in DispatchQueue.main.async { self?.abortCommand() } }
        startIfRequested()
    }

    func revokeSnapshot() {
        guard isSnapshot else { return }
        finish(reason: "dock_telemetry_not_allowed")
    }

    func abortCommand() {
        guard isCommand else { return }
        if completionResult == nil { completionResult = .init(success: false, value: ["error": "interrupted"]) }
        finish(reason: "interrupted")
    }
    private static let service = CBUUID(string: "3366")
    private static let characteristic = CBUUID(string: "2726")
    private var seenFlows: [UUID:CBPeripheral] = [:]
    var activeDockID: UUID?
    private var rememberedVendorKey: String? {
        activeDockID.map { "PalFlowVerifiedVendor." + $0.uuidString }
    }
    private var rememberedVendorID: UUID? {
        guard let key = rememberedVendorKey, let value = UserDefaults.standard.string(forKey: key) else { return nil }
        return UUID(uuidString: value)
    }
    private var mayRememberVendor = false
    private func rememberVerifiedVendor(_ peripheral: CBPeripheral) {
        guard mayRememberVendor, let key = rememberedVendorKey else { return }
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: key)
        PalDockUSBTrace.record("flow_vendor_identity_verified", ["remembered": true])
    }
    var activeDockName: String?
    private static let batteryService = CBUUID(string: "180F")
    private static let hidService = CBUUID(string: "1812")
    private var manager: CBCentralManager?
    private var started = false
    private var finished = false
    private var scanning = false
    private var observations = 0
    private var gattTarget: CBPeripheral?
    private var gattAttempted = false
    private var statusRequested = false
    private var handshakeStarted = false
    private var handshakeAcked = false
    private var handshakeStepsSent = false
    private var statusCharacteristic: CBCharacteristic?
    private var statusRows = 0
    private var decodeFailures = 0
    private var motion: CMMotionManager?
    private var safeSourceStatuses = 0
    private var toggleSent = false
    private var vendorLandscape = false
    private var settledTargetSince: TimeInterval?
    private var resultRecorded = false
    static var targetLandscape: Bool? {
        let args = ProcessInfo.processInfo.arguments
        let landscape = args.contains("--pal-flow-landscape-once")
        let portrait = args.contains("--pal-flow-portrait-once")
        guard landscape != portrait else { return nil }
        return landscape
    }
    static var requestsOrientationChange: Bool { targetLandscape != nil }
    static var requestsTrackingPause: Bool {
        requestsOrientationChange || ProcessInfo.processInfo.arguments.contains("--pal-flow-pause-dock-tracking")
    }
    private static var exactAdvertisedName: String? {
        ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--pal-flow-exact-name=") })
            .map { String($0.dropFirst("--pal-flow-exact-name=".count)) }
    }

    func startIfRequested() {
        let labRequested = flag("--pal-flow-ble-observe") && flag("--pal-dock-usb-trace")
        guard isCommand || labRequested else { return }
        guard snapshotAllowed else { finish(reason: "dock_telemetry_not_allowed"); return }
        guard UIApplication.shared.applicationState == .active, !started else { abortCommand(); return }
        started = true
        if targetForRun != nil || rolling {
            let sensor = CMMotionManager()
            guard sensor.isDeviceMotionAvailable else {
                PalDockUSBTrace.record("flow_orientation_refused", ["reason": "no_motion_sensor"])
                finish(reason: "no_motion_sensor")
                return
            }
            motion = sensor
            sensor.deviceMotionUpdateInterval = rolling ? 0.01 : 0.05
            sensor.startDeviceMotionUpdates()
        }
        PalDockUSBTrace.record("flow_ble_probe_requested", [
            "mode": ProcessInfo.processInfo.arguments.contains("--pal-flow-gatt-status") ? "one_status_request" :
                (ProcessInfo.processInfo.arguments.contains("--pal-flow-gatt-describe")
                    ? "connected_gatt_metadata" : "advertisements_only")
        ])
        manager = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: false
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
            if self?.driving != true { self?.finish(reason: "deadline") }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !finished else { return }
        PalDockUSBTrace.record("flow_ble_probe_state", ["state": central.state.rawValue])
        guard central.state == .poweredOn, !scanning else { return }
        scanning = true
        sampleConnected(central, phase: "before_scan")
        central.scanForPeripherals(withServices: isCommand ? nil : [Self.service], options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
        PalDockUSBTrace.record("flow_ble_probe_start", ["scan_s": 12, "service": "3366"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak central] in
            guard let self, let central else { return }
            self.sampleConnected(central, phase: "mid_scan")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak central] in
            guard let self, let central else { return }
            self.sampleConnected(central, phase: "end_scan")
            if !self.driving && !self.gattAttempted { self.finish(reason: "flow_not_discovered") }
        }
    }

    private func sampleConnected(_ central: CBCentralManager, phase: String) {
        guard !finished, central.state == .poweredOn,
              UIApplication.shared.applicationState == .active else { return }
        guard snapshotAllowed else { finish(reason: "dock_telemetry_not_allowed"); return }
        func flowCount(_ service: CBUUID) -> Int {
            central.retrieveConnectedPeripherals(withServices: [service]).filter {
                $0.name?.localizedCaseInsensitiveContains("Flow 2 Pro") == true
            }.count
        }
        let ptz = central.retrieveConnectedPeripherals(withServices: [Self.service])
        PalDockUSBTrace.record("flow_ble_probe_connected", [
            "phase": phase, "ptz_candidates": ptz.count,
            "ptz_named_flow": ptz.filter { $0.name?.localizedCaseInsensitiveContains("Flow 2 Pro") == true }.count,
            "battery_named_flow": flowCount(Self.batteryService),
            "hid_named_flow": flowCount(Self.hidService)
        ])
        guard wantsGATT, !gattAttempted else { return }
        // iOS may retain the active dock under its battery or HID service
        // without caching 3366. Require one connected Flow and rediscover
        // both vendor UUIDs before any write. Never pick a nearby advertiser.
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.service, Self.batteryService, Self.hidService])
        let vendors = connected.filter { FlowBLEIdentity.isVendorName($0.name) }
        let matching = vendors.filter { FlowBLEIdentity.matches($0.name, dock: activeDockName) }
        if matching.count == 1, let candidate = matching.first {
            mayRememberVendor = true
            connectForProbe(candidate, using: central, phase: "paired_serial")
            return
        }
        if let id = rememberedVendorID,
           let candidate = central.retrievePeripherals(withIdentifiers: [id]).first,
           candidate.name == nil || FlowBLEIdentity.isVendorName(candidate.name) {
            mayRememberVendor = true
            connectForProbe(candidate, using: central, phase: "verified_vendor_uuid")
            return
        }
        if let id = activeDockID, let known = central.retrievePeripherals(withIdentifiers:[id]).first,
           FlowBLEIdentity.isVendorName(known.name) {
            mayRememberVendor = true
            connectForProbe(known, using: central, phase: "active_dock_uuid")
            return
        }
        // Preserve the proven single-connected-vendor path. Do not remember a
        // candidate whose serial contradicts the currently paired dock.
        guard vendors.count == 1, let candidate = vendors.first,
              Self.exactAdvertisedName == nil || candidate.name == Self.exactAdvertisedName,
              FlowBLEIdentity.serial(activeDockName) == nil || FlowBLEIdentity.matches(candidate.name, dock: activeDockName) else { return }
        mayRememberVendor = activeDockID != nil
        connectForProbe(candidate, using: central, phase: phase)
    }

    private func connectForProbe(_ candidate: CBPeripheral, using central: CBCentralManager, phase: String) {
        guard !gattAttempted else { return }
        gattAttempted = true
        gattTarget = candidate
        candidate.delegate = self
        PalDockUSBTrace.record("flow_gatt_probe_start", ["phase": phase])
        central.connect(candidate, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === gattTarget, !finished,
              UIApplication.shared.applicationState == .active else { return }
        PalDockUSBTrace.record("flow_gatt_probe_connected", [:])
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === gattTarget, !finished else { return }
        PalDockUSBTrace.record("flow_gatt_probe_failed", ["stage": "connect",
                                                           "code": error.map { ($0 as NSError).code } as Any? ?? NSNull()])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === gattTarget, !finished,
              UIApplication.shared.applicationState == .active else { return }
        let service = peripheral.services?.first { $0.uuid == Self.service }
        PalDockUSBTrace.record("flow_gatt_probe_services", ["ptz_found": service != nil, "error": error != nil])
        if let service, error == nil { peripheral.discoverCharacteristics([Self.characteristic], for: service) }
        else { finish(reason: "flow_service_unavailable") }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === gattTarget, !finished, service.uuid == Self.service,
              UIApplication.shared.applicationState == .active else { return }
        let descriptor = service.characteristics?.first { $0.uuid == Self.characteristic }
        let properties = descriptor?.properties ?? []
        PalDockUSBTrace.record("flow_gatt_probe_characteristic", [
            "found": descriptor != nil, "error": error != nil,
            "can_write": properties.contains(.write), "can_write_without_response": properties.contains(.writeWithoutResponse),
            "can_notify": properties.contains(.notify), "can_indicate": properties.contains(.indicate)
        ])
        if wantsStatus,
           error == nil, let descriptor, properties.contains(.write),
           properties.contains(.indicate) || properties.contains(.notify) {
            peripheral.setNotifyValue(true, for: descriptor)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === gattTarget, !finished,
              UIApplication.shared.applicationState == .active,
              characteristic.uuid == Self.characteristic,
              wantsStatus else { return }
        PalDockUSBTrace.record("flow_gatt_subscription", ["active": characteristic.isNotifying, "error": error != nil])
        guard snapshotAllowed else { finish(reason: "dock_telemetry_not_allowed"); return }
        guard error == nil, characteristic.isNotifying, !statusRequested else { return }
        guard wantsStatusSession else {
            requestStatus(peripheral, characteristic, viaSession: false)
            return
        }
        guard !handshakeStarted, characteristic.properties.contains(.writeWithoutResponse),
              peripheral.canSendWriteWithoutResponse else { return }
        handshakeStarted = true
        statusCharacteristic = characteristic
        peripheral.writeValue(PalFlowStatusProbeFrame.handshake0, for: characteristic, type: .withoutResponse)
        PalDockUSBTrace.record("flow_gatt_handshake", ["step": 0])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak peripheral] in
            guard let self, let peripheral, peripheral === self.gattTarget, !self.finished,
                  UIApplication.shared.applicationState == .active, peripheral.canSendWriteWithoutResponse else { return }
            guard self.snapshotAllowed else { self.finish(reason: "dock_telemetry_not_allowed"); return }
            self.handshakeStepsSent = true
            peripheral.writeValue(PalFlowStatusProbeFrame.handshake1, for: characteristic, type: .withoutResponse)
            PalDockUSBTrace.record("flow_gatt_handshake", ["step": 1])
            self.requestStatusIfSessionReady(peripheral)
        }
    }

    private func requestStatusIfSessionReady(_ peripheral: CBPeripheral) {
        guard handshakeAcked, handshakeStepsSent, let characteristic = statusCharacteristic,
              !statusRequested, peripheral.canSendWriteWithoutResponse else { return }
        requestStatus(peripheral, characteristic, viaSession: true)
    }

    private func requestStatus(_ peripheral: CBPeripheral, _ characteristic: CBCharacteristic, viaSession: Bool) {
        guard !finished, !statusRequested, peripheral === gattTarget,
              UIApplication.shared.applicationState == .active else { return }
        guard snapshotAllowed else { finish(reason: "dock_telemetry_not_allowed"); return }
        statusRequested = true
        if viaSession {
            let now = UInt64(Date().timeIntervalSince1970 * 1_000)
            peripheral.writeValue(PalFlowStatusProbeFrame.heartbeat(nowMS: now), for: characteristic, type: .withoutResponse)
        }
        PalDockUSBTrace.record("flow_gatt_status_request", ["purpose": "read_status", "count": 1, "via_session": viaSession])
        peripheral.writeValue(PalFlowStatusProbeFrame.request, for: characteristic, type: viaSession ? .withoutResponse : .withResponse)
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === gattTarget, !finished else { return }
        requestStatusIfSessionReady(peripheral)
        if let ch = statusCharacteristic { flushFeedback(peripheral,ch) }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === gattTarget, !finished, characteristic.uuid == Self.characteristic else { return }
        PalDockUSBTrace.record("flow_gatt_status_write_ack", ["ok": error == nil])
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === gattTarget, !finished, characteristic.uuid == Self.characteristic,
              UIApplication.shared.applicationState == .active,
              error == nil, let value = characteristic.value, statusRows < 8 else { return }
        if handshakeStarted, PalFlowStatusProbeFrame.isHandshakeACK(value) {
            handshakeAcked = true
            PalDockUSBTrace.record("flow_gatt_handshake_ack", [:])
            requestStatusIfSessionReady(peripheral)
            return
        }
        if isSnapshot {
            guard snapshotAllowed else { finish(reason: "dock_telemetry_not_allowed"); return }
            guard statusRequested else { return }
            if let fields = PalFlowStatusProbeFrame.statusFields(value) {
                if rolling {
                    guard let status = PalFlowStatusProbeFrame.parse(value), status.mounted,
                          !status.unsafe, status.battery > 10, fields["yaw_at_limit"] as? Bool == false,
                          (recentering || fields["pitch_at_limit"] as? Bool == false) else {
                        finish(reason: recentering ? "center_unsafe" : "roll_unsafe"); return
                    }
                    guard rollingLandscape == nil || rollingLandscape == status.landscape else {
                        finish(reason:"roll_orientation_changed"); return
                    }
                    rollingLandscape = status.landscape
                    lastStatus = ProcessInfo.processInfo.systemUptime
                    PalDockUSBTrace.record("roll_status", ["time":lastStatus,"landscape":status.landscape])
                }
                if snapshotStatus == nil {
                    snapshotStatus = fields
                    if includeKnownRaw { statusHex = value.map { String(format: "%02x", $0) }.joined() }
                }
                if !anglesRequested, peripheral.canSendWriteWithoutResponse {
                    anglesRequested = true
                    peripheral.writeValue(PalFlowStatusProbeFrame.anglesRequest, for: characteristic, type: .withoutResponse)
                }
            } else if anglesRequested, let angles = PalFlowStatusProbeFrame.parseAngles(value) {
                if snapshotStatus != nil && handshakeAcked && feedbackCount == 0 && snapshotAngles == nil {
                    rememberVerifiedVendor(peripheral)
                }
                if rolling {
                    feedbackCount += 1
                    rollSample(angles, peripheral, characteristic)
                    return
                }
                snapshotAngles = ["roll": angles[0], "pitch": angles[1], "yaw": angles[2]]
                if includeKnownRaw { anglesHex = value.map { String(format: "%02x", $0) }.joined() }
                finish(reason: "snapshot_complete")
            }
            return
        }
        guard let status = PalFlowStatusProbeFrame.parse(value) else {
            if decodeFailures < 4 {
                decodeFailures += 1
                PalDockUSBTrace.record("flow_gatt_other_indication", ["byte_count": value.count])
            }
            return
        }
        statusRows += 1
        PalDockUSBTrace.record("flow_gatt_status", [
            "after_query_queued": statusRequested, "landscape": status.landscape, "mounted": status.mounted,
            "battery_percent": Int(status.battery), "mode_raw": Int(status.mode), "stall": status.stall
        ])
        if targetForRun != nil {
            considerOrientationCommand(status, peripheral: peripheral, characteristic: characteristic)
        }
    }

    private func motionPose() -> (String, Double, Double, Double, Double)? {
        guard let sample = motion?.deviceMotion,
              abs(ProcessInfo.processInfo.systemUptime - sample.timestamp) < 0.4 else { return nil }
        let g = sample.gravity
        let rate = sample.rotationRate
        let speed = sqrt(rate.x * rate.x + rate.y * rate.y + rate.z * rate.z)
        guard [g.x, g.y, g.z, speed].allSatisfy({ $0.isFinite }) else { return nil }
        let pose = abs(g.y) > 0.73 && abs(g.x) < 0.48 ? "portrait" :
            (abs(g.x) > 0.73 && abs(g.y) < 0.48 ? "landscape" : "uncertain")
        return (pose, g.x, g.y, g.z, speed)
    }

    private func observeOrientationVerification() {
        guard !finished, toggleSent, !resultRecorded, let target = targetForRun,
              UIApplication.shared.applicationState == .active else { return }
        let targetPose = target ? "landscape" : "portrait"
        let now = ProcessInfo.processInfo.systemUptime
        if let (pose, x, y, z, speed) = motionPose() {
            PalDockUSBTrace.record("flow_orientation_physical", [
                "pose": pose, "gravity_x": x, "gravity_y": y, "gravity_z": z, "rotation_rad_s": speed
            ])
            if pose == targetPose && speed < 0.16 {
                if let since = settledTargetSince, now - since >= 0.45,
                   commandTarget == nil || vendorLandscape == target {
                    resultRecorded = true
                    completionResult = .init(success: true, value: ["orientation": targetPose,
                        "changed": true, "physical_confirmation": true])
                    PalDockUSBTrace.record("flow_orientation_verified", ["vendor_landscape": vendorLandscape,
                        "physical_pose": pose, "target": targetPose, "vendor_matches_target": vendorLandscape == target])
                    return
                }
                if settledTargetSince == nil { settledTargetSince = now }
            } else { settledTargetSince = nil }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.observeOrientationVerification()
        }
    }

    private func considerOrientationCommand(_ status: PalFlowStatusProbeFrame.Status, peripheral: CBPeripheral,
                                          characteristic: CBCharacteristic) {
        guard statusRequested, handshakeAcked, handshakeStepsSent, let target = targetForRun,
              cancellation?.isCancelled != true else { return }
        let targetPose = target ? "landscape" : "portrait"
        let sourcePose = target ? "portrait" : "landscape"
        vendorLandscape = status.landscape
        if toggleSent || resultRecorded { return }
        guard status.mounted, !status.unsafe, let (pose, x, y, z, speed) = motionPose() else {
            safeSourceStatuses = 0
            return
        }
        if status.landscape == target, pose == targetPose, speed < 0.16 {
            resultRecorded = true
            completionResult = .init(success: true, value: ["orientation": targetPose,
                "changed": false, "physical_confirmation": true])
            PalDockUSBTrace.record("flow_orientation_already_target", ["target": targetPose])
            return
        }
        guard status.landscape != target, pose == sourcePose, speed < 0.16 else {
            safeSourceStatuses = 0
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--pal-flow-orientation-check-only") {
            resultRecorded = true
            PalDockUSBTrace.record("flow_orientation_check_mismatch", ["found": pose, "target": targetPose])
            return
        }
        safeSourceStatuses += 1
        guard safeSourceStatuses >= 2, peripheral.canSendWriteWithoutResponse else { return }
        toggleSent = true
        PalDockUSBTrace.record("flow_orientation_command_once", ["gravity_x": x, "gravity_y": y, "gravity_z": z,
                                                             "before": pose, "target": targetPose, "rotation_rad_s": speed])
        peripheral.writeValue(PalFlowStatusProbeFrame.toggle, for: characteristic, type: .withoutResponse)
        observeOrientationVerification()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning, !finished, UIApplication.shared.applicationState == .active else { return }
        observations += 1
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        PalDockUSBTrace.record("flow_ble_probe_advertisement", [
            "flow2pro_name": name.localizedCaseInsensitiveContains("Flow 2 Pro"),
            "dock_name": name.localizedCaseInsensitiveContains("Dock"),
            "connectable": advertisementData[CBAdvertisementDataIsConnectable] as? Bool as Any? ?? NSNull(),
            "rssi_dbm": RSSI.intValue
        ])
        let names: [String] = [name,peripheral.name ?? ""].filter { FlowBLEIdentity.isVendorName($0) }
        let matches = names.contains { FlowBLEIdentity.matches($0, dock: activeDockName) }
        if isCommand, !names.isEmpty, !gattAttempted,
           (advertisementData[CBAdvertisementDataIsConnectable] as? Bool) == true {
            seenFlows[peripheral.identifier] = peripheral
            PalDockUSBTrace.record("flow_candidate", ["count":seenFlows.count,"same_name":matches,
                "same_id":peripheral.identifier == activeDockID, "active_name_length":activeDockName?.count ?? 0])
            if isSnapshot && !rolling && seenFlows.count == 1 {
                DispatchQueue.main.asyncAfter(deadline:.now()+1.2) { [weak self] in
                    guard let self, !self.finished, !self.gattAttempted, self.seenFlows.count == 1,
                          self.snapshotAllowed, UIApplication.shared.applicationState == .active else { return }
                    self.connectForProbe(peripheral, using: central, phase:"single_flow_read_only")
                }
            }
        }
        if isCommand, !gattAttempted, !names.isEmpty,
           (peripheral.identifier == activeDockID || peripheral.identifier == rememberedVendorID || matches),
           (advertisementData[CBAdvertisementDataIsConnectable] as? Bool) == true {
            mayRememberVendor = true
            connectForProbe(peripheral, using: central, phase: "active_dock_match")
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--pal-flow-gatt-status-session"),
           ProcessInfo.processInfo.arguments.contains("--pal-flow-pause-dock-tracking"),
           !Self.requestsOrientationChange, let expectedName = Self.exactAdvertisedName,
           name == expectedName, expectedName.hasPrefix("Flow 2 Pro "),
           (advertisementData[CBAdvertisementDataIsConnectable] as? Bool) == true {
            connectForProbe(peripheral, using: central, phase: "advertisement_exact_match")
        }
    }

    private func finish(reason: String) {
        guard !finished else { return }
        if driving, reason != "early_release_submitted", let p = gattTarget, let ch = statusCharacteristic, p.state == .connected {
            p.writeValue(PalFlowStatusProbeFrame.rollFrame(nil), for: ch, type: .withoutResponse)
        }
        finished = true
        motion?.stopDeviceMotionUpdates()
        motion = nil
        if Self.requestsOrientationChange, !resultRecorded {
            PalDockUSBTrace.record("flow_orientation_not_verified", [
                "command_sent": toggleSent, "vendor_landscape": vendorLandscape, "source_prechecks": safeSourceStatuses
            ])
        }
        manager?.stopScan()
        if let gattTarget {
            gattTarget.delegate = nil
            manager?.cancelPeripheralConnection(gattTarget)
        }
        gattTarget = nil
        statusCharacteristic = nil
        PalDockUSBTrace.record("flow_ble_probe_end", [
            "reason": reason, "scan_started": scanning, "observations": observations,
            "status_requested": statusRequested, "status_rows": statusRows, "handshake_ack": handshakeAcked,
            "state": manager?.state.rawValue as Any? ?? NSNull()
        ])
        manager = nil
        let reply = commandReply
        commandReply = nil
        if isSnapshot, (!snapshotAllowed || cancellation?.isCancelled == true) {
            reply?(.init(success: false, value: ["error": cancellation?.isCancelled == true ? "interrupted" : "dock_telemetry_not_allowed"]))
            return
        }
        if earlyReleaseLab && reason == "early_release_submitted" {
            reply?(.init(success:true,value:["source":"insta360_ptz_ble","accepted":true,
                "command_sent":true,"physical_verified":false,"early_release":true]))
            return
        }
        if recentering {
            let verified = reason == "center_verified"
            var result: [String: Any] = ["source": "insta360_ptz_ble", "centered": verified,
                                        "command_sent": driving, "log": rollLog]
            if !verified { result["error"] = reason }
            reply?(.init(success: verified, value: result))
            return
        }
        if rolling {
            let returned = reason == "roll_returned"
            let verifiedPulse = pulse?.verifiedMotion(minimum: speedMin, maximum: speedMax) ?? true
            let ok = returned && !missedTarget && verifiedPulse
            var result: [String: Any] = ["source": "insta360_ptz_ble", "returned": returned,
                                         "command_sent": driving, "log": rollLog]
            if pulse != nil {
                result["peak_deg_s"] = speedPeak
                result["travel_deg"] = speedTravel
                result["sign_changed"] = speedMin < -1 && speedMax > 1
                result["speed_samples"] = speedSamples
                result["observed_motion"] = speedPeak > 1
            }
            result["peak_roll_deg_s"] = peakRate
            if motionStarted > 0 { result["motor_ms"] = Int((ProcessInfo.processInfo.systemUptime - motionStarted) * 1000) }
            if !ok {
                result["error"] = returned
                    ? (!verifiedPulse ? "speed_motion_unconfirmed" : "roll_target_unreachable")
                    : reason
            }
            PalDockUSBTrace.record("flow_result", result)
            reply?(.init(success: ok, value: result))
            return
        }
        if isSnapshot, let snapshotStatus {
            var value: [String: Any] = ["source": "insta360_ptz_ble", "status": snapshotStatus,
                "angles_available": snapshotAngles != nil, "angle_reference": "relative_to_gimbal_center", "angle_unit": "rad"]
            if let snapshotAngles { value["angles"] = snapshotAngles }
            if includeKnownRaw {
                var raw: [String: String] = [:]
                raw["status_frame_hex"] = statusHex
                raw["angles_frame_hex"] = anglesHex
                value["known_response_frames"] = raw
            }
            reply?(.init(success: true, value: value))
            return
        }
        if isSnapshot {
            reply?(.init(success:false, value:["error":reason, "command_sent":false, "flow_candidates":seenFlows.count]))
            return
        }
        let failure = toggleSent ? "orientation_unconfirmed_do_not_retry" :
            (reason == "no_motion_sensor" ? reason : (gattAttempted ? "orientation_precheck_failed" : "flow_control_channel_unavailable"))
        reply?(completionResult ?? .init(success: false, value: ["error": failure, "command_sent": toggleSent]))
    }
}
#endif

/// Owns the DockKit accessory while the app is on screen: follows the user with the front camera,
/// reports presence for the waiting policy, turns the stand button into a call toggle, and answers
/// avatar reactions with the stand's own character motions. Nothing runs without a docked stand,
/// so phones and pads without one keep their exact current behavior.
#if canImport(DockKit)
@available(iOS 17.0, *)
final class MuseDockController: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    var onConnection: ((Bool) -> Void)?
    var onPresence: ((Int, String?) -> Void)?
    var onButton: (() -> Void)?
    var onExpression: ((String) -> Void)?

    private var accessory: DockAccessory?
    private var stateTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var batteryTask: Task<Void, Never>?
    private var running = false
    private var lastBatteryReport: String?
    private var trackErrorReported = false

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "MuseGadgetLegacy.dock.camera")
    private let metadataOutput = AVCaptureMetadataOutput()
    private var cameraConfigured = false
    private var followLock = PalFollowLock()
    private let followIMU = CMMotionManager()
    private var followWatch: Task<Void, Never>?
    private var lastFaceCommand = -Double.infinity
    private var faceDriveActive = false
    private var faceTaskID = 0

    private func startFollowWatch() {
        if !followIMU.isDeviceMotionActive, followIMU.isDeviceMotionAvailable {
            followIMU.deviceMotionUpdateInterval = 0.04
            followIMU.startDeviceMotionUpdates()
        }
        guard followWatch == nil else { return }
        followWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
                guard let self else { return }
                if self.trackingFrames, self.clock - self.lastFaceCommand > 0.25 {
                    self.brakeFollow("face_timeout")
                }
            }
        }
    }

    private func brakeFollow(_ reason: String) {
        guard faceDriveActive, let dock = accessory else { return }
        faceDriveActive = false
        lastFaceCommand = -.infinity
        followLock = PalFollowLock()
        let previous = trackingTask
        faceTaskID &+= 1
        let token = generation
        trackingTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.generation == token, self.accessory == dock else { return }
            defer { if self.generation == token { self.trackingTask = nil } }
            do {
                try await dock.setAngularVelocity(Vector3D(x: 0, y: 0, z: 0))
                self.motionEvent("follow_braked", action: reason)
            } catch { self.reportInfo("follow brake failed") }
        }
    }
    private var lastTrackSent = Date.distantPast
    private var lastMotion = -Double.infinity
    private var lastButton = Date.distantPast

    // All accessory state and motion decisions live on the main actor. Only AV capture
    // configuration and metadata extraction run on sessionQueue.
    private var depthReader: PalDepthReader?
    private var scene = PalScene()
    private var places = [String: MuseDockPose]()
    private var lastSeen: MuseDockPose?
    private var lastSeenAt = -Double.infinity
    private var frameAt = -Double.infinity
    private var frameSerial = 0
    private var frameCount = 0
    private var lastSearch = -Double.infinity
    private var awaitingReturn = false
    private var searching = false
    private var cancelSearch = false
    private var sweepVisionToken: UUID?
    private var sweepSamples = 0
    private var sweepMaxLatency = 0.0
    private var sweepPrevious: SweepFrame?
    private var sweepConfirmed: SweepFrame?
    private struct SweepFrame {
        let at: Double
        let box: CGRect
        let face: Bool
    }
    // Local search is independent of the user's permission to share telemetry.
    private let sweepVisionQueue = DispatchQueue(label: "PalAgain.dock.searchVision", qos: .userInitiated)
    private var sweepCameraToken: UUID? // read and written on sessionQueue only
    private var sweepVisionBusy = false
    private var lastSweepFrame = -Double.infinity
    private var waiting = false
    private var subjectTask: Task<Void, Never>?
    private typealias FocusTarget = (id: UUID, x: Double, speech: Double?, gaze: Double?)
    private var targets: [FocusTarget] = []
    private var targetsAt = -Double.infinity
    private let heartbeat = AVCaptureVideoDataOutput()
    // Only on sessionQueue.
    private var lastFrameCheck = -Double.infinity
    private let visionQueue = DispatchQueue(label: "PalAgain.dock.vision", qos: .utility)
    private var visionCameraRotation: AVCaptureDevice.RotationCoordinator?
    private var visionCameraToken: UUID?
    private var visionBusy = false
    private var lastPersonFrame = -Double.infinity
    private var lastVisionFrame = -Double.infinity
    // Used on the main queue to reject a result queued before consent was revoked.
    private var visionConsentToken: UUID?
    private var handoffFaceAt = -Double.infinity // main queue only
    private var attentionAnchor: PalAttentionAnchor?
    // Only enabled after the user explicitly enables DockKit in settings.
    // Explicit Hold remains respected, including across app restarts.
    private var diagnosticLaunch: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--turn-lab=") ||
            $0.hasPrefix("--pal-flow-") || $0.hasPrefix("--pal-belkin-") })
        #else
        false
        #endif
    }
    private var defaultFollow: Bool {
        guard !diagnosticLaunch else { return false }
        return (UserDefaults.standard.object(forKey: "palDockPrefersFollow") as? Bool ?? true)
            && AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }
    private var lastFaceMetadata = -Double.infinity
    private var frameFaces = 0
    private var motionTask: Task<Void, Never>?
    private var trackingTask: Task<Void, Never>?
    private var position: Vector3D?
    private var rest = PalDockRest()
    private var faultReason: String?
    private var motionFault: Bool { faultReason != nil }
    private func latchFault(_ reason: String) {
        faultReason = reason
        followAfterReconnect = false
        #if DEBUG
        velocityLease?.cancel()
        #endif
        rest = PalDockRest()
        reportInfo("hold fault " + reason)
    }
    private var frozenRateSince: Double?
    private var priorVelocity: Vector3D?
    private var motionLog: [[String: Any]] = []
    private var motionSerial = 0
    private var sampleNumber = 0
    private var sampledAt = -Double.infinity
    private var generation = 0
    private var ready = false
    private var buttonEnabled = false
    private var busy = false
    private var activeCommand: MuseDockCommandCancellation?
    private var operationTask: Task<Void, Never>?
    private var tunedMotionActive = false
    private var asyncSequenceRunning = false
    private var autonomousMoving = false
    private var lastMovingLogAt = -Double.infinity
    private var activeSequenceStep: Int?
    private var activeSequenceBegan: Double?
    var onMode: ((Bool, Bool) -> Void)?
    // Reconnection is a transport event, not a user request to turn
    // tracking off. Preserve an explicitly active follow session while idle.
    private var followAfterReconnect = false
    private var gaze: MuseDockGaze = .fixed {
        didSet {
            if gaze == .fixed { awaitingReturn = false; scene.suspend() }
            if oldValue != gaze {
                let modeLabel = gaze == .fixed ? "hold" : gaze == .follow ? "follow" : "gesture"
                if !tunedMotionActive {
                    motionEvent(modeLabel)
                } else {
                    scene.note(modeLabel, at: clock)
                }
            }
            onMode?(ready, gaze == .fixed)
        }
    }
    private var clock: Double { ProcessInfo.processInfo.systemUptime }
    private var following: Bool { !motionFault && gaze.allowsFaceUpdate(at: clock, busy: busy, ready: ready) }
    // Keep the motor reservation during a tracking interval inside a route.
    private var trackingFrames: Bool {
        !motionFault && (following || (activeSequenceStep != nil && ready && gaze == .follow && tunedMotionActive))
    }
    private var moveProgress: Progress?
    private var lastAction = "none"
    private var lastResult = "none"
    private var lastTrackingUpdate = -Double.infinity
    private var lastReaction: String?
    private var batteryLow: Bool?
    var onDisconnect: (() -> Void)?
    #if DEBUG
    private var orientationProbe: PalFlowAdvertisementProbe?
    private var velocityLease: DockVelocityLease?
    private var rollNeedsRest = false
    private var rollFailed = false
    private var allowLevelRecovery = false
    private var restoreHoldAfterOrientation = true
    private var initialReferencePending = true
    private var reconnectUntil = 0.0
    private var pendingCenter = false
    private var delayedCenterPossible = false
    private var queueIDs: [UUID] = []
    private var drainingQueue = false
    private var flowReports: [[String:Any]] = []
    // Unlike DockKit's per-connection motion sequence, this ledger survives
    // the expected disconnect/reconnect during a vendor transaction.
    private var flowJobs: [[String:Any]] = []
    private func recordFlowJob(_ id: String, phase: String, result: CommandResult? = nil) {
        var row: [String:Any] = ["job_id":id, "phase":phase, "time":Date().timeIntervalSince1970]
        if let result {
            row["ok"] = result.success
            for key in ["returned","command_sent","error","tracking_ready","requested_finish","dockkit_reconnecting","recovery"] {
                row[key] = result.value[key]
            }
        }
        flowJobs.removeAll { $0["job_id"] as? String == id }
        flowJobs = Array((flowJobs + [row]).suffix(16))
        recordDockFeedback("flow_job", row)
    }
    private var flowOwner: UUID?
    private var verifyingFlow: Bool { orientationProbe != nil || clock < reconnectUntil && (!ready || busy || rollNeedsRest) }

    private func deferDuringFlow(_ cancel: MuseDockCommandCancellation?, _ done: @escaping (CommandResult) -> Void,
                                 action: @escaping () -> Void) -> Bool {
        guard !drainingQueue && (verifyingFlow || !queueIDs.isEmpty) else { return false }
        let id = UUID(), until = clock + 23
        queueIDs.append(id)
        Task { @MainActor in
            defer { queueIDs.removeAll { $0 == id } }
            while running && clock < until && queueIDs.contains(id) && cancel?.isCancelled != true {
                if let dock = accessory, let owner = flowOwner, dock.identifier.uuid != owner { break }
                if let reason = faultReason, ready, !busy, orientationProbe == nil {
                    done(failure(reason)); return
                }
                if queueIDs.first == id, ready, !busy, !verifyingFlow {
                    queueIDs.removeFirst()
                    drainingQueue = true
                    action()
                    drainingQueue = false
                    return
                }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            done(failure(clock >= until ? "dock_reconnect_timeout" : "interrupted"))
        }
        return true
    }
    #endif

    private var telemetry = PalDockTelemetry()
    private var liveTelemetry = PalDockLiveTelemetry()
    #if DEBUG
    private var monitorTask: Task<Void, Never>?
    private let standIMU = CMMotionManager()
    private var lastHealthState = ""
    private var lastHealthWrite = -Double.infinity
    private var lastHealthTick = -Double.infinity
    private var lastGravity: CMAcceleration?

    private func updateMonitor() {
        monitorTask?.cancel()
        monitorTask = nil
        standIMU.stopDeviceMotionUpdates()
        lastGravity = nil
        lastHealthState = ""
        lastHealthTick = -.infinity
        guard running, liveTelemetry.enabled else { return }
        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, self?.running == true, self?.liveTelemetry.enabled == true {
                self?.sampleHealth()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func sampleHealth(_ edge: String? = nil) {
        guard liveTelemetry.enabled else { return }
        let now = clock
        let active = UIApplication.shared.applicationState == .active
        if accessory != nil && active && running {
            if !standIMU.isDeviceMotionActive && standIMU.isDeviceMotionAvailable &&
                CMMotionActivityManager.authorizationStatus() == .authorized {
                standIMU.deviceMotionUpdateInterval = 0.2
                standIMU.startDeviceMotionUpdates()
            }
        } else if standIMU.isDeviceMotionActive { standIMU.stopDeviceMotionUpdates() }
        let error = telemetry.motion?.error != nil
        let ended = telemetry.streams[.motion] == .ended
        let state = PalStandHealth.state(connected: accessory != nil, ready: ready, tracking: following || searching,
                                         motionAge: now - sampledAt, frameAge: now - frameAt,
                                         motionError: error, ended: ended)
        var row: [String: Any] = [
            "state": state, "connected": accessory != nil, "ready": ready, "button": buttonEnabled,
            "busy": busy, "motion_error": error, "motion_ended": ended,
            "app_state": UIApplication.shared.applicationState.rawValue,
            "system_tracking": DockAccessoryManager.shared.isSystemTrackingEnabled,
            "thermal": ProcessInfo.processInfo.thermalState.rawValue,
            "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled
        ]
        if let batteryLow { row["battery_low"] = batteryLow }
        if sampledAt.isFinite { row["motion_age_s"] = now - sampledAt }
        if frameAt.isFinite { row["frame_age_s"] = now - frameAt }
        if lastHealthTick.isFinite { row["gap_s"] = now - lastHealthTick }
        if let p = position, now - sampledAt < 3 {
            row["pitch_rad"] = PalDockUSBTrace.finite(p.x)
            row["yaw_rad"] = PalDockUSBTrace.finite(p.y)
            row["roll_rad"] = PalDockUSBTrace.finite(p.z)
        }
        var tilt = false
        if standIMU.isDeviceMotionActive, let sample = standIMU.deviceMotion,
           (0...1).contains(now - sample.timestamp) {
            let g = sample.gravity
            row["imu_age_s"] = now - sample.timestamp
            row["gravity_x"] = g.x
            row["gravity_y"] = g.y
            row["gravity_z"] = g.z
            row["imu_pitch_rad"] = sample.attitude.pitch
            row["imu_roll_rad"] = sample.attitude.roll
            if let prev = lastGravity {
                tilt = g.x * prev.x + g.y * prev.y + g.z * prev.z < 0.966
            }
            lastGravity = g
        } else { lastGravity = nil }
        recordDockFeedback("stand_health", row)
        if edge != nil || lastHealthState != state || tilt || now - lastHealthWrite >= 15 || now - lastHealthTick > 3 {
            row["edge"] = edge ?? (tilt ? "tilt_change" : "sample")
            row["uptime_s"] = now
            if let bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
                MuseDockLog.write("health " + String(decoding: bytes, as: UTF8.self))
            }
            lastHealthWrite = now
        }
        lastHealthState = state
        lastHealthTick = now
    }
    #endif

    func setLiveTelemetryEnabled(_ enabled: Bool) {
        let wasEnabled = liveTelemetry.enabled
        liveTelemetry.setEnabled(enabled)
        #if DEBUG
        if !enabled { flowReports.removeAll(); orientationProbe?.revokeSnapshot() }
        if enabled != wasEnabled { updateMonitor() }
        #endif
        guard enabled != wasEnabled else { return }
        let token = enabled ? UUID() : nil
        visionConsentToken = token
        telemetry.visionFaces = nil
        telemetry.streams[.vision] = enabled ? .waiting : .paused
        sessionQueue.async { [weak self] in
            self?.visionCameraToken = token
            self?.lastVisionFrame = -.infinity
        }
        guard enabled else { return }
        if let dock = accessory {
            liveTelemetry.record("connection", payload: [
                "state": "Docked", "tracking_button_enabled": buttonEnabled, "snapshot": true,
                "model": dock.hardwareModel.map { $0 as Any } ?? NSNull(),
                "firmware": dock.firmwareVersion.map { $0 as Any } ?? NSNull()
            ], now: clock)
            if let limits = try? dock.limits {
                liveTelemetry.record("limits", payload: [
                    "yaw": Self.limitTrace(limits.yaw), "pitch": Self.limitTrace(limits.pitch),
                    "roll": Self.limitTrace(limits.roll), "snapshot": true
                ], now: clock)
            }
        }
        for battery in telemetry.batteries.values {
            liveTelemetry.record("battery", payload: [
                "name": battery.name, "level": battery.level.map { $0 as Any } ?? NSNull(),
                "low": battery.low, "charge_state": String(describing: battery.charge),
                "snapshot": true, "sample_uptime_s": battery.receivedAtUptime
            ], now: clock)
        }
    }

    private func recordDockFeedback(_ kind: String, _ payload: @autoclosure () -> [String: Any]) {
        PalDockUSBTrace.record(kind, payload())
        guard liveTelemetry.enabled else { return }
        liveTelemetry.record(kind, payload: payload(), now: clock)
    }

    func noteMuseDockCommand(_ name: String, request: [String: Any]) {
        guard liveTelemetry.enabled else { return }
        let keys: Set<String> = ["direction", "name", "degrees", "duration_s", "speed_deg_s", "target", "finish"]
        var filtered = request.filter { keys.contains($0.key) }
        if let steps = request["steps"] as? [[String: Any]] { filtered["step_count"] = steps.count }
        liveTelemetry.record("motion_intent", payload: [
            "command": name, "request": filtered
        ], now: clock)
    }

    func noteMuseDockResult(_ name: String, result: CommandResult) {
        guard liveTelemetry.enabled else { return }
        let keys: Set<String> = ["error", "result", "observed", "delta_deg", "requested_offsets_deg",
                                 "measured_offsets_deg", "applied_leg_seconds", "stopping", "orientation", "changed",
                                 "physical_confirmation", "tracking_ready", "completed_legs", "elapsed_ms",
                                 "failed_step", "mode"]
        liveTelemetry.record("motion_result", payload: [
            "command": name, "ok": result.success,
            "outcome": result.value.filter { keys.contains($0.key) }
        ], now: clock)
    }


    func telemetrySnapshot() -> PalDockTelemetry {
        var snapshot = telemetry
        if let dock = accessory {
            snapshot.configuration = .init(
                systemTrackingEnabled: DockAccessoryManager.shared.isSystemTrackingEnabled,
                framingMode: String(describing: dock.framingMode),
                regionOfInterest: dock.regionOfInterest
            )
        }
        return snapshot
    }

    private func telemetryFailure(_ error: Error) -> PalDockTelemetry.Availability {
        if let failure = error as? DockKitError, failure == .notSupportedByDevice || failure == .notSupported {
            return .unsupported
        }
        return .failed(error.localizedDescription)
    }


    private static func limitTrace(_ value: DockAccessory.Limits.Limit?) -> Any {
        guard let value else { return NSNull() }
        return ["lower_rad": PalDockUSBTrace.finite(value.positionRange.lowerBound),
                "upper_rad": PalDockUSBTrace.finite(value.positionRange.upperBound),
                "max_rad_s": PalDockUSBTrace.finite(value.maximumSpeed)]
    }

    private static func xyzTrace(_ vector: Vector3D) -> [String: Any] {
        ["x": PalDockUSBTrace.finite(vector.x), "y": PalDockUSBTrace.finite(vector.y), "z": PalDockUSBTrace.finite(vector.z)]
    }

    private static func rectTrace(_ rect: CGRect) -> [String: Any] {
        ["x": PalDockUSBTrace.finite(Double(rect.origin.x)), "y": PalDockUSBTrace.finite(Double(rect.origin.y)),
         "width": PalDockUSBTrace.finite(Double(rect.width)), "height": PalDockUSBTrace.finite(Double(rect.height))]
    }

    private static func errorTrace(_ error: Error?) -> Any {
        guard let error else { return NSNull() }
        let e = error as NSError
        return ["domain": e.domain, "code": e.code, "description": e.localizedDescription]
    }

    @available(iOS 18.0, *)
    private static func subjectsTrace(_ state: DockAccessory.TrackingState) -> [[String: Any]] {
        func optional(_ n: Double?) -> Any {
            guard let n else { return NSNull() }
            return PalDockUSBTrace.finite(n)
        }
        return state.trackedSubjects.map { subject in
            switch subject {
            case .person(let person):
                return ["type": "person", "rect": rectTrace(person.rect),
                        "rank": person.saliencyRank.map { $0 as Any } ?? NSNull(),
                        "speaking_confidence": optional(person.speakingConfidence),
                        "looking_confidence": optional(person.lookingAtCameraConfidence)]
            case .object(let object):
                return ["type": "object", "rect": rectTrace(object.rect),
                        "rank": object.saliencyRank.map { $0 as Any } ?? NSNull()]
            @unknown default: return ["type": "unknown"]
            }
        }
    }

    func start() {
        guard !running else { return }
        running = true
        followAfterReconnect = defaultFollow
        #if DEBUG
        updateMonitor()
        PalBelkinBLEInventory.shared.startIfRequested()
        #endif
        PalDockUSBTrace.record("subscribe", ["stream": "connection"])
        telemetry.streams[.connection] = .waiting
        reportInfo("listening")
        stateTask = Task { @MainActor [weak self] in
            do {
                #if DEBUG
                var landscapeLabTrackingPaused = false
                #endif
                for await event in try DockAccessoryManager.shared.accessoryStateChanges {
                    guard let self, self.running, !Task.isCancelled else { return }
                    self.onConnection?(event.state == .docked)
                    self.recordDockFeedback("connection", [
                        "state": String(describing: event.state), "tracking_button_enabled": event.trackingButtonEnabled,
                        "model": event.accessory?.hardwareModel.map { $0 as Any } ?? NSNull(),
                        "firmware": event.accessory?.firmwareVersion.map { $0 as Any } ?? NSNull(),
                        "category": event.accessory.map { String(describing: $0.identifier.category) as Any } ?? NSNull(),
                        "system_tracking_enabled": DockAccessoryManager.shared.isSystemTrackingEnabled
                    ])
                    self.telemetry.streams[.connection] = .receiving
                    guard event.state == .docked, let dock = event.accessory else {
                        #if DEBUG
                        self.sampleHealth("will_undock")
                        #endif
                        let wasControlling = self.accessory != nil
                        self.disconnect()
                        #if DEBUG
                        if wasControlling && !self.rollNeedsRest && self.orientationProbe == nil && !PalFlowAdvertisementProbe.requestsTrackingPause {
                            try? await DockAccessoryManager.shared.setSystemTrackingEnabled(true)
                        }
                        #else
                        if wasControlling { try? await DockAccessoryManager.shared.setSystemTrackingEnabled(true) }
                        #endif
                        #if DEBUG
                        PalBelkinBLEInventory.shared.noteUndocked()
                        #endif
                        self.reportInfo("undocked")
                        continue
                    }
                    if self.accessory != dock {
                        self.disconnect()
                        self.accessory = dock
                        self.telemetry.identity = .init(
                            id: dock.identifier.uuid, category: String(describing: dock.identifier.category),
                            name: dock.identifier.name, model: dock.hardwareModel, firmware: dock.firmwareVersion
                        )
                        self.reportInfo("model=\(dock.hardwareModel ?? "?") firmware=\(dock.firmwareVersion ?? "?")")
                        self.subscribeToBattery(of: dock)
                        self.subscribeToEvents(of: dock)
                        if !event.trackingButtonEnabled {
                            self.observeMotion(dock)
                        }
                    }
                    #if DEBUG
                    if PalFlowAdvertisementProbe.requestsTrackingPause {
                        if !landscapeLabTrackingPaused,
                           dock.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true {
                            landscapeLabTrackingPaused = true
                            do {
                                try await DockAccessoryManager.shared.setSystemTrackingEnabled(false)
                                guard self.running, self.accessory == dock, !Task.isCancelled else { return }
                                PalDockUSBTrace.record("flow_tracking_pause_confirmed", [
                                    "system_tracking_enabled": DockAccessoryManager.shared.isSystemTrackingEnabled,
                                    "app_tracking_started": false
                                ])
                                PalFlowAdvertisementProbe.shared.startIfRequested()
                            } catch {
                                PalDockUSBTrace.record("flow_orientation_refused", ["reason": "cannot_pause_system_tracking"])
                            }
                        }
                        // Never start the Pal Again camera or send DockKit motor commands in this bench run.
                        continue
                    }
                    PalBelkinBLEInventory.shared.noteDock(id: dock.identifier.uuid, model: dock.hardwareModel)
                    if dock.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true {
                        PalFlowAdvertisementProbe.shared.startIfRequested()
                    }
                    #endif
                    self.telemetry.docked = true
                    self.telemetry.trackingButtonEnabled = event.trackingButtonEnabled
                    self.buttonEnabled = event.trackingButtonEnabled
                    self.reportInfo("trackingButton=\(self.buttonEnabled)")
                    #if DEBUG
                    if self.orientationProbe != nil { continue }
                    #endif
                    guard self.buttonEnabled else {
                        self.pause()
                        continue
                    }
                    guard !self.ready else { continue }
                    await self.activateTracking(for: dock)
                }
                if !Task.isCancelled {
                    self?.onConnection?(false)
                    self?.telemetry.streams[.connection] = .ended
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.onConnection?(false)
                self.recordDockFeedback("stream_error", ["stream": "connection", "error": Self.errorTrace(error)])
                self.telemetry.streams[.connection] = self.telemetryFailure(error)
                self.reportInfo("state: \(error.localizedDescription)")
            }
        }
    }

    private func activateTracking(for dock: DockAccessory) async {
        do {
            try await DockAccessoryManager.shared.setSystemTrackingEnabled(false)
            guard running, !Task.isCancelled, accessory == dock, buttonEnabled else { return }
            #if DEBUG
            guard orientationProbe == nil else { return }
            let holdRequested = restoreHoldAfterOrientation && !followAfterReconnect
            restoreHoldAfterOrientation = true
            #else
            let holdRequested = !followAfterReconnect
            #endif
            followAfterReconnect = false
            // A dock can remain connected with its physical tracking button off.
            // Subscribe again in the new active tracking session instead of using
            // the stream that went silent while the stand was paused.
            observeMotion(dock)
            ready = true
            gaze = .fixed
            scene.note("ready", at: clock)
            subscribeToSubjects(dock)
            #if DEBUG
            if rollNeedsRest, let flowOwner, flowOwner != dock.identifier.uuid {
                queueIDs.removeAll()
                pendingCenter = false
                latchFault("dock_changed")
                return
            }
            if rollFailed && !delayedCenterPossible {
                latchFault(pendingCenter ? "center_unconfirmed" : "roll_unconfirmed")
                pendingCenter = false
                if allowLevelRecovery {
                    allowLevelRecovery = false
                    recoverAtRest(.hold, cancellation: nil, checkLevel: true) { _ in }
                }
                return
            }
            let initial = initialReferencePending
            initialReferencePending = false
            let needsVerification = rollNeedsRest || !holdRequested || (initial && !motionFault)
            #else
            let initial = false
            let needsVerification = !holdRequested
            #endif
            if needsVerification {
                recoverAtRest(holdRequested ? .hold : .follow, cancellation: nil, activation: initial && diagnosticLaunch) { [weak self] result in
                    self?.reportInfo(result.success ? "rest verified" : "recovery held")
                }
            }
        } catch { reportInfo("tracking setup: \(error.localizedDescription)") }
    }

    #if DEBUG
    private func flowTransaction(target: String?, recenter: Bool = false, offsets: [PalDockSequence.FlowPoint]? = nil, pulse: FlowPulse? = nil, earlyReleaseLab: Bool = false, resume: Bool? = nil, includeRaw: Bool = false, cancellation: MuseDockCommandCancellation?,
                                 _ done: @escaping (CommandResult) -> Void) {
        if let target, target != "portrait" && target != "landscape" { done(failure("invalid_orientation")); return }
        if target == nil, !liveTelemetry.enabled { done(failure("dock_telemetry_not_allowed")); return }
        guard orientationProbe == nil, !busy, !searching else { done(failure("dock_busy")); return }
        guard running, ready, buttonEnabled, let accessory,
              accessory.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true else {
            done(failure("flow_2_pro_required")); return
        }
        guard UIApplication.shared.applicationState == .active, cancellation?.isCancelled != true else {
            done(failure("interrupted")); return
        }
        let probe = PalFlowAdvertisementProbe()
        probe.pulse = pulse
        probe.earlyReleaseLab = earlyReleaseLab
        probe.activeDockID = accessory.identifier.uuid
        probe.activeDockName = accessory.identifier.name
        probe.onSample = { [weak self] row in
            guard let self, self.liveTelemetry.enabled else { return }
            self.liveTelemetry.record("flow_sample", payload:row, now:self.clock)
        }
        orientationProbe = probe
        followAfterReconnect = false
        flowOwner = accessory.identifier.uuid
        restoreHoldAfterOrientation = !(resume ?? (gaze != .fixed))
        pause()
        Task { @MainActor [weak self, weak probe] in
            guard let self, let probe, self.orientationProbe === probe else {
                done(.init(success: false, value: ["error": "interrupted"]))
                return
            }
            func finish(_ result: CommandResult) {
                guard self.orientationProbe === probe else { done(result); return }
                if self.liveTelemetry.enabled {
                    var row = result.value.filter { ["command_sent","motor_ms","peak_deg_s","peak_roll_deg_s","sign_changed","travel_deg","returned","error","angles","observed_motion"].contains($0.key) }
                    row["time"] = Date().timeIntervalSince1970
                    row["action"] = pulse != nil ? "pulse" : recenter ? "center" : offsets != nil ? "sequence" : "read"
                    row["ok"] = result.success
                    row["rates"] = pulse?.rates
                    self.flowReports = Array((self.flowReports + [row]).suffix(24))
                }
                if offsets != nil || recenter {
                    // Discovery/permission failures never moved a motor. Do not
                    // invent a new roll fault or clear a previous real one.
                    let sent = result.value["command_sent"] as? Bool ?? true
                    if sent {
                        self.rollNeedsRest = true
                        self.rollFailed = !result.success
                    }
                    let failure = result.value["error"] as? String ?? ""
                    self.allowLevelRecovery = !recenter && ["roll_unconfirmed", "roll_feedback_timeout", "roll_feedback_unavailable"].contains(failure)
                        && result.value["command_sent"] as? Bool == true
                    if !result.success { self.restoreHoldAfterOrientation = true }
                }
                self.reconnectUntil = self.clock + 22
                self.pendingCenter = recenter && result.value["command_sent"] as? Bool == true
                self.delayedCenterPossible = recenter && result.value["command_sent"] as? Bool == true &&
                    ["center_unconfirmed", "roll_feedback_timeout", "roll_feedback_unavailable"].contains(result.value["error"] as? String ?? "")
                self.orientationProbe = nil
                Task { @MainActor in
                    if self.running, let dock = self.accessory, self.buttonEnabled, !self.ready {
                        await self.activateTracking(for: dock)
                    }
                    if target == nil, !self.liveTelemetry.enabled {
                        done(.init(success: false, value: ["error": "dock_telemetry_not_allowed"]))
                        return
                    }
                    if recenter && (result.success || self.delayedCenterPossible) {
                        let until = self.clock + 20
                        while self.running, self.pendingCenter, self.clock < until, cancellation?.isCancelled != true {
                            try? await Task.sleep(nanoseconds: 50_000_000)
                        }
                        guard self.liveTelemetry.enabled, cancellation?.isCancelled != true else {
                            done(self.failure("interrupted")); return
                        }
                        var verified = result.value
                        let ok = self.ready && !self.pendingCenter && !self.rollNeedsRest && !self.motionFault
                        verified["centered"] = ok
                        verified["tracking_ready"] = ok
                        verified["mode"] = self.following ? "follow" : "hold"
                        verified["error"] = ok ? nil : (self.faultReason ?? "center_unconfirmed")
                        if let pose = self.freshPose {
                            verified["yaw_deg"] = pose.yaw * 180 / .pi
                            verified["pitch_deg"] = pose.pitch * 180 / .pi
                        }
                        done(.init(success: ok, value: verified))
                        return
                    }
                    var value = result.value
                    value["tracking_ready"] = self.ready && !self.rollNeedsRest && !self.motionFault && !self.busy
                    if offsets != nil || recenter { value["recovery"] = result.success ? "verify_rest" : "hold" }
                    if offsets != nil || recenter {
                        value["dockkit_reconnecting"] = !self.ready
                        value["requested_finish"] = resume == true ? "follow" : "hold"
                    }
                    done(.init(success: result.success, value: value))
                }
            }
            guard self.running, cancellation?.isCancelled != true else {
                finish(.init(success: false, value: ["error": "interrupted"])); return
            }
            do {
                try await DockAccessoryManager.shared.setSystemTrackingEnabled(false)
                guard self.running, self.orientationProbe === probe, cancellation?.isCancelled != true,
                      UIApplication.shared.applicationState == .active,
                      !DockAccessoryManager.shared.isSystemTrackingEnabled else {
                    finish(.init(success: false, value: ["error": "tracking_pause_unavailable"])); return
                }
                if let target {
                    self.reportInfo("orientation request target=\(target)")
                    probe.startCommand(landscape: target == "landscape", cancellation: cancellation, reply: finish)
                } else {
                    self.reportInfo(recenter ? "flow recenter" : (offsets != nil ? "flow roll" : "flow snapshot request raw=\(includeRaw)"))
                    probe.startSnapshot(includeRaw: includeRaw, offsets: offsets, recenter: recenter, consent: { [weak self] in
                        self?.running == true && self?.liveTelemetry.enabled == true
                    }, cancellation: cancellation, reply: finish)
                }
            } catch {
                finish(.init(success: false, value: ["error": "tracking_pause_unavailable"]))
            }
        }
    }
    #endif

    #if DEBUG
    @MainActor @available(iOS 18, *)
    func debugFlowEarlyRelease() async -> CommandResult {
        guard gaze == .fixed, !motionFault, !busy, velocityLease == nil else {
            return failure("early_release_not_ready")
        }
        return await withCheckedContinuation { continuation in
            flowTransaction(target:nil, offsets:[.init(roll:0,pitch:0,yaw:5 * .pi / 180)],
                            earlyReleaseLab:true,resume:false,cancellation:nil) { result in
                continuation.resume(returning:result)
            }
        }
    }
    #endif

    private func pause() {
        #if DEBUG
        velocityLease?.cancel()
        if orientationProbe == nil, running, gaze == .follow, !busy, !motionFault {
            followAfterReconnect = true
        }
        #else
        if running, gaze == .follow, !busy, !motionFault { followAfterReconnect = true }
        #endif
        setSweepVision(nil)
        generation += 1
        activeCommand = nil
        operationTask?.cancel()
        operationTask = nil
        tunedMotionActive = false
        depthReader?.cancel()
        depthReader = nil
        activeSequenceStep = nil
        activeSequenceBegan = nil
        asyncSequenceRunning = false
        if ready { motionEvent("paused") }
        scene.suspend()
        searching = false
        subjectTask?.cancel()
        subjectTask = nil
        telemetry.tracking = nil
        if telemetry.streams[.subjects] != nil && telemetry.streams[.subjects] != .unsupported {
            telemetry.streams[.subjects] = .paused
        }
        targets = []
        lastSeen = nil
        ready = false
        awaitingReturn = false
        lastTrackingUpdate = -.infinity
        busy = false
        gaze = .fixed
        moveProgress?.cancel()
        moveProgress = nil
        trackingTask?.cancel()
        trackingTask = nil
        stopCamera()
        onDisconnect?()
    }

    private func disconnect() {
        pause()
        eventsTask?.cancel()
        eventsTask = nil
        faultReason = nil
        frozenRateSince = nil
        priorVelocity = nil
        places.removeAll()
        motionLog.removeAll()
        motionSerial = 0
        autonomousMoving = false
        lastMovingLogAt = -.infinity
        activeSequenceStep = nil
        activeSequenceBegan = nil
        asyncSequenceRunning = false
        motionTask?.cancel()
        motionTask = nil
        rest = PalDockRest()
        position = nil
        sampledAt = -.infinity
        buttonEnabled = false
        batteryTask?.cancel()
        batteryTask = nil
        lastBatteryReport = nil
        batteryLow = nil
        lastReaction = nil
        lastResult = "none"
        lastAction = "none"
        trackErrorReported = false
        accessory = nil
        telemetry.clearAccessory()
        liveTelemetry.clearFrame()
    }

    func stop() {
        running = false
        followAfterReconnect = false
        #if DEBUG
        queueIDs.removeAll()
        pendingCenter = false
        sampleHealth("controller_stop")
        updateMonitor()
        orientationProbe?.abortCommand()
        orientationProbe = nil
        restoreHoldAfterOrientation = true
        #endif
        stateTask?.cancel()
        stateTask = nil
        disconnect()
        telemetry.streams[.connection] = .paused
        Task { try? await DockAccessoryManager.shared.setSystemTrackingEnabled(true) }
    }

    private func observeMotion(_ dock: DockAccessory, retryCount: Int = 0) {
        let previousTask = motionTask
        previousTask?.cancel()
        rest = PalDockRest()
        position = nil
        sampledAt = -.infinity
        telemetry.motion = nil
        PalDockUSBTrace.record("subscribe", ["stream": "motion", "retry": retryCount])
        telemetry.streams[.motion] = .waiting
        telemetry.streams[.limits] = .waiting
        motionTask = Task { @MainActor [weak self] in
            if previousTask != nil {
                // Allow a cancelled motionStates iterator to unwind before opening a new stream on the same dock.
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            func mapLimit(_ value: DockAccessory.Limits.Limit?) -> PalDockTelemetry.Limit? {
                value.map { .init(radians: $0.positionRange, maximumRadiansPerSecond: $0.maximumSpeed) }
            }
            do {
                guard let self, !Task.isCancelled, self.accessory == dock else { return }
                let limits = try dock.limits
                self.recordDockFeedback("limits", ["yaw": Self.limitTrace(limits.yaw), "pitch": Self.limitTrace(limits.pitch),
                    "roll": Self.limitTrace(limits.roll), "framing": String(describing: dock.framingMode),
                    "region": Self.rectTrace(dock.regionOfInterest)])
                self.telemetry.limits = .init(yaw: mapLimit(limits.yaw), pitch: mapLimit(limits.pitch), roll: mapLimit(limits.roll))
                self.telemetry.streams[.limits] = .receiving
                self.reportInfo("limits yaw=\(String(describing: limits.yaw?.positionRange)) pitch=\(String(describing: limits.pitch?.positionRange))")
            } catch {
                guard let self, !Task.isCancelled, self.accessory == dock else { return }
                self.recordDockFeedback("stream_error", ["stream": "limits", "error": Self.errorTrace(error)])
                self.telemetry.streams[.limits] = self.telemetryFailure(error)
                self.reportInfo("limits: \(error.localizedDescription)")
            }
            if retryCount < 2 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self, self.running, self.ready, self.accessory == dock,
                          self.position == nil, self.telemetry.streams[.motion] == .waiting else { return }
                    self.reportInfo("motion stream silent; resubscribing (\(retryCount + 1))")
                    self.observeMotion(dock, retryCount: retryCount + 1)
                }
            }
            do {
                for await state in try dock.motionStates {
                    guard let self, !Task.isCancelled, self.accessory == dock else { return }
                    let receivedAt = self.clock
                    let p = state.angularPositions
                    let v = state.angularVelocities
                    self.recordDockFeedback("motion", [
                        "sdk_utc_epoch_s": PalDockUSBTrace.finite(state.timestamp),
                        "positions_rad": Self.xyzTrace(p), "velocities_rad_s": Self.xyzTrace(v),
                        "error": Self.errorTrace(state.error),
                        "camera_orientation": String(describing: Self.currentCameraOrientation()),
                        "interface_orientation": UIApplication.shared.connectedScenes
                            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?
                            .interfaceOrientation.rawValue ?? 0
                    ])
                    self.telemetry.motion = .init(
                        radians: .init(yaw: p.y, pitch: p.x, roll: p.z),
                        radiansPerSecond: .init(yaw: v.y, pitch: v.x, roll: v.z),
                        sourceTimestamp: state.timestamp, receivedAtUptime: receivedAt,
                        error: state.error?.localizedDescription
                    )
                    self.telemetry.streams[.motion] = .receiving
                    guard state.error == nil else { self.position = nil; self.rest = PalDockRest(); continue }
                    if self.following, let limits = self.telemetry.limits?.pitch,
                       !limits.radians.contains(p.x) || !p.y.isFinite {
                        self.gaze = .fixed
                        self.stopCamera()
                        self.latchFault("tracking_pose_invalid")
                        self.motionEvent("tracking_pose_invalid")
                    }
                    // Unwrap yaw continuously across ±180° / 360° firmware seams so return-to-home
                    // and saved places always unwind a corded stand in the exact reverse direction.
                    let unwrappedYaw: Double
                    if let prev = self.position?.y, prev.isFinite, p.y.isFinite {
                        let step = atan2(sin(p.y - prev), cos(p.y - prev))
                        unwrappedYaw = prev + step
                    } else {
                        unwrappedYaw = p.y
                    }
                    let unwrapped = Vector3D(x: p.x, y: unwrappedYaw, z: p.z)
                    if let prior = self.priorVelocity, let point = self.position,
                       max(abs(v.x), abs(v.y)) > 0.15, prior.x == v.x, prior.y == v.y,
                       abs(point.y - unwrappedYaw) < 0.003, abs(point.x - p.x) < 0.003 {
                        if self.frozenRateSince == nil { self.frozenRateSince = self.sampledAt }
                        if receivedAt - (self.frozenRateSince ?? receivedAt) >= 0.65 && !self.motionFault {
                            self.latchFault("inconsistent_motion")
                            self.moveProgress?.cancel()
                            self.gaze = .fixed
                            self.stopCamera()
                            self.motionEvent("inconsistent_motion")
                        }
                    } else { self.frozenRateSince = nil }
                    self.priorVelocity = v
                    self.rest.update(.init(pitch: unwrapped.x, yaw: unwrapped.y), pitchRate: v.x, yawRate: v.y,
                                     at: receivedAt, source: state.timestamp)
                    if self.position == nil { self.reportInfo("motion available") }
                    self.sampleNumber &+= 1
                    self.position = unwrapped
                    self.sampledAt = receivedAt
                    // Autonomous 1 Hz-while-moving + edge-only-at-rest motion journal:
                    // records 1 snapshot/s only while motors are moving and stays completely silent at rest.
                    guard !self.motionFault else { continue }
                    let speedDegS = max(abs(v.x), abs(v.y)) * 180 / .pi
                    if self.tunedMotionActive {
                        if speedDegS >= 4.0, receivedAt - self.lastMovingLogAt >= 1.0 {
                            self.lastMovingLogAt = receivedAt
                            self.motionEvent("moving", step: self.activeSequenceStep, since: self.activeSequenceBegan)
                        }
                    } else if speedDegS >= 4.5 {
                        if !self.autonomousMoving {
                            self.autonomousMoving = true
                            self.lastMovingLogAt = receivedAt
                            self.motionEvent("follow_moving")
                        } else if receivedAt - self.lastMovingLogAt >= 1.0 {
                            self.lastMovingLogAt = receivedAt
                            self.motionEvent("moving")
                        }
                    } else if self.autonomousMoving, speedDegS <= 1.5 {
                        self.autonomousMoving = false
                        self.motionEvent("settled")
                    }
                }
                if let self, !Task.isCancelled, self.accessory == dock { self.telemetry.streams[.motion] = .ended }
            } catch {
                guard let self, !Task.isCancelled, self.accessory == dock else { return }
                self.recordDockFeedback("stream_error", ["stream": "motion", "error": Self.errorTrace(error)])
                self.telemetry.streams[.motion] = self.telemetryFailure(error)
                self.reportInfo("motion: \(error.localizedDescription)")
            }
        }
    }

    func liveReply() -> [String: Any]? {
        let now = clock
        guard running, var frame = liveTelemetry.liveFrame(now: now) else { return nil }
        #if DEBUG
        if verifyingFlow {
            frame["mode"] = orientationProbe != nil ? "ble" : "reconnecting"
            frame["ready"] = false
            frame["queue_depth"] = queueIDs.count
            return frame
        }
        #endif
        guard accessory != nil else { return nil }
        frame["mode"] = !ready ? "inactive" : busy ? "moving" : following ? "follow" : "hold"
        frame["following"] = trackingFrames
        frame["tracking_button"] = buttonEnabled
        frame["latest_seq"] = motionSerial
        frame["step"] = activeSequenceStep
        frame["last_result"] = lastResult
        frame["model"] = telemetry.identity?.model
        frame["firmware"] = telemetry.identity?.firmware
        frame["events"] = Array(motionLog.suffix(4))
        if let battery = telemetry.batteries.values.first {
            frame["battery"] = battery.level
            frame["charge"] = String(describing: battery.charge)
        }
        if let faultReason { frame["fault"] = faultReason }
        if let m = telemetry.motion, m.error == nil, let position, now - sampledAt < 1.5 {
            frame["age_ms"] = Int(max(0, now - sampledAt) * 1000)
            for (axis, angle, rate) in [("yaw", position.y, m.radiansPerSecond.yaw),
                                        ("pitch", position.x, m.radiansPerSecond.pitch),
                                        ("roll", position.z, m.radiansPerSecond.roll)] {
                if angle.isFinite { frame[axis + "_deg"] = (angle * 1800 / .pi).rounded() / 10 }
                if let rate { frame[axis + "_deg_s"] = (rate * 1800 / .pi).rounded() / 10 }
            }
        } else { frame["pose_unavailable"] = true }
        return frame
    }

    func status(sinceSeq: Int? = nil) -> [String: Any] {
        var data: [String: Any] = ["connected": accessory != nil, "ready": ready,
                                  "tracking_button": buttonEnabled, "last_action": lastAction,
                                  "mode": !ready ? "inactive" : busy ? "moving" : following ? "follow" : gaze == .fixed ? "hold" : "gesture"]
        data["enabled"] = running
        #if DEBUG
        data["queue_depth"] = queueIDs.count
        if !flowJobs.isEmpty { data["flow_jobs"] = Array(flowJobs.suffix(6)) }
        data["flow_reconnecting"] = verifyingFlow
        if verifyingFlow || rollNeedsRest { data["ready"] = false }
        if let axis = telemetry.limits?.pitch {
            let lower = MuseDockPose(pitch:axis.radians.lowerBound, yaw:0).buffered(axis.radians)
            let upper = MuseDockPose(pitch:axis.radians.upperBound, yaw:0).buffered(axis.radians)
            if lower.pitch.isFinite && upper.pitch.isFinite {
                data["safe_pitch_deg"] = [lower.pitch * 180 / .pi, upper.pitch * 180 / .pi]
            }
        }
        #endif
        if let faultReason {
            data["ready"] = false
            data["motion_error"] = faultReason
            data["recovery"] = "dock.look hold or follow checks fresh stand and phone rest before clearing. Never replay automatically."
        }
        data["last_result"] = lastResult
        data["station_reference_deg"] = ["yaw":0, "pitch":0, "roll":0]
        if let anchor = attentionAnchor, let pose = freshPose,
           following, anchor.usable(now: clock, current: pose) {
            data["attention_reference"] = ["valid":true, "kind":"centered_face_bearing",
                "age_ms":Int((clock-anchor.time)*1000),
                "yaw_deg":anchor.pose.yaw*180 / .pi, "pitch_deg":anchor.pose.pitch*180 / .pi] as [String:Any]
        } else {
            data["attention_reference"] = ["valid":false, "kind":"unknown"]
        }
        data["scene"] = scene.read(at: clock)
        data["tracking_camera"] = PalPhoneSensors.trackingCamera(age: clock - frameAt)
        data["searching"] = searching
        if awaitingReturn && following { data["mode"] = "waiting" }
        data["places"] = places.keys.sorted()
        if !places.isEmpty {
            data["places_deg"] = Dictionary(uniqueKeysWithValues: places.map { key, pose in
                (key, [
                    "yaw_deg": (pose.yaw * 1800 / .pi).rounded() / 10,
                    "pitch_deg": (pose.pitch * 1800 / .pi).rounded() / 10
                ])
            })
        }
        if let dock = accessory {
            data["framing_mode"] = String(describing: dock.framingMode)
            let r = dock.regionOfInterest
            data["roi"] = ["x": Double(r.origin.x), "y": Double(r.origin.y),
                           "width": Double(r.width), "height": Double(r.height)]
        }
        if let lastSeen {
            data["last_face"] = ["age_s":clock - lastSeenAt,"yaw_deg":lastSeen.yaw * 180 / .pi,"pitch_deg":lastSeen.pitch * 180 / .pi]
        }
        if following && clock - targetsAt < 1.5 {
            data["subjects"] = targets.map { target -> [String: Any] in
                var summary: [String: Any] = ["x":target.x]
                if let speech = target.speech, speech.isFinite { summary["speech_confidence"] = speech }
                if let gaze = target.gaze, gaze.isFinite { summary["gaze_confidence"] = gaze }
                return summary
            }
        }
        data["follow_available"] = ready && AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if let batteryLow { data["low_battery"] = batteryLow }
        if let lastReaction { data["last_reaction"] = lastReaction }
        if let dock = accessory, let limits = try? dock.limits {
            data["yaw_supported"] = limits.yaw != nil
            data["pitch_supported"] = limits.pitch != nil
            data["roll_supported"] = limits.roll != nil
            var limitsDeg: [String: Any] = [:]
            if let y = limits.yaw {
                limitsDeg["yaw_max_deg_s"] = (y.maximumSpeed * 1800 / .pi).rounded() / 10
                if abs(y.positionRange.lowerBound) < 10_000 && abs(y.positionRange.upperBound) < 10_000 {
                    limitsDeg["yaw_range_deg"] = [y.positionRange.lowerBound * 180 / .pi, y.positionRange.upperBound * 180 / .pi]
                } else {
                    limitsDeg["yaw_continuous_360"] = true
                }
            }
            if let p = limits.pitch {
                limitsDeg["pitch_max_deg_s"] = (p.maximumSpeed * 1800 / .pi).rounded() / 10
                limitsDeg["pitch_range_deg"] = [(p.positionRange.lowerBound * 1800 / .pi).rounded() / 10,
                                                (p.positionRange.upperBound * 1800 / .pi).rounded() / 10]
            }
            data["limits_deg"] = limitsDeg
        }
        if let position, clock - sampledAt < 2, position.x.isFinite, position.y.isFinite {
            data["sample_age_s"] = clock - sampledAt
            data["pitch_deg"] = position.x * 180 / .pi
            data["yaw_deg"] = position.y * 180 / .pi
            data["yaw_normalized_deg"] = atan2(sin(position.y), cos(position.y)) * 180 / .pi
        }
        data["latest_seq"] = motionSerial
        if let sinceSeq {
            let reset = sinceSeq > motionSerial
            let first = motionLog.first?["seq"] as? Int ?? motionSerial + 1
            data["log_gap"] = reset || sinceSeq < first - 1
            data["motion_log"] = motionLog.filter { reset || ($0["seq"] as? Int ?? 0) > sinceSeq }
        } else if !motionLog.isEmpty {
            data["motion_log"] = Array(motionLog.suffix(24))
        }
        return data
    }

    func performMotion(for reaction: String) {
        guard following else { return }
        if let direction = MuseDockDirection.reaction(reaction) {
            lastReaction = reaction
            look(direction, gesture: true) { _ in }
        } else if reaction == "wave" || reaction == "sleepy" {
            guard following else { return }
            lastReaction = reaction
            move(name: reaction) { dock in
                try await dock.animate(motion: reaction == "wave" ? .wakeup : .yes)
            } completion: { _ in }
        }
    }

    private func recoverAtRest(_ direction: MuseDockDirection, cancellation: MuseDockCommandCancellation?, checkLevel: Bool = false, activation: Bool = false,
                               completion: @escaping (CommandResult) -> Void) {
        let token = beginCommand(cancellation)
        tunedMotionActive = true
        gaze = .fixed
        stopCamera()
        let start = clock
        if let dock = accessory, clock - sampledAt > 1 || telemetry.streams[.motion] != .receiving {
            observeMotion(dock)
        }
        motionEvent("checking_rest")
        operationTask = Task { @MainActor in
            let imu = CMMotionManager()
            imu.deviceMotionUpdateInterval = 0.02
            imu.startDeviceMotionUpdates()
            defer { imu.stopDeviceMotionUpdates() }
            var window = PalRecoveryWindow()
            var verified = false
            #if DEBUG
            let postRoll = rollNeedsRest
            let mustCenter = pendingCenter
            #else
            let postRoll = false
            let mustCenter = false
            #endif
            while clock - start < 8 {
                do { try await Task.sleep(nanoseconds: 20_000_000) } catch { break }
                guard generation == token, ready, !Task.isCancelled, cancellation?.isCancelled != true,
                      UIApplication.shared.applicationState == .active,
                      !DockAccessoryManager.shared.isSystemTrackingEnabled else { break }
                guard let sample = imu.deviceMotion, sample.timestamp >= start else { continue }
                let r = sample.rotationRate
                if postRoll || direction == .follow {
                    guard let pose = rest.pose(at: clock, after: start),
                          let range = telemetry.limits?.pitch?.radians, range.contains(pose.pitch) || checkLevel,
                          !postRoll || checkLevel || PalMotorFrame(gx:sample.gravity.x,gy:sample.gravity.y,gz:sample.gravity.z)?.level(tolerance:0.12) == true,
                          clock - sampledAt < 0.4 else { window = PalRecoveryWindow(); continue }
                }
                if mustCenter {
                    guard let actual = rest.pose(at: clock, after: start),
                          actual.near(MuseDockPose(pitch: 0, yaw: 0), tolerance: 3 * .pi / 180),
                          PalMotorFrame(gx:sample.gravity.x,gy:sample.gravity.y,gz:sample.gravity.z)?.level() == true,
                          abs(sample.gravity.z) < 0.10,
                          clock - start > 1.2 else { window = PalRecoveryWindow(); continue }
                }
                if window.observe(time: sample.timestamp, now: clock, speed: sqrt(r.x*r.x + r.y*r.y + r.z*r.z)),
                   rest.pose(at: clock, after: start) != nil, telemetry.motion?.error == nil,
                   telemetry.streams[.motion] == .receiving, moveProgress == nil, frozenRateSince == nil {
                    verified = true
                    break
                }
            }
            guard generation == token else { completion(failure("interrupted")); return }
            busy = false
            tunedMotionActive = false
            activeCommand = nil
            guard verified, !Task.isCancelled, cancellation?.isCancelled != true else {
                #if DEBUG
                pendingCenter = false
                #endif
                if !motionFault { latchFault(mustCenter ? "center_unconfirmed" : "recovery_unconfirmed") }
                motionEvent("recovery_unconfirmed")
                completion(failure("recovery_unconfirmed"))
                return
            }
            #if DEBUG
            if (checkLevel || (!postRoll && (direction == .follow || activation) && !motionFault)),
               let g = imu.deviceMotion?.gravity,
               PalStandReference.needsLevel(x: g.x, y: g.y) ||
                (checkLevel && PalMotorFrame(gx:g.x,gy:g.y,gz:g.z).map({$0.horizontalProjection > 0.72 && $0.levelDeviation > 2.5 * .pi / 180 && $0.levelDeviation <= 41 * .pi / 180}) == true) ||
                ((activation || checkLevel) && liveTelemetry.enabled && PalStandReference.offCenter(x: g.x, y: g.y, pose: rest.pose(at: clock, after: start))) ||
                (checkLevel && liveTelemetry.enabled && PalMotorFrame(gx:g.x,gy:g.y,gz:g.z)?.level(tolerance:0.06) == true &&
                 rest.pose(at:clock,after:start).map({!$0.near(.init(pitch:0,yaw:0),tolerance:3 * .pi / 180)}) == true),
               accessory?.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true {
                guard liveTelemetry.enabled else {
                    latchFault("level_required")
                    completion(failure("dock_telemetry_not_allowed"))
                    return
                }
                if #available(iOS 18, *), !postRoll, PalMotorFrame(gx:g.x,gy:g.y,gz:g.z)?.level() == true, let dock = accessory,
                   let pose = rest.pose(at: clock, after: start),
                   let range = telemetry.limits?.pitch?.radians, range.contains(pose.pitch),
                   let yawRange = telemetry.limits?.yaw?.radians,
                   let yawSpeed = telemetry.limits?.yaw?.maximumRadiansPerSecond, yawSpeed > 0,
                   let pitchSpeed = telemetry.limits?.pitch?.maximumRadiansPerSecond, pitchSpeed > 0 {
                    // With level roll, a finite two-axis return avoids a radio handoff.
                    let zero = MuseDockPose(pitch: 0, yaw: 0)
                    let delta = pose.returning(to: zero, yawRange: yawRange)
                    let duration = max(0.3, abs(delta.pitch)/pitchSpeed, abs(delta.yaw)/yawSpeed)
                    guard duration.isFinite, duration <= 5 else { completion(failure("unsafe_return")); return }
                    faultReason = nil
                    busy = true
                    tunedMotionActive = true
                    activeCommand = cancellation
                    motionEvent("returning_home")
                    do {
                        try await rotate(dock, by: delta, token: token, requestedDuration: duration)
                        _ = try await confirmPlace(dock, token: token, target: zero)
                        try checkSession(token)
                        busy = false
                        tunedMotionActive = false
                        activeCommand = nil
                        motionEvent("home_verified")
                        completion(.init(success:true, value:status()))
                    } catch {
                        if generation == token {
                            busy = false
                            tunedMotionActive = false
                            activeCommand = nil
                            latchFault("center_unconfirmed")
                        }
                        completion(failure("center_unconfirmed"))
                    }
                    return
                }
                motionEvent("level_recovery")
                flowTransaction(target: nil, recenter: true, resume: direction == .follow,
                                cancellation: cancellation, completion)
                return
            }
            if checkLevel, !(rest.pose(at: clock, after: start)?.near(MuseDockPose(pitch: 0, yaw: 0), tolerance: 3 * .pi / 180) == true &&
                    imu.deviceMotion.flatMap({ PalMotorFrame(gx:$0.gravity.x,gy:$0.gravity.y,gz:$0.gravity.z) })?.level() == true) {
                completion(failure("roll_unconfirmed"))
                return
            }
            if postRoll {
                rollNeedsRest = false
                pendingCenter = false
                delayedCenterPossible = false
                rollFailed = false
                motionEvent("roll_settled")
            }
            #endif
            let hadFault = motionFault
            faultReason = nil
            priorVelocity = nil
            motionEvent(hadFault ? "fault_cleared" : "rest_verified")
            if direction == .follow {
                guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                    completion(failure("camera_unavailable")); return
                }
                lastTrackingUpdate = -.infinity
                gaze = .follow
                startCamera()
                completion(.init(success: true, value: status()))
            } else { completion(.init(success: true, value: status())) }
        }
    }

    func look(_ direction: MuseDockDirection, gesture: Bool = false, tuning: MuseDockTuning = .defaultValues,
              cancellation: MuseDockCommandCancellation? = nil, completion: @escaping (CommandResult) -> Void) {
        guard cancellation?.isCancelled != true else { completion(failure("interrupted")); return }
        if direction == .hold {
            followAfterReconnect = false
            if !diagnosticLaunch {
                UserDefaults.standard.set(false, forKey: "palDockPrefersFollow")
            }
        }
        #if DEBUG
        if direction == .hold {
            queueIDs.removeAll()
            restoreHoldAfterOrientation = true
            allowLevelRecovery = false
            if let lease = velocityLease {
                lease.cancel()
                completion(.init(success: true, value: ["stop_requested":true, "mode":"hold"]))
                return
            }
        }
        if velocityLease != nil {
            completion(failure("dock_busy")); return
        }
        if direction != .hold, deferDuringFlow(cancellation, completion, action: {
            self.look(direction, gesture: gesture, tuning: tuning, cancellation: cancellation, completion: completion)
        }) { return }
        if direction == .hold, let probe = orientationProbe, probe.rolling {
            restoreHoldAfterOrientation = true
            probe.abortCommand()
            completion(.init(success: true, value: ["stop_requested": true]))
            return
        }
        #endif
        guard ready else { completion(failure(accessory == nil ? "not_docked" : "tracking_disabled")); return }
        if let faultReason, !busy {
            guard direction == .hold || direction == .follow else { completion(failure(faultReason)); return }
            recoverAtRest(direction, cancellation: cancellation, completion: completion)
            return
        }
        guard !motionFault || direction == .hold else { completion(failure("dock_busy")); return }
        if direction == .hold && tunedMotionActive {
            stopActiveOperation(reason: "held")
            completion(CommandResult(success: true, value: ["stopping": true, "mode": "hold"]))
            return
        }
        if direction == .hold && searching {
            cancelSearch = true
            moveProgress?.cancel()
            completion(CommandResult(success: true, value: ["stopping":true]))
            return
        }
        if direction == .follow || direction == .hold {
            guard !busy else { completion(failure("dock_busy")); return }
            awaitingReturn = false
            if direction == .follow {
                guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                    completion(failure("camera_unavailable")); return
                }
                if !diagnosticLaunch { UserDefaults.standard.set(true, forKey: "palDockPrefersFollow") }
                lastTrackingUpdate = -.infinity
                if gaze == .fixed {
                    recoverAtRest(.follow, cancellation: cancellation, completion: completion)
                    return
                }
                gaze = .follow
                startCamera()
            } else {
                gaze = .fixed
                stopCamera()
            }
            lastAction = direction.rawValue
            lastResult = "accepted"
            reportInfo("mode \(direction.rawValue)")
            completion(CommandResult(success: true, value: status()))
            return
        }
        guard #available(iOS 18, *) else { completion(failure("requires_ios18")); return }
        if !tuning.isDefault {
            performTunedMotion(direction, gesture: nil, tuning: tuning, cancellation: cancellation, completion: completion)
            return
        }
        move(name: direction.rawValue, gesture: gesture, cancellation: cancellation) { [weak self] dock in
            guard let self, let point = self.position, self.clock - self.sampledAt < 2 else {
                throw Rejection.no_position
            }
            let limits = try dock.limits
            guard let axis = direction.horizontal ? limits.yaw : limits.pitch else { throw Rejection.unsupported_axis }
            guard let step = direction.displacement(position: direction.horizontal ? point.y : point.x,
                                                     range: axis.positionRange) else { throw Rejection.at_limit }
            guard axis.maximumSpeed > 0 else { throw Rejection.at_limit }
            let duration = max(0.3, abs(step) / axis.maximumSpeed)
            guard duration <= 2 else { throw Rejection.at_limit }
            let delta = Vector3D(x: direction.horizontal ? 0 : step, y: direction.horizontal ? step : 0, z: 0)
            self.reportInfo("request \(direction.rawValue) delta=\(step) start=\(point.x),\(point.y)")
            return try await dock.setOrientation(delta, duration: .seconds(duration), relative: true)
        } completion: { completion($0) }
    }

    private enum Rejection: Error {
        case no_position, unsupported_axis, at_limit, not_settled, interrupted, unsafe_return, motor_timeout, inconsistent_motion, condition_timeout, attention_reference_changed
    }

    /// Expire only the operation that owns the stand. Invalidate its generation
    /// before releasing busy so late SDK results cannot update a newer operation.
    private func beginCommand(_ cancellation: MuseDockCommandCancellation?) -> Int {
        busy = true
        activeCommand = cancellation
        let token = generation
        cancellation?.onCancel { [weak self, weak cancellation] in
            DispatchQueue.main.async { [weak self, weak cancellation] in
                guard let self, let cancellation, self.activeCommand === cancellation,
                      self.generation == token, self.busy else { return }
                self.stopActiveOperation(reason: "command_timeout")
            }
        }
        return token
    }

    private func stopActiveOperation(reason: String) {
        let wasTuned = tunedMotionActive
        setSweepVision(nil)
        generation += 1
        let oldCommand = activeCommand
        activeCommand = nil
        oldCommand?.cancel()
        operationTask?.cancel()
        operationTask = nil
        tunedMotionActive = false
        asyncSequenceRunning = false
        activeSequenceStep = nil
        activeSequenceBegan = nil
        cancelSearch = true
        searching = false
        awaitingReturn = false
        moveProgress?.cancel()
        moveProgress = nil
        trackingTask?.cancel()
        trackingTask = nil
        depthReader?.cancel()
        depthReader = nil
        gaze = .fixed
        stopCamera()
        busy = false
        lastResult = reason
        if wasTuned { motionEvent(reason) } else { scene.note(reason, at: clock) }
    }

    private func checkSession(_ token: Int) throws {
        #if DEBUG
        guard velocityLease?.isCancelled != true else { throw Rejection.interrupted }
        #endif
        guard !motionFault else { throw Rejection.inconsistent_motion }
        guard !Task.isCancelled, ready, generation == token, activeCommand?.isCancelled != true,
              UIApplication.shared.applicationState == .active,
              !DockAccessoryManager.shared.isSystemTrackingEnabled else { throw Rejection.interrupted }
    }

    /// Immediate pose read when the 4 Hz motion stream is already warm; falls back
    /// to waiting only when the stream just opened. Eliminates 250–500 ms start lag.
    private func fastPose(_ token: Int) async throws -> MuseDockPose {
        try checkSession(token)
        if let position, position.x.isFinite, position.y.isFinite, clock - sampledAt < 1.0 {
            return MuseDockPose(pitch: position.x, yaw: position.y)
        }
        if let dock = accessory, clock - sampledAt > 2.0 {
            observeMotion(dock)
        }
        let deadline = clock + 2.0
        while clock < deadline {
            try checkSession(token)
            if let position, position.x.isFinite, position.y.isFinite, clock - sampledAt < 1.0 {
                return MuseDockPose(pitch: position.x, yaw: position.y)
            }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        throw Rejection.no_position
    }

    /// Reads the first stationary motor sample at/after `progress.isFinished` instead of
    /// waiting 500–700 ms for two 4 Hz samples or hanging 2.5 s on sub-degree encoder drift.
    private func sampleAfterMove(_ token: Int, since moveEnd: Double) async throws -> MuseDockPose {
        let velocityLimit = 6.0 * Double.pi / 180
        func stationaryCurrent(minTime: Double) -> MuseDockPose? {
            guard let position, position.x.isFinite, position.y.isFinite,
                  sampledAt >= minTime, clock - sampledAt < 0.8 else { return nil }
            if let m = telemetry.motion {
                let vp = abs(m.radiansPerSecond.pitch ?? .infinity)
                let vy = abs(m.radiansPerSecond.yaw ?? .infinity)
                guard vp <= velocityLimit, vy <= velocityLimit else { return nil }
            }
            return MuseDockPose(pitch: position.x, yaw: position.y)
        }
        try checkSession(token)
        if let immediate = stationaryCurrent(minTime: max(lastMotion, moveEnd - 0.06)) {
            return immediate
        }
        // Flow 2 Pro's 4 Hz motionStates has p95=0.32s, max=0.51s; wait up to 0.56s so we never
        // mistake a pre-stop in-flight sample for the final resting angle.
        let deadline = clock + 0.56
        while clock < deadline {
            try checkSession(token)
            if let fresh = stationaryCurrent(minTime: moveEnd - 0.04) {
                return fresh
            }
            try await Task.sleep(nanoseconds: 12_000_000)
        }
        return try await confirmedPose(token)
    }

    // Never reuse pre-move samples to acknowledge a move. A single-axis turn
    // only targets that axis. Saved places still require both axes.
    private func confirmedPose(_ token: Int, near target: MuseDockPose? = nil,
                               horizontal: Bool? = nil) async throws -> MuseDockPose {
        let deadline = clock + 2.5
        repeat {
            try checkSession(token)
            if let current = rest.pose(at: clock, after: lastMotion),
               target.map({ current.matches($0, horizontal: horizontal) }) ?? true { return current }
            try await Task.sleep(nanoseconds: 20_000_000)
        } while clock < deadline
        throw Rejection.not_settled
    }

    // Require two distinct fresh samples at rest, and proximity to the requested pose.
    private func settled(_ token: Int, near target: MuseDockPose? = nil,
                         requireSlowMotion: Bool = false) async throws -> MuseDockPose {
        let deadline = clock + 2.5
        var previous: MuseDockPose?
        var serial = sampleNumber
        while clock < deadline {
            try await Task.sleep(nanoseconds: tunedMotionActive ? 40_000_000 : 150_000_000)
            try checkSession(token)
            guard let point = position, point.x.isFinite, point.y.isFinite,
                  sampleNumber != serial, clock - sampledAt < 0.6 else { continue }
            serial = sampleNumber
            let current = MuseDockPose(pitch: point.x, yaw: point.y)
            if requireSlowMotion {
                let limit = Double.pi / 45 // 4°/s, so a transient passing through the target is not "settled".
                guard let m = telemetry.motion, let pitch = m.radiansPerSecond.pitch, let yaw = m.radiansPerSecond.yaw,
                      abs(pitch) <= limit, abs(yaw) <= limit else { previous = nil; continue }
            }
            if let previous, previous.near(current, tolerance: 0.008),
               target.map({ current.near($0) }) ?? true { return current }
            previous = current
        }
        throw Rejection.not_settled
    }

    #if DEBUG
    /// Integrate every Core Motion callback on a dedicated queue. Sampling the
    /// latest value from the main actor loses angular travel under UI load.
    private final class DockVelocitySensor: @unchecked Sendable {
        struct Reading {
            var timestamp = -Double.infinity
            var rate = 0.0
            var measured = 0.0
            var peak = 0.0
            var minimum = 0.0
            var maximum = 0.0
            var invalid = false
        }
        private let lock = NSLock()
        private var reading = Reading()
        private var pitchOrigin: Double?
        let pitch: Bool
        init(pitch: Bool) { self.pitch = pitch }
        func reset() {
            lock.lock(); defer { lock.unlock() }
            reading = Reading()
            pitchOrigin = nil
        }
        func accept(_ state: CMDeviceMotion) {
            let g = state.gravity, r = state.rotationRate
            let pitchAngle = asin(max(-1, min(1, g.z)))
            lock.lock(); defer { lock.unlock() }
            guard let frame = PalMotorFrame(gx:g.x,gy:g.y,gz:g.z,rx:r.x,ry:r.y,rz:r.z),
                  frame.supportsMotion, state.timestamp.isFinite,
                  abs(frame.rollRate) < 0.6,
                  abs(pitch ? frame.yawRate : frame.pitchRate) < 0.6 else {
                reading.invalid = true; return
            }
            let rate = pitch ? frame.pitchRate : frame.yawRate
            if pitchOrigin == nil { pitchOrigin = pitchAngle }
            if reading.timestamp.isFinite, state.timestamp > reading.timestamp {
                let dt = state.timestamp - reading.timestamp
                guard dt < 0.15 else { reading.invalid = true; return }
                reading.measured = pitch ? pitchAngle - (pitchOrigin ?? pitchAngle)
                    : reading.measured + (rate + reading.rate) * dt / 2
            }
            reading.timestamp = state.timestamp
            reading.rate = rate
            reading.peak = max(reading.peak, abs(rate))
            reading.minimum = min(reading.minimum, reading.measured)
            reading.maximum = max(reading.maximum, reading.measured)
        }
        func snapshot() -> Reading {
            lock.lock(); defer { lock.unlock() }
            return reading
        }
    }

    private final class DockVelocityLease: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    private struct VelocityOutcome: Sendable {
        var commanded = false
        var stopped = false
        var stopAt: Double?
        var stillAt: Double?
        var motionAt: Double?
        var measured = 0.0
        var peak = 0.0
        var minimum = 0.0
        var maximum = 0.0
        var reversals = 0
        var error: String?
    }

    /// Sendable DockAccessory has an async control API. Keep the entire critical
    /// motion loop off the main actor; the UI may stall while rendering a call.
    private static func driveVelocity(dock: DockAccessory, sensor: DockVelocitySensor,
                                      lease: DockVelocityLease, degrees: Double, requested: Double,
                                      stopLead: Double, pitch: Bool, gesture: Bool,
                                      pitchEnvelope: PalPitchVelocityEnvelope? = nil,
                                      motionEdge: (@Sendable (Bool) -> Void)? = nil) async -> VelocityOutcome {
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        var outcome = VelocityOutcome()
        var edgeStarted = false
        var edgeEnded = false
        func finishEdge() {
            guard edgeStarted, !edgeEnded else { return }
            edgeEnded = true
            PalDockUSBTrace.record("reaction_motion_edge", ["start":false])
            motionEdge?(false)
        }
        defer { finishEdge() }
        let target = abs(degrees) * .pi / 180
        let waypoints = (gesture ? [degrees, -degrees, 0] : [degrees]).map { $0 * .pi / 180 }
        let path = target * (gesture ? 4 : 1)
        var direction = degrees < 0 ? -1.0 : 1.0
        var waypoint = 0
        var lastLog = -Double.infinity
        func checkOwnership() throws {
            guard !lease.isCancelled, !Task.isCancelled, !DockAccessoryManager.shared.isSystemTrackingEnabled else {
                throw Rejection.interrupted
            }
        }
        func sample() throws -> Double {
            let value = sensor.snapshot()
            guard !value.invalid, abs(now() - value.timestamp) < 0.15 else {
                PalDockUSBTrace.record("dock_velocity_sensor_error", [
                    "invalid":value.invalid, "age_s":PalDockUSBTrace.finite(now()-value.timestamp)
                ])
                throw Rejection.inconsistent_motion
            }
            outcome.measured = value.measured
            outcome.peak = value.peak
            outcome.minimum = value.minimum
            outcome.maximum = value.maximum
            if abs(value.rate) > 0.07 && outcome.motionAt == nil { outcome.motionAt = now() }
            // The screen is a part of the finite motor action, not its own command.
            // Ignore any motion observed before we own/send the motor command.
            if motionEdge != nil, outcome.commanded, !edgeStarted, abs(value.rate) > 5 * .pi / 180 {
                edgeStarted = true
                PalDockUSBTrace.record("reaction_motion_edge", ["start":true])
                motionEdge?(true)
            }
            if now() - lastLog >= 0.035 {
                lastLog = now()
                PalDockUSBTrace.record("dock_velocity_sample", [
                    "axis":pitch ? "pitch" : "yaw", "angle_deg":value.measured * 180 / .pi,
                    "speed_deg_s":value.rate * 180 / .pi
                ])
            }
            return value.rate
        }
        func vector() -> Vector3D {
            Vector3D(x: pitch ? direction * requested : 0, y: pitch ? 0 : direction * requested, z: 0)
        }
        let issued = now()
        do {
            try checkOwnership()
            _ = try sample()
            outcome.commanded = true
            PalDockUSBTrace.record("dock_velocity_start", [
                "axis":pitch ? "pitch" : "yaw", "target_deg":degrees,
                "request_deg_s":requested * 180 / .pi, "stop_lead_deg":stopLead,
                "gesture":gesture, "independent_worker":true
            ])
            try await dock.setAngularVelocity(vector())
            var lastRenewal: Double?
            let onsetDeadline = issued + 5
            while true {
                try checkOwnership()
                let measuredRate = try sample()
                if let pitchEnvelope, !pitchEnvelope.permits(offset:outcome.measured,rate:measuredRate) {
                    PalDockUSBTrace.record("dock_pitch_envelope_stop", [
                        "absolute_pitch_deg":(pitchEnvelope.origin + outcome.measured) * 180 / .pi,
                        "pitch_deg_s":measuredRate * 180 / .pi
                    ])
                    throw Rejection.at_limit
                }
                let remaining = (waypoints[waypoint] - outcome.measured) * direction
                if gesture {
                    guard abs(outcome.measured) <= target + (pitch ? 4 : 15) * .pi / 180 else {
                        throw Rejection.inconsistent_motion
                    }
                } else {
                    guard outcome.measured * direction >= -5 * .pi / 180 else {
                        throw Rejection.inconsistent_motion
                    }
                }
                let final = waypoint == waypoints.count - 1
                // The physical tests measured about 17–20° reversal travel at
                // full yaw speed, vs ~15° when commanding neutral. These are
                // measured stopping leads, not programmed acceleration ramps.
                let lead = gesture && !pitch
                    ? min(abs(degrees) * 0.7, final ? 16 : 20) : stopLead
                if remaining <= lead * .pi / 180 {
                    if final { break }
                    waypoint += 1
                    outcome.reversals = waypoint
                    direction = waypoints[waypoint] > outcome.measured ? 1 : -1
                    lastRenewal = now()
                    PalDockUSBTrace.record("dock_velocity_reverse", [
                        "waypoint":waypoint, "angle_deg":outcome.measured * 180 / .pi,
                        "requested_deg_s":direction * requested * 180 / .pi
                    ])
                    try checkOwnership()
                    try await dock.setAngularVelocity(vector())
                    continue
                }
                if let onset = outcome.motionAt {
                    guard now() < onset + path / requested * 2 + 1.5 else { throw Rejection.motor_timeout }
                    if lastRenewal == nil { lastRenewal = now() }
                    if now() - (lastRenewal ?? now()) >= 0.8, remaining > requested * 0.30 {
                        lastRenewal = now()
                        PalDockUSBTrace.record("dock_velocity_refresh", ["angle_deg":outcome.measured * 180 / .pi])
                        try checkOwnership()
                        try await dock.setAngularVelocity(vector())
                    }
                } else if now() >= onsetDeadline {
                    throw Rejection.motor_timeout
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        } catch { outcome.error = String(describing:error) }
        if outcome.commanded {
            let stopAt = now()
            outcome.stopAt = stopAt
            PalDockUSBTrace.record("dock_velocity_stop", [
                "axis":pitch ? "pitch" : "yaw", "angle_deg":outcome.measured * 180 / .pi
            ])
            do {
                try await dock.setAngularVelocity(Vector3D(x:0,y:0,z:0))
                outcome.stopped = true
            } catch { outcome.error = "velocity_stop_failed" }
            let hadMotion = outcome.motionAt != nil
            let deadline = now() + (hadMotion ? 2.5 : 5)
            var quietSince: Double?
            var lastStop = stopAt
            while now() < deadline {
                do {
                    let rate = try sample()
                    if abs(rate) < 0.035 {
                        if quietSince == nil { quietSince = now() }
                        if now() - (quietSince ?? now()) > 0.3,
                           hadMotion || now() >= stopAt + 4.5 {
                            outcome.stillAt = now(); finishEdge(); break
                        }
                    } else {
                        quietSince = nil
                        if now() - lastStop >= 0.6 {
                            lastStop = now()
                            try await dock.setAngularVelocity(Vector3D(x:0,y:0,z:0))
                            PalDockUSBTrace.record("dock_velocity_neutral_repeat", ["angle_deg":outcome.measured * 180 / .pi])
                        }
                    }
                    try await Task.sleep(nanoseconds: 5_000_000)
                } catch {
                    if outcome.error == nil { outcome.error = String(describing:error) }
                    break
                }
            }
            if outcome.stillAt == nil {
                try? await dock.setAngularVelocity(Vector3D(x:0,y:0,z:0))
                if outcome.error == nil { outcome.error = "velocity_rest_unconfirmed" }
            }
        }
        if gesture, outcome.reversals != 2 || outcome.maximum < target * 0.65 || outcome.minimum > -target * 0.65 {
            if outcome.error == nil { outcome.error = "velocity_reversal_unconfirmed" }
        }
        return outcome
    }

    /// Local, explicitly launched experiment. A finite route and an exclusive
    /// stop-capable lease are required. The debug lab does not change limits.
    @MainActor @available(iOS 18, *)
    func debugDockVelocityTurn(degrees: Double, speedFraction: Double, stopLead: Double, pitch: Bool = false,
                               gesture: Bool = false, cancellation: MuseDockCommandCancellation? = nil,
                               motionEdge: (@Sendable (Bool) -> Void)? = nil) async -> CommandResult {
        guard cancellation?.isCancelled != true,
              UIApplication.shared.applicationState == .active, running, ready, !busy,
              gaze == .fixed, !motionFault, let dock = accessory,
              !DockAccessoryManager.shared.isSystemTrackingEnabled,
              degrees.isFinite, degrees != 0, abs(degrees) <= (pitch ? 20 : (gesture ? 50 : 360)),
              (0.1...1).contains(speedFraction), (0...20).contains(stopLead),
              stopLead < abs(degrees) else { return failure("velocity_lab_not_ready") }
        let imu = CMMotionManager()
        guard imu.isDeviceMotionAvailable else { return failure("no_motion_sensor") }
        let token = generation
        busy = true
        let sensor = DockVelocitySensor(pitch:pitch)
        let lease = DockVelocityLease()
        cancellation?.onCancel { lease.cancel() }
        velocityLease = lease
        let observer = NotificationCenter.default.addObserver(
            forName:UIApplication.willResignActiveNotification, object:nil, queue:nil
        ) { _ in lease.cancel() }
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        imu.deviceMotionUpdateInterval = 0.01
        imu.startDeviceMotionUpdates(to:queue) { state, _ in
            if let state { sensor.accept(state) }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            imu.stopDeviceMotionUpdates()
            if velocityLease === lease { velocityLease = nil }
            if generation == token { busy = false }
        }
        var requested = 0.0
        var suppliedRate = 0.0
        var effectiveDegrees = degrees
        var effectiveLead = stopLead
        var pitchEnvelope: PalPitchVelocityEnvelope?
        var yawOrigin: Double?
        var yawRange: Range<Double>?
        do {
            await trackingTask?.value
            let startPose = try await confirmedPose(token)
            let limits = try dock.limits
            let axis = pitch ? limits.pitch : limits.yaw
            let position = pitch ? startPose.pitch : startPose.yaw
            guard let axis, axis.maximumSpeed.isFinite, axis.maximumSpeed > 0 else {
                throw Rejection.at_limit
            }
            requested = axis.maximumSpeed * speedFraction
            suppliedRate = requested
            if pitch {
                guard let envelope = PalPitchVelocityEnvelope(origin:position,hardware:axis.positionRange,
                            degrees:degrees,requested:requested,gesture:gesture) else {
                    throw Rejection.at_limit
                }
                pitchEnvelope = envelope
                effectiveDegrees = envelope.degrees
                effectiveLead = envelope.stopLead
                requested = envelope.rate
            } else {
                yawOrigin = position
                yawRange = axis.positionRange
                let waypoints = (gesture ? [degrees,-degrees,0] : [degrees]).map { $0 * .pi / 180 }
                guard waypoints.allSatisfy({ axis.positionRange.contains(position + $0) }) else {
                    throw Rejection.at_limit
                }
            }
            sensor.reset()
            let warmup = clock + 0.7
            while !sensor.snapshot().timestamp.isFinite && clock < warmup {
                try await Task.sleep(nanoseconds:10_000_000)
            }
            try checkSession(token)
        } catch { return failure(String(describing:error)) }
        let rate = requested, targetDegrees = effectiveDegrees, lead = effectiveLead
        let envelope = pitchEnvelope
        lastMotion = clock
        let worker = Task.detached(priority:.high) {
            await Self.driveVelocity(dock:dock,sensor:sensor,lease:lease,degrees:targetDegrees,
                                     requested:rate,stopLead:lead,pitch:pitch,gesture:gesture,
                                     pitchEnvelope:envelope, motionEdge:motionEdge)
        }
        var outcome = await worker.value
        var verifiedAt: Double?
        if let stopAt = outcome.stopAt, outcome.stillAt != nil {
            let deadline = clock + 2.5
            while generation == token, clock < deadline {
                if rest.pose(at:clock,after:stopAt) != nil,
                   abs(sensor.snapshot().rate) < 0.035 {
                    verifiedAt = clock; break
                }
                try? await Task.sleep(nanoseconds:20_000_000)
            }
            if verifiedAt == nil && outcome.error == nil { outcome.error = "encoder_rest_unconfirmed" }
        }
        // Preserve the measured sharp stroke and its timing independently of
        // a single, feedback-driven return to the original pitch.
        let strokeMeasured = outcome.measured
        let strokeVerifiedAt = verifiedAt
        var pitchTrimmed = false
        if gesture, let envelope, let stopAt = outcome.stopAt,
           verifiedAt != nil, outcome.error == nil, generation == token,
           !lease.isCancelled, cancellation?.isCancelled != true,
           abs(strokeMeasured) > 2 * .pi / 180 {
            do {
                try checkSession(token)
                let reading = sensor.snapshot()
                guard !reading.invalid, clock - reading.timestamp < 0.15,
                      abs(reading.rate) < 0.035, telemetry.motion?.error == nil,
                      let pose = rest.pose(at:clock,after:stopAt),
                      let delta = envelope.returnDelta(position:pose.pitch, measured:reading.measured) else {
                    throw Rejection.not_settled
                }
                if abs(delta) > 2 * .pi / 180 {
                    motionEvent("pitch_velocity_trim")
                    verifiedAt = nil
                    try await rotate(dock,by:MuseDockPose(pitch:delta,yaw:0),token:token,
                                     requestedDuration:max(0.6,abs(delta)/0.35))
                    let final = try await confirmedPose(token)
                    let fresh = sensor.snapshot()
                    guard !fresh.invalid, clock - fresh.timestamp < 0.15,
                          abs(fresh.rate) < 0.035, envelope.safe.contains(final.pitch),
                          abs(final.pitch - envelope.origin - fresh.measured) < 3 * .pi / 180,
                          abs(final.pitch - envelope.origin) <= 2 * .pi / 180,
                          abs(fresh.measured) <= 3 * .pi / 180 else { throw Rejection.not_settled }
                    outcome.measured = fresh.measured
                    verifiedAt = clock
                    pitchTrimmed = true
                    motionEvent("pitch_velocity_trimmed")
                } else if abs(reading.measured) > 3 * .pi / 180 {
                    throw Rejection.not_settled
                }
            } catch {
                outcome.error = String(describing:error)
                PalDockUSBTrace.record("pitch_velocity_trim_failed", ["reason":outcome.error ?? ""])
            }
        }
        var yawTrimmed = false
        if gesture, !pitch, let origin = yawOrigin, let range = yawRange,
           let stopAt = outcome.stopAt, verifiedAt != nil, outcome.error == nil,
           generation == token, !lease.isCancelled, cancellation?.isCancelled != true,
           abs(strokeMeasured) > 2 * .pi / 180 {
            do {
                try checkSession(token)
                let reading = sensor.snapshot()
                guard !reading.invalid, clock - reading.timestamp < 0.15,
                      abs(reading.rate) < 0.035, telemetry.motion?.error == nil,
                      let pose = rest.pose(at:clock,after:stopAt),
                      let delta = PalYawVelocityTrim.delta(origin:origin,position:pose.yaw,
                                                          measured:reading.measured,range:range) else {
                    throw Rejection.not_settled
                }
                if abs(delta) > 2 * .pi / 180 {
                    motionEvent("yaw_velocity_trim")
                    verifiedAt = nil
                    try await rotate(dock,by:MuseDockPose(pitch:0,yaw:delta),token:token,
                                     requestedDuration:max(0.6,abs(delta)/0.35))
                    let final = try await confirmedPose(token)
                    let fresh = sensor.snapshot()
                    guard !fresh.invalid, clock - fresh.timestamp < 0.15,
                          abs(fresh.rate) < 0.035, range.contains(final.yaw),
                          abs(final.yaw - origin - fresh.measured) < 3 * .pi / 180,
                          abs(final.yaw - origin) <= 2 * .pi / 180,
                          abs(fresh.measured) <= 3 * .pi / 180 else { throw Rejection.not_settled }
                    outcome.measured = fresh.measured
                    verifiedAt = clock
                    yawTrimmed = true
                    motionEvent("yaw_velocity_trimmed")
                } else if abs(reading.measured) > 3 * .pi / 180 {
                    throw Rejection.not_settled
                }
            } catch {
                outcome.error = String(describing:error)
                PalDockUSBTrace.record("yaw_velocity_trim_failed", ["reason":outcome.error ?? ""])
            }
        }
        // Recover only after independent, fresh rest confirmation and
        // agreement on an in-range physical position. Never blindly retry a
        // saturated move or drive through an indicated mechanical stop.
        var recoveredPitch = false
        if let envelope, let stopAt = outcome.stopAt, verifiedAt != nil,
           outcome.error == "at_limit" || outcome.error == "inconsistent_motion",
           generation == token, !lease.isCancelled, cancellation?.isCancelled != true,
           !sensor.snapshot().invalid, !motionFault, telemetry.motion?.error == nil,
           let pose = rest.pose(at:clock,after:stopAt),
           envelope.hardware.contains(pose.pitch), envelope.hardware.contains(0),
           abs(pose.pitch - envelope.origin - outcome.measured) < 3 * .pi / 180 {
            // Preserve yaw. The existing bounded position path is slower than
            // velocity mode and waits for physical confirmation.
            do {
                motionEvent("pitch_velocity_recovery")
                let delta = MuseDockPose(pitch:-pose.pitch,yaw:0)
                if abs(delta.pitch) > 1 * .pi / 180 {
                    try await rotate(dock,by:delta,token:token,requestedDuration:max(0.6,abs(delta.pitch)/0.35))
                    _ = try await confirmPlace(dock,token:token,moveEnd:clock,
                                               target:MuseDockPose(pitch:0,yaw:pose.yaw),horizontal:false,precise:true)
                }
                recoveredPitch = true
                motionEvent("pitch_velocity_recovered")
            } catch {
                PalDockUSBTrace.record("pitch_velocity_recovery_failed", ["reason":String(describing:error)])
            }
        }
        if outcome.error != nil && generation == token, !recoveredPitch,
           outcome.error != "interrupted" || verifiedAt == nil {
            latchFault(outcome.error ?? "velocity_lab_fault")
        }
        let measured = outcome.measured * 180 / .pi
        var result: [String:Any] = [
            "axis":pitch ? "pitch" : "yaw", "command_sent":outcome.commanded, "stop_sent":outcome.stopped,
            "rest_verified":verifiedAt != nil, "target_deg":gesture ? 0 : targetDegrees,
            "requested_deg_s":rate * 180 / .pi, "peak_deg_s":outcome.peak * 180 / .pi,
            "measured_deg":measured, "absolute_error_deg":abs(measured - (gesture ? 0 : targetDegrees)),
            "independent_worker":true
        ]
        if pitch {
            result["requested_angle_deg"] = degrees
            result["original_requested_deg_s"] = suppliedRate * 180 / .pi
            result["effective_angle_deg"] = targetDegrees
            result["pitch_rate_qualified_deg_s"] = 0.8 * 180 / .pi
            if gesture {
                result["stroke_measured_deg"] = strokeMeasured * 180 / .pi
                result["pitch_trim_verified"] = pitchTrimmed
                if let before = strokeVerifiedAt, let after = verifiedAt, pitchTrimmed {
                    result["pitch_trim_ms"] = Int((after-before)*1000)
                }
            }
            if outcome.error != nil { result["pitch_recovery_verified"] = recoveredPitch }
            if let envelope {
                result["pitch_safe_range_deg"] = [envelope.safe.lowerBound * 180 / .pi,
                                                   envelope.safe.upperBound * 180 / .pi]
            }
        }
        if gesture {
            if !pitch {
                result["stroke_measured_deg"] = strokeMeasured * 180 / .pi
                result["yaw_trim_verified"] = yawTrimmed
                if let before = strokeVerifiedAt, let after = verifiedAt, yawTrimmed {
                    result["yaw_trim_ms"] = Int((after-before)*1000)
                }
            }
            result["amplitude_deg"] = abs(targetDegrees)
            result["minimum_deg"] = outcome.minimum * 180 / .pi
            result["maximum_deg"] = outcome.maximum * 180 / .pi
            result["reversals_sent"] = outcome.reversals
        }
        if let start = outcome.motionAt, let end = verifiedAt { result["motion_ms"] = Int((end-start)*1000) }
        if let start = outcome.stopAt, let end = strokeVerifiedAt { result["braking_ms"] = Int((end-start)*1000) }
        if let error = outcome.error { result["error"] = error }
        PalDockUSBTrace.record("dock_velocity_result",result)
        return .init(success:outcome.commanded && outcome.stopped && verifiedAt != nil && outcome.motionAt != nil && outcome.error == nil,
                     value:result)
    }
    #endif

    // The async overload can suspend until the physical move is over on Flow.
    // Obtain the cancellable Progress immediately so the IMU and hold command
    // can interrupt a turn while the accessory is executing it.
    @available(iOS 17, *)
    private func beginTurn(_ dock: DockAccessory, rotation: Vector3D, duration: Double) throws -> Progress {
        try dock.setOrientation(rotation, duration: .seconds(duration), relative: true)
    }

    @available(iOS 18, *)
    @discardableResult
    private func rotate(_ dock: DockAccessory, by delta: MuseDockPose, roll: Double = 0, token: Int,
                        requestedDuration: Double? = nil) async throws -> Double {
        try checkSession(token)
        guard !cancelSearch || !searching else { throw Rejection.interrupted }
        // Inspection and automatic search retain their small recovery steps.
        guard requestedDuration != nil || delta.safeReturn else { throw Rejection.unsafe_return }
        let limits = try dock.limits
        var duration = requestedDuration ?? 0.95
        for (angle, axis) in [(delta.yaw, limits.yaw), (delta.pitch, limits.pitch), (roll, limits.roll)] where angle != 0 {
            guard angle.isFinite, let axis, axis.maximumSpeed.isFinite, axis.maximumSpeed > 0 else { throw Rejection.unsupported_axis }
            duration = max(duration, (requestedDuration == nil ? 1.5 : 1.0) * abs(angle) / axis.maximumSpeed)
        }
        guard duration <= (requestedDuration == nil ? 2 : 15) else { throw Rejection.at_limit }
        let remaining = (requestedDuration == nil ? 0.6 : 0.5) - (clock - lastMotion)
        if remaining > 0 { try await Task.sleep(nanoseconds: UInt64(remaining * 1e9)) }
        try checkSession(token)
        guard !searching || !cancelSearch else { throw Rejection.interrupted }
        // Requiring two stationary reports blocks stale nonzero velocity even
        // before the frozen-stream detector has collected enough history.
        var guardYaw = PalTurnGuard(target: delta.yaw)
        let monitor = CMMotionManager()
        defer { monitor.stopDeviceMotionUpdates() }
        func verifyYaw() throws {
            guard requestedDuration != nil else { return }
            guard let s = monitor.deviceMotion, clock - s.timestamp < 0.15 else {
                throw Rejection.inconsistent_motion
            }
            let g = s.gravity, r = s.rotationRate
            guard guardYaw.accept(time: s.timestamp, rate: -(g.x*r.x + g.y*r.y + g.z*r.z)) else {
                PalDockUSBTrace.record("guard_stop", ["measured":guardYaw.yaw,"target":delta.yaw])
                latchFault("inconsistent_motion")
                motionEvent("inconsistent_motion")
                throw Rejection.inconsistent_motion
            }
        }
        if requestedDuration != nil {
            guard monitor.isDeviceMotionAvailable else { throw Rejection.inconsistent_motion }
            monitor.deviceMotionUpdateInterval = 0.01
            monitor.startDeviceMotionUpdates()
            if rest.pose(at: clock, after: lastMotion) == nil { _ = try await confirmedPose(token) }
            let warmup = clock + 0.35
            while monitor.deviceMotion == nil && clock < warmup { try await Task.sleep(nanoseconds: 5_000_000) }
            try checkSession(token)
            try verifyYaw()
        }
        lastMotion = clock
        PalDockUSBTrace.record("motor", ["yaw": delta.yaw, "pitch": delta.pitch, "roll": roll, "duration": duration])
        let progress = try beginTurn(dock, rotation: Vector3D(x: delta.pitch, y: delta.yaw, z: roll), duration: duration)
        PalDockUSBTrace.record("progress_start", ["latency": clock - lastMotion])
        guard generation == token, activeCommand?.isCancelled != true else { progress.cancel(); throw Rejection.interrupted }
        moveProgress = progress
        defer {
            if !progress.isFinished && !progress.isCancelled { progress.cancel() }
            if token == generation { moveProgress = nil }
        }
        let deadline = clock + (requestedDuration == nil ? 3 : PalStrokeFeedback.deadline(duration: duration, yaw: delta.yaw, pitch: delta.pitch))
        while !progress.isFinished && !progress.isCancelled && clock < deadline {
            try await Task.sleep(nanoseconds: requestedDuration == nil ? 60_000_000 : 10_000_000)
            try checkSession(token)
            try verifyYaw()
            if requestedDuration != nil, clock - lastMotion >= max(duration, 0.6),
               abs(guardYaw.yaw - delta.yaw) < 3 * .pi / 180,
               rest.pose(at: clock, after: lastMotion + 0.35) != nil {
                PalDockUSBTrace.record("progress_end", ["imu_yaw":guardYaw.yaw, "encoder":true])
                return duration
            }
        }
        try verifyYaw()
        guard progress.isFinished, !progress.isCancelled else {
            progress.cancel()
            if requestedDuration != nil { latchFault("motor_timeout") }
            throw Rejection.motor_timeout
        }
        PalDockUSBTrace.record("progress_end", ["imu_yaw":guardYaw.yaw])
        return duration
    }

    @available(iOS 18, *)
    private func performTunedMotion(_ direction: MuseDockDirection, gesture: String?, tuning: MuseDockTuning,
                                    recipe: PalMotionRecipe? = nil,
                                    cancellation: MuseDockCommandCancellation?,
                                    completion: @escaping (CommandResult) -> Void) {
        guard ready, let dock = accessory else { completion(failure("not_docked")); return }
        guard !busy else { completion(failure("dock_busy")); return }
        let restoreFollow = gesture != nil && following
        let token = beginCommand(cancellation)
        tunedMotionActive = true
        let name = gesture ?? direction.rawValue
        lastAction = name
        lastResult = "moving"
        operationTask = Task { @MainActor in
            defer {
                if token == generation, cancellation?.isCancelled != true {
                    tunedMotionActive = false
                    busy = false
                }
            }
            do {
                await trackingTask?.value
                try checkSession(token)
                gaze = .fixed
                if !restoreFollow { stopCamera() }
                let origin = try await confirmedPose(token)
                let limits = try dock.limits
                let horizontal = direction.horizontal
                guard let axis = horizontal ? limits.yaw : limits.pitch else { throw Rejection.unsupported_axis }
                let offsets = recipe?.degrees.map { $0 * Double.pi / 180 } ?? tuning.targets(for: direction, gesture: gesture)
                let start = horizontal ? origin.yaw : origin.pitch
                let planned: [(pose: MuseDockPose, seconds: Double)] = try offsets.enumerated().map { index, offset in
                    let target = horizontal ? start + offset : MuseDockPose(pitch: start + offset, yaw: 0).buffered(axis.positionRange).pitch
                    let previous = index == 0 ? 0 : offsets[index - 1]
                    guard axis.positionRange.contains(target),
                          let seconds = tuning.durationForLeg(radians: offset - previous,
                                                               maximumRadiansPerSecond: axis.maximumSpeed,
                                                               gesture: gesture != nil) else {
                        throw Rejection.at_limit
                    }
                    let pose = horizontal ? MuseDockPose(pitch: origin.pitch, yaw: target)
                        : MuseDockPose(pitch: target, yaw: origin.yaw)
                    return (pose, seconds)
                }
                var observed = origin
                var durations: [Double] = []
                var measured: [Double] = []
                for (idx, leg) in planned.enumerated() {
                    try checkSession(token)
                    // Preserve the commanded direction even at the ±180° seam.
                    let delta = MuseDockPose(pitch: horizontal ? 0 : leg.pose.pitch - observed.pitch,
                                             yaw: horizontal ? leg.pose.yaw - observed.yaw : 0)
                    durations.append(try await rotate(dock, by: delta, token: token, requestedDuration: leg.seconds))
                    let precise = recipe != nil || (gesture == nil && idx == planned.count - 1)
                    let arriving = try await confirmPlace(dock, token: token, moveEnd: clock, target: leg.pose,
                                                          horizontal: horizontal, precise: precise)
                    let total = MuseDockPose(pitch: arriving.pitch - origin.pitch,
                                             yaw: leg.pose.yaw - origin.yaw + leg.pose.offset(to: arriving).yaw)
                    measured.append((horizontal ? total.yaw : total.pitch) * 180 / .pi)
                    observed = arriving
                }
                try checkSession(token)
                lastResult = "finished"
                scene.note(name + "_finished", at: clock)
                if restoreFollow {
                    lastTrackingUpdate = -.infinity
                    gaze = .follow
                    startCamera()
                }
                completion(CommandResult(success: true, value: [
                    "action": name, "result": "finished", "observed": true,
                    "requested_offsets_deg": offsets.map { $0 * 180 / .pi },
                    "measured_offsets_deg": measured, "applied_leg_seconds": durations,
                    "mode": restoreFollow ? "follow" : "hold"
                ]))
            } catch {
                guard token == generation, cancellation?.isCancelled != true else {
                    completion(failure("interrupted")); return
                }
                lastResult = (error as? Rejection).map { String(describing: $0) } ?? "motor_error"
                completion(failure(lastResult))
            }
        }
    }

    @available(iOS 18, *)
    func inspect(_ direction: MuseDockDirection, cancellation: MuseDockCommandCancellation? = nil,
                 capture: @escaping (@escaping (CommandResult) -> Void) -> Void,
                 completion: @escaping (CommandResult) -> Void) {
        guard let dock = accessory, ready else { completion(failure("dock_unavailable")); return }
        guard direction.degrees != 0 else { completion(failure("invalid_direction")); return }
        guard !busy, clock - lastMotion >= 0.6 else { completion(failure("dock_busy")); return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            completion(failure("permission_required")); return
        }
        let token = beginCommand(cancellation)
        let restoreFollow = gaze != .fixed
        lastAction = "inspect_" + direction.rawValue
        lastResult = "preparing"
        operationTask = Task { @MainActor in
            var origin: MuseDockPose?
            var frame: CommandResult?
            var issue = "capture_failed"
            var restored = false
            do {
                await trackingTask?.value
                try checkSession(token)
                stopCamera()
                await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                    sessionQueue.async { waiter.resume() }
                }
                try checkSession(token)
                let home = try await settled(token)
                let limits = try dock.limits
                guard let axis = direction.horizontal ? limits.yaw : limits.pitch else { throw Rejection.unsupported_axis }
                guard let step = direction.displacement(position: direction.horizontal ? home.yaw : home.pitch,
                                                         range: axis.positionRange) else { throw Rejection.at_limit }
                let delta = MuseDockPose(pitch: direction.horizontal ? 0 : step, yaw: direction.horizontal ? step : 0)
                let target = MuseDockPose(pitch: home.pitch + delta.pitch, yaw: home.yaw + delta.yaw)
                origin = home
                reportInfo("inspect origin=\(home.pitch),\(home.yaw)")
                try await rotate(dock, by: delta, token: token)
                let pose = try await settled(token, near: target)
                guard home.offset(to: pose).near(delta, tolerance: min(abs(step) / 2, .pi / 90)) else {
                    throw Rejection.not_settled
                }
                reportInfo("inspect stable=\(pose.pitch),\(pose.yaw)")
                try checkSession(token)
                lastResult = "capturing"
                frame = await withCheckedContinuation { waiter in capture { waiter.resume(returning: $0) } }
                reportInfo("inspect captured=\(frame?.success == true)")
            } catch {
                issue = (error as? Rejection).map { String(describing: $0) } ?? "motor_error"
                reportInfo("inspect failed \(issue)")
            }

            // A failed exposure must still return home. Never act on a replacement stand.
            guard token == generation, ready, cancellation?.isCancelled != true else {
                completion(failure("interrupted")); return
            }
            if let home = origin {
                do {
                    let current = try await settled(token)
                    if !current.near(home, tolerance: 0.01) {
                        let delta = current.offset(to: home)
                        try await rotate(dock, by: delta, token: token)
                    }
                    let final = try await settled(token, near: home)
                    restored = true
                    reportInfo("inspect restored=\(final.pitch),\(final.yaw)")
                } catch { reportInfo("return failed: \(error.localizedDescription)") }
            }
            guard token == generation, ready, cancellation?.isCancelled != true else {
                completion(failure("interrupted")); return
            }
            busy = false
            if (restored || origin == nil) && restoreFollow {
                lastTrackingUpdate = -.infinity
                gaze = .follow
                startCamera()
            } else { gaze = .fixed }
            if origin != nil && !restored {
                lastResult = "return_unconfirmed"
                completion(failure(lastResult))
                return
            }
            guard let frame else { lastResult = issue; completion(failure(issue)); return }
            lastResult = frame.success ? "finished" : "capture_failed"
            var value = frame.value
            value["returned"] = restored
            value["mode"] = restoreFollow ? "follow" : "hold"
            completion(CommandResult(success: frame.success, value: value))
        }
    }

    private func failure(_ reason: String) -> CommandResult {
        reportInfo("rejected \(reason)")
        return CommandResult(success: false, value: ["error": reason])
    }

    private func move(name: String, gesture: Bool = true, cancellation: MuseDockCommandCancellation? = nil,
                      action: @escaping @MainActor (DockAccessory) async throws -> Progress,
                      completion: @escaping (CommandResult) -> Void) {
        guard ready, let dock = accessory else { completion(failure("not_docked")); return }
        guard !busy, clock - lastMotion >= 0.6 else { completion(failure("dock_busy")); return }
        let token = beginCommand(cancellation)
        lastMotion = clock
        operationTask = Task { @MainActor in
            defer { if token == generation && cancellation?.isCancelled != true { busy = false } }
            // Drain the last in-flight face update before changing who owns the motors.
            await trackingTask?.value
            // Let the last tracking command settle before sampling the reference angle.
            if gaze != .fixed { try? await Task.sleep(nanoseconds: 350_000_000) }
            guard token == generation, ready else { completion(failure("interrupted")); return }
            do {
                try checkSession(token)
                let initial = position
                let started = clock
                let progress = try await action(dock)
                guard token == generation, cancellation?.isCancelled != true else {
                    progress.cancel(); completion(failure("interrupted")); return
                }
                moveProgress = progress
                lastAction = name
                lastResult = "moving"
                if gesture {
                    gaze = .gesture(until: started + 4)
                } else {
                    gaze = .fixed
                    stopCamera()
                }
                reportInfo("accepted \(name)")
                let deadline = clock + 2.5
                repeat {
                    try await Task.sleep(nanoseconds: 100_000_000)
                } while token == generation && !progress.isFinished && !progress.isCancelled && clock < deadline
                guard token == generation, cancellation?.isCancelled != true else {
                    progress.cancel(); completion(failure("interrupted")); return
                }
                moveProgress = nil
                let result = progress.isCancelled ? "cancelled" : progress.isFinished ? "finished" : "unconfirmed"
                if result == "unconfirmed" { progress.cancel() }
                reportInfo("\(name) \(result) pitch=\(position?.x ?? .nan) yaw=\(position?.y ?? .nan)")
                busy = false
                lastResult = result
                scene.note(name + "_" + result, at: clock)
                var response: [String: Any] = ["action": name, "result": result,
                                               "mode": gesture ? "gesture" : "hold"]
                if let direction = MuseDockDirection(rawValue: name), let initial, let end = position,
                   sampledAt > started,
                   let delta = direction.measuredDegrees(from: direction.horizontal ? initial.y : initial.x,
                                                         to: direction.horizontal ? end.y : end.x) {
                    response["delta_deg"] = delta
                    response["observed"] = delta * direction.degrees > 0 && abs(delta) >= 0.5
                }
                if result != "finished" { response["error"] = result }
                completion(CommandResult(success: result == "finished", value: response))
            } catch let error as Rejection { completion(failure(String(describing: error))) }
            catch {
                reportInfo("motor: \(error.localizedDescription)")
                completion(failure("motor_error"))
            }
        }
    }

    private func subscribeToEvents(of accessory: DockAccessory) {
        eventsTask?.cancel()
        guard #available(iOS 17.4, *) else { telemetry.streams[.events] = .unsupported; return }
        telemetry.streams[.events] = .waiting
        eventsTask = Task { @MainActor [weak self] in
            do {
                // Stagger secondary streams during DockKit session setup.
                try await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, self?.accessory == accessory else { return }
                PalDockUSBTrace.record("subscribe", ["stream": "accessory_events"])
                for await event in try accessory.accessoryEvents {
                    guard let self, self.running, !Task.isCancelled, self.accessory == accessory else { return }
                    let rawEvent: [String: Any]
                    switch event {
                    case let .button(id, pressed): rawEvent = ["type": "button", "id": id, "pressed": pressed]
                    case .cameraShutter: rawEvent = ["type": "cameraShutter"]
                    case .cameraFlip: rawEvent = ["type": "cameraFlip"]
                    case let .cameraZoom(factor): rawEvent = ["type": "cameraZoom", "factor": PalDockUSBTrace.finite(factor)]
                    @unknown default: rawEvent = ["type": "unknown", "sdk_value": String(describing: event)]
                    }
                    self.recordDockFeedback("accessory_event", rawEvent)
                    let input: PalDockTelemetry.Input
                    switch event {
                    case let .button(id, pressed): input = .button(id: id, pressed: pressed)
                    case .cameraShutter: input = .cameraShutter
                    case .cameraFlip: input = .cameraFlip
                    case let .cameraZoom(factor): input = .cameraZoom(factor: factor)
                    @unknown default: input = .unknown
                    }
                    self.telemetry.streams[.events] = .receiving
                    self.telemetry.record(.init(input: input, receivedAtUptime: self.clock))
                    if case let .button(_, pressed) = event, pressed, self.ready,
                       Date().timeIntervalSince(self.lastButton) >= 0.4 {
                        self.lastButton = Date()
                        self.motionEvent("stand_button")
                        self.onButton?()
                    }
                }
                if let self, !Task.isCancelled, self.accessory == accessory { self.telemetry.streams[.events] = .ended }
            } catch {
                guard let self, !Task.isCancelled, self.accessory == accessory else { return }
                self.recordDockFeedback("stream_error", ["stream": "accessory_events", "error": Self.errorTrace(error)])
                self.telemetry.streams[.events] = self.telemetryFailure(error)
                self.reportInfo("stream: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Camera

    private func startCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRunCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard granted, self?.ready == true, self?.gaze != .fixed else { return }
                    self?.configureAndRunCamera()
                }
            }
        default:
            reportInfo("camera permission unavailable")
            // Denied or restricted: the stand button still works, the camera stays off.
            break
        }
    }

    private func configureAndRunCamera() {
        startFollowWatch()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.cameraConfigured {
                self.cameraConfigured = self.configureTrackingCamera()
            }
            guard self.cameraConfigured else { return }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    // Runs on sessionQueue. Roll back a partial configuration so the next
    // start (including after an interruption) can retry all required components.
    private func configureTrackingCamera() -> Bool {
        session.beginConfiguration()
        var complete = false
        defer {
            if !complete {
                session.inputs.forEach { session.removeInput($0) }
                session.outputs.forEach { session.removeOutput($0) }
            }
            session.commitConfiguration()
        }
        session.sessionPreset = .hd1280x720
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        visionCameraRotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        guard session.canAddOutput(metadataOutput) else { return false }
        session.addOutput(metadataOutput)
        guard metadataOutput.availableMetadataObjectTypes.contains(.face),
              session.canAddOutput(heartbeat) else { return false }
        session.addOutput(heartbeat)
        metadataOutput.metadataObjectTypes = [.face]
        metadataOutput.setMetadataObjectsDelegate(self, queue: sessionQueue)
        heartbeat.alwaysDiscardsLateVideoFrames = true
        heartbeat.setSampleBufferDelegate(self, queue: sessionQueue)
        complete = true
        return true
    }

    private func stopCamera() {
        if ready && !busy { brakeFollow("hold") }
        faceDriveActive = false
        followWatch?.cancel()
        followWatch = nil
        followIMU.stopDeviceMotionUpdates()
        setSweepVision(nil)
        frameAt = -.infinity
        handoffFaceAt = -.infinity
        attentionAnchor = nil
        followLock = PalFollowLock()
        scene.suspend()
        telemetry.tracking = nil
        telemetry.visionFaces = nil
        telemetry.streams[.vision] = liveTelemetry.enabled ? .waiting : .paused
        targets.removeAll()
        sessionQueue.async { [self] in
            self.frameFaces = 0
            self.lastFaceMetadata = -.infinity
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func setSweepVision(_ token: UUID?) {
        sweepVisionToken = token
        sweepPrevious = nil
        sweepConfirmed = nil
        sessionQueue.async { [weak self] in
            self?.sweepCameraToken = token
            self?.lastSweepFrame = -.infinity
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        let faces = metadataObjects.filter { $0.type == .face }
        frameFaces = faces.count
        lastFaceMetadata = ProcessInfo.processInfo.systemUptime
        let present = !faces.isEmpty
        let stamp = lastFaceMetadata
        let single = faces.count == 1
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ready else { return }
            self.handoffFaceAt = single ? stamp : -.infinity
            if let face = faces.first as? AVMetadataFaceObject, single,
               self.trackingFrames, PalAttentionAnchor.centered(face.bounds),
               self.clock - self.sampledAt <= 0.5, let pose = self.freshPose {
                self.attentionAnchor = .init(pose: pose, time: stamp)
            } else {
                self.attentionAnchor = nil
            }
        }
        let now = Date()
        guard present, now.timeIntervalSince(lastTrackSent) >= 0.08 else { return }
        lastTrackSent = now
        let dimensions = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            .map { CMVideoFormatDescriptionGetDimensions($0.activeFormat.formatDescription) }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.trackingFrames, self.clock - stamp < 0.15,
                  let face = faces.first as? AVMetadataFaceObject,
                  self.followLock.accept(face: face.faceID, time: stamp) else { return }
            self.track(faces.filter { ($0 as? AVMetadataFaceObject)?.faceID == face.faceID }, dimensions: dimensions)
        }
    }

    private func track(_ faces: [AVMetadataObject], dimensions: CMVideoDimensions?) {
        guard trackingFrames, !awaitingReturn, let accessory, trackingTask == nil,
              let pose = freshPose, telemetry.motion?.error == nil,
              let range = telemetry.limits?.pitch?.radians, range.contains(pose.pitch),
              !DockAccessoryManager.shared.isSystemTrackingEnabled else { return }
        guard let sample = followIMU.deviceMotion, (0...0.2).contains(clock - sample.timestamp),
              let physical = PalPhysicalOrientation.resolve(x: sample.gravity.x, y: sample.gravity.y)
        else { brakeFollow("orientation_unknown"); return }
        let cameraOrientation: DockAccessory.CameraOrientation
        switch physical {
        case .left: cameraOrientation = .landscapeLeft
        case .right: cameraOrientation = .landscapeRight
        case .portrait: cameraOrientation = .portrait
        case .upsideDown: cameraOrientation = .portraitUpsideDown
        }
        lastFaceCommand = clock
        faceDriveActive = true
        faceTaskID &+= 1
        let taskID = faceTaskID
        PalDockUSBTrace.record("follow_frame", ["orientation":String(describing: cameraOrientation), "device": String(describing: Self.currentCameraOrientation()),
            "x":faces[0].bounds.midX, "y":faces[0].bounds.midY])
        let token = generation
        let info = DockAccessory.CameraInformation(
            captureDevice: .builtInWideAngleCamera,
            cameraPosition: .front,
            orientation: cameraOrientation,
            cameraIntrinsics: nil,
            referenceDimensions: dimensions.map { CGSize(width: Int($0.width), height: Int($0.height)) }
        )
        trackingTask = Task { @MainActor [weak self] in
            defer { if self?.generation == token && self?.faceTaskID == taskID { self?.trackingTask = nil } }
            guard self?.trackingFrames == true, self?.faceTaskID == taskID, self?.faceDriveActive == true, !Task.isCancelled else { return }
            do {
                try await accessory.track(faces, cameraInformation: info)
                if let self, self.generation == token {
                    if self.lastTrackingUpdate == -.infinity || self.gaze != .follow {
                        self.reportInfo("follow resumed")
                        if self.gaze != .fixed && !self.busy { self.gaze = .follow }
                    }
                    self.lastTrackingUpdate = self.clock
                }
            } catch {
                guard let self, !self.trackErrorReported else { return }
                self.trackErrorReported = true
                self.reportInfo("dock track error: \(error.localizedDescription)")
            }
        }
    }

    private func reportInfo(_ message: String) {
        Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "dock")
            .info("\(message, privacy: .private)")
        #if DEBUG
        MuseDockLog.write(message)
        #endif
    }

    private func subscribeToBattery(of accessory: DockAccessory) {
        batteryTask?.cancel()
        guard #available(iOS 18.0, *) else { telemetry.streams[.battery] = .unsupported; return }
        telemetry.streams[.battery] = .waiting
        batteryTask = Task { @MainActor [weak self] in
            do {
                // Stagger secondary streams during DockKit session setup.
                try await Task.sleep(nanoseconds: 550_000_000)
                guard !Task.isCancelled, self?.accessory == accessory else { return }
                PalDockUSBTrace.record("subscribe", ["stream": "battery"])
                for await state in try accessory.batteryStates {
                    guard let self, self.running, !Task.isCancelled, self.accessory == accessory else { return }
                    self.recordDockFeedback("battery", ["name": state.name, "level": PalDockUSBTrace.finite(state.batteryLevel),
                                                       "low": state.lowBattery, "charge_state": String(describing: state.chargeState)])
                    let charge: PalDockTelemetry.Charge
                    switch state.chargeState {
                    case .charging: charge = .charging
                    case .notCharging: charge = .notCharging
                    case .notChargeable: charge = .notChargeable
                    @unknown default: charge = .unknown
                    }
                    let level = state.batteryLevel
                    self.telemetry.streams[.battery] = .receiving
                    self.telemetry.record(.init(name: state.name, level: (0.0...1.0).contains(level) ? level : nil,
                                                low: state.lowBattery, charge: charge, receivedAtUptime: self.clock))
                    self.batteryLow = state.lowBattery
                    let report = "dock battery raw=\(state.batteryLevel) low=\(state.lowBattery)\(state.chargeState == .charging ? ", charging" : "")"
                    if report != self.lastBatteryReport {
                        self.lastBatteryReport = report
                        self.reportInfo(report)
                    }
                }
                if let self, !Task.isCancelled, self.accessory == accessory { self.telemetry.streams[.battery] = .ended }
            } catch {
                guard let self, !Task.isCancelled, self.accessory == accessory else { return }
                self.recordDockFeedback("stream_error", ["stream": "battery", "error": Self.errorTrace(error)])
                self.telemetry.streams[.battery] = self.telemetryFailure(error)
                self.reportInfo("stream: \(error.localizedDescription)")
            }
        }
    }

    private static func currentCameraOrientation() -> DockAccessory.CameraOrientation {
        switch UIDevice.current.orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .faceUp: return .faceUp
        case .faceDown: return .faceDown
        default: return .unknown
        }
    }
}
#endif
#if DEBUG
// Local bounded engineering trace, never part of Muse diagnostics uploads.
enum MuseDockLog {
    private static let queue = DispatchQueue(label: "PalAgain.dock.trace")
    static func write(_ message: String) {
        queue.async {
            let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PalDock.log")
            var lines = (try? String(contentsOf: url, encoding: .utf8))?.components(separatedBy: "\n") ?? []
            lines.append("\(ISO8601DateFormatter().string(from: Date())) \(message)")
            try? lines.suffix(600).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
#endif

#if canImport(DockKit)
@available(iOS 17.0, *)
extension MuseDockController: AVCaptureVideoDataOutputSampleBufferDelegate {
    private func observeVisionFrame(_ sample: CMSampleBuffer, from connection: AVCaptureConnection,
                                    at now: TimeInterval) {
        guard let token = visionCameraToken, !visionBusy, now - lastVisionFrame >= 0.33,
              let image = CMSampleBufferGetImageBuffer(sample),
              let rotation = visionCameraRotation?.videoRotationAngleForHorizonLevelCapture else { return }
        // Analyze the existing buffer with the remaining rotation, not a second capture session.
        let angle = Double(rotation - connection.videoRotationAngle)
        guard angle.isFinite else { return }
        let turns = (Int((angle.truncatingRemainder(dividingBy: 360) / 90).rounded()) % 4 + 4) % 4
        let orientations: [CGImagePropertyOrientation] = connection.isVideoMirrored
            ? [.upMirrored, .leftMirrored, .downMirrored, .rightMirrored]
            : [.up, .right, .down, .left]
        let orientation = orientations[turns]
        let detectPeople = now - lastPersonFrame >= 1 && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
        if detectPeople { lastPersonFrame = now }
        lastVisionFrame = now
        visionBusy = true
        visionQueue.async { [weak self] in
            guard let self else { return }
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: orientation)
            let result: Result<[PalDockTelemetry.VisionFaces.Face], Error> = Result {
                try handler.perform([request])
                return (request.results ?? []).map { face in
                    .init(bounds: face.boundingBox, angles: .init(
                        yaw: face.yaw?.doubleValue ?? .nan, pitch: face.pitch?.doubleValue ?? .nan,
                        roll: face.roll?.doubleValue ?? .nan),
                        confidence: Double(face.confidence),
                        hasEyes: face.landmarks?.leftEye != nil && face.landmarks?.rightEye != nil,
                        hasLips: face.landmarks?.innerLips != nil && face.landmarks?.outerLips != nil)
                }
            }
            // A failed body request must not suppress successful face observations.
            let people: [VNHumanObservation]? = {
                guard detectPeople else { return nil }
                let humans = VNDetectHumanRectanglesRequest()
                humans.upperBodyOnly = true
                do { try handler.perform([humans]); return humans.results ?? [] }
                catch { return nil }
            }()
            self.sessionQueue.async { self.visionBusy = false }
            DispatchQueue.main.async {
                guard self.visionConsentToken == token, self.liveTelemetry.enabled, self.ready,
                      self.gaze != .fixed, self.clock - now < 1.5 else { return }
                if let people {
                    let seq = self.liveTelemetry.nextSequence
                    self.recordDockFeedback("vision_people", ["frame_uptime_s": now, "count": people.count,
                        "camera": "dock_front", "image_exif_orientation": Int(orientation.rawValue)])
                    for (index, human) in people.prefix(8).enumerated() {
                        self.recordDockFeedback("vision_person", ["frame_seq": seq, "frame_uptime_s": now,
                            "person_index": index, "rect": Self.rectTrace(human.boundingBox),
                            "confidence": Double(human.confidence)])
                    }
                }
                switch result {
                case .success(let faces):
                    self.telemetry.streams[.vision] = .receiving
                    self.telemetry.visionFaces = .init(receivedAtUptime: now, faces: faces)
                    let frame = self.liveTelemetry.nextSequence
                    self.recordDockFeedback("vision", [
                        "face_count": faces.count, "frame_uptime_s": now,
                        "camera": "dock_front", "image_exif_orientation": Int(orientation.rawValue)
                    ])
                    for (index, face) in faces.enumerated() {
                        self.recordDockFeedback("vision_face", [
                            "frame_seq": frame, "frame_uptime_s": now, "face_index": index,
                            "rect": Self.rectTrace(face.bounds), "confidence": PalDockUSBTrace.finite(face.confidence),
                            "yaw_rad": face.angles.yaw.map { $0 as Any } ?? NSNull(),
                            "pitch_rad": face.angles.pitch.map { $0 as Any } ?? NSNull(),
                            "roll_rad": face.angles.roll.map { $0 as Any } ?? NSNull(),
                            "eye_landmarks_available": face.hasEyes, "lip_landmarks_available": face.hasLips
                        ])
                    }
                case .failure(let error):
                    if case .failed = self.telemetry.streams[.vision] { return }
                    self.telemetry.visionFaces = nil
                    self.telemetry.streams[.vision] = .failed("Vision")
                    self.recordDockFeedback("stream_error", ["stream": "vision", "error": Self.errorTrace(error)])
                }
            }
        }
    }

    private func observeSweepFrame(_ sample: CMSampleBuffer, from connection: AVCaptureConnection, at now: Double) {
        guard let token = sweepCameraToken, !sweepVisionBusy, now - lastSweepFrame >= (ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ||
                  ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.14 : 0.062),
              let image = CMSampleBufferGetImageBuffer(sample),
              let rotation = visionCameraRotation?.videoRotationAngleForHorizonLevelCapture else { return }
        let angle = Double(rotation - connection.videoRotationAngle)
        guard angle.isFinite else { return }
        let turns = (Int((angle.truncatingRemainder(dividingBy: 360) / 90).rounded()) % 4 + 4) % 4
        let orientations: [CGImagePropertyOrientation] = connection.isVideoMirrored
            ? [.upMirrored, .leftMirrored, .downMirrored, .rightMirrored]
            : [.up, .right, .down, .left]
        let orientation = orientations[turns]
        lastSweepFrame = now
        sweepVisionBusy = true
        sweepVisionQueue.async { [weak self] in
            guard let self else { return }
            let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: orientation)
            let faces = VNDetectFaceRectanglesRequest()
            let bodies = VNDetectHumanRectanglesRequest()
            bodies.upperBodyOnly = true
            var observation: SweepFrame?
            if (try? handler.perform([faces])) != nil,
               let face = faces.results?.filter({ $0.confidence >= 0.55 }).max(by: {
                   $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
               }) {
                observation = SweepFrame(at: now, box: face.boundingBox, face: true)
            } else if (try? handler.perform([bodies])) != nil,
                      let body = bodies.results?.filter({ $0.confidence >= 0.6 }).max(by: {
                          $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
                      }) {
                observation = SweepFrame(at: now, box: body.boundingBox, face: false)
            }
            self.sessionQueue.async { self.sweepVisionBusy = false }
            let frame = observation
            DispatchQueue.main.async {
                guard self.sweepVisionToken == token, self.searching, self.ready else { return }
                let latency = self.clock - now
                self.sweepSamples += 1
                self.sweepMaxLatency = max(self.sweepMaxLatency, latency)
                guard latency < 0.6 else { return }
                if let frame, let previous = self.sweepPrevious, frame.face == previous.face,
                   now - previous.at <= 0.65, abs(frame.box.midX - previous.box.midX) <= 0.22,
                   abs(frame.box.midY - previous.box.midY) <= 0.22 {
                    self.sweepConfirmed = frame
                } else {
                    self.sweepConfirmed = nil
                }
                self.sweepPrevious = frame
            }
        }
    }

    // No pixels are copied. A frame heartbeat distinguishes an empty view from a stopped camera.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        if sweepCameraToken != nil {
            observeSweepFrame(sampleBuffer, from: connection, at: now)
        } else {
            observeVisionFrame(sampleBuffer, from: connection, at: now)
        }
        guard now - lastFrameCheck > 0.25, let camera = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        lastFrameCheck = now
        let count = now - lastFaceMetadata < 0.8 ? frameFaces : 0
        let f = Double(camera.lensAperture)
        let ev = log2(f * f * 100 / (camera.exposureDuration.seconds * Double(camera.iso)))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ready, self.clock - now < 0.6,
                  self.trackingFrames || self.searching else { return }
            self.frameAt = now
            self.frameCount = count
            self.frameSerial &+= 1
            guard self.trackingFrames else { return }
            let oldCount = self.scene.faces
            self.scene.observe(count: count, ev: ev, now: now)
            if count > 0, self.scene.faces == count, let point = self.freshPose {
                self.lastSeen = point
                self.lastSeenAt = now
            }
            if let stable = self.scene.faces {
                if stable > 0 && self.awaitingReturn {
                    self.awaitingReturn = false
                    if oldCount != 0 { self.scene.note("found", at: now) }
                }
                if oldCount != stable {
                    self.reportInfo("view count=\(stable)")
                    let faceEdge = stable == 0 ? "face_lost" : ((oldCount ?? 0) == 0 ? "face_entered" : "faces_changed")
                    self.motionEvent(faceEdge, faces: stable)
                    // Wait for a fresh face in view. Only an explicit dock.find may sweep.
                }
                if self.following { self.onPresence?(stable, self.scene.light) }
            }
        }
    }

    private var freshPose: MuseDockPose? {
        guard let position, position.x.isFinite, position.y.isFinite, clock - sampledAt < 2 else { return nil }
        return MuseDockPose(pitch: position.x, yaw: position.y)
    }

    private func subscribeToSubjects(_ dock: DockAccessory) {
        guard #available(iOS 18, *) else { telemetry.streams[.subjects] = .unsupported; return }
        telemetry.streams[.subjects] = .waiting
        subjectTask?.cancel()
        subjectTask = Task { @MainActor [weak self] in
            do {
                // Stagger secondary streams during DockKit session setup.
                try await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, self?.accessory == dock else { return }
                PalDockUSBTrace.record("subscribe", ["stream": "tracking"])
                for await state in try dock.trackingStates {
                    guard let self, !Task.isCancelled, self.accessory == dock else { return }
                    let stamp = state.time.timeIntervalSince1970
                    if self.liveTelemetry.enabled {
                        let subjects = Self.subjectsTrace(state)
                        let now = self.clock
                        let tick = self.liveTelemetry.nextSequence
                        self.liveTelemetry.record("tracking", payload: [
                            "sdk_utc_epoch_s": stamp, "subject_count": subjects.count
                        ], now: now)
                        for (index, subject) in subjects.enumerated() {
                            var payload = subject
                            payload["tracking_seq"] = tick
                            payload["subject_index"] = index
                            self.liveTelemetry.record("tracking_subject", payload: payload, now: now)
                        }
                    }
                    PalDockUSBTrace.record("tracking", ["sdk_utc_epoch_s": stamp,
                                                        "subjects": Self.subjectsTrace(state)])
                    let subjects = state.trackedSubjects.compactMap { subject -> PalDockTelemetry.Subject? in
                        switch subject {
                        case .person(let person):
                            return .init(kind: .person, sessionID: person.identifier, rect: person.rect,
                                         saliencyRank: person.saliencyRank, speakingConfidence: person.speakingConfidence,
                                         lookingAtCameraConfidence: person.lookingAtCameraConfidence)
                        case .object(let object):
                            return .init(kind: .object, sessionID: object.identifier, rect: object.rect,
                                         saliencyRank: object.saliencyRank, speakingConfidence: nil,
                                         lookingAtCameraConfidence: nil)
                        @unknown default: return nil
                        }
                    }
                    self.telemetry.streams[.subjects] = .receiving
                    self.telemetry.tracking = .init(timestamp: state.time, subjects: subjects)
                    guard self.trackingFrames else { continue }
                    self.targets = state.trackedSubjects.compactMap { subject in
                        guard case .person(let person) = subject else { return nil }
                        return (person.identifier, Double(person.rect.midX), person.speakingConfidence, person.lookingAtCameraConfidence)
                    }
                    self.targetsAt = self.clock
                }
                if let self, !Task.isCancelled, self.accessory == dock {
                    self.telemetry.streams[.subjects] = .ended
                    self.telemetry.tracking = nil
                }
            } catch {
                guard let self, !Task.isCancelled, self.accessory == dock else { return }
                self.recordDockFeedback("stream_error", ["stream": "tracking", "error": Self.errorTrace(error)])
                self.telemetry.streams[.subjects] = self.telemetryFailure(error)
                self.telemetry.tracking = nil
                self.reportInfo("subjects unavailable")
            }
        }
    }

    private func watch(_ cursor: String?, cancellation: MuseDockCommandCancellation?, _ done: @escaping (CommandResult) -> Void) {
        guard !waiting else { done(failure("watch_busy")); return }
        waiting = true
        let baseline = scene.watchBaseline(cursor)
        let task = Task { @MainActor in
            defer { waiting = false }
            let deadline = clock + 12
            while running, !Task.isCancelled, !scene.changed(since: baseline), clock < deadline {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled, cancellation?.isCancelled != true else { done(failure("interrupted")); return }
            guard running else { done(failure("dock_inactive")); return }
            var data = status()
            data["changed"] = scene.changed(since: baseline)
            done(CommandResult(success: true, value: data))
        }
        cancellation?.onCancel { task.cancel() }
    }

    @available(iOS 18, *)
    func extra(_ name: String, _ args: [String: Any], cancellation: MuseDockCommandCancellation? = nil,
               motionEdge: (@Sendable (Bool) -> Void)? = nil, _ done: @escaping (CommandResult) -> Void) {
        guard cancellation?.isCancelled != true else { done(failure("interrupted")); return }
        if name == "dock.telemetry" {
            let cursor = args["cursor"] as? String
            let page = liveTelemetry.page(after: cursor, now: clock)
            guard let wait = args["wait_ms"] as? String else { done(page); return }
            guard let ms = Int(wait), (0...12000).contains(ms), cursor != nil else {
                done(failure("invalid_arguments")); return
            }
            guard page.success, ms > 0, (page.value["events"] as? [[String: Any]])?.isEmpty == true else {
                done(page); return
            }
            let next = liveTelemetry.nextSequence, until = clock + Double(ms) / 1000
            Task { @MainActor in
                while running, liveTelemetry.enabled, next == liveTelemetry.nextSequence, clock < until,
                      cancellation?.isCancelled != true { try? await Task.sleep(nanoseconds: 25_000_000) }
                guard running, cancellation?.isCancelled != true else { done(failure("interrupted")); return }
                done(liveTelemetry.page(after: cursor, now: clock))
            }
            return
        }
        if name == "dock.watch" { watch(args["cursor"] as? String, cancellation: cancellation, done); return }
        #if DEBUG
        if ["dock.sequence", "dock.gesture", "dock.place", "dock.find", "dock.orientation", "dock.recipe"].contains(name),
           deferDuringFlow(cancellation, done, action: { self.extra(name, args, cancellation: cancellation, done) }) { return }
        if name == "dock.recipe" {
            let key = "PalVerifiedStandRecipes.v1"
            var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
            guard let fields = args as? [String: String], let action = fields["action"] else {
                done(failure("invalid_arguments")); return
            }
            if action == "list", fields.count == 1 {
                done(.init(success: true, value: ["recipes": saved])); return
            }
            guard !busy, let label = fields["name"], (1...32).contains(label.count),
                  label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else {
                done(failure(busy ? "dock_busy" : "invalid_recipe_name")); return
            }
            if action == "forget", fields.count == 2 {
                guard saved.removeValue(forKey: label) != nil else { done(failure("unknown_recipe")); return }
                UserDefaults.standard.set(saved, forKey: key)
                done(.init(success: true, value: ["forgotten": true])); return
            }
            let recipe: PalMotionRecipe
            if action == "learn", saved[label] == nil, saved.count < 16, let plan = PalMotionRecipe(fields) {
                recipe = plan
            } else if action == "run", fields.count == 2, let existing = saved[label], let plan = PalMotionRecipe(existing) {
                recipe = plan
            } else { done(failure("invalid_or_duplicate_recipe")); return }
            performTunedMotion(recipe.axis == "yaw" ? .right : .down, gesture: "recipe",
                               tuning: .init(degrees: nil, duration: recipe.seconds, speed: nil),
                               recipe: recipe, cancellation: cancellation) { result in
                guard result.success else { done(result); return }
                var value = result.value
                let verified = recipe.verified(result) && cancellation?.isCancelled != true
                if action == "learn" && verified {
                    saved[label] = recipe.fields
                    UserDefaults.standard.set(saved, forKey: key)
                }
                value["saved"] = action == "learn" && verified
                value["verified"] = verified
                if !verified { value["error"] = "recipe_not_verified" }
                done(.init(success: verified, value: value))
            }
            return
        }
        if name == "dock.velocity_lab" {
            guard liveTelemetry.enabled, ready, !busy, !motionFault, gaze == .fixed,
                  velocityLease == nil, let dock = accessory,
                  orientationProbe == nil, let action = args["action"] as? String,
                  ["turn","shake"].contains(action),
                  let raw = args["degrees"] as? String, let degrees = Double(raw), degrees.isFinite,
                  let axisName = (args["axis"] ?? "yaw") as? String, ["yaw","pitch"].contains(axisName),
                  let limits = try? dock.limits, let axis = axisName == "pitch" ? limits.pitch : limits.yaw,
                  axis.maximumSpeed.isFinite, axis.maximumSpeed > 0 else {
                done(failure("velocity_lab_not_ready_or_invalid")); return
            }
            let pitch = axisName == "pitch"
            let gesture = action == "shake"
            guard !gesture || degrees > 0, abs(degrees) >= (pitch ? 5 : 20) else {
                done(failure("velocity_lab_angle_unverified")); return
            }
            let maximum = axis.maximumSpeed * 180 / .pi
            let requested = (args["speed_deg_s"] as? String).flatMap(Double.init) ?? maximum
            guard requested.isFinite, requested > 0, requested <= maximum + 0.1 else {
                done(failure("velocity_lab_speed_outside_stand_limit")); return
            }
            let fraction = min(1, requested / maximum)
            // Diagnostics only: lead for measured braking, not a speed cap.
            let lead = min(abs(degrees) * 0.45, pitch ? 4 : 16)
            Task { @MainActor in
                let result = await debugDockVelocityTurn(degrees:degrees,speedFraction:fraction,
                    stopLead:lead,pitch:pitch,gesture:gesture,cancellation:cancellation,motionEdge:motionEdge)
                done(result)
            }
            return
        }
        if name == "dock.flow_lab" {
            guard liveTelemetry.enabled else { done(failure("dock_telemetry_not_allowed")); return }
            let action = args["action"] as? String
            if action == "reports" {
                done(.init(success:true, value:["reports":flowReports])); return
            }
            guard action == "pulse", !motionFault, gaze == .fixed,
                  let raw = args["rate"] as? String,
                  let ms = Int(args["ms"] as? String ?? "250"),
                  let pulse = FlowPulse(raw.contains(",") ? raw : raw + ",-" + raw, milliseconds:ms) else {
                done(failure("invalid_pulse_or_not_in_hold")); return
            }
            flowTransaction(target:nil, offsets:[.init()], pulse:pulse, resume:false, cancellation:cancellation, done)
            return
        }
        if name == "dock.recenter" {
            flowTransaction(target: nil, recenter: true, resume: args["finish"] as? String == "follow",
                            cancellation: cancellation, done)
            return
        }
        if name == "dock.orientation" {
            flowTransaction(target: args["target"] as? String ?? "", cancellation: cancellation, done)
            return
        }
        if name == "dock.flow_snapshot" {
            flowTransaction(target: nil, includeRaw: args["raw"] as? String == "yes", cancellation: cancellation, done)
            return
        }
        if name == "dock.capabilities" {
            let flow = accessory?.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true
            let capabilities: [[String: Any]] = [
                ["command": "dock.telemetry", "kind": "read", "requires_telemetry_permission": true, "history": true],
                ["command":"dock.velocity_lab","kind":"native_velocity_diagnostics","actions":["turn","shake"]],
                ["command":"dock.flow_lab","kind":"diagnostics","actions":["reports","pulse"]],
                ["command": "dock.flow_snapshot", "kind": "read", "requires_telemetry_permission": true,
                 "temporarily_pauses_tracking": true, "requires_flow_2_pro": true, "raw_option": "yes"],
                ["command": "dock.recipe", "kind": "verified_motion", "actions": ["learn", "run", "list", "forget"]],
                ["command": "dock.recenter", "kind": "movement", "requires_flow_2_pro": true,
                 "requires_telemetry_permission": true, "temporarily_pauses_tracking": true, "finish": ["hold", "follow"]],
                ["command": "dock.orientation", "kind": "movement", "targets": ["portrait", "landscape"],
                 "requires_flow_2_pro": true, "temporarily_pauses_tracking": true],
                ["command": "dock.look", "kind": "movement", "parameters": ["direction", "degrees", "duration_s", "speed_deg_s"]],
                ["command": "dock.sequence", "kind": "composite_movement", "parameters": ["steps", "finish", "async", "continuous", "precision", "save_as"]],
                ["command": "dock.library", "kind": "local_programs", "actions": ["list", "get", "save", "replace", "forget"]],
                ["command": "dock.gesture", "kind": "movement", "parameters": ["name", "degrees", "duration_s", "speed_deg_s"]],
                ["command": "dock.find", "kind": "movement"], ["command": "dock.watch", "kind": "read"],
                ["command": "dock.focus", "kind": "tracking"], ["command": "dock.place", "kind": "movement_or_presets"]
            ]
            var axes: [String: Bool] = [:]
            if let accessory, let limits = try? accessory.limits {
                axes = ["yaw": limits.yaw != nil, "pitch": limits.pitch != nil, "roll": limits.roll != nil]
            }
            done(.init(success: true, value: ["flow_2_pro": flow, "dock_ready": ready, "telemetry_allowed": liveTelemetry.enabled,
                "dockkit_reported_axes": axes, "model": accessory?.hardwareModel as Any? ?? NSNull(),
                "roll_channel": axes["roll"] == true ? "dockkit" : (flow ? "insta360_ptz_ble" : "unavailable"),
                "flow_roll": ["max_offset_deg": 40, "mixed_pitch_deg": 10, "mixed_yaw_deg": 30, "landscape_only": false, "preserves_mount_orientation": true, "sync_only": false, "async_status": "dock.status flow_jobs and flow_job telemetry",
                    "max_legs_including_return": 30, "auto_return": true, "temporarily_disconnects_dockkit": true,
                    "requires_telemetry_permission": true, "steps": ["roll", "pitch", "yaw", "wait_s", "home:start"]] as [String: Any],
                "orientation_channel": flow ? "insta360_ptz_ble" : "unavailable",
                "capabilities": capabilities]))
            return
        }
        #endif
        #if DEBUG
        guard velocityLease == nil else { done(failure("dock_busy")); return }
        #endif
        guard ready, let dock = accessory else { done(failure("dock_unavailable")); return }
        if let faultReason { done(failure(faultReason)); return }
        if name == "dock.sequence", busy, asyncSequenceRunning, let pendingTask = operationTask {
            let queuedGeneration = generation
            Task { @MainActor [weak self] in
                await pendingTask.value
                guard let self, cancellation?.isCancelled != true else { done(self?.failure("interrupted") ?? .init(success: false, value: ["error": "interrupted"])); return }
                guard self.generation == queuedGeneration, self.lastResult == "finished", self.ready, let dock = self.accessory, !self.busy else { done(self.failure("dock_busy")); return }
                guard let route = PalDockSequence(args) else { done(self.failure("invalid_sequence")); return }
                self.runSequence(route, dock: dock, cancellation: cancellation, done: done)
            }
            return
        }
        guard !busy else { done(failure("dock_busy")); return }
        switch name {
        case "dock.distance":
            guard let side = args["camera"] as? String, ["front","back"].contains(side) else {
                done(failure("invalid_camera")); return
            }
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
                done(failure("permission_required")); return
            }
            let token = beginCommand(cancellation)
            let resume = gaze != .fixed
            let reader = PalDepthReader()
            depthReader = reader
            stopCamera()
            operationTask = Task { @MainActor in
                await trackingTask?.value
                await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                    sessionQueue.async { waiter.resume() }
                }
                guard generation == token, cancellation?.isCancelled != true, UIApplication.shared.applicationState == .active else {
                    if generation == token && cancellation?.isCancelled != true { busy = false; depthReader = nil }
                    done(failure("interrupted")); return
                }
                reader.sample(front: side == "front") { [self] result in
                    guard self.generation == token, cancellation?.isCancelled != true else {
                        done(CommandResult(success: false, value: ["error":"interrupted"])); return
                    }
                    self.busy = false
                    self.depthReader = nil
                    if resume { self.startCamera() }
                    var value = result.value
                    value["camera"] = side
                    done(CommandResult(success: result.success, value: value))
                }
            }
        case "dock.gesture":
            let key: String
            switch args["name"] as? String {
            case "yes","да","кивни": key = "yes"
            case "full_yes","полное согласие": key = "full_yes"
            case "no","нет","покачай головой": key = "no"
            case "wakeup","проснись": key = "wakeup"
            case "kapow","удивись": key = "kapow"
            default: done(failure("invalid_gesture")); return
            }
            var row = args.filter { MuseDockTuning.optionKeys.contains($0.key) }
            row["gesture"] = key
            guard let route = PalDockSequence(["steps": [row]]) else {
                done(failure("invalid_motion_parameters")); return
            }
            runSequence(route, dock: dock, cancellation: cancellation, done: done)
        case "dock.find": findFast(cancellation: cancellation, done)
        case "dock.focus":
            guard following, clock - targetsAt < 1.5, !targets.isEmpty else {
                done(failure("subjects_unavailable")); return
            }
            let target: FocusTarget?
            switch args["target"] as? String {
            case "left", "слева": target = targets.min { $0.x < $1.x }
            case "right", "справа": target = targets.max { $0.x < $1.x }
            case "speaker", "говорящий": target = targets.filter { ($0.speech ?? 0) >= 0.65 }.max { ($0.speech ?? 0) < ($1.speech ?? 0) }
            default: done(failure("invalid_target")); return
            }
            guard let target else { done(failure("no_speaker_confidence")); return }
            let token = beginCommand(cancellation)
            operationTask = Task { @MainActor in
                defer { if token == generation && cancellation?.isCancelled != true { busy = false } }
                do {
                    try checkSession(token)
                    try await dock.selectSubjects([target.id])
                    try checkSession(token)
                    scene.note("focus_requested", at: clock)
                    done(CommandResult(success: true, value: ["selection":"requested", "x":target.x]))
                } catch { done(failure("selection_unavailable")) }
            }
        case "dock.place":
            let action = args["action"] as? String
            if action == "list" { done(CommandResult(success: true, value: ["places": places.keys.sorted()])); return }
            guard let label = args["name"] as? String, label.count <= 32, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { done(failure("invalid_label")); return }
            let key = label.lowercased()
            if action == "forget" {
                guard places.removeValue(forKey: key) != nil else { done(failure("unknown_place")); return }
                done(CommandResult(success: true, value: ["forgotten":true])); return
            }
            guard let pose = freshPose else { done(failure("no_position")); return }
            if action == "save" {
                guard places.count < 16 || places[key] != nil else { done(failure("place_limit")); return }
                places[key] = pose
                done(CommandResult(success: true, value: ["saved": key,"yaw_deg":pose.yaw * 180 / .pi,"pitch_deg":pose.pitch * 180 / .pi]))
            } else if action == "go", let target = places[key] {
                travel(target, cancellation: cancellation, done)
            } else { done(failure("unknown_place")) }
        case "dock.sequence":
            guard let route = PalDockSequence(args) else { done(failure("invalid_sequence")); return }
            runSequence(route, dock: dock, cancellation: cancellation, done: done)
        default: done(failure("unsupported_command"))
        }
    }

    // Compact motor log for command replies, dock.status, and dock.watch. Raw sensor
    // data stays in the separately permissioned dock.telemetry stream.
    private func motionEvent(_ event: String, step: Int? = nil, action: String? = nil,
                             faces: Int? = nil, since began: Double? = nil,
                             feedback: [String: Any] = [:]) {
        let now = clock
        motionSerial += 1
        var row: [String: Any] = ["seq": motionSerial, "ms": Int(now * 1000), "state": event]
        if let began { row["t_ms"] = max(0, Int((now - began) * 1000)) }
        if let step { row["step"] = step }
        if let action { row["action"] = action }
        if let faces { row["faces"] = faces }
        if let position, now - sampledAt < 1.5, position.y.isFinite, position.x.isFinite {
            row["age_ms"] = Int(max(0, now - sampledAt) * 1000)
            if let rate = telemetry.motion?.radiansPerSecond {
                if let y = rate.yaw { row["yaw_deg_s"] = (y * 1800 / .pi).rounded() / 10 }
                if let p = rate.pitch { row["pitch_deg_s"] = (p * 1800 / .pi).rounded() / 10 }
            }
            row["yaw_deg"] = (position.y * 1800 / .pi).rounded() / 10
            row["pitch_deg"] = (position.x * 1800 / .pi).rounded() / 10
        }
        for (key, value) in feedback where row[key] == nil { row[key] = value }
        motionLog.append(row)
        if motionLog.count > 96 { motionLog.removeFirst() }
        scene.note(event, at: now)
        recordDockFeedback("motion_step", row)
    }

    @available(iOS 18, *)
    private func runSequence(_ route: PalDockSequence, dock: DockAccessory,
                             cancellation: MuseDockCommandCancellation?, done: @escaping (CommandResult) -> Void) {
        let wasFollowing = gaze != .fixed
        let resumeFollow = route.resolvesToFollow(wasFollowing: wasFollowing)
        let usesFollowMidRoute = route.steps.contains {
            if case .track(true) = $0 { return true }
            return false
        }
        guard (!resumeFollow && !usesFollowMidRoute) || AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            done(failure("camera_unavailable")); return
        }
        guard let limits = telemetry.limits, let start = freshPose else { done(failure("no_position")); return }
        let personOrigin: PalAttentionAnchor?
        if route.reference == .person {
            guard wasFollowing, let anchor = attentionAnchor, anchor.usable(now: clock, current: start) else {
                done(failure("attention_reference_unavailable")); return
            }
            personOrigin = anchor
        } else { personOrigin = nil }
        #if DEBUG
        if limits.roll == nil, let offsets = route.flowPoints {
            // BLE handoff has no confirmed camera/pose snapshot at motor start yet.
            guard personOrigin == nil else { done(failure("attention_reference_unsupported_for_vendor_roll")); return }
            // Each leg has a 3 s feedback deadline. Leave room for discovery and return
            // inside the registry's 120 s command timeout.
            guard Double(offsets.count) * 3.3 + offsets.reduce(0.0, { $0 + $1.dwell }) + 18 < 119 else { done(failure("flow_roll_exceeds_deadline")); return }
            if !route.isAsync {
                flowTransaction(target: nil, offsets: offsets, resume: resumeFollow, cancellation: cancellation, done)
            } else {
                let id = UUID().uuidString
                var acknowledged = false
                var completed = false
                flowTransaction(target: nil, offsets: offsets, resume: resumeFollow, cancellation: cancellation) { [weak self] result in
                    completed = true
                    self?.recordFlowJob(id, phase: result.success ? "motion_finished" : "motion_failed", result: result)
                    if !acknowledged { done(result) }
                }
                // Admission is not a motor write or completion. The transaction
                // retains its exclusive motor session and cancellation path.
                if !completed, orientationProbe != nil {
                    acknowledged = true
                    recordFlowJob(id, phase: "accepted")
                    done(.init(success:true, value:["accepted":true, "async":true,
                        "job_id":id, "phase":"accepted", "completion_source":"dock.status flow_jobs or dock.telemetry flow_job"]))
                }
            }
            return
        }
        #endif
        // Reject unknown places and impossible static waypoints before touching tracking.
        do { _ = try route.plan(from: start, places: places, limits: limits) }
        catch { done(failure((error as? PalDockSequence.Invalid)?.rawValue ?? "invalid_sequence")); return }

        let token = beginCommand(cancellation)
        let began = clock
        let first = motionSerial
        tunedMotionActive = true
        asyncSequenceRunning = route.isAsync
        activeSequenceBegan = began
        activeSequenceStep = 0
        lastMovingLogAt = began
        lastAction = "sequence"
        lastResult = "moving"
        // Leave an already-running front camera warm when tracking will resume.
        gaze = .fixed
        if !resumeFollow && !usesFollowMidRoute { stopCamera() }
        else if route.mayHandOff(wasFollowing: wasFollowing), !wasFollowing { startCamera() }
        motionEvent("hold", since: began)
        var repliedAsync = false
        if route.isAsync {
            repliedAsync = true
            done(.init(success: true, value: [
                "accepted": true,
                "async": true,
                "started_seq": first,
                "latest_seq": motionSerial,
                "start_pose": [
                    "yaw_deg": (start.yaw * 1800 / .pi).rounded() / 10,
                    "pitch_deg": (start.pitch * 1800 / .pi).rounded() / 10
                ]
            ]))
        }

        operationTask = Task { @MainActor in
            var stepIndex = 0
            var completed = 0
            var problem: String?
            var originPose = start
            var finalPose = start

            // Framing is a tracking preference. On Flow, changing it during
            // manual motion can silence motionStates. Coalesce changes until
            // follow resumes, skipping settings which are already active.
            var pendingFraming: DockAccessory.FramingMode?
            var pendingROI: CGRect?
            func applyFraming() async throws {
                try checkSession(token)
                var changed = false
                if let mode = pendingFraming, mode != dock.framingMode {
                    try await dock.setFramingMode(mode)
                    try checkSession(token)
                    changed = true
                }
                if let region = pendingROI, region != dock.regionOfInterest {
                    try await dock.setRegionOfInterest(region)
                    try checkSession(token)
                    changed = true
                }
                if changed {
                    lastMotion = clock
                    observeMotion(dock)
                    motionEvent("framing_applied", step: stepIndex, since: began)
                }
                pendingFraming = nil
                pendingROI = nil
            }

            func clampToStandLimits(_ pose: MuseDockPose) -> MuseDockPose {
                let eps = 0.005
                let p = limits.pitch.map { min($0.radians.upperBound - eps, max($0.radians.lowerBound + eps, pose.pitch)) } ?? pose.pitch
                let y = limits.yaw.map { min($0.radians.upperBound - eps, max($0.radians.lowerBound + eps, pose.yaw)) } ?? pose.yaw
                return MuseDockPose(pitch: p, yaw: y).buffered(limits.pitch?.radians)
            }

            var block: PalMotionBlock?
            var completedBeforeBlock = 0
            func driveToTarget(_ target: MuseDockPose, from current: MuseDockPose, roll: Double = 0,
                               axes: PalDockSequence.Leg.Axes, tuning: MuseDockTuning,
                               directYaw: Bool, isGesture: Bool = false, precise: Bool) async throws -> MuseDockPose {
                let delta: MuseDockPose
                if directYaw {
                    delta = MuseDockPose(pitch: axes == .yaw ? 0 : target.pitch - current.pitch,
                                         yaw: axes == .pitch ? 0 : target.yaw - current.yaw)
                } else {
                    let ret = current.returning(to: target, yawRange: limits.yaw?.radians)
                    delta = MuseDockPose(pitch: axes == .yaw ? 0 : ret.pitch,
                                         yaw: axes == .pitch ? 0 : ret.yaw)
                }
                if abs(delta.yaw) < 0.008 && abs(delta.pitch) < 0.008 && abs(roll) < 0.008 {
                    return current
                }
                var seconds = isGesture ? 0.22 : 0.18
                for (to, distance, axis) in [(target.yaw, delta.yaw, limits.yaw), (target.pitch, delta.pitch, limits.pitch)] where abs(distance) > 1e-6 {
                    guard let axis else { throw PalDockSequence.Invalid.unsupported_axis }
                    guard axis.radians.contains(to),
                          let dur = tuning.durationForLeg(radians: distance, maximumRadiansPerSecond: axis.maximumRadiansPerSecond, gesture: isGesture)
                    else { throw PalDockSequence.Invalid.at_limit }
                    seconds = max(seconds, dur)
                }
                if roll != 0 {
                    guard let rollAxis = limits.roll,
                          let dur = tuning.durationForLeg(radians: roll, maximumRadiansPerSecond: rollAxis.maximumRadiansPerSecond)
                    else { throw PalDockSequence.Invalid.unsupported_axis }
                    seconds = max(seconds, dur)
                }
                if block != nil {
                    let endpoint = MuseDockPose(pitch: current.pitch + delta.pitch, yaw: current.yaw + delta.yaw)
                    block?.append(endpoint, step: stepIndex, seconds: seconds, tuning: tuning,
                                  horizontal: axes == .both ? nil : axes == .yaw, limits: limits)
                    return endpoint // planned, never reported as a measurement
                }
                try await rotate(dock, by: delta, roll: roll, token: token, requestedDuration: seconds)
                let horizontal: Bool? = axes == .both ? nil : (axes == .yaw)
                return try await confirmPlace(dock, token: token, moveEnd: clock, target: target,
                                              horizontal: horizontal, precise: precise)
            }

            do {
                await trackingTask?.value
                if wasFollowing, clock - lastTrackingUpdate < 0.22 {
                    let settleGap = max(0, 0.22 - (clock - lastTrackingUpdate))
                    if settleGap > 0 { try await Task.sleep(nanoseconds: UInt64(settleGap * 1e9)) }
                }
                var current = try await confirmedPose(token)
                if let anchor = personOrigin, !anchor.pose.near(current, tolerance: 3 * .pi / 180) {
                    // Tracking moved before reaching rest. No motor action has begun.
                    throw Rejection.attention_reference_changed
                }
                // Revalidate with the confirmed start rather than a moving sample.
                if personOrigin != nil {
                    do { _ = try route.plan(from: current, places: places, limits: limits) }
                    catch { throw Rejection.attention_reference_changed }
                }
                originPose = current
                var plannedRef = current
                let totalSteps = route.steps.count

                for (n, item) in route.steps.enumerated() {
                    try checkSession(token)
                    stepIndex = n
                    activeSequenceStep = n
                    let isLastStep = (n == totalSteps - 1)
                    if gaze == .follow {
                        switch item {
                        case .wait, .waitFor, .focus, .framing, .roi, .track(true): break
                        default:
                            gaze = .fixed
                            await trackingTask?.value
                            current = try await confirmedPose(token)
                            plannedRef = current
                            motionEvent("hold", step: n, since: began)
                        }
                    }
                    if route.continuous, PalDockSequence.joinsMotion(item), block == nil {
                        completedBeforeBlock = completed
                        block = PalMotionBlock(origin: current)
                    }
                    switch item {
                    case let .move(yaw, pitch, roll, tuning):
                        if gaze != .fixed { gaze = .fixed }
                        motionEvent(block == nil ? "begin" : "planning", step: n, action: "move", since: began)
                        let target = MuseDockPose(pitch: plannedRef.pitch + pitch, yaw: plannedRef.yaw + yaw).buffered(pitch == 0 ? nil : limits.pitch?.radians)
                        let axes: PalDockSequence.Leg.Axes = yaw == 0 ? .pitch : (pitch == 0 ? .yaw : .both)
                        current = try await driveToTarget(target, from: current, roll: roll, axes: axes,
                                                          tuning: tuning, directYaw: true, precise: isLastStep)
                        plannedRef = target
                        completed += 1
                        motionEvent(block == nil ? "arrived" : "planned", step: n, action: "move", since: began)

                    case let .targetPose(yaw, pitch, fromStart, tuning):
                        if gaze != .fixed { gaze = .fixed }
                        let act = fromStart ? "from_start" : "to"
                        motionEvent(block == nil ? "begin" : "planning", step: n, action: act, since: began)
                        let base = fromStart ? originPose : MuseDockPose(pitch: 0, yaw: 0)
                        let target = MuseDockPose(pitch: pitch.map { base.pitch + $0 } ?? plannedRef.pitch,
                                                  yaw: yaw.map { base.yaw + $0 } ?? plannedRef.yaw).buffered(pitch == nil ? nil : limits.pitch?.radians)
                        let axes: PalDockSequence.Leg.Axes = yaw == nil ? .pitch : (pitch == nil ? .yaw : .both)
                        current = try await driveToTarget(target, from: current, axes: axes,
                                                          tuning: tuning, directYaw: fromStart, precise: true)
                        plannedRef = target
                        completed += 1
                        motionEvent(block == nil ? "arrived" : "planned", step: n, action: act, since: began)

                    case let .velocity(vy, vp, vr, seconds):
                        if gaze != .fixed { gaze = .fixed }
                        motionEvent(block == nil ? "begin" : "planning", step: n, action: "velocity", since: began)
                        let clampedY = limits.yaw.map { max(-$0.maximumRadiansPerSecond, min($0.maximumRadiansPerSecond, vy)) } ?? 0
                        let clampedP = limits.pitch.map { max(-$0.maximumRadiansPerSecond, min($0.maximumRadiansPerSecond, vp)) } ?? 0
                        let clampedR = limits.roll.map { max(-$0.maximumRadiansPerSecond, min($0.maximumRadiansPerSecond, vr)) } ?? 0
                        // A finite orientation command cannot keep spinning if the app is suspended.
                        let dest = MuseDockPose(pitch: current.pitch + clampedP * seconds, yaw: current.yaw + clampedY * seconds).buffered(clampedP == 0 ? nil : limits.pitch?.radians)
                        let axes: PalDockSequence.Leg.Axes = clampedY == 0 ? .pitch : (clampedP == 0 ? .yaw : .both)
                        current = try await driveToTarget(dest, from: current, roll: clampedR * seconds,
                                                          axes: axes, tuning: .init(degrees: nil, duration: seconds, speed: nil),
                                                          directYaw: true, precise: true)
                        plannedRef = current
                        completed += 1
                        motionEvent(block == nil ? "arrived" : "planned", step: n, action: "velocity", since: began)

                    case let .home(zero, tuning):
                        if gaze != .fixed { gaze = .fixed }
                        let act = zero ? "zero" : "home"
                        motionEvent(block == nil ? "begin" : "planning", step: n, action: act, since: began)
                        let target = clampToStandLimits(zero ? MuseDockPose(pitch: 0, yaw: 0) : originPose)
                        current = try await driveToTarget(target, from: current, axes: .both,
                                                          tuning: tuning, directYaw: false, precise: true)
                        plannedRef = target
                        completed += 1
                        motionEvent(block == nil ? "arrived" : "planned", step: n, action: act, since: began)

                    case let .placeGo(key, tuning):
                        if gaze != .fixed { gaze = .fixed }
                        guard let saved = places[key] else { throw PalDockSequence.Invalid.unknown_place }
                        let target = clampToStandLimits(saved)
                        motionEvent(block == nil ? "begin" : "planning", step: n, action: "go:\(key)", since: began)
                        current = try await driveToTarget(target, from: current, axes: .both,
                                                          tuning: tuning, directYaw: false, precise: true)
                        plannedRef = target
                        completed += 1
                        motionEvent(block == nil ? "arrived" : "planned", step: n, action: "go:\(key)", since: began)

                    case let .placeSave(key):
                        current = try await fastPose(token)
                        guard places.count < 16 || places[key] != nil else { throw PalDockSequence.Invalid.place_limit }
                        places[key] = current
                        completed += 1
                        motionEvent("saved", step: n, action: "save:\(key)", since: began)

                    case let .placeForget(key):
                        places.removeValue(forKey: key)
                        completed += 1
                        motionEvent("forgotten", step: n, action: "forget:\(key)", since: began)

                    case let .gesture(name, tuning):
                        if gaze != .fixed { gaze = .fixed }
                        if name == "yes" || name == "no" {
                            let nod = name == "yes"
                            onExpression?(nod ? "nod" : "shake")
                            let gestureOrigin = plannedRef
                            for offset in tuning.targets(for: nod ? .up : .right, gesture: name) {
                                try checkSession(token)
                                motionEvent(block == nil ? "begin" : "planning", step: n, action: name, since: began)
                                let target = MuseDockPose(pitch: gestureOrigin.pitch + (nod ? offset : 0),
                                                          yaw: gestureOrigin.yaw + (nod ? 0 : offset)).buffered(nod ? limits.pitch?.radians : nil)
                                current = try await driveToTarget(target, from: current, axes: nod ? .pitch : .yaw,
                                                                  tuning: tuning, directYaw: true, isGesture: true, precise: false)
                                completed += 1
                                motionEvent(block == nil ? "arrived" : "planned", step: n, action: name, since: began)
                            }
                            plannedRef = gestureOrigin
                        } else {
                            let anim: DockAccessory.Animation = name == "wakeup" ? .wakeup : .kapow
                            onExpression?(name == "wakeup" ? "wake" : "surprise")
                            motionEvent("begin", step: n, action: name, since: began)
                            lastMotion = clock
                            let progress = try await dock.animate(motion: anim)
                            moveProgress = progress
                            let deadline = clock + 3.0
                            while !progress.isFinished && !progress.isCancelled && clock < deadline {
                                try await Task.sleep(nanoseconds: 20_000_000)
                                try checkSession(token)
                            }
                            guard progress.isFinished && !progress.isCancelled else {
                                progress.cancel()
                                moveProgress = nil
                                throw Rejection.motor_timeout
                            }
                            moveProgress = nil
                            current = try await sampleAfterMove(token, since: clock)
                            plannedRef = current
                            completed += 1
                            motionEvent("arrived", step: n, action: name, since: began)
                        }

                    case let .framing(mode):
                        let sdkMode: DockAccessory.FramingMode
                        switch mode {
                        case .automatic: sdkMode = .automatic
                        case .center: sdkMode = .center
                        case .left: sdkMode = .left
                        case .right: sdkMode = .right
                        }
                        pendingFraming = sdkMode
                        if gaze == .follow { try await applyFraming() }
                        completed += 1
                        motionEvent("framing_requested:\(mode.rawValue)", step: n, action: "framing", since: began)

                    case let .roi(rect):
                        pendingROI = rect
                        if gaze == .follow { try await applyFraming() }
                        completed += 1
                        motionEvent("roi_requested", step: n, action: "roi", since: began)

                    case let .focus(target):
                        switch target {
                        case let .point(pt):
                            try await dock.selectSubject(at: pt)
                        case let .named(label):
                            let chosen: FocusTarget?
                            switch label {
                            case "left", "слева": chosen = targets.min { $0.x < $1.x }
                            case "right", "справа": chosen = targets.max { $0.x < $1.x }
                            default: chosen = targets.filter { ($0.speech ?? 0) >= 0.65 }.max { ($0.speech ?? 0) < ($1.speech ?? 0) }
                            }
                            guard let chosen, clock - targetsAt < 1.5 else { throw Rejection.no_position }
                            try await dock.selectSubjects([chosen.id])
                        }
                        completed += 1
                        motionEvent("focused", step: n, action: "focus", since: began)

                    case let .track(follow):
                        if follow {
                            try await applyFraming()
                            lastTrackingUpdate = -.infinity
                            gaze = .follow
                            startCamera()
                        } else {
                            gaze = .fixed
                            current = try await fastPose(token)
                            plannedRef = current
                        }
                        completed += 1
                        motionEvent(follow ? "follow" : "hold", step: n, action: "track", since: began)

                    case let .waitFor(trigger, seconds):
                        let start = clock
                        motionEvent("waiting", step: n, action: trigger.rawValue, since: began)
                        while true {
                            try checkSession(token)
                            let hit: Bool
                            switch trigger {
                            case .speaker:
                                hit = targetsAt >= start && targets.contains { ($0.speech ?? 0) >= 0.65 }
                            case .face: hit = frameAt >= start && frameCount > 0 && (scene.faces ?? 0) > 0
                            case .empty: hit = frameAt >= start && frameCount == 0 && scene.faces == 0
                            }
                            if hit { break }
                            guard clock - start < seconds else { throw Rejection.condition_timeout }
                            try await Task.sleep(nanoseconds: 25_000_000)
                        }
                        completed += 1
                        motionEvent("matched", step: n, action: trigger.rawValue, since: began)
                    case let .wait(seconds):
                        motionEvent("begin", step: n, action: "wait", since: began)
                        let until = clock + seconds
                        while clock < until {
                            try checkSession(token)
                            let slice = min(0.05, max(0.005, until - clock))
                            try await Task.sleep(nanoseconds: UInt64(slice * 1e9))
                        }
                        current = try await fastPose(token)
                        if gaze != .fixed { plannedRef = current }
                        completed += 1
                        motionEvent("arrived", step: n, action: "wait", since: began)
                    }
                    if let batch = block, isLastStep || !PalDockSequence.joinsMotion(route.steps[n+1]) {
                        block = nil
                        if !batch.strokes.isEmpty {
                            let afterBlock = completed
                            completed = completedBeforeBlock
                            current = try await playBlock(batch, dock: dock, token: token, began: began,
                                allowHandoff: isLastStep && route.mayHandOff(wasFollowing: wasFollowing),
                                precise: route.precision == .precise)
                            completed = afterBlock
                            if motionLog.last?["state"] as? String != "handoff_to_follow" {
                                motionEvent("arrived", step: n, action: "continuous", since: began)
                            }
                        }
                    }
                }
                finalPose = try await fastPose(token)
                try await applyFraming()
                try checkSession(token)
            } catch {
                stepIndex = activeSequenceStep ?? stepIndex
                PalDockUSBTrace.record("route_error", ["step": stepIndex,"reason":String(describing:error)])
                problem = (error as? PalDockSequence.Invalid)?.rawValue
                    ?? (error as? Rejection).map { String(describing: $0) }
                    ?? (Task.isCancelled ? "interrupted" : "motor_error")
            }
            guard token == generation, (repliedAsync || cancellation?.isCancelled != true) else {
                if !repliedAsync { done(failure("interrupted")) }
                return
            }
            busy = false
            asyncSequenceRunning = false
            activeSequenceStep = nil
            activeSequenceBegan = nil
            lastResult = problem ?? "finished"
            if let problem {
                motionEvent(problem, step: stepIndex, since: began)
                if problem == "attention_reference_changed" && wasFollowing && !motionFault {
                    // No gesture was dispatched. Reacquire the person instead.
                    gaze = .follow
                    startCamera()
                } else {
                    gaze = .fixed
                    stopCamera()
                    // An unconfirmed stroke is not authorization to drive home.
                    // Stop, verify rest, leave the last pose for explicit recovery.
                    if ["motor_timeout", "not_settled", "motor_error", "inconsistent_motion"].contains(problem),
                       ready, buttonEnabled, cancellation?.isCancelled != true {
                        recoverAtRest(.hold, cancellation: nil) { _ in }
                    }
                }
            } else if resumeFollow {
                lastTrackingUpdate = -.infinity
                gaze = .follow
                startCamera()
                motionEvent("follow", since: began)
            } else {
                gaze = .fixed
                stopCamera()
                motionEvent("hold", since: began)
            }
            tunedMotionActive = false
            guard !repliedAsync else { return }
            var result: [String: Any] = [
                "completed_legs": completed,
                "reference": route.reference.rawValue,
                "mode": following ? "follow" : "hold",
                "elapsed_ms": Int((clock - began) * 1000),
                "start_pose": [
                    "yaw_deg": (originPose.yaw * 1800 / .pi).rounded() / 10,
                    "pitch_deg": (originPose.pitch * 1800 / .pi).rounded() / 10
                ],
                "end_pose": [
                    "yaw_deg": (finalPose.yaw * 1800 / .pi).rounded() / 10,
                    "pitch_deg": (finalPose.pitch * 1800 / .pi).rounded() / 10
                ],
                "places": places.keys.sorted(),
                "framing_mode": String(describing: dock.framingMode),
                "log": motionLog.filter { ($0["seq"] as? Int ?? 0) > first }
            ]
            if let problem {
                result["error"] = problem
                result["failed_step"] = stepIndex
                result.removeValue(forKey: "end_pose")
            }
            done(.init(success: problem == nil, value: result))
        }
    }

    // Keep one gyro running between commands. Each motor request has a finite
    // endpoint even if the phone stops executing code. The intermediate handoff
    // uses elapsed time and integrated motion, never an encoder rest check.
    @available(iOS 18, *)
    private func playBlock(_ block: PalMotionBlock, dock: DockAccessory,
                           token: Int, began: Double, allowHandoff: Bool, precise: Bool) async throws -> MuseDockPose {
        guard let end = block.strokes.last else { return block.origin }
        let imu = CMMotionManager()
        guard imu.isDeviceMotionAvailable else { throw Rejection.inconsistent_motion }
        imu.deviceMotionUpdateInterval = 0.01
        imu.startDeviceMotionUpdates()
        defer {
            imu.stopDeviceMotionUpdates()
            if generation == token {
                if moveProgress?.isFinished == false { moveProgress?.cancel() }
                moveProgress = nil
            }
        }
        let warm = clock + 0.35
        while imu.deviceMotion == nil && clock < warm { try await Task.sleep(nanoseconds: 5_000_000) }
        let limits = try dock.limits
        // Calibrate gravity against the dock once, then measure each reversal
        // at phone rate. Positive DockKit pitch increases gravity.z on Flow.
        guard let initialMotion = imu.deviceMotion, clock - initialMotion.timestamp < 0.15,
              initialMotion.gravity.z.isFinite else { throw Rejection.inconsistent_motion }
        let pitchBias = block.origin.pitch - asin(max(-1, min(1, initialMotion.gravity.z)))
        func physicalPitch() -> Double? {
            guard let sample = imu.deviceMotion, clock - sample.timestamp < 0.15,
                  sample.gravity.z.isFinite else { return nil }
            return asin(max(-1, min(1, sample.gravity.z))) + pitchBias
        }
        var pose = block.origin
        var previous = block.origin
        // A relative pitch displacement above ~35° saturated on Flow.
        // Divide long arcs into finite commands without an intermediate
        // stationary check. Never send an absolute rotation across the yaw seam.
        var strokes: [PalMotionBlock.Stroke] = []
        var base = block.origin
        for leg in block.strokes {
            let span = leg.target.pitch - base.pitch
            let split = abs(span) > 32 * .pi / 180 && abs(leg.target.yaw - base.yaw) < 1e-6
                && dock.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true
            if split {
                let count = Int(ceil(abs(span)/(28 * .pi / 180)))
                for n in 1...count {
                    let fraction = count == 2 && n == 1 && span > 0 ? 0.56 : Double(n) / Double(count)
                    let p = base.pitch + span * fraction
                    strokes.append(.init(step:leg.step, target:.init(pitch:p, yaw:leg.target.yaw),
                                         seconds:leg.seconds / Double(count), tuning:leg.tuning))
                }
            } else { strokes.append(leg) }
            base = leg.target
        }
        for (index, stroke) in strokes.enumerated() {
            try checkSession(token)
            let final = index == strokes.count - 1
            // Flow can drop motionStates when a pitch command supersedes
            // an unfinished pan. Blend yaw into yaw, drain before switching axes.
            let switchingToPitch = !final && abs(stroke.target.yaw - previous.yaw) > 1e-6
                && abs(strokes[index + 1].target.pitch - stroke.target.pitch) > 1e-6
            // Flow rejected a reversal after 470 ms with frameRateTooHigh.
            // Count from dispatch, never add a dwell after arrival.
            let delay = lastMotion + 0.51 - clock
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
            try checkSession(token)
            activeSequenceStep = stroke.step
            let yaw = stroke.target.yaw == previous.yaw ? 0 : stroke.target.yaw - pose.yaw
            let requestedPitch = stroke.target.pitch != previous.pitch
            guard let startPitch = physicalPitch() else { throw Rejection.inconsistent_motion }
            let pitch = requestedPitch ? stroke.target.pitch - startPitch : 0
            var seconds = stroke.seconds
            for (angle, axis) in [(yaw, limits.yaw), (pitch, limits.pitch)] where abs(angle) > 1e-8 {
                guard let axis, axis.maximumSpeed > 0 else { throw Rejection.unsupported_axis }
                seconds = max(seconds, abs(angle) / axis.maximumSpeed)
            }
            guard seconds <= 15 else { throw Rejection.at_limit }
            var sensor = PalTurnGuard(target: yaw)
            func sample() throws {
                guard let state = imu.deviceMotion, clock - state.timestamp < 0.15 else {
                    throw Rejection.inconsistent_motion
                }
                let g = state.gravity, r = state.rotationRate
                guard sensor.accept(time: state.timestamp, rate: -(g.x*r.x + g.y*r.y + g.z*r.z)) else {
                    latchFault("inconsistent_motion")
                    PalDockUSBTrace.record("guard_stop", ["measured": sensor.yaw, "target": yaw])
                    throw Rejection.inconsistent_motion
                }
            }
            try sample()
            lastMotion = clock
            motionEvent("stroke", step: stroke.step, action: "continuous", since: began)
            PalDockUSBTrace.record("motor", ["yaw": yaw, "pitch": pitch, "roll": 0, "duration": seconds])
            let fastest = stroke.tuning.duration == nil && stroke.tuning.speed == nil && dock.hardwareModel?.localizedCaseInsensitiveContains("Flow 2 Pro") == true
            var progress = try beginTurn(dock, rotation: Vector3D(x: pitch, y: yaw, z: 0), duration: fastest ? 0 : seconds)
            var trimmedPitch = false
            moveProgress = progress
            let deadline = clock + PalStrokeFeedback.deadline(duration: seconds, yaw: yaw, pitch: pitch)
            repeat {
                try await Task.sleep(nanoseconds: 8_000_000)
                try checkSession(token)
                try sample()
                guard !progress.isCancelled else { throw Rejection.interrupted }
                // Flow can complete Progress before the phone reaches the apex.
                let yawError = abs(yaw - sensor.yaw)
                let yawReached = abs(yaw) < 1e-6 || yawError <= min(0.035, abs(yaw) * 0.10)
                let continuingPitch = !final && pitch * (strokes[index+1].target.pitch - stroke.target.pitch) > 0
                let pitchReached = abs(pitch) < 1e-6 || physicalPitch().map {
                    abs($0 - stroke.target.pitch) < min((continuingPitch ? 5.5 : 2.5) * .pi / 180, abs(pitch) * 0.24)
                } == true
                // A completed long swing can settle 3–5° short. Allow the next
                // reversal only with agreement from the encoders and the IMU.
                if !final, !precise, !switchingToPitch, abs(pitch) < 1e-6, abs(yaw) > 0.45,
                   yawError < 5 * .pi / 180, sampledAt > lastMotion, let measured = freshPose,
                   abs(measured.offset(to: stroke.target).yaw) < 5 * .pi / 180 { break }
                // A verified stationary miss is different from missing feedback.
                // One bounded residual command is permitted only when both
                // sensors agree, well inside the mechanical range.
                if !final, !continuingPitch, !trimmedPitch, !pitchReached, abs(pitch) > 0.1,
                   abs(yaw) < 1e-6, clock - lastMotion > max(seconds, 0.7),
                   let measured = rest.pose(at: clock, after: lastMotion + 0.25),
                   let gravityPitch = physicalPitch(), abs(gravityPitch - measured.pitch) < 2 * .pi / 180,
                   let rate = imu.deviceMotion?.rotationRate,
                   max(abs(rate.x),abs(rate.y),abs(rate.z)) < 0.035 {
                    let remaining = stroke.target.pitch - measured.pitch
                    if (3.5...10).contains(abs(remaining) * 180 / .pi) && remaining * pitch > 0 {
                        trimmedPitch = true
                        motionEvent("pitch_trim", step: stroke.step, since: began)
                        lastMotion = clock
                        progress = try beginTurn(dock, rotation: Vector3D(x:remaining,y:0,z:0), duration:0.18)
                        moveProgress = progress
                        continue
                    }
                }
                if !final, !precise, abs(pitch) > 0.22, abs(yaw) < 1e-6,
                   let measuredPitch = physicalPitch(), let measured = freshPose,
                   sampledAt > lastMotion, abs(measuredPitch - stroke.target.pitch) < 4 * .pi / 180,
                   abs(measured.pitch - stroke.target.pitch) < 4 * .pi / 180 { break }
                if progress.isFinished && !switchingToPitch && pitchReached &&
                    (yawReached || (final && yawError < 5 * .pi / 180)) { break }
                if !final, !precise, abs(pitch) > 0.07, abs(yaw) < 1e-6, pitchReached,
                   clock - lastMotion >= 0.22 { break }
                if !final, !switchingToPitch, !precise, abs(pitch) < 1e-6,
                   abs(yaw) > 0.07, yawReached { break }
                // A finished encoder stroke can precede SDK completion on either axis.
                let stable = rest.pose(at: clock, after: lastMotion + 0.35)
                if switchingToPitch, progress.isFinished, let stable,
                   abs(yaw - sensor.yaw) < 6 * .pi / 180,
                   abs(stable.yaw - stroke.target.yaw) < 6 * .pi / 180, pitchReached { break }
                if pitchReached, PalStrokeFeedback.confirmed(stable, target: stroke.target, pitch: pitch,
                                               yaw: yaw, imuYaw: sensor.yaw,
                                               elapsed: clock - lastMotion, duration: seconds) { break }
                // Final trim may correct a small miss. Intermediate pitch handoffs
                // must never advance on the basis of yaw alone.
                if final, let stable, clock - lastMotion >= max(0.65, seconds),
                   abs(yaw - sensor.yaw) < 6 * .pi / 180,
                   abs(stable.pitch - stroke.target.pitch) < 14 * .pi / 180 { break }
                if switchingToPitch, stable != nil, clock - lastMotion >= max(0.6, seconds),
                   abs(yaw - sensor.yaw) < 6 * .pi / 180, abs(pitch) < 0.00001 { break }
                if !final, !switchingToPitch, clock - lastMotion >= max(0.54, seconds),
                   abs(pitch) < 0.00001, let r = imu.deviceMotion?.rotationRate,
                   abs(yaw - sensor.yaw) <= min(0.055, abs(yaw) * 0.28),
                   max(abs(r.x), abs(r.y), abs(r.z)) < 0.35 { break }
                guard clock < deadline else {
                    reportInfo("stroke timeout step=\(stroke.step) pitch=\(pitch) yaw=\(yaw) sampleAge=\(clock-sampledAt)")
                    latchFault("motor_timeout")
                    throw Rejection.motor_timeout
                }
            } while true
            PalDockUSBTrace.record("progress_end", ["imu_yaw": sensor.yaw, "finished": progress.isFinished])
            guard let measuredPitch = physicalPitch() else { throw Rejection.inconsistent_motion }
            let measuredYaw = pose.yaw + sensor.yaw
            let nextSamePitch = !final && pitch * (strokes[index+1].target.pitch - stroke.target.pitch) > 0
            let pitchObserved = !requestedPitch || PalStrokeFeedback.pitchObserved(
                start:startPitch, target:stroke.target.pitch, measured:measuredPitch,
                continuing:nextSamePitch, final:final)
            let yawObserved = abs(stroke.target.yaw - measuredYaw) < (final ? 14 : 6) * .pi / 180
            let toDegrees = 180 / Double.pi
            motionEvent(pitchObserved && yawObserved ? "stroke_feedback" : "stroke_unconfirmed",
                        step:stroke.step, action:"continuous", since:began, feedback:[
                            "target_pitch_deg":stroke.target.pitch * toDegrees,
                            "target_yaw_deg":stroke.target.yaw * toDegrees,
                            "imu_pitch_deg":measuredPitch * toDegrees,
                            "imu_yaw_deg":measuredYaw * toDegrees,
                            "command_pitch_deg":pitch * toDegrees,
                            "command_yaw_deg":yaw * toDegrees,
                            "pitch_observed":pitchObserved, "yaw_observed":yawObserved,
                            "progress_finished":progress.isFinished
                        ])
            guard pitchObserved, yawObserved else { throw Rejection.not_settled }
            pose = MuseDockPose(pitch: measuredPitch, yaw: measuredYaw)
            previous = stroke.target
        }
        moveProgress = nil
        return try await confirmPlace(dock, token: token, moveEnd: clock, target: end.target,
                                      horizontal: block.horizontal, precise: precise || block.strokes.count == 1 || block.horizontal == nil,
                                      allowHandoff: allowHandoff)
    }

    /// Permit one measured correction, then check the original tolerance again.
    @available(iOS 18, *)
    private func confirmPlace(_ dock: DockAccessory, token: Int, moveEnd: Double? = nil, target: MuseDockPose,
                              horizontal: Bool? = nil, precise: Bool = true, allowHandoff: Bool = false) async throws -> MuseDockPose {
        let arrived = try await sampleAfterMove(token, since: moveEnd ?? clock)
        let tolerance = (precise ? 2.0 : 3.0) * Double.pi / 180
        if arrived.matches(target, horizontal: horizontal, tolerance: tolerance) { return arrived }
        let error = arrived.offset(to: target)
        if allowHandoff, PalDockSequence.liveTarget(faceTime: handoffFaceAt, finalStart: lastMotion,
                                                   now: clock, error: error) {
            motionEvent("handoff_to_follow", step: activeSequenceStep, since: activeSequenceBegan)
            return arrived
        }
        let limit = 14 * Double.pi / 180
        let checkPitch = horizontal != true
        let checkYaw = horizontal != false
        guard (!checkPitch || abs(error.pitch) <= limit),
              (!checkYaw || abs(error.yaw) <= limit) else { throw Rejection.not_settled }
        let correction = MuseDockPose(
            pitch: checkPitch && abs(error.pitch) > 2.0 * .pi / 180 ? error.pitch : 0,
            yaw: checkYaw && abs(error.yaw) > 2.0 * .pi / 180 ? error.yaw : 0
        )
        if correction.pitch == 0 && correction.yaw == 0 { return arrived }
        motionEvent("correcting", step: activeSequenceStep, since: activeSequenceBegan)
        try await rotate(dock, by: correction, token: token, requestedDuration: 0.22)
        let trimmed = try await confirmedPose(token)
        guard trimmed.matches(target, horizontal: horizontal, tolerance: tolerance) else {
            throw Rejection.not_settled
        }
        return trimmed
    }

    @available(iOS 18, *)
    private func travel(_ target: MuseDockPose, cancellation: MuseDockCommandCancellation?, _ done: @escaping (CommandResult) -> Void) {
        guard let dock = accessory else { done(failure("not_docked")); return }
        let token = beginCommand(cancellation)
        tunedMotionActive = true
        gaze = .fixed
        stopCamera()
        operationTask = Task { @MainActor in
            defer { if generation == token { tunedMotionActive = false } }
            await trackingTask?.value
            do {
                let now = try await confirmedPose(token)
                if !now.near(target) {
                    let limits = try dock.limits
                    let delta = now.returning(to: target, yawRange: limits.yaw?.positionRange)
                    for (angle, axis) in [(target.pitch, limits.pitch), (target.yaw, limits.yaw)] {
                        if let axis, !axis.positionRange.contains(angle) { throw Rejection.at_limit }
                    }
                    let maxSpeed = min(limits.yaw?.maximumSpeed ?? .pi, limits.pitch?.maximumSpeed ?? .pi)
                    let seconds = max(0.22, max(abs(delta.pitch), abs(delta.yaw)) / max(0.5, maxSpeed))
                    try await rotate(dock, by: delta, token: token, requestedDuration: seconds)
                    _ = try await confirmPlace(dock, token: token, moveEnd: clock, target: target, precise: true)
                }
                try checkSession(token)
                busy = false
                lastAction = "go"; lastResult = "finished"
                scene.note("at_place", at: clock)
                done(CommandResult(success: true, value: status()))
            } catch {
                if generation == token && cancellation?.isCancelled != true { busy = false; scene.note("place_unconfirmed", at: clock) }
                done(failure("place_unconfirmed"))
            }
        }
    }

    private enum SweepFailure: String, Error {
        case horizon_unavailable, horizon_out_of_range, forward_zero_unconfirmed, sector_unavailable, camera_unavailable, stopped
    }

    @available(iOS 18, *)
    private func sweepMove(_ dock: DockAccessory, pitch: Double, yaw: Double, token: Int,
                           detect: Bool, scan: Bool = false) async throws -> SweepFrame? {
        try checkSession(token)
        guard !cancelSearch else { throw SweepFailure.stopped }
        let limits = try dock.limits
        guard let start = position, clock - sampledAt < 0.6 else { throw Rejection.no_position }
        let component = pitch == 0 ? yaw : pitch
        guard abs(component) >= 0.008 else { return nil }
        guard (pitch == 0 || yaw == 0), let axis = pitch == 0 ? limits.yaw : limits.pitch else {
            throw Rejection.unsupported_axis
        }
        let target = (pitch == 0 ? start.y : start.x) + component
        guard axis.positionRange.contains(target),
              let duration = PalFastSweep.duration(distance: component, maximumSpeed: axis.maximumSpeed, scanning: scan) else {
            throw Rejection.at_limit
        }
        let gap = max(0, 0.6 - (clock - lastMotion))
        if gap > 0 { try await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000)) }
        try checkSession(token)
        guard !cancelSearch else { throw SweepFailure.stopped }
        lastMotion = clock
        if scan { reportInfo("sweep move yaw_delta_deg=\(Int((yaw * 180 / .pi).rounded())) expected_s=\(duration)") }
        let progress = try await dock.setOrientation(Vector3D(x: pitch, y: yaw, z: 0),
                                                     duration: .seconds(duration), relative: true)
        guard generation == token, !cancelSearch else { progress.cancel(); throw SweepFailure.stopped }
        moveProgress = progress
        defer {
            if !progress.isFinished && !progress.isCancelled { progress.cancel() }
            if generation == token { moveProgress = nil }
        }
        let started = clock
        let limit = started + duration + 2.0 // Watchdog for this finite motor command only.
        while clock < limit {
            try checkSession(token)
            if cancelSearch { throw SweepFailure.stopped }
            if detect {
                guard clock - frameAt < 0.9 else { throw SweepFailure.camera_unavailable }
                guard clock - sampledAt < 0.9 else { throw Rejection.no_position }
                if let frame = sweepConfirmed, frame.at >= started - 0.18, clock - frame.at < 0.5 {
                    progress.cancel()
                    return frame
                }
            }
            if progress.isCancelled { throw Rejection.interrupted }
            if progress.isFinished { return nil }
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        throw Rejection.motor_timeout
    }

    private func sweepElevation(_ motion: CMMotionManager) -> Double? {
        guard let sample = motion.deviceMotion, clock - sample.timestamp < 0.5 else { return nil }
        return PalFastSweep.horizonElevation(gravityZ: sample.gravity.z)
    }

    @available(iOS 18, *)
    private func levelSweepCamera(_ dock: DockAccessory, motion: CMMotionManager, token: Int,
                                  knownResponse: Double? = nil) async throws -> Double? {
        guard let initial = sweepElevation(motion) else { throw SweepFailure.horizon_unavailable }
        if abs(initial) <= PalFastSweep.levelTolerance { return knownResponse }
        guard abs(initial) <= 30 * .pi / 180 else { throw SweepFailure.horizon_out_of_range }
        let response: Double
        if let knownResponse {
            response = knownResponse
        } else {
            guard let start = try? await settled(token), let axis = try dock.limits.pitch else {
                throw SweepFailure.horizon_out_of_range
            }
            let trial = axis.positionRange.contains(start.pitch + PalFastSweep.trialPitch)
                ? PalFastSweep.trialPitch : -PalFastSweep.trialPitch
            _ = try await sweepMove(dock, pitch: trial, yaw: 0, token: token, detect: false)
            _ = try await settled(token, requireSlowMotion: true)
            guard let measured = sweepElevation(motion) else { throw SweepFailure.horizon_unavailable }
            let measuredResponse = (measured - initial) / trial
            guard (0.35...1.8).contains(abs(measuredResponse)) else {
                if abs(measured) <= PalFastSweep.levelTolerance { return nil }
                throw SweepFailure.horizon_out_of_range
            }
            response = measuredResponse
        }
        for _ in 0..<4 {
            guard let angle = sweepElevation(motion) else { throw SweepFailure.horizon_unavailable }
            if abs(angle) <= PalFastSweep.levelTolerance { return response }
            let bound = PalFastSweep.maximumPitchStep
            let correction = max(-bound, min(bound, -angle / response))
            _ = try await sweepMove(dock, pitch: correction, yaw: 0, token: token, detect: false)
            _ = try await settled(token, requireSlowMotion: true)
        }
        guard let angle = sweepElevation(motion), abs(angle) <= PalFastSweep.levelTolerance else {
            throw SweepFailure.horizon_out_of_range
        }
        return response
    }

    @available(iOS 18, *)
    private func alignSweepOrigin(_ dock: DockAccessory, motion: CMMotionManager, token: Int) async throws -> MuseDockPose {
        var response: Double?
        var previousError = Double.infinity
        // Measure yaw *after* leveling. A pitch move on a physical stand can also
        // change the reported yaw. Never use the position captured before that move.
        for attempt in 1...3 {
            response = try await levelSweepCamera(dock, motion: motion, token: token, knownResponse: response)
            let pose = try await settled(token, requireSlowMotion: true)
            let correction = PalFastSweep.forwardOffset(yaw: pose.yaw)
            let error = abs(correction)
            guard let level = sweepElevation(motion) else { throw SweepFailure.horizon_unavailable }
            reportInfo("sweep origin attempt=\(attempt) yaw_deg=\(pose.yaw * 180 / .pi) correction_deg=\(correction * 180 / .pi) elevation_deg=\(level * 180 / .pi)")
            if error <= 3 * .pi / 180 {
                guard abs(level) <= PalFastSweep.levelTolerance else { throw SweepFailure.horizon_out_of_range }
                return pose
            }
            // One missed or undershot turn can be corrected. Do not keep driving if
            // the measured encoder error does not decrease, or after the last trial.
            guard attempt < 3, error + 0.5 * .pi / 180 < previousError else {
                throw SweepFailure.forward_zero_unconfirmed
            }
            previousError = error
            _ = try await sweepMove(dock, pitch: 0, yaw: correction, token: token, detect: false)
            _ = try await settled(token, requireSlowMotion: true)
        }
        throw SweepFailure.forward_zero_unconfirmed
    }

    @available(iOS 18, *)
    private func frameSweepTarget(_ dock: DockAccessory, token: Int) async throws -> Bool {
        let stationary = clock
        let expiry = stationary + 1.5
        let timer = ContinuousClock()
        var tick = timer.now
        var updates = 0
        defer { reportInfo("sweep framing updates=\(updates) elapsed_s=\(clock - stationary)") }
        let camera = DockAccessory.CameraInformation(captureDevice: .builtInWideAngleCamera,
                                                      cameraPosition: .front, orientation: .corrected,
                                                      cameraIntrinsics: nil, referenceDimensions: nil)
        while clock < expiry {
            try checkSession(token)
            guard !cancelSearch else { throw SweepFailure.stopped }
            if let frame = sweepConfirmed, frame.at >= stationary, clock - frame.at < 0.15 {
                if abs(frame.box.midX - 0.5) < 0.12 { return true }
                let observation = DockAccessory.Observation(identifier: 0, type: frame.face ? .humanFace : .humanBody,
                                                           rect: frame.box)
                try await dock.track([observation], cameraInformation: camera)
                updates += 1
            }
            // 15 Hz while observations are fresh. Skip missed slots, never queue commands.
            repeat { tick += .milliseconds(67) } while tick <= timer.now
            try await timer.sleep(until: tick)
        }
        return false
    }

    @available(iOS 18, *)
    private func findFast(cancellation: MuseDockCommandCancellation?, _ done: @escaping (CommandResult) -> Void) {
        guard let dock = accessory, ready, !busy, !searching, clock - lastSearch >= 3 else {
            done(failure("dock_busy")); return
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            done(failure("camera_unavailable")); return
        }
        guard cancellation?.isCancelled != true else { done(failure("interrupted")); return }
        let motion = CMMotionManager()
        guard motion.isDeviceMotionAvailable else { done(failure("horizon_unavailable")); return }
        let token = beginCommand(cancellation)
        lastSearch = clock
        sweepSamples = 0
        sweepMaxLatency = 0
        cancelSearch = false
        searching = true
        awaitingReturn = false
        gaze = .follow
        scene.note("searching", at: clock)
        onExpression?("search")
        startCamera()
        motion.deviceMotionUpdateInterval = 0.05
        motion.startDeviceMotionUpdates()
        operationTask = Task { @MainActor in
            defer { motion.stopDeviceMotionUpdates() }
            await trackingTask?.value
            var found: SweepFrame?
            var centered = false
            var legs = 0
            var reachedEdges = 0
            var plannedSector = 0.0
            var returnedToReference = false
            var outcome = "not_found"
            do {
                if position == nil || clock - sampledAt >= 0.6 {
                    reportInfo("sweep refreshing motion")
                    observeMotion(dock)
                }
                try checkSession(token)
                setSweepVision(UUID())
                let initial = try await settled(token, requireSlowMotion: true)
                let waitForCamera = clock + 1.4
                while (sweepElevation(motion) == nil || clock - frameAt >= 0.7), clock < waitForCamera {
                    try checkSession(token)
                    guard !cancelSearch else { throw SweepFailure.stopped }
                    try await Task.sleep(nanoseconds: 80_000_000)
                }
                guard clock - frameAt < 0.7 else { throw SweepFailure.camera_unavailable }
                try checkSession(token)
                guard !cancelSearch else { throw SweepFailure.stopped }
                let aligned = PalFastSweep.aligned(yaw: initial.yaw, elevation: sweepElevation(motion))
                    && freshPose?.near(initial, tolerance: 0.008) == true
                    && clock - lastSearch < 0.65
                let center: MuseDockPose
                if aligned {
                    center = initial
                } else {
                    setSweepVision(nil)
                    center = try await alignSweepOrigin(dock, motion: motion, token: token)
                    setSweepVision(UUID()) // reject every pre-alignment observation
                }
                let motorZero = center.yaw + PalFastSweep.forwardOffset(yaw: center.yaw)
                guard let yaw = try dock.limits.yaw else { throw SweepFailure.sector_unavailable }
                let ends = PalFastSweep.edges(center: motorZero, range: yaw.positionRange,
                                              hint: lastSeen?.yaw, age: clock - lastSeenAt)
                plannedSector = abs(ends[0] - ends[1]) * 180 / .pi
                guard plannedSector >= 8 else { throw SweepFailure.sector_unavailable }
                reportInfo("sweep ready_s=\(clock - lastSearch) aligned_start=\(aligned) first_delta=\(ends[0] - motorZero)")
                let firstLook = aligned ? max(clock + 0.06, lastSearch + 0.4) : clock + 0.4
                while clock < firstLook {
                    try checkSession(token)
                    guard !cancelSearch else { throw SweepFailure.stopped }
                    if let frame = sweepConfirmed, clock - frame.at < 0.5 { found = frame; break }
                    try await Task.sleep(nanoseconds: 60_000_000)
                }
                var current = center
                // Both passes keep the established pitch setpoint.
                for end in ends where found == nil {
                    let delta = current.offset(to: .init(pitch: current.pitch, yaw: end)).yaw
                    guard abs(delta) >= 0.008 else { continue }
                    legs += 1
                    found = try await sweepMove(dock, pitch: 0, yaw: delta, token: token, detect: true, scan: true)
                    current = try await settled(token, requireSlowMotion: true)
                    let reached = abs(current.offset(to: .init(pitch: current.pitch, yaw: end)).yaw) <= 3 * .pi / 180
                    let offset = -PalFastSweep.forwardOffset(yaw: current.yaw) * 180 / .pi
                    reportInfo("sweep leg=\(legs) reached=\(reached) yaw_from_zero_deg=\(offset) elevation_deg=\(sweepElevation(motion).map { $0 * 180 / .pi } ?? .nan)")
                    if reached { reachedEdges += 1 }
                    else if found == nil { throw SweepFailure.sector_unavailable }
                    if found == nil, let frame = sweepConfirmed, clock - frame.at < 0.5 { found = frame }
                }
                if found == nil {
                    // A completed negative scan must not leave the stand facing a sector edge.
                    // Reuse the physical horizon and yaw zero measured before this scan.
                    try checkSession(token)
                    guard !cancelSearch else { throw SweepFailure.stopped }
                    setSweepVision(nil)
                    let back = PalFastSweep.forwardOffset(yaw: current.yaw)
                    if abs(back) > 3 * .pi / 180 {
                        _ = try await sweepMove(dock, pitch: 0, yaw: back, token: token, detect: false)
                    }
                    let home = try await settled(token, requireSlowMotion: true)
                    guard PalFastSweep.aligned(yaw: home.yaw, elevation: sweepElevation(motion)) else {
                        throw Rejection.not_settled
                    }
                    returnedToReference = true
                    motionEvent("search_home")
                }
                if found != nil {
                    reportInfo("sweep stopped_s=\(clock - lastSearch) detected_s=\((found?.at ?? clock) - lastSearch)")
                    do { centered = try await frameSweepTarget(dock, token: token) }
                    catch {
                        try checkSession(token)
                        reportInfo("sweep framing error=\(error.localizedDescription)")
                    }
                    outcome = "found"
                }
            } catch let failure as SweepFailure { outcome = failure.rawValue }
              catch Rejection.no_position { outcome = "motor_position_unavailable" }
              catch Rejection.not_settled {
                  outcome = position == nil || clock - sampledAt >= 0.6
                      ? "motor_position_unavailable" : "motor_not_settled"
              }
              catch Rejection.at_limit { outcome = "motor_limit" }
              catch Rejection.motor_timeout { outcome = "motor_timeout" }
              catch { outcome = "search_interrupted"; reportInfo("sweep SDK: \(error.localizedDescription)") }
            guard token == generation, cancellation?.isCancelled != true else { done(failure("interrupted")); return }
            if cancelSearch { outcome = "stopped" }
            setSweepVision(nil)
            searching = false
            busy = false
            activeCommand = nil
            lastAction = "find"
            lastResult = outcome
            scene.suspend()
            scene.note(outcome, at: clock)
            reportInfo("sweep elapsed_s=\(clock - lastSearch) samples=\(sweepSamples) max_vision_ms=\(Int(sweepMaxLatency * 1000))")
            reportInfo("sweep \(outcome) legs=\(legs) sector_deg=\(Int(plannedSector.rounded())) reached_edges=\(reachedEdges) centered=\(centered)")
            if outcome == "found" {
                lastSeen = freshPose
                lastSeenAt = clock
                awaitingReturn = false
                gaze = .follow
                onExpression?("found")
            } else {
                gaze = .fixed
                stopCamera()
            }
            var result = status()
            result["search_method"] = "local_horizon_sweep"
            result["returned_to_reference"] = returnedToReference
            result["sector_degrees"] = plannedSector
            result["reached_edges"] = reachedEdges
            result["steps"] = legs
            result["found"] = outcome == "found"
            result["centered"] = outcome == "found" && centered
            if outcome != "found" { result["error"] = outcome }
            done(CommandResult(success: outcome == "found", value: result))
        }
    }

    @available(iOS 18, *)
    private func find(cancellation: MuseDockCommandCancellation? = nil, _ done: @escaping (CommandResult) -> Void) {
        guard let dock = accessory, ready, !busy, !searching, clock - lastSearch >= 3 else { done(failure("dock_busy")); return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { done(failure("camera_unavailable")); return }
        let token = beginCommand(cancellation)
        awaitingReturn = false
        searching = true
        cancelSearch = false
        lastSearch = clock
        let deadline = lastSearch + 18
        let hint = clock - lastSeenAt < 180 ? lastSeen : nil
        scene.note("searching", at: clock)
        onExpression?("search")
        gaze = .follow
        startCamera()
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
            guard let self, self.searching, self.generation == token, self.lastSearch + 18 == deadline else { return }
            self.cancelSearch = true
            self.moveProgress?.cancel()
        }
        operationTask = Task { @MainActor in
            await trackingTask?.value
            var outcome = "not_found"
            var steps = 0
            do {
                let origin = try await settled(token)
                let points = PalSearch.sector(origin: origin, hint: hint)
                var current = origin
                search: for goal in [origin] + points {
                    repeat {
                        try checkSession(token)
                        if cancelSearch { outcome = "stopped"; break search }
                        if clock >= deadline - 1.5 || steps >= 10 { outcome = "search_timeout"; break search }
                        if !current.near(goal) {
                            let delta = current.offset(to: goal).bounded
                            try await rotate(dock, by: delta, token: token)
                            steps += 1
                            current = try await settled(token)
                        }
                        let frameDeadline = min(deadline, clock + (steps == 0 ? 1.6 : 1.05))
                        var hits = 0
                        var last = frameSerial
                        let observedAfter = clock
                        while clock < frameDeadline && !cancelSearch {
                            try await Task.sleep(nanoseconds: 80_000_000)
                            try checkSession(token)
                            if frameSerial != last && frameAt > observedAfter {
                                last = frameSerial
                                hits = frameCount > 0 ? hits + 1 : 0
                                if hits >= 2 {
                                    lastSeen = current
                                    lastSeenAt = clock
                                    outcome = "found"
                                    break search
                                }
                            }
                        }
                        if frameAt <= observedAfter && !cancelSearch { outcome = "camera_unavailable"; break search }
                    } while !current.near(goal)
                }
            } catch { outcome = "search_interrupted" }
            guard token == generation, cancellation?.isCancelled != true else { done(failure("interrupted")); return }
            if cancelSearch { outcome = clock >= deadline ? "search_timeout" : "stopped" }
            searching = false
            busy = false
            lastAction = "find"
            lastResult = outcome
            scene.suspend()
            scene.note(outcome, at: clock)
            reportInfo("search \(outcome) steps=\(steps)")
            if outcome == "not_found" || outcome == "search_timeout" {
                gaze = .fixed
                stopCamera()
            } else if outcome == "found" { gaze = .follow; onExpression?("found") }
            else { gaze = .fixed; stopCamera() }
            var result = status()
            result["steps"] = steps
            result["found"] = outcome == "found"
            if outcome != "found" { result["error"] = outcome }
            done(CommandResult(success: outcome == "found", value: result))
        }
    }
}
#endif
