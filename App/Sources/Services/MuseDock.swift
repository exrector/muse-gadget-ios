import AVFoundation
import Foundation
import os
import UIKit
#if canImport(DockKit)
import DockKit
import Spatial
#endif

/// Waiting mode on a motorized stand: presence transitions become one-shot avatar reactions.
/// Pure policy, no hardware, so the rules are testable on any device. Reactions play through the
/// same display.play_avatar path Muse itself uses, and only names already stored on the device.
struct MuseDockWaitingPolicy {
    /// A face returning after at least this much absence is greeted once.
    static let waveAfterAbsence: TimeInterval = 10
    /// Continuous absence this long puts the avatar to sleep once per absence.
    static let sleepyAfterAbsence: TimeInterval = 120
    /// Never fire two reactions closer than this.
    static let reactionCooldown: TimeInterval = 30

    private var lastFaceSeen: Date?
    private var lastReaction: Date?
    private var sleptThisAbsence = false

    mutating func reset() {
        lastFaceSeen = nil
        lastReaction = nil
        sleptThisAbsence = false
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
        let target = min(range.upperBound - margin, max(range.lowerBound + margin, position + degrees * margin))
        let step = target - position
        guard position.isFinite, step.isFinite, abs(step) >= margin,
              step * degrees > 0, abs(step) <= abs(degrees) * margin + 1e-8 else { return nil }
        return step
    }
}

struct MuseDockPose {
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

    var safeReturn: Bool {
        abs(pitch) <= 12 * .pi / 180 && abs(yaw) <= 20 * .pi / 180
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

/// Owns the DockKit accessory while the app is on screen: follows the user with the front camera,
/// reports presence for the waiting policy, turns the stand button into a call toggle, and answers
/// avatar reactions with the stand's own character motions. Nothing runs without a docked stand,
/// so phones and pads without one keep their exact current behavior.
#if canImport(DockKit)
@available(iOS 17.0, *)
final class MuseDockController: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    var onPresence: ((Bool) -> Void)?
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
    private var cameraOrientation: DockAccessory.CameraOrientation = .portrait
    private var lastPresence: Bool?
    private var lastPresenceReport = Date.distantPast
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
    private var waiting = false
    private var subjectTask: Task<Void, Never>?
    private typealias FocusTarget = (id: UUID, x: Double, speech: Double?, gaze: Double?)
    private var targets: [FocusTarget] = []
    private var targetsAt = -Double.infinity
    private let heartbeat = AVCaptureVideoDataOutput()
    // Only on sessionQueue.
    private var lastFrameCheck = -Double.infinity
    private var lastFaceMetadata = -Double.infinity
    private var frameFaces = 0
    private var motionTask: Task<Void, Never>?
    private var trackingTask: Task<Void, Never>?
    private var position: Vector3D?
    private var sampleNumber = 0
    private var sampledAt = -Double.infinity
    private var generation = 0
    private var ready = false
    private var buttonEnabled = false
    private var busy = false
    private var activeCommand: MuseDockCommandCancellation?
    private var operationTask: Task<Void, Never>?
    var onMode: ((Bool, Bool) -> Void)?
    private var gaze: MuseDockGaze = .follow {
        didSet {
            if gaze == .fixed { awaitingReturn = false; scene.suspend() }
            if oldValue != gaze { scene.note(gaze == .fixed ? "hold" : gaze == .follow ? "follow" : "gesture", at: clock) }
            onMode?(ready, gaze == .fixed)
        }
    }
    private var clock: Double { ProcessInfo.processInfo.systemUptime }
    private var following: Bool { gaze.allowsFaceUpdate(at: clock, busy: busy, ready: ready) }
    private var moveProgress: Progress?
    private var lastAction = "none"
    private var lastResult = "none"
    private var lastTrackingUpdate = -Double.infinity
    private var lastReaction: String?
    private var batteryLow: Bool?
    var onDisconnect: (() -> Void)?

    func start() {
        guard !running else { return }
        running = true
        reportInfo("listening")
        stateTask = Task { @MainActor [weak self] in
            do {
                for await event in try DockAccessoryManager.shared.accessoryStateChanges {
                    guard let self, self.running, !Task.isCancelled else { return }
                    guard event.state == .docked, let dock = event.accessory else {
                        let wasControlling = self.accessory != nil
                        self.disconnect()
                        if wasControlling { try? await DockAccessoryManager.shared.setSystemTrackingEnabled(true) }
                        self.reportInfo("undocked")
                        continue
                    }
                    if self.accessory != dock {
                        self.disconnect()
                        self.accessory = dock
                        self.reportInfo("model=\(dock.hardwareModel ?? "?") firmware=\(dock.firmwareVersion ?? "?")")
                        self.subscribeToBattery(of: dock)
                        self.observeMotion(dock)
                    }
                    self.buttonEnabled = event.trackingButtonEnabled
                    self.reportInfo("trackingButton=\(self.buttonEnabled)")
                    guard self.buttonEnabled else {
                        self.pause()
                        continue
                    }
                    guard !self.ready else { continue }
                    do {
                        try await DockAccessoryManager.shared.setSystemTrackingEnabled(false)
                        guard self.running, !Task.isCancelled, self.accessory == dock else { return }
                        self.ready = true
                        self.gaze = .follow
                        self.scene.note("ready", at: self.clock)
                        self.subscribeToSubjects(dock)
                        self.subscribeToEvents(of: dock)
                        self.startCamera()
                        self.reportInfo("manual ready")
                    } catch { self.reportInfo("tracking setup: \(error.localizedDescription)") }
                }
            } catch { self?.reportInfo("state: \(error.localizedDescription)") }
        }
    }

    private func pause() {
        generation += 1
        activeCommand = nil
        operationTask?.cancel()
        operationTask = nil
        depthReader?.cancel()
        depthReader = nil
        if ready { scene.note("paused", at: clock) }
        scene.suspend()
        searching = false
        subjectTask?.cancel()
        subjectTask = nil
        targets = []
        lastSeen = nil
        ready = false
        awaitingReturn = false
        lastTrackingUpdate = -.infinity
        busy = false
        gaze = .follow
        moveProgress?.cancel()
        moveProgress = nil
        trackingTask?.cancel()
        trackingTask = nil
        eventsTask?.cancel()
        eventsTask = nil
        stopCamera()
        onDisconnect?()
    }

    private func disconnect() {
        pause()
        places.removeAll()
        motionTask?.cancel()
        motionTask = nil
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
    }

    func stop() {
        running = false
        stateTask?.cancel()
        stateTask = nil
        disconnect()
        Task { try? await DockAccessoryManager.shared.setSystemTrackingEnabled(true) }
    }

    private func observeMotion(_ dock: DockAccessory) {
        motionTask = Task { @MainActor [weak self] in
            do {
                let limits = try dock.limits
                self?.reportInfo("limits yaw=\(String(describing: limits.yaw?.positionRange)) pitch=\(String(describing: limits.pitch?.positionRange))")
            } catch { self?.reportInfo("limits: \(error.localizedDescription)") }
            do {
                for await state in try dock.motionStates {
                    guard let self, !Task.isCancelled, self.accessory == dock else { return }
                    guard state.error == nil else { self.position = nil; continue }
                    if self.position == nil { self.reportInfo("motion available") }
                    self.sampleNumber &+= 1
                    self.position = state.angularPositions
                    self.sampledAt = self.clock
                }
            } catch { self?.reportInfo("motion: \(error.localizedDescription)") }
        }
    }

    func status() -> [String: Any] {
        var data: [String: Any] = ["connected": accessory != nil, "ready": ready,
                                  "tracking_button": buttonEnabled, "last_action": lastAction,
                                  "mode": !ready ? "inactive" : busy ? "moving" : following ? "follow" : gaze == .fixed ? "hold" : "gesture"]
        data["enabled"] = running
        data["last_result"] = lastResult
        data["scene"] = scene.read(at: clock)
        data["searching"] = searching
        if awaitingReturn && following { data["mode"] = "waiting" }
        data["places"] = places.keys.sorted()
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
        }
        if let position, clock - sampledAt < 2, position.x.isFinite, position.y.isFinite {
            data["sample_age_s"] = clock - sampledAt
            data["pitch_deg"] = position.x * 180 / .pi
            data["yaw_deg"] = position.y * 180 / .pi
            data["yaw_normalized_deg"] = atan2(sin(position.y), cos(position.y)) * 180 / .pi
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

    func look(_ direction: MuseDockDirection, gesture: Bool = false,
              cancellation: MuseDockCommandCancellation? = nil, completion: @escaping (CommandResult) -> Void) {
        guard cancellation?.isCancelled != true else { completion(failure("interrupted")); return }
        guard ready else { completion(failure(accessory == nil ? "not_docked" : "tracking_disabled")); return }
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
                lastTrackingUpdate = -.infinity
                let returning = gaze == .fixed
                gaze = .follow
                startCamera()
                if returning, #available(iOS 18, *) {
                    let token = generation
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { [weak self] in
                        guard let self, token == self.generation, self.following,
                              self.scene.faces == 0 else { return }
                        self.recoverIfNeeded()
                    }
                }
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
        move(name: direction.rawValue, gesture: gesture, cancellation: cancellation) { [weak self] dock in
            guard let self, let point = self.position, self.clock - self.sampledAt < 2 else {
                throw Rejection.no_position
            }
            let limits = try dock.limits
            guard let axis = direction.horizontal ? limits.yaw : limits.pitch else { throw Rejection.unsupported_axis }
            guard let step = direction.displacement(position: direction.horizontal ? point.y : point.x,
                                                     range: axis.positionRange) else { throw Rejection.at_limit }
            guard axis.maximumSpeed > 0 else { throw Rejection.at_limit }
            let duration = max(0.85, abs(step) / axis.maximumSpeed * 1.5)
            guard duration <= 2 else { throw Rejection.at_limit }
            let delta = Vector3D(x: direction.horizontal ? 0 : step, y: direction.horizontal ? step : 0, z: 0)
            self.reportInfo("request \(direction.rawValue) delta=\(step) start=\(point.x),\(point.y)")
            return try await dock.setOrientation(delta, duration: .seconds(duration), relative: true)
        } completion: { completion($0) }
    }

    private enum Rejection: Error {
        case no_position, unsupported_axis, at_limit, not_settled, interrupted, unsafe_return, motor_timeout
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
                self.generation += 1
                self.activeCommand = nil
                self.operationTask?.cancel()
                self.operationTask = nil
                self.cancelSearch = true
                self.searching = false
                self.awaitingReturn = false
                self.moveProgress?.cancel()
                self.moveProgress = nil
                self.trackingTask?.cancel()
                self.trackingTask = nil
                self.depthReader?.cancel()
                self.depthReader = nil
                self.gaze = .fixed
                self.stopCamera()
                self.busy = false
                self.lastResult = "command_timeout"
                self.scene.note("command_timeout", at: self.clock)
            }
        }
        return token
    }

    private func checkSession(_ token: Int) throws {
        guard !Task.isCancelled, ready, generation == token, activeCommand?.isCancelled != true,
              UIApplication.shared.applicationState == .active,
              !DockAccessoryManager.shared.isSystemTrackingEnabled else { throw Rejection.interrupted }
    }

    // Require two distinct fresh samples at rest, and proximity to the requested pose.
    private func settled(_ token: Int, near target: MuseDockPose? = nil) async throws -> MuseDockPose {
        let deadline = clock + 2.5
        var previous: MuseDockPose?
        var serial = sampleNumber
        while clock < deadline {
            try await Task.sleep(nanoseconds: 150_000_000)
            try checkSession(token)
            guard let point = position, point.x.isFinite, point.y.isFinite,
                  sampleNumber != serial, clock - sampledAt < 0.6 else { continue }
            serial = sampleNumber
            let current = MuseDockPose(pitch: point.x, yaw: point.y)
            if let previous, previous.near(current, tolerance: 0.008),
               target.map({ current.near($0) }) ?? true { return current }
            previous = current
        }
        throw Rejection.not_settled
    }

    @available(iOS 18, *)
    private func rotate(_ dock: DockAccessory, by delta: MuseDockPose, token: Int) async throws {
        try checkSession(token)
        guard !cancelSearch || !searching else { throw Rejection.interrupted }
        guard delta.safeReturn else { throw Rejection.unsafe_return }
        let limits = try dock.limits
        var duration = 0.95
        for (angle, axis) in [(delta.yaw, limits.yaw), (delta.pitch, limits.pitch)] where angle != 0 {
            guard let axis, axis.maximumSpeed > 0 else { throw Rejection.unsupported_axis }
            duration = max(duration, 1.5 * abs(angle) / axis.maximumSpeed)
        }
        guard duration <= 2 else { throw Rejection.at_limit }
        if clock - lastMotion < 0.6 { try await Task.sleep(nanoseconds: 600_000_000) }
        try checkSession(token)
        guard !searching || !cancelSearch else { throw Rejection.interrupted }
        lastMotion = clock
        let progress = try await dock.setOrientation(Vector3D(x: delta.pitch, y: delta.yaw, z: 0),
                                                     duration: .seconds(duration), relative: true)
        guard generation == token, activeCommand?.isCancelled != true else { progress.cancel(); throw Rejection.interrupted }
        moveProgress = progress
        defer {
            if !progress.isFinished && !progress.isCancelled { progress.cancel() }
            if token == generation { moveProgress = nil }
        }
        let deadline = clock + 3
        while !progress.isFinished && !progress.isCancelled && clock < deadline {
            try await Task.sleep(nanoseconds: 80_000_000)
            try checkSession(token)
        }
        guard progress.isFinished, !progress.isCancelled else {
            progress.cancel()
            throw Rejection.motor_timeout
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
        guard #available(iOS 17.4, *) else { return }
        eventsTask = Task { @MainActor [weak self] in
            do {
                for await event in try accessory.accessoryEvents {
                    guard let self, self.running, !Task.isCancelled else { return }
                    if case let .button(_, pressed) = event, pressed,
                       Date().timeIntervalSince(self.lastButton) >= 0.4 {
                        self.lastButton = Date()
                        self.onButton?()
                    }
                }
            } catch { self?.reportInfo("stream: \(error.localizedDescription)") }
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
        scene.suspend()
        targets.removeAll()
        sessionQueue.async { [self] in
            self.frameFaces = 0
            self.lastFaceMetadata = -.infinity
            self.lastPresence = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        let faces = metadataObjects.filter { $0.type == .face }
        frameFaces = faces.count
        lastFaceMetadata = ProcessInfo.processInfo.systemUptime
        let present = !faces.isEmpty
        let now = Date()
        if present != lastPresence || now.timeIntervalSince(lastPresenceReport) >= 0.5 {
            lastPresence = present
            lastPresenceReport = now
            DispatchQueue.main.async { [weak self] in
                guard self?.ready == true, self?.gaze != .fixed else { return }
                self?.cameraOrientation = Self.currentCameraOrientation()

            }
        }
        guard present, now.timeIntervalSince(lastTrackSent) >= 0.08 else { return }
        lastTrackSent = now
        let dimensions = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            .map { CMVideoFormatDescriptionGetDimensions($0.activeFormat.formatDescription) }
        DispatchQueue.main.async { [weak self] in
            self?.track(faces, dimensions: dimensions)
        }
    }

    private func track(_ faces: [AVMetadataObject], dimensions: CMVideoDimensions?) {
        guard following, !awaitingReturn, let accessory, trackingTask == nil else { return }
        let token = generation
        let info = DockAccessory.CameraInformation(
            captureDevice: .builtInWideAngleCamera,
            cameraPosition: .front,
            orientation: cameraOrientation,
            cameraIntrinsics: nil,
            referenceDimensions: dimensions.map { CGSize(width: Int($0.width), height: Int($0.height)) }
        )
        trackingTask = Task { @MainActor [weak self] in
            defer { if self?.generation == token { self?.trackingTask = nil } }
            guard self?.following == true, !Task.isCancelled else { return }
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
        guard #available(iOS 18.0, *) else { return }
        batteryTask = Task { @MainActor [weak self] in
            do {
                for await state in try accessory.batteryStates {
                    guard let self, self.running, !Task.isCancelled else { return }
                    self.batteryLow = state.lowBattery
                    let report = "dock battery raw=\(state.batteryLevel) low=\(state.lowBattery)\(state.chargeState == .charging ? ", charging" : "")"
                    if report != self.lastBatteryReport {
                        self.lastBatteryReport = report
                        self.reportInfo(report)
                    }
                }
            } catch { self?.reportInfo("stream: \(error.localizedDescription)") }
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
            try? lines.suffix(80).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
#endif

#if canImport(DockKit)
@available(iOS 17.0, *)
extension MuseDockController: AVCaptureVideoDataOutputSampleBufferDelegate {
    // No pixels are copied. A frame heartbeat distinguishes an empty view from a stopped camera.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFrameCheck > 0.25, let camera = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        lastFrameCheck = now
        let count = now - lastFaceMetadata < 0.8 ? frameFaces : 0
        let f = Double(camera.lensAperture)
        let ev = log2(f * f * 100 / (camera.exposureDuration.seconds * Double(camera.iso)))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.ready, self.clock - now < 0.6,
                  self.following || self.searching else { return }
            self.frameAt = now
            self.frameCount = count
            self.frameSerial &+= 1
            guard self.following else { return }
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
                    if stable == 0 && (oldCount ?? 0) > 0 {
                        self.scene.note("lost", at: now)
                        if #available(iOS 18, *) { self.recoverIfNeeded() }
                    } else if stable > 0 && oldCount == 0 && !self.awaitingReturn { self.scene.note("found", at: now) }
                }
                self.onPresence?(stable > 0)
            }
        }
    }

    private var freshPose: MuseDockPose? {
        guard let position, position.x.isFinite, position.y.isFinite, clock - sampledAt < 2 else { return nil }
        return MuseDockPose(pitch: position.x, yaw: position.y)
    }

    @available(iOS 18, *)
    private func recoverIfNeeded() {
        guard following, clock - lastSearch > 60, clock - lastSeenAt < 180, lastSeen != nil else { return }
        find { _ in }
    }

    private func subscribeToSubjects(_ dock: DockAccessory) {
        guard #available(iOS 18, *) else { return }
        subjectTask?.cancel()
        subjectTask = Task { @MainActor [weak self] in
            do {
                for await state in try dock.trackingStates {
                    guard let self, !Task.isCancelled, self.accessory == dock else { return }
                    guard self.following else { continue }
                    self.targets = state.trackedSubjects.compactMap { subject in
                        guard case .person(let person) = subject else { return nil }
                        return (person.identifier, Double(person.rect.midX), person.speakingConfidence, person.lookingAtCameraConfidence)
                    }
                    self.targetsAt = self.clock
                }
            } catch { self?.reportInfo("subjects unavailable") }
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
               _ done: @escaping (CommandResult) -> Void) {
        guard cancellation?.isCancelled != true else { done(failure("interrupted")); return }
        if name == "dock.watch" { watch(args["cursor"] as? String, cancellation: cancellation, done); return }
        guard ready, let dock = accessory else { done(failure("dock_unavailable")); return }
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
            guard following else { done(failure("tracking_paused")); return }
            let gesture: DockAccessory.Animation
            let key: String
            switch args["name"] as? String {
            case "yes","да","кивни": gesture = .yes; key = "yes"
            case "no","нет","покачай головой": gesture = .no; key = "no"
            case "wakeup","проснись": gesture = .wakeup; key = "wakeup"
            case "kapow","удивись": gesture = .kapow; key = "kapow"
            default: done(failure("invalid_gesture")); return
            }
            onExpression?(["yes":"nod", "no":"shake", "wakeup":"wake", "kapow":"surprise"][key] ?? key)
            move(name: key, cancellation: cancellation, action: { try await $0.animate(motion: gesture) }, completion: done)
        case "dock.find": find(cancellation: cancellation, done)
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
        default: done(failure("unsupported_command"))
        }
    }

    @available(iOS 18, *)
    private func travel(_ target: MuseDockPose, cancellation: MuseDockCommandCancellation?, _ done: @escaping (CommandResult) -> Void) {
        guard let dock = accessory else { done(failure("not_docked")); return }
        let token = beginCommand(cancellation)
        gaze = .fixed
        stopCamera()
        operationTask = Task { @MainActor in
            await trackingTask?.value
            do {
                let deadline = clock + 19
                var now = try await settled(token)
                while !now.near(target) {
                    guard clock < deadline else { throw Rejection.motor_timeout }
                    let step = now.offset(to: target).bounded
                    try await rotate(dock, by: step, token: token)
                    now = try await settled(token)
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
                // Keep the camera available but never run another sweep until a real return.
                awaitingReturn = true
                gaze = .follow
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
