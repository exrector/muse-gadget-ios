import XCTest
import UIKit
@testable import MuseGadgetLegacy

final class MuseDockTests: XCTestCase {
    func testDockSwitchStaysUnlockedAcrossDisconnectAndRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "dockTrackingEnabled")
        XCTAssertFalse(DockDetectionHistory.load(from: defaults))
        XCTAssertFalse(DockSettingsAvailability(previouslyDetected: false, enabled: true, connected: false).canToggle)
        DockDetectionHistory.record(in: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        for enabled in [true, false, true] {
            reopened.set(enabled, forKey: "dockTrackingEnabled")
            let remembered = DockDetectionHistory.load(from: reopened)
            for connected in [true, false] {
                let access = DockSettingsAvailability(previouslyDetected: remembered, enabled: enabled, connected: connected)
                XCTAssertTrue(access.canToggle)
                XCTAssertEqual(access.showControls, enabled && connected)
            }
        }
    }

    func testFirstDockUnlocksSettingsWithoutEnablingTracking() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(DockDetectionHistory.load(from: defaults))
        DockDetectionHistory.record(in: defaults)
        let state = DockSettingsAvailability(previouslyDetected: DockDetectionHistory.load(from: defaults),
                                             enabled: defaults.bool(forKey: "dockTrackingEnabled"), connected: true)
        XCTAssertTrue(state.canToggle)
        XCTAssertFalse(state.enabled)
        XCTAssertFalse(state.showControls)
    }

    func testSweepPriorOnlyReordersBoundedSector() {
        let range = -0.8..<1.4
        let normal = PalFastSweep.edges(center: 0, range: range)
        XCTAssertEqual(normal, [.pi / 3, -0.8])
        for angle in [-0.5, 2 * Double.pi - 0.5] {
            XCTAssertEqual(PalFastSweep.edges(center: 0, range: range, hint: angle, age: 2), Array(normal.reversed()))
        }
        for (hint, age) in [(-0.1, 1.0), (-0.5, 31), (-0.5, -1), (-1, 1), (0.5, 1), (.nan, 1)] {
            XCTAssertEqual(PalFastSweep.edges(center: 0, range: range, hint: hint, age: age), normal)
        }
    }

    func testSweepReuseRequiresLevelAndForward() {
        XCTAssertTrue(PalFastSweep.aligned(yaw: 2 * .pi + 0.01, elevation: -0.01))
        XCTAssertFalse(PalFastSweep.aligned(yaw: 0.1, elevation: 0))
        XCTAssertFalse(PalFastSweep.aligned(yaw: 0, elevation: 0.1))
        XCTAssertFalse(PalFastSweep.aligned(yaw: 0, elevation: nil))
        XCTAssertFalse(PalFastSweep.aligned(yaw: .nan, elevation: 0))
    }

    private let both: Set<String> = ["idle", "wave", "sleepy"]
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    #if DEBUG
    func testMotorFrameIsInvariantToPhysicalScreenRotation() throws {
        let orientations: [(Double,Double)] = [(-1,0),(0,-1),(1,0),(0,1)]
        for (x,y) in orientations {
            let yaw = try XCTUnwrap(PalMotorFrame(gx:x,gy:y,gz:0,rx:-2*x,ry:-2*y))
            XCTAssertEqual(yaw.yawRate,2,accuracy:1e-9)
            XCTAssertEqual(yaw.pitchRate,0,accuracy:1e-9)
            XCTAssertEqual(yaw.rollRate,0,accuracy:1e-9)
            XCTAssertTrue(yaw.supportsMotion)
            XCTAssertTrue(yaw.level())
            let pitch = try XCTUnwrap(PalMotorFrame(gx:x,gy:y,gz:0,rx:-0.8*y,ry:0.8*x))
            XCTAssertEqual(pitch.pitchRate,0.8,accuracy:1e-9)
            XCTAssertEqual(pitch.yawRate,0,accuracy:1e-9)
            let roll = try XCTUnwrap(PalMotorFrame(gx:x,gy:y,gz:0,rz:0.5))
            XCTAssertEqual(roll.rollRate,0.5,accuracy:1e-9)
        }
        let inclined = try XCTUnwrap(PalMotorFrame(gx:0,gy:-0.9,gz:sqrt(0.19),
            ry:1.8,rz:-2*sqrt(0.19)))
        XCTAssertEqual(inclined.yawRate,2,accuracy:1e-9)
        XCTAssertEqual(inclined.rollRate,0,accuracy:1e-9)
        XCTAssertFalse(try XCTUnwrap(PalMotorFrame(gx:0.1,gy:0,gz:0.995)).supportsMotion)
    }

    func testLevelRecoveryOnlyForResidualLandscapeTilt() {
        XCTAssertTrue(PalStandReference.needsLevel(x: -0.998, y: -0.053))
        XCTAssertTrue(PalStandReference.needsLevel(x: 0.94, y: 0.342))
        XCTAssertFalse(PalStandReference.needsLevel(x: -0.999, y: 0.008))
        XCTAssertFalse(PalStandReference.needsLevel(x: 0.01, y: -0.999))
        XCTAssertFalse(PalStandReference.needsLevel(x: .nan, y: 0))
    }

    func testStandScreenPolicyDoesNotUsePortraitLockAsDevicePosition() {
        XCTAssertEqual(PalScreenMode.dock.mask(docked: true, physical: .left, previous: .portrait), .landscapeRight)
        XCTAssertEqual(PalScreenMode.dock.mask(docked: false, physical: .left, previous: .portrait), .allButUpsideDown)
        XCTAssertEqual(PalScreenMode.landscape.mask(docked: false, physical: .portrait, previous: .landscapeRight), .landscapeRight)
        XCTAssertEqual(PalScreenMode.portrait.mask(docked: true, physical: .right, previous: .landscapeRight), .portrait)
    }

    func testRecenterAcceptsOnlySupportedFinish() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let valid = expectation(description: "recenter without motion overrides")
        let invalid = expectation(description: "invalid finish")
        registry.dockExtra = { name, args, _, done in
            XCTAssertEqual(name, "dock.recenter")
            XCTAssertTrue(args.isEmpty)
            done(.init(success: true, value: [:]))
        }
        registry.invoke(name: "dock.recenter", arguments: [:]) { XCTAssertTrue($0.success); valid.fulfill() }
        registry.invoke(name: "dock.recenter", arguments: ["finish":"go"]) { XCTAssertFalse($0.success); invalid.fulfill() }
        wait(for: [valid, invalid], timeout: 2)
    }

    func testFollowOrientationUsesGravityWhenInterfaceIsLocked() {
        XCTAssertEqual(PalPhysicalOrientation.resolve(x: -0.996, y: -0.016), .left)
        XCTAssertEqual(PalPhysicalOrientation.resolve(x: 0.88, y: -0.01), .right)
        XCTAssertEqual(PalPhysicalOrientation.resolve(x: 0.02, y: -0.98), .portrait)
        XCTAssertEqual(PalPhysicalOrientation.resolve(x: 0.02, y: 0.98), .upsideDown)
        XCTAssertNil(PalPhysicalOrientation.resolve(x: 0.68, y: 0.71))
        XCTAssertNil(PalPhysicalOrientation.resolve(x: 0, y: 0))
    }

    func testFollowNeedsConsistentRecentSubject() {
        var lock = PalFollowLock()
        XCTAssertFalse(lock.accept(face: 42, time: 1))
        XCTAssertFalse(lock.accept(face: 42, time: 1.1))
        XCTAssertTrue(lock.accept(face: 42, time: 1.2))
        XCTAssertFalse(lock.accept(face: 1, time: 1.3))
        XCTAssertFalse(lock.accept(face: 1, time: 1.25))
        XCTAssertFalse(lock.accept(face: 1, time: 2))
        XCTAssertTrue(lock.accept(face: 1, time: 2.2))
    }

    func testScreenPinUsesInterfaceNotGravity() {
        XCTAssertNil(PalScreenMode.lockedMask(0))
        for (o, mask) in [(UIInterfaceOrientation.portrait, UIInterfaceOrientationMask.portrait),
                          (.landscapeRight, .landscapeRight), (.landscapeLeft, .landscapeLeft)] {
            XCTAssertEqual(PalScreenMode.lockedMask(o.rawValue), mask)
        }
    }

    func testFlowVendorIdentityAndPulseVerification() throws {
        XCTAssertTrue(FlowBLEIdentity.matches("Flow 2 Pro ABC123", dock: "Flow 2 Pro Dock ABC123"))
        XCTAssertTrue(FlowBLEIdentity.matches("Insta360 Flow 2 Pro ABC123", dock: "Flow 2 Pro Dock ABC123"))
        XCTAssertFalse(FlowBLEIdentity.matches("Flow 2 Pro DEF456", dock: "Flow 2 Pro Dock ABC123"))
        XCTAssertFalse(FlowBLEIdentity.isVendorName("Flow 2 Pro Dock ABC123"))
        XCTAssertFalse(FlowBLEIdentity.matches("Flow 2 Pro", dock: "Flow 2 Pro"))
        let pair = try XCTUnwrap(FlowPulse("20,-20", milliseconds: 250))
        XCTAssertFalse(pair.verifiedMotion(minimum: 0, maximum: 0))
        XCTAssertFalse(pair.verifiedMotion(minimum: 0, maximum: 17))
        XCTAssertTrue(pair.verifiedMotion(minimum: -3, maximum: 17))
        XCTAssertTrue(pair.verifiedMotion(minimum: -17, maximum: 3))
        XCTAssertNil(FlowPulse("40,40", milliseconds: 250))
        XCTAssertNil(FlowPulse("nan", milliseconds: 250))
        let single = try XCTUnwrap(FlowPulse("20", milliseconds: 250))
        XCTAssertTrue(single.verifiedMotion(minimum: -17, maximum: 0))
    }

    func testNativePitchVelocityEnvelopeQualifiesRateAndClampsBothExtremes() throws {
        let rad = Double.pi / 180
        let hardware = (-38.4 * rad)..<(27.5 * rad)
        let plan = try XCTUnwrap(PalPitchVelocityEnvelope(origin:1.8 * rad,hardware:hardware,
                         degrees:20,requested:2,gesture:true))
        XCTAssertEqual(plan.degrees,16.7,accuracy:0.01)
        XCTAssertEqual(plan.rate,0.8,accuracy:0.0001)
        XCTAssertGreaterThan(plan.stopLead,4)
        XCTAssertTrue(plan.permits(offset:8 * rad,rate:0.8))
        XCTAssertFalse(plan.permits(offset:27.7 * rad,rate:0))
        XCTAssertFalse(plan.permits(offset:18.5 * rad,rate:2))
        XCTAssertEqual(try XCTUnwrap(plan.returnDelta(position:-2.8 * rad, measured:-4.6 * rad))/rad,4.6,accuracy:0.01)
        XCTAssertNil(plan.returnDelta(position:-2.8 * rad, measured:0))
        XCTAssertNil(plan.returnDelta(position:29.5 * rad, measured:27.7 * rad))
        XCTAssertNil(plan.returnDelta(position:-20 * rad, measured:-21.8 * rad))
        let negative = try XCTUnwrap(PalPitchVelocityEnvelope(origin:1.8 * rad,hardware:hardware,
                         degrees:-12,requested:0.5,gesture:false))
        XCTAssertEqual(negative.degrees,-12,accuracy:0.01)
        XCTAssertEqual(negative.rate,0.5,accuracy:0.0001)
        XCTAssertNil(PalPitchVelocityEnvelope(origin:29.5 * rad,hardware:hardware,
                         degrees:20,requested:2,gesture:true))
        XCTAssertNil(PalPitchVelocityEnvelope(origin:18.0 * rad,hardware:hardware,
                         degrees:20,requested:2,gesture:true))
    }

    func testFlowRollEnvelopeAndReturn() throws {
        func plan(_ steps: [[String: Any]]) -> [Double]? {
            PalDockSequence(["steps": steps])?.flowPoints?.map { ($0.roll * 180 / .pi).rounded() }
        }
        XCTAssertEqual(plan([["roll": 3], ["roll": -6]]), [3, -3, 0])
        XCTAssertEqual(plan([["roll": 5], ["home": "start"]]), [5, 0])
        XCTAssertNil(plan([["roll": 39], ["roll": 2]]))
        XCTAssertNil(plan([["roll": -41]]))
        XCTAssertEqual(plan([["roll": 20]]), [20, 0])
        XCTAssertEqual(plan([["roll": 20], ["roll": -40], ["home":"start"]]), [20,-20,0])
        XCTAssertEqual(plan([["roll": 40], ["roll": -80]]), [40,-40,0])
        XCTAssertNil(plan([["roll": 3, "yaw": 31]]))
        XCTAssertNil(plan([["roll": 3, "pitch": 11]]))
        let strict = try XCTUnwrap(PalDockSequence(["steps":[["roll":3],["roll":-6]], "continuous":false, "finish":"hold"]))
        XCTAssertEqual(strict.flowPoints?.map { ($0.roll * 180 / .pi).rounded() }, [3,0,-3,0])
        XCTAssertFalse(strict.resolvesToFollow(wasFollowing: true))
        XCTAssertTrue(PalStandReference.offCenter(x: 1, y: 0, pose: .init(pitch: 0, yaw: 0.2)))
        XCTAssertFalse(PalStandReference.offCenter(x: 1, y: 0, pose: .init(pitch: 0, yaw: 2 * .pi)))
        XCTAssertFalse(PalStandReference.offCenter(x: 0, y: 1, pose: .init(pitch: 0, yaw: 1)))
        XCTAssertEqual(plan([["roll": 2, "pitch": 1]]), [2, 0])
        XCTAssertNil(plan([["roll": 2, "speed_deg_s": 5]]))
        XCTAssertNil(plan([["roll": 1], ["home": "zero"]]))
        XCTAssertNil(plan([["yaw": 3]]))
        let frame = PalFlowStatusProbeFrame.rollFrame([0, 1, -1])
        XCTAssertEqual(Array(frame.prefix(16)), [165,96,1,12,0,0,0,0,0,0,128,63,0,0,128,191])
        XCTAssertEqual(Array(PalFlowStatusProbeFrame.rollFrame(nil).prefix(4)), [165,96,0,12])
    }

    func testFlowBLEStatusFixturesAndMalformedFrames() throws {
        let portrait = Data([0xa5, 0x34, 0, 4, 0x61, 1, 0x0c, 0, 0x24, 0x8f])
        let landscape = Data([0xa5, 0x34, 0, 4, 0x62, 1, 0x0c, 4, 0x88, 0xf5])
        XCTAssertEqual(PalFlowStatusProbeFrame.parse(portrait)?.landscape, false)
        let status = try XCTUnwrap(PalFlowStatusProbeFrame.parse(landscape))
        XCTAssertTrue(status.landscape)
        XCTAssertTrue(status.mounted)
        XCTAssertEqual(status.battery, 98)
        XCTAssertEqual(PalFlowStatusProbeFrame.statusFields(landscape)?["landscape"] as? Bool, true)
        XCTAssertEqual(PalFlowStatusProbeFrame.statusFields(landscape)?["sleep"] as? Bool, false)
        let angles = Data([0xa5, 0x61, 0x80, 0x0c, 0, 0, 0, 0x80, 0x2e, 0x9b, 0xa2, 0xbe,
                           0xb6, 0x04, 0x27, 0xbe, 0xf8, 0x94])
        let decoded = try XCTUnwrap(PalFlowStatusProbeFrame.parseAngles(angles))
        XCTAssertEqual(decoded[1] * 180 / .pi, -18.1966, accuracy: 0.001)
        XCTAssertEqual(decoded[2] * 180 / .pi, -9.3452, accuracy: 0.001)
        XCTAssertNil(PalFlowStatusProbeFrame.parseAngles(landscape))
        XCTAssertNil(PalFlowStatusProbeFrame.statusFields(angles))
        XCTAssertFalse(status.stall)
        XCTAssertNil(PalFlowStatusProbeFrame.parse(landscape.dropLast()))
        var changed = landscape
        changed[7] = 0
        XCTAssertNil(PalFlowStatusProbeFrame.parse(changed))
        XCTAssertNil(PalFlowStatusProbeFrame.parse(PalFlowStatusProbeFrame.request))
        XCTAssertTrue(PalFlowStatusProbeFrame.isHandshakeACK(Data([0xa5, 0x30, 0x80, 4, 0x64, 0, 0, 0, 0x8f, 0xc6])))
        XCTAssertFalse(PalFlowStatusProbeFrame.isHandshakeACK(portrait))
        XCTAssertEqual(PalFlowStatusProbeFrame.heartbeat(nowMS: 0),
                       Data([0xa5, 0xb0, 0, 16] + Array(repeating: 0, count: 8) +
                            [0xff, 0, 0, 0, 0, 0, 0, 0, 0x4a, 0x50]))
    }
    #endif

    func testFirstFaceIsGreetedWhenWaveIsStored() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0, available: both), "wave")
    }

    func testNoReactionWithoutStoredMovement() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertNil(policy.update(facePresent: true, inCall: false, now: t0, available: ["idle"]))
        XCTAssertNil(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(200), available: ["idle"]))
    }

    func testNoReactionsDuringCall() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertNil(policy.update(facePresent: true, inCall: true, now: t0, available: both))
        XCTAssertNil(policy.update(facePresent: false, inCall: true, now: t0.addingTimeInterval(200), available: both))
    }

    func testContinuousPresenceDoesNotRepeatWave() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0, available: both), "wave")
        for step in 1...60 {
            XCTAssertNil(policy.update(facePresent: true, inCall: false, now: t0.addingTimeInterval(Double(step)), available: both))
        }
    }

    func testReturningAfterAbsenceIsGreetedAgainAfterCooldown() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0, available: both), "wave")
        XCTAssertNil(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(5), available: both))
        // Back too soon: no greeting.
        XCTAssertNil(policy.update(facePresent: true, inCall: false, now: t0.addingTimeInterval(12), available: both))
        // Absent long enough, but the reaction cooldown still holds.
        XCTAssertNil(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(20), available: both))
        XCTAssertNil(policy.update(facePresent: true, inCall: false, now: t0.addingTimeInterval(25), available: both))
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0.addingTimeInterval(45), available: both), "wave")
    }

    func testLongAbsenceSleepsOncePerAbsence() {
        var policy = MuseDockWaitingPolicy()
        _ = policy.update(facePresent: true, inCall: false, now: t0, available: both)
        XCTAssertNil(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(60), available: both))
        XCTAssertEqual(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(200), available: both), "sleepy")
        XCTAssertNil(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(400), available: both))
        // A returning face wakes the avatar and re-arms the greeting after the cooldown.
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0.addingTimeInterval(420), available: both), "wave")
    }

    func testSleepyNeedsAPriorFace() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertNil(policy.update(facePresent: false, inCall: false, now: t0.addingTimeInterval(500), available: both))
    }

    func testResetRearsFirstGreeting() {
        var policy = MuseDockWaitingPolicy()
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0, available: both), "wave")
        policy.reset()
        XCTAssertEqual(policy.update(facePresent: true, inCall: false, now: t0.addingTimeInterval(1), available: both), "wave")
    }

    func testViewerDirectionsAndRelativeStepLimits() throws {
        let range = -1.04..<0.52
        for (direction, degrees) in [(MuseDockDirection.right, 15.0), (.left, -15), (.up, -8), (.down, 8)] {
            let step = try XCTUnwrap(direction.displacement(position: 0, range: range))
            XCTAssertEqual(step * 180 / .pi, degrees, accuracy: 0.001)
        }
        XCTAssertNil(MuseDockDirection.up.displacement(position: -1.036, range: range))
        XCTAssertNil(MuseDockDirection.down.displacement(position: 0.515, range: range))
        XCTAssertNil(MuseDockDirection.right.displacement(position: .nan, range: range))
        XCTAssertNil(MuseDockDirection.follow.displacement(position: 0, range: range))
        XCTAssertNil(MuseDockDirection.down.displacement(position: 0.45, range: range))
        let clipped = try XCTUnwrap(MuseDockDirection.down.displacement(position: 0.32, range: range))
        XCTAssertEqual(0.32 + clipped, 0.52 - 7 * .pi / 180, accuracy: 0.0001)
    }

    func testRealStandSamplesAndWraparound() throws {
        XCTAssertEqual(try XCTUnwrap(MuseDockDirection.up.measuredDegrees(from: -0.139, to: -0.287)), -8.48, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(MuseDockDirection.left.measuredDegrees(from: 0.04, to: -0.225)), -15.18, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(MuseDockDirection.right.measuredDegrees(from: 3.1, to: -3.1)), 4.77, accuracy: 0.01)
        XCTAssertNil(MuseDockDirection.left.measuredDegrees(from: .nan, to: 1))
    }

    func testOnlyExplicitLookUpMapsToTilt() {
        XCTAssertEqual(MuseDockDirection.reaction("look_up"), .up)
        for name in ["idle", "listening", "thinking", "speaking", "call_speaking", "unknown"] {
            XCTAssertNil(MuseDockDirection.reaction(name))
        }
    }

    func testDockRegistryRejectsInvalidCommandsBeforeHardware() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        registry.dockHandler = { _, _, _, _ in XCTFail("Unexpected motor request") }
        for args: [String: Any] in [[:], ["direction": "spin"], ["direction": 0],
                                   ["direction": "right", "speed": 10]] {
            registry.invoke(name: "dock.look", arguments: args) { reply in
                XCTAssertFalse(reply.success)
                XCTAssertEqual(reply.value["error"] as? String, "invalid_direction")
            }
        }
    }

    func testDockRegistryRoutesStatusAndMovement() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let done = expectation(description: "status and look")
        done.expectedFulfillmentCount = 2
        registry.dockHandler = { direction, _, _, reply in
            XCTAssertTrue(Thread.isMainThread)
            reply(CommandResult(success: true, value: ["action": direction?.rawValue ?? "status"]))
        }
        for (name, args, value) in [("dock.status", [:], "status"), ("dock.look", ["direction": "left"], "left")] {
            registry.invoke(name: name, arguments: args) { reply in
                XCTAssertEqual(reply.value["action"] as? String, value)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
    }

    func testDockTelemetryRetainsOnlyRecentInputAndLatestBatteryByName() {
        var telemetry = PalDockTelemetry()
        for index in 0..<40 {
            telemetry.record(.init(input: .button(id: index, pressed: index % 2 == 0),
                                    receivedAtUptime: Double(index)))
        }
        XCTAssertEqual(telemetry.recentEvents.count, 32)
        XCTAssertEqual(telemetry.recentEvents.first?.input, .button(id: 8, pressed: true))
        XCTAssertEqual(telemetry.recentEvents.last?.input, .button(id: 39, pressed: false))

        telemetry.record(.init(name: "stand", level: 1, low: false, charge: .charging, receivedAtUptime: 0))
        telemetry.record(.init(name: "stand", level: nil, low: true, charge: .notCharging, receivedAtUptime: 1))
        XCTAssertEqual(telemetry.batteries.count, 1)
        XCTAssertTrue(telemetry.batteries["stand"]?.low == true)
        XCTAssertNil(telemetry.batteries["stand"]?.level)
        for i in 1...8 {
            telemetry.record(.init(name: "other-\(i)", level: nil, low: false, charge: .unknown, receivedAtUptime: Double(i + 1)))
        }
        XCTAssertEqual(telemetry.batteries.count, 8)
        XCTAssertNil(telemetry.batteries["stand"])
    }

    func testDockTelemetryDoesNotReuseAccessoryDataAfterUndocking() {
        var telemetry = PalDockTelemetry()
        telemetry.streams[.connection] = .receiving
        telemetry.streams[.motion] = .receiving
        telemetry.docked = true
        telemetry.trackingButtonEnabled = true
        let value = PalDockTelemetry.AxisValues(yaw: 1, pitch: -0.5, roll: .nan)
        telemetry.motion = .init(radians: value, radiansPerSecond: value,
                                 sourceTimestamp: 10, receivedAtUptime: 2, error: nil)
        telemetry.record(.init(input: .cameraShutter, receivedAtUptime: 3))
        telemetry.clearAccessory()
        XCTAssertEqual(telemetry.docked, false)
        XCTAssertNil(telemetry.trackingButtonEnabled)
        XCTAssertNil(telemetry.motion)
        XCTAssertTrue(telemetry.recentEvents.isEmpty)
        XCTAssertNil(telemetry.streams[.motion])
        XCTAssertEqual(telemetry.streams[.connection], .receiving)
    }

    func testMotionRecipeValidatesBeforeAndAfterMovement() throws {
        let recipe = try XCTUnwrap(PalMotionRecipe(["axis": "yaw", "offsets": "8,-6,0", "seconds": "1.2"]))
        XCTAssertEqual(PalMotionRecipe(recipe.fields)?.degrees, [8, -6, 0])
        for offsets in ["0", "9,8", "2,0", "8,,0", "nan,0", "181,0", "180,-5,0", "5,0,5,0"] {
            XCTAssertNil(PalMotionRecipe(["axis": "yaw", "offsets": offsets]))
        }
        XCTAssertNil(PalMotionRecipe(["axis": "pitch", "offsets": "91,0"]))
        XCTAssertNil(PalMotionRecipe(["axis": "roll", "offsets": "5,0"]))
        XCTAssertNil(PalMotionRecipe(["axis": "pitch", "offsets": "5,0", "seconds": "inf"]))
        func measured(_ values: [Double], success: Bool = true) -> CommandResult {
            .init(success: success, value: ["observed": true, "measured_offsets_deg": values])
        }
        XCTAssertTrue(recipe.verified(measured([7.5, -5.9, 0.1])))
        XCTAssertFalse(recipe.verified(measured([8, -6])))
        XCTAssertFalse(recipe.verified(measured([8, -6, 3])))
        XCTAssertFalse(recipe.verified(measured([8, -6, 0], success: false)))
        XCTAssertFalse(recipe.verified(.init(success: true, value: [:])))
    }

    func testStandHealthDistinguishesLossAndFrames() {
        func state(_ attached: Bool, _ follow: Bool, _ motion: Double, _ frame: Double) -> String {
            PalStandHealth.state(connected: attached, ready: true, tracking: follow,
                                 motionAge: motion, frameAge: frame, motionError: false, ended: false)
        }
        XCTAssertEqual(state(false, true, 0, 0), "disconnected")
        XCTAssertEqual(state(true, true, 4, 0), "no_recent_motion_sample")
        XCTAssertEqual(state(true, true, 0, .infinity), "no_recent_camera_frame")
        XCTAssertEqual(state(true, false, 0, .infinity), "receiving")
    }

    func testPersonAndHealthTelemetryLimitFields() throws {
        var stream = PalDockLiveTelemetry()
        stream.setEnabled(true)
        stream.record("vision_person", payload: ["rect": ["x": 1, "uuid": 2], "jpeg": "no"], now: 1)
        stream.record("stand_health", payload: ["state": "paused", "text": "no"], now: 2)
        let rows = try XCTUnwrap(stream.page(after: nil, now: 3).value["events"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        let data = try JSONSerialization.data(withJSONObject: rows)
        let json = String(decoding: data, as: UTF8.self)
        for field in ["jpeg", "uuid", "text"] { XCTAssertFalse(json.contains(field)) }
    }

    func testFlowSamplesUseConsentAndExpireFromLiveReplies() throws {
        var stream = PalDockLiveTelemetry()
        stream.setEnabled(true)
        stream.record("flow_sample", payload:["roll_deg":-19.4,"roll_deg_s":72.0], now:1)
        let sample = try XCTUnwrap(stream.liveFrame(now:1.1)?["flow_sample"] as? [String:Any])
        XCTAssertEqual(sample["roll_deg"] as? Double, -19.4)
        XCTAssertNil(stream.liveFrame(now:4)?["flow_sample"])
        stream.setEnabled(false)
        XCTAssertFalse(stream.page(after:nil, now:4).success)
    }

    func testLiveDockTelemetryOptInPaginationAndRevocation() throws {
        var stream = PalDockLiveTelemetry()
        stream.record("motion", payload: ["test": 0], now: 0)
        XCTAssertEqual(stream.page(after: nil, now: 0).value["error"] as? String, "dock_telemetry_not_allowed")
        stream.setEnabled(true)
        for i in 1...55 { stream.record("motion", payload: ["test": i], now: Double(i)) }
        let first = stream.page(after: "oldest", now: 55)
        XCTAssertEqual((first.value["events"] as? [[String: Any]])?.count, 48)
        XCTAssertEqual(first.value["more"] as? Bool, true)
        let cursor = try XCTUnwrap(first.value["cursor"] as? String)
        let second = stream.page(after: cursor, now: 55)
        let rows = try XCTUnwrap(second.value["events"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 7)
        XCTAssertEqual(rows.first?["seq"] as? Int, 49)
        XCTAssertEqual(second.value["more"] as? Bool, false)
        stream.setEnabled(false)
        stream.setEnabled(true)
        XCTAssertEqual(stream.page(after: cursor, now: 55).value["error"] as? String, "dock_telemetry_cursor_expired")
        XCTAssertTrue((stream.page(after: nil, now: 55).value["events"] as? [[String: Any]])?.isEmpty == true)
    }

    func testLiveDockTelemetryOmitsPrivateDataAndDiagnosticTextAndExpiresOldRows() throws {
        var stream = PalDockLiveTelemetry()
        stream.setEnabled(true)
        stream.record("motion", payload: [:], now: 1)
        stream.record("private_tracking", payload: ["subjects": ["not exported"]], now: 89)
        stream.record("stream_error", payload: ["error": ["domain": "DockKit", "code": 5,
                                                           "description": "do not send"]], now: 90)
        let result = stream.page(after: "oldest", now: 91)
        XCTAssertEqual(result.value["truncated"] as? Bool, true)
        let rows = try XCTUnwrap(result.value["events"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        let payload = try XCTUnwrap(rows[0]["data"] as? [String: Any])
        let error = try XCTUnwrap(payload["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, 5)
        XCTAssertNil(error["description"])
    }

    func testDockTelemetryTracksSubjectObservationsSeparatelyFromMotorMotion() throws {
        var stream = PalDockLiveTelemetry()
        stream.setEnabled(true)
        let batch = stream.nextSequence
        stream.record("tracking", payload: ["subject_count": 1], now: 1)
        stream.record("tracking_subject", payload: ["tracking_seq": batch, "subject_index": 0,
                      "rect": ["x": 0.25, "identifier": "nested secret"], "speaking_confidence": NSNull(), "identifier": "secret"], now: 1)
        stream.record("motion", payload: ["yaw": 0], now: 1)
        let page = stream.page(after: "oldest", now: 1)
        let events = try XCTUnwrap(page.value["events"] as? [[String: Any]])
        XCTAssertEqual(events.compactMap { $0["type"] as? String }, ["tracking", "tracking_subject", "motion"])
        let subject = try XCTUnwrap(events[1]["data"] as? [String: Any])
        XCTAssertEqual(subject["tracking_seq"] as? Int, 1)
        XCTAssertNil(subject["identifier"])
        XCTAssertNil((subject["rect"] as? [String: Any])?["identifier"])
    }

    func testDockTelemetryByteBoundPreservesRowsAndReportsHistoryLossSeparately() throws {
        var stream = PalDockLiveTelemetry()
        stream.setEnabled(true)
        for i in 1...30 {
            stream.record("motion", payload: ["sample": i, "detail": String(repeating: "x", count: 900)], now: 1)
        }
        let recent = stream.page(after: nil, now: 1)
        XCTAssertEqual(recent.value["skipped_by_recent_view"] as? Int, 18)
        XCTAssertEqual(recent.value["evicted_before_cursor"] as? Int, 0)
        var cursor = "oldest"
        var observed: [Int] = []
        for _ in 0..<30 {
            let page = stream.page(after: cursor, now: 1)
            XCTAssertLessThan(try JSONSerialization.data(withJSONObject: page.value).count, 6_000)
            let rows = try XCTUnwrap(page.value["events"] as? [[String: Any]])
            observed += rows.compactMap { $0["seq"] as? Int }
            cursor = try XCTUnwrap(page.value["cursor"] as? String)
            if page.value["more"] as? Bool == false { break }
        }
        XCTAssertEqual(observed, Array(1...30))
        stream.record("motion", payload: [:], now: 65)
        let expired = stream.page(after: "oldest", now: 65)
        XCTAssertEqual(expired.value["evicted_before_cursor"] as? Int, 30)
        XCTAssertEqual(expired.value["skipped_by_recent_view"] as? Int, 0)
        let continued = stream.page(after: cursor, now: 65)
        XCTAssertEqual(continued.value["evicted_before_cursor"] as? Int, 0)
    }

    #if DEBUG
    func testRegistryOrientationRequiresExactNamedTargetAndUsesDockRoute() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let accepted = expectation(description: "orientation target routed")
        let rejected = expectation(description: "invalid orientation rejected")
        registry.dockHandler = { _, _, _, _ in XCTFail("Orientation is not pan/tilt") }
        registry.dockExtra = { name, args, _, done in
            XCTAssertEqual(name, "dock.orientation")
            XCTAssertEqual(args["target"] as? String, "portrait")
            done(.init(success: true, value: ["changed": false]))
        }
        registry.invoke(name: "dock.orientation", arguments: ["target": "toggle"]) {
            XCTAssertFalse($0.success)
            XCTAssertEqual($0.value["error"] as? String, "invalid_orientation")
            rejected.fulfill()
        }
        registry.invoke(name: "dock.orientation", arguments: ["target": "portrait"]) {
            XCTAssertTrue($0.success)
            XCTAssertEqual($0.value["changed"] as? Bool, false)
            accepted.fulfill()
        }
        wait(for: [accepted, rejected], timeout: 2)
    }
    #endif

    #if DEBUG
    func testFlowSnapshotRejectsArbitraryTagsAndSupportsKnownRawFlag() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let rejected = expectation(description: "unknown packet parameter rejected")
        let valid = expectation(description: "known flag routed")
        registry.dockExtra = { name, args, _, done in
            XCTAssertEqual(name, "dock.flow_snapshot")
            XCTAssertEqual(args["raw"] as? String, "yes")
            done(.init(success: true, value: [:]))
        }
        registry.invoke(name: "dock.flow_snapshot", arguments: ["packet": "a500"]) {
            XCTAssertFalse($0.success)
            XCTAssertEqual($0.value["error"] as? String, "invalid_arguments")
            rejected.fulfill()
        }
        registry.invoke(name: "dock.flow_snapshot", arguments: ["raw": "yes"]) {
            XCTAssertTrue($0.success)
            valid.fulfill()
        }
        wait(for: [rejected, valid], timeout: 2)
    }
    #endif

    #if DEBUG
    func testDockCapabilityCatalogMatchesAdvertisedSpecsEvenWhenDetached() throws {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let expected = Set(registry.commandSpecs.keys.filter { $0.hasPrefix("dock.") })
        let done = expectation(description: "catalogued even when detached")
        registry.invoke(name: "dock.capabilities", arguments: [:]) { result in
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.value["dock_ready"] as? Bool, false)
            let tools = result.value["registered_tools"] as? [String: Any] ?? [:]
            XCTAssertEqual(Set(tools.keys), expected)
            XCTAssertNotNil(tools["dock.distance"])
            XCTAssertNotNil(tools["dock.inspect"])
            XCTAssertNotNil(tools["dock.orientation"])
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }
    #endif

    func testRegistryRoutesDockTelemetryCursorWithoutMotorHandler() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let done = expectation(description: "telemetry tool")
        registry.dockHandler = { _, _, _, _ in XCTFail("Read-only telemetry cannot request a move") }
        registry.dockExtra = { name, args, _, reply in
            XCTAssertEqual(name, "dock.telemetry")
            XCTAssertEqual(args["cursor"] as? String, "oldest")
            reply(CommandResult(success: true, value: ["events": []]))
        }
        registry.invoke(name: "dock.telemetry", arguments: ["cursor": "oldest"]) {
            XCTAssertTrue($0.success)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testDockMonitorShowsPhysicalButtonAndDoesNotLeakDeviceUUID() {
        var telemetry = PalDockTelemetry()
        let identity = UUID()
        telemetry.identity = .init(id: identity, category: "stand", name: "sample", model: "MMA008", firmware: "2.10.8")
        telemetry.docked = true
        telemetry.trackingButtonEnabled = false
        telemetry.streams[.battery] = .unsupported
        telemetry.record(.init(input: .button(id: 7, pressed: true), receivedAtUptime: 1))
        let report = PalDockDiagnosticReport.describe(telemetry, now: 2)
        XCTAssertTrue(report.contains("MMA008"))
        XCTAssertTrue(report.contains("физическая кнопка: OFF"))
        XCTAssertTrue(report.contains("button #7 down"))
        XCTAssertTrue(report.contains("Питание: не поддерживается"))
        XCTAssertFalse(report.contains(identity.uuidString))
    }

    func testDockMonitorReportBoundsSamplesAndRepresentsUnknownValues() {
        let report = PalDockDiagnosticReport.document(
            samples: (0..<100).map { "test-sample-\($0)-end" }, app: "test", os: "test"
        )
        XCTAssertFalse(report.contains("test-sample-9-end"))
        XCTAssertTrue(report.contains("test-sample-10-end"))
        XCTAssertTrue(report.contains("test-sample-99-end"))
        XCTAssertEqual(PalDockDiagnosticReport.field(0), "0.00")
        XCTAssertEqual(PalDockDiagnosticReport.field(nil), "—")
    }

    func testDockTelemetryPreservesZeroWithoutInventingUnavailableAxes() {
        let values = PalDockTelemetry.AxisValues(yaw: 0, pitch: .infinity, roll: .nan)
        XCTAssertEqual(values.yaw, 0)
        XCTAssertNil(values.pitch)
        XCTAssertNil(values.roll)
    }

    func testPowerEdgesWithoutStandOrCall() {
        var power = PalPowerReactions()
        func tick(_ time: Double, _ plugged: Bool?, _ level: Float, allowed: Bool = true) -> String? {
            power.update(plugged: plugged, level: level, uptime: time,
                         allowed: allowed, clips: ["charging", "low_battery"])
        }
        XCTAssertNil(tick(0, nil, -1))
        XCTAssertNil(tick(1, false, 0.21))
        XCTAssertEqual(tick(2, false, 0.20), "low_battery")
        XCTAssertNil(tick(5, true, 0.20))
        XCTAssertNil(tick(40, false, 0.21))
        XCTAssertNil(tick(41, false, 0.20))
        XCTAssertNil(tick(42, true, 0.20, allowed: false))
        XCTAssertNil(tick(43, true, 0.27))
        XCTAssertNil(tick(44, false, 0.27))
        XCTAssertEqual(tick(45, true, 0.27), "charging")
    }

    func testOfflineReactionsRespectCallCooldownAndLocalClips() {
        var policy = MuseDockWaitingPolicy()
        func tick(_ t: Double, _ count: Int, _ light: String, call: Bool = false) -> String? {
            policy.observe(count: count, light: light, inCall: call, now: t0.addingTimeInterval(t),
                           available: ["group_greeting", "lights_dim"])
        }
        XCTAssertNil(tick(0, 1, "indoor"))
        XCTAssertEqual(tick(1, 2, "indoor"), "group_greeting")
        XCTAssertNil(tick(2, 2, "dim"))
        XCTAssertNil(tick(33, 2, "dim"))
        XCTAssertNil(tick(34, 1, "bright"))
        XCTAssertNil(tick(35, 1, "dim", call: true))
        XCTAssertNil(tick(36, 1, "dim"))
        XCTAssertNil(tick(37, 1, "indoor"))
        XCTAssertEqual(tick(38, 1, "dim"), "lights_dim")
        policy.reset()
        XCTAssertNil(tick(75, 2, "dim"))
    }

    func testTrackingCameraDoesNotClaimStaleFrames() {
        for age in [Double.infinity, -1, 2, 30] {
            let report = PalPhoneSensors.trackingCamera(age: age)
            XCTAssertEqual(report["observed_lens"] as? String, "unknown")
            XCTAssertEqual(report["search_lens"] as? String, "front")
            XCTAssertTrue(JSONSerialization.isValidJSONObject(report))
        }
        XCTAssertEqual(PalPhoneSensors.trackingCamera(age: 0.3)["observed_lens"] as? String, "front")
    }

    func testPhoneCapabilitiesAreStandaloneJSON() {
        let report = PalPhoneSensors.describe()
        XCTAssertTrue(JSONSerialization.isValidJSONObject(report))
        XCTAssertNotNil(report["ar_supported"])
        XCTAssertNotNil(report["motion_access"])
    }

    func testWatchWithoutCursorStartsAtCurrentScene() {
        var scene = PalScene()
        scene.note("previous_event", at: 1)
        let baseline = scene.watchBaseline(nil)
        XCTAssertFalse(scene.changed(since: baseline))
        scene.note("new_event", at: 2)
        XCTAssertTrue(scene.changed(since: baseline))
        XCTAssertEqual(scene.watchBaseline(baseline), baseline)
    }

    func testDockRegistryTimeoutSignalsCancellationAndIgnoresLateReply() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let response = expectation(description: "single timeout response")
        let worker = expectation(description: "worker finishes after cancellation")
        let cancelled = expectation(description: "stand receives cancellation")
        registry.dockExtra = { _, _, cancellation, done in
            cancellation.onCancel {
                XCTAssertTrue(cancellation.isCancelled)
                cancelled.fulfill()
                done(CommandResult(success: true, value: [:]))
            }
        }
        registry.invoke(name: "dock.find", arguments: [:], timeoutMS: 250,
                        onWorkerFinished: { worker.fulfill() }) { reply in
            XCTAssertEqual(reply.value["error"] as? String, "command_timeout")
            response.fulfill()
        }
        wait(for: [response, cancelled, worker], timeout: 3)
    }

    @MainActor
    func testExpiredDockCommandDoesNotReachHardware() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let response = DispatchSemaphore(value: 0)
        let worker = expectation(description: "queued worker is discarded")
        registry.dockHandler = { _, _, _, done in
            XCTFail("An expired command must not reach the stand")
            done(CommandResult(success: false, value: [:]))
        }
        registry.invoke(name: "dock.look", arguments: ["direction": "right"], timeoutMS: 10,
                        onWorkerFinished: { worker.fulfill() }) { reply in
            XCTAssertEqual(reply.value["error"] as? String, "command_timeout")
            response.signal()
        }
        // Deliberately hold the main-queue handoff until the timer fires.
        XCTAssertEqual(response.wait(timeout: .now() + 2), .success)
        wait(for: [worker], timeout: 2)
    }

    func testCancellationRegisteredAfterTimeoutStillRuns() {
        let cancellation = MuseDockCommandCancellation()
        cancellation.cancel()
        var count = 0
        cancellation.onCancel { count += 1 }
        cancellation.cancel()
        XCTAssertEqual(count, 1)
    }

    func testTuningRejectsBoolNonfiniteAndConflictingTempo() {
        XCTAssertNil(MuseDockTuning.parse(["degrees": true], maximumDegrees: 20))
        XCTAssertNil(MuseDockTuning.parse(["degrees": 21], maximumDegrees: 20))
        XCTAssertNil(MuseDockTuning.parse(["speed_deg_s": Double.nan], maximumDegrees: 20))
        XCTAssertNil(MuseDockTuning.parse(["duration_s": 1, "speed_deg_s": 12], maximumDegrees: 20))
        XCTAssertEqual(MuseDockTuning.parse([:], maximumDegrees: 20), .defaultValues)
    }

    func testTunedGestureUsesBoundedWaypointsAndHardwareSpeed() throws {
        let tuning = try XCTUnwrap(MuseDockTuning.parse(["degrees": 8, "speed_deg_s": 32], maximumDegrees: 10))
        let degrees = tuning.targets(for: .right, gesture: "no").map { $0 * 180 / .pi }
        XCTAssertEqual(degrees.count, 4)
        XCTAssertEqual(degrees[0], 8, accuracy: 0.0001)
        XCTAssertEqual(degrees[1], 0)
        XCTAssertEqual(degrees[2], -8, accuracy: 0.0001)
        XCTAssertEqual(degrees[3], 0)
        XCTAssertEqual(try XCTUnwrap(tuning.durationForLeg(radians: 8 * .pi / 180, maximumRadiansPerSecond: 2)), 0.25)
        XCTAssertEqual(try XCTUnwrap(tuning.durationForLeg(radians: 8 * .pi / 180, maximumRadiansPerSecond: 0.2)), 0.698132, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(tuning.durationForLeg(radians: 8 * .pi / 180, maximumRadiansPerSecond: 0.01)), 13.962634, accuracy: 0.00001)
        XCTAssertNil(tuning.durationForLeg(radians: 8 * .pi / 180, maximumRadiansPerSecond: 0.009))
    }

    func testLibraryExpandsImmutableFragmentsAcrossReloads() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let lib = PalMotionLibrary(defaults: prefs)
        try lib.save("Взмах", program: ["steps":[["yaw":7]], "async":true])
        XCTAssertThrowsError(try lib.save("взмах", program: ["steps":[["yaw":3]]]))
        try lib.save("a", program: ["steps":[["use":"взмах"],["use":"взмах"]], "finish":"hold"])
        try lib.forget("взмах")
        let loaded = PalMotionLibrary(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let resolved = try loaded.resolve(["steps":[["use":"a"]]])
        XCTAssertEqual(resolved["steps"] as? [[String:Int]], [["yaw":7],["yaw":7]])
        XCTAssertNil(resolved["async"])
        XCTAssertEqual(resolved["finish"] as? String, "hold")
        XCTAssertThrowsError(try lib.resolve(["steps":[["use":"взмах"]]]))
        XCTAssertThrowsError(try lib.resolve(["steps":Array(repeating:["use":"a"],count:65)]))
        XCTAssertThrowsError(try lib.save("bad", program:["steps":[["yaw":true]]]))
    }

    func testRepertoirePersistsVersionsScopesAndTombstones() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let catalog = PalBehaviorCatalog(root: dir)
        let scope = String(repeating: "a", count: 64), other = String(repeating: "b", count: 64)
        let script: [String: Any] = ["command":"dock.sequence", "arguments":["steps":[["yaw":12],["home":"start"]]]]
        let record = try catalog.save(scope: scope,id:"sample",title:"Sample",description:"A motion",script:script,expectedRevision:nil)
        XCTAssertEqual(try PalBehaviorCatalog(root:dir).entry(scope:scope,id:"sample").revision, record.revision)
        XCTAssertTrue(try catalog.entries(scope:other).isEmpty)
        XCTAssertThrowsError(try catalog.save(scope:scope,id:"sample",title:"Stale",description:"Conflict",script:script,expectedRevision:nil))
        let changed = try catalog.save(scope:scope,id:"sample",title:"Edited",description:"New meaning",script:script,expectedRevision:record.revision)
        XCTAssertNotEqual(record.revision, changed.revision)
        XCTAssertThrowsError(try catalog.delete(scope:scope,id:"sample",expectedRevision:record.revision))
        let deleted = try catalog.delete(scope:scope,id:"sample",expectedRevision:changed.revision)
        XCTAssertTrue(deleted.deleted); XCTAssertNil(deleted.script)
        XCTAssertThrowsError(try catalog.entry(scope:scope,id:"sample"))
        XCTAssertEqual(try catalog.entries(scope:scope).first?.revision, deleted.revision)
        XCTAssertThrowsError(try catalog.save(scope:scope,id:"sample",title:"Old",description:"Stale resurrection",script:script,expectedRevision:nil))
    }

    func testBehaviorCatalogAndRunUseExistingConstructorOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let grants = MuseGrantStore()
        let registry = IOSCommandRegistry.defaultRegistry(
            nativeServices: NativeCommandServices(permissions: PermissionCenter()),
            shortcuts: MuseShortcutsBridge(grants: grants, approvals: MuseApprovalCenter()),
            grants: grants, lan: MuseLANServices(permissions: PermissionCenter(), grants: grants, approvals: MuseApprovalCenter()),
            images: MuseVMImageService())
        registry.repertoire = PalBehaviorCatalog(root: dir)
        registry.repertoireScope = { String(repeating:"c",count:64) }
        let script: [String:Any] = ["command":"dock.sequence","arguments":["steps":[["yaw":12],["home":"start"]],"finish":"hold"]]
        XCTAssertThrowsError(try registry.normalizedBehavior(["command":"system.run","arguments":["cmd":"echo unsafe"]]))
        XCTAssertThrowsError(try registry.normalizedBehavior(["command":"dock.sequence","arguments":["steps":[["yaw":361]]]]))
        var calls = 0
        registry.dockExtra = { name,args,_,done in
            calls += 1
            XCTAssertEqual(name, "dock.sequence")
            XCTAssertEqual((args["steps"] as? [[String:Any]])?.count, 2)
            done(.init(success:true,value:["rest_verified":true]))
        }
        let saved = expectation(description:"catalog save without motion")
        registry.invoke(name:"behavior.catalog", arguments:["action":"save","id":"demo","title":"Demo","description":"Local constructor","script":script]) { result in
            XCTAssertTrue(result.success); XCTAssertEqual(calls,0)
            saved.fulfill()
        }
        wait(for:[saved],timeout:5)
        let entry = try XCTUnwrap(registry.repertoireEntries().first)
        let listed = expectation(description:"catalog list")
        registry.invoke(name:"behavior.catalog",arguments:["action":"list"]) { result in
            XCTAssertEqual((result.value["entries"] as? [[String:Any]])?.first?["id"] as? String,"demo")
            listed.fulfill()
        }
        wait(for:[listed],timeout:5)
        guard registry.names.contains("dock.sequence"), UIApplication.shared.applicationState == .active else { return }
        let ran = expectation(description:"one existing motion invocation")
        registry.invoke(name:"behavior.run",arguments:["id":"demo","revision":entry.revision]) { result in
            XCTAssertTrue(result.success); XCTAssertEqual(calls,1)
            XCTAssertEqual(result.value["behavior_id"] as? String,"demo")
            XCTAssertEqual(result.value["rest_verified"] as? Bool,true)
            ran.fulfill()
        }
        wait(for:[ran],timeout:5)
    }

    func testAttentionReferenceKeepsOffCenterOriginAndRestoresTracking() throws {
        let rad = Double.pi / 180
        let start = MuseDockPose(pitch: -15 * rad, yaw: 40 * rad)
        let limits = PalDockTelemetry.Limits(
            yaw:.init(radians:-Double.pi..<Double.pi,maximumRadiansPerSecond:2),
            pitch:.init(radians:-0.8..<0.8,maximumRadiansPerSecond:2),roll:nil)
        let route = try XCTUnwrap(PalDockSequence([
            "reference":"person","steps":[["yaw":12,"pitch":-5],["home":"start"]]
        ]))
        XCTAssertEqual(route.reference,.person)
        XCTAssertTrue(route.resolvesToFollow(wasFollowing:true))
        XCTAssertFalse(route.resolvesToFollow(wasFollowing:false))
        let poses = try route.plan(from:start,places:[:],limits:limits).compactMap { $0.target }
        XCTAssertEqual(poses.count,2)
        XCTAssertEqual(poses[0].yaw/rad,52,accuracy:0.001)
        XCTAssertEqual(poses[0].pitch/rad,-20,accuracy:0.001)
        XCTAssertTrue(poses[1].near(start,tolerance:0.00001))
        XCTAssertNil(PalDockSequence(["reference":"person","steps":[["home":"zero"]]]))
        XCTAssertNil(PalDockSequence(["reference":"person","steps":[["to_yaw":10]]]))
        XCTAssertNil(PalDockSequence(["reference":"world","steps":[["yaw":10]]]))
        let absolute = try XCTUnwrap(PalDockSequence(["reference":"station","steps":[["home":"zero"]]]))
        XCTAssertTrue(try XCTUnwrap(absolute.plan(from:start,places:[:],limits:limits).first?.target)
            .near(.init(pitch:0,yaw:0)))
    }

    func testAttentionAnchorRejectsStaleOrOffCenterFaceAndMovedStand() {
        let rad = Double.pi / 180
        let pose = MuseDockPose(pitch:-15*rad,yaw:40*rad)
        let anchor = PalAttentionAnchor(pose:pose,time:100)
        XCTAssertTrue(PalAttentionAnchor.centered(CGRect(x:0.4,y:0.4,width:0.2,height:0.2)))
        XCTAssertFalse(PalAttentionAnchor.centered(CGRect(x:0.1,y:0.4,width:0.2,height:0.2)))
        XCTAssertTrue(anchor.usable(now:100.3,current:pose))
        XCTAssertFalse(anchor.usable(now:101,current:pose))
        XCTAssertFalse(anchor.usable(now:99,current:pose))
        XCTAssertFalse(anchor.usable(now:100.2,current:.init(pitch:0,yaw:40*rad)))
    }

    func testFullNodUsesBothBufferedStopsAndReturnsLevel() throws {
        let limits = PalDockTelemetry.Limits(yaw:nil,
            pitch:.init(radians: -0.67..<0.48, maximumRadiansPerSecond: 2), roll:nil)
        let start = MuseDockPose(pitch: 0.1, yaw: 0.5)
        let nod = try XCTUnwrap(PalDockSequence(["steps":[["gesture":"full_yes"]]]))
        let targets = try nod.plan(from:start, places:[:], limits:limits).compactMap { $0.target }
        let margin = 7 * Double.pi / 180
        XCTAssertEqual(targets.map { $0.pitch }, [0.48-margin,-0.67+margin,0.48-margin,-0.67+margin,0])
        XCTAssertTrue(targets.allSatisfy { $0.yaw == 0.5 })
        let move = try XCTUnwrap(PalDockSequence(["steps":[["pitch": -35]]]))
        let home = MuseDockPose(pitch: 0, yaw: 0)
        XCTAssertEqual(try move.plan(from:home, places:[:], limits:limits).first?.target?.pitch, -0.67+margin)
    }

    #if DEBUG
    func testRollDwellRequiresContinuousVerifiedArrival() {
        var window = PalFlowDwellWindow()
        XCTAssertFalse(window.observe(atTarget:true,now:1,duration:0.4))
        XCTAssertFalse(window.observe(atTarget:true,now:1.3,duration:0.4))
        XCTAssertFalse(window.observe(atTarget:false,now:1.39,duration:0.4))
        XCTAssertFalse(window.observe(atTarget:true,now:1.5,duration:0.4))
        XCTAssertFalse(window.observe(atTarget:true,now:1.8,duration:0.4))
        XCTAssertTrue(window.observe(atTarget:true,now:2.0,duration:0.4))
        window.reset()
        XCTAssertFalse(window.observe(atTarget:true,now:2.1,duration:0.4))
    }

    func testRollDwellRequiresConfirmedPose() throws {
        let steps: [[String:Any]] = [["roll":20],["wait_s":0.4],["roll":-40]]
        let points = try XCTUnwrap(PalDockSequence(["steps":steps])?.flowPoints)
        XCTAssertEqual(points.map { $0.dwell }, [0.4, 0, 0])
        XCTAssertEqual(points.map { $0.blend }, [false, true, false])
    }
    #endif

    func testContinuousMergesOnlyCompatibleStrokes() throws {
        let limits = PalDockTelemetry.Limits(
            yaw: .init(radians: -6.0..<6.0, maximumRadiansPerSecond: 2),
            pitch: .init(radians: -0.67..<0.48, maximumRadiansPerSecond: 2), roll:nil)
        var block = PalMotionBlock(origin:.init(pitch:0,yaw:0))
        for (i,y) in [0.1,0.2,0,-0.2,0].enumerated() {
            block.append(.init(pitch:0,yaw:y), step:i, seconds:0.22, tuning:.defaultValues,
                         horizontal:true, limits:limits)
        }
        XCTAssertEqual(block.strokes.map { $0.target.yaw },[0.2,-0.2,0])
        block.append(.init(pitch:0,yaw:0.1), step:5, seconds:0.5,
                     tuning:.init(degrees:nil,duration:nil,speed:10), horizontal:true, limits:limits)
        XCTAssertEqual(block.strokes.count,4)
        let gesture = try XCTUnwrap(PalDockSequence(["steps": [["gesture": "no"]], "finish": "restore"]))
        XCTAssertTrue(gesture.mayHandOff(wasFollowing: true))
        XCTAssertFalse(gesture.mayHandOff(wasFollowing: false))
        for (precision, expected) in [("auto", false), ("precise", false), ("expressive", true)] {
            let route = try XCTUnwrap(PalDockSequence(["steps": [["yaw": 5]], "finish": "follow", "precision": precision]))
            XCTAssertEqual(route.mayHandOff(wasFollowing: false), expected)
        }
        let error = MuseDockPose(pitch: 0, yaw: 0.08)
        XCTAssertTrue(PalDockSequence.liveTarget(faceTime: 2, finalStart: 1, now: 2.1, error: error))
        XCTAssertFalse(PalDockSequence.liveTarget(faceTime: 2, finalStart: 1, now: 2.5, error: error))
        XCTAssertFalse(PalDockSequence.liveTarget(faceTime: 2, finalStart: 1, now: 2.1, error: .init(pitch: 0, yaw: 0.2)))
        XCTAssertFalse(try XCTUnwrap(PalDockSequence(["steps":[["yaw":5]],"continuous":false])).continuous)
        XCTAssertNil(PalDockSequence(["steps":[["yaw":5]],"continuous":1]))
        XCTAssertNil(PalDockSequence(["steps":[["wait_for":"face","timeout_s":2]]]))
        XCTAssertNotNil(PalDockSequence(["steps":[["track":"follow"],["wait_for":"face","timeout_s":2]]]))
    }

    func testAutomaticFrameHonorsConsentAndFreshness() throws {
        var stream = PalDockLiveTelemetry()
        XCTAssertNil(stream.liveFrame(now:1))
        stream.setEnabled(true)
        stream.record("vision", payload:["face_count":1],now:1)
        stream.record("vision_face", payload:["frame_seq":1,"yaw_rad":0.2,"id":"private"],now:1)
        let row = try XCTUnwrap(stream.liveFrame(now:1.2)?["vision_face"] as? [String:Any])
        XCTAssertNil(row["id"])
        XCTAssertNotNil(row["yaw_rad"])
        stream.record("vision", payload:["face_count":0],now:1.3)
        XCTAssertNil(stream.liveFrame(now:1.4)?["vision_face"])
        XCTAssertNil(stream.liveFrame(now:4)?["vision"])
        stream.setEnabled(false)
        XCTAssertNil(stream.liveFrame(now:4))
    }

    func testLocalMotorTraceExcludesPrivateAndUnrelatedPayloads() throws {
        XCTAssertNil(PalDockUSBTrace.motorProjection("vision",["faces":1]))
        XCTAssertNil(PalDockUSBTrace.motorProjection("reply",["text":"private"]))
        let row = try XCTUnwrap(PalDockUSBTrace.motorProjection("motion_step",[
            "state":"stroke_feedback","step":1,"imu_pitch_deg":12.5,"faces":2,
            "identity":"secret","action":"user text"]))
        XCTAssertEqual(row["imu_pitch_deg"] as? Double,12.5)
        XCTAssertEqual(row["state"] as? String,"stroke_feedback")
        XCTAssertNil(row["faces"])
        XCTAssertNil(row["identity"])
        XCTAssertNil(row["action"])
        let motion = try XCTUnwrap(PalDockUSBTrace.motorProjection("motion",[
            "positions_rad":["x":0.1,"y":0.2,"z":0,"identity":"private"],"error":NSNull()]))
        XCTAssertEqual(motion["has_error"] as? Bool,false)
        XCTAssertNil((motion["positions_rad"] as? [String:Any])?["identity"])
    }

    func testYawVelocityTrimRequiresAgreementAndInRangeReturn() throws {
        let rad = Double.pi / 180
        let range = (-360 * rad)..<(360 * rad)
        XCTAssertEqual(try XCTUnwrap(PalYawVelocityTrim.delta(origin:10 * rad,position:3.75 * rad,
            measured:-6.25 * rad,range:range))/rad,6.25,accuracy:0.001)
        XCTAssertNil(PalYawVelocityTrim.delta(origin:10 * rad,position:3.75 * rad,measured:0,range:range))
        XCTAssertNil(PalYawVelocityTrim.delta(origin:10 * rad,position:-20 * rad,measured:-30 * rad,range:range))
    }

    func testContinuousPitchCannotCreditSkippedTravel() {
        let rad = Double.pi / 180
        XCTAssertFalse(PalStrokeFeedback.pitchObserved(start:0,target:15*rad,measured:2*rad,continuing:false,final:false))
        XCTAssertFalse(PalStrokeFeedback.pitchObserved(start:0,target:15*rad,measured:2*rad,continuing:false,final:true))
        XCTAssertTrue(PalStrokeFeedback.pitchObserved(start:0,target:15*rad,measured:14*rad,continuing:false,final:false))
        XCTAssertTrue(PalStrokeFeedback.pitchObserved(start:0,target:15*rad,measured:10*rad,continuing:false,final:true))
        XCTAssertFalse(PalStrokeFeedback.pitchObserved(start:0,target:15*rad,measured:-10*rad,continuing:false,final:true))
    }

    func testIntermediatePitchNeedsFreshTargetWhenProgressIsSilent() {
        let target = MuseDockPose(pitch: -0.14, yaw: 0.4)
        func confirmed(_ point: MuseDockPose?, elapsed: Double = 0.8, drift: Double = 0) -> Bool {
            PalStrokeFeedback.confirmed(point, target: target, pitch: -0.14, yaw: 0,
                                        imuYaw: drift, elapsed: elapsed, duration: 0.3)
        }
        XCTAssertFalse(confirmed(nil))
        XCTAssertFalse(confirmed(.init(pitch: 0, yaw: 0.4)))
        XCTAssertFalse(confirmed(target, elapsed: 0.12))
        XCTAssertFalse(confirmed(target, drift: 0.3))
        XCTAssertTrue(confirmed(.init(pitch: -0.13, yaw: 0.4)))
        XCTAssertGreaterThan(PalStrokeFeedback.deadline(duration: 0.4, yaw: 0, pitch: 0.5), 3)
    }

    func testRecoveryNeedsContinuousFreshGyroRest() {
        var window = PalRecoveryWindow()
        for i in 0...4 {
            let t = Double(i) / 10
            XCTAssertFalse(window.observe(time: t, now: t, speed: 0))
        }
        XCTAssertFalse(window.observe(time: 0.5, now: 0.5, speed: 0.3))
        XCTAssertFalse(window.observe(time: 0.6, now: 0.6, speed: 0))
        XCTAssertFalse(window.observe(time: 0.6, now: 1.2, speed: 0))
        XCTAssertFalse(window.observe(time: 1.3, now: 1.3, speed: 0))
        for i in 0...4 {
            let t = 2 + Double(i) / 10
            XCTAssertFalse(window.observe(time: t, now: t, speed: 0.01))
        }
        XCTAssertTrue(window.observe(time: 2.5, now: 2.5, speed: 0.01))
    }

    func testYawGuardRejectsRunawayReverseAndStaleMotion() {
        var guardYaw = PalTurnGuard(target: 40 * .pi / 180)
        for i in 0...50 { XCTAssertTrue(guardYaw.accept(time: Double(i) * 0.01, rate: 80 * .pi / 180)) }
        XCTAssertFalse(guardYaw.accept(time: 0.6, rate: 80 * .pi / 180))
        var reverse = PalTurnGuard(target: -.pi)
        XCTAssertTrue(reverse.accept(time: 0, rate: 2))
        XCTAssertFalse(reverse.accept(time: 0.1, rate: 2))
        XCTAssertFalse(reverse.accept(time: 1, rate: 0))
    }

    func testContinuousDockTurns() throws {
        let tuning = try XCTUnwrap(MuseDockTuning.parse(["degrees": 40, "speed_deg_s": 45], maximumDegrees: 180))
        for direction in [MuseDockDirection.left, .right] {
            let turns = tuning.targets(for: direction, gesture: nil)
            XCTAssertEqual(turns.count, 1)
            let angle = try XCTUnwrap(turns.first)
            XCTAssertEqual(angle * 180 / .pi, direction == .left ? -40 : 40, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(tuning.durationForLeg(radians: angle, maximumRadiansPerSecond: 2)),
                           40.0 / 45.0, accuracy: 0.001)
        }
        XCTAssertNotNil(MuseDockTuning.parse(["degrees": 180, "speed_deg_s": 120], maximumDegrees: 180))
        XCTAssertNotNil(MuseDockTuning.parse(["degrees": 90, "duration_s": 10], maximumDegrees: 90))
        XCTAssertNil(MuseDockTuning.parse(["degrees": 91], maximumDegrees: 90))
        XCTAssertNil(MuseDockTuning.parse(["duration_s": 0.17], maximumDegrees: 180))
        XCTAssertNil(MuseDockTuning.parse(["duration_s": 15.1], maximumDegrees: 180))
        XCTAssertNotNil(PalMotionRecipe(["axis": "yaw", "offsets": "40,0", "seconds": "0.3"]))
        XCTAssertNotNil(PalMotionRecipe(["axis": "pitch", "offsets": "90,0", "seconds": "10"]))
    }

    func testDockLookPassesPerRequestOptionsToController() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let completed = expectation(description: "tuned route")
        registry.dockHandler = { dir, tuning, _, done in
            XCTAssertEqual(dir, .right)
            XCTAssertEqual(tuning.degrees, 40)
            XCTAssertEqual(tuning.speed, 45)
            done(CommandResult(success: true, value: [:]))
        }
        registry.invoke(name: "dock.look", arguments: ["direction": "right", "degrees": 40, "speed_deg_s": 45]) {
            XCTAssertTrue($0.success)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testDockRejectsTuningOnHoldAndPresetOnlyGestures() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        registry.dockHandler = { _, _, _, _ in XCTFail("Invalid options must not reach hardware") }
        registry.dockExtra = { _, _, _, _ in XCTFail("Preset gesture must not get tuning") }
        registry.invoke(name: "dock.look", arguments: ["direction": "hold", "degrees": 5]) {
            XCTAssertEqual($0.value["error"] as? String, "invalid_motion_parameters")
        }
        registry.invoke(name: "dock.gesture", arguments: ["name": "wakeup", "duration_s": 2]) {
            XCTAssertEqual($0.value["error"] as? String, "invalid_motion_parameters")
        }
    }

    func testDockRegistryFailsClosedWithoutForegroundController() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let done = expectation(description: "inactive")
        registry.invoke(name: "dock.look", arguments: ["direction": "right"]) { reply in
            XCTAssertFalse(reply.success)
            XCTAssertEqual(reply.value["error"] as? String, "foreground_required")
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testFixedGazeNeverFollowsAndGestureExpires() {
        for time in [0.0, 4, 60, 86400] {
            XCTAssertFalse(MuseDockGaze.fixed.allowsFaceUpdate(at: time, busy: false, ready: true))
            XCTAssertFalse(MuseDockGaze.follow.allowsFaceUpdate(at: time, busy: true, ready: true))
            XCTAssertFalse(MuseDockGaze.follow.allowsFaceUpdate(at: time, busy: false, ready: false))
            XCTAssertTrue(MuseDockGaze.follow.allowsFaceUpdate(at: time, busy: false, ready: true))
            XCTAssertEqual(MuseDockGaze.gesture(until: 4).follows(at: time), time >= 4)
        }
    }

    func testInspectRequiresCardinalDirection() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        registry.dockInspectHandler = { _, _, _ in XCTFail("Unexpected capture") }
        for raw in ["hold", "follow", "spin", ""] {
            registry.invoke(name: "dock.inspect", arguments: ["direction": raw]) { result in
                XCTAssertEqual(result.value["error"] as? String, "invalid_direction")
            }
        }
    }

    func testInspectReturnUsesMeasuredPoseAndShortestArc() {
        let start = MuseDockPose(pitch: -0.155, yaw: 0.081)
        let final = MuseDockPose(pitch: -0.155, yaw: 0.348)
        XCTAssertEqual(final.offset(to: start).yaw, -0.267, accuracy: 0.00001)
        XCTAssertTrue(final.offset(to: start).safeReturn)
        XCTAssertFalse(start.near(final))
        let seam = MuseDockPose(pitch: 0, yaw: .pi - 0.01)
        XCTAssertTrue(seam.near(MuseDockPose(pitch: 0, yaw: -.pi + 0.01)))
        XCTAssertFalse(start.offset(to: seam).safeReturn)
        XCTAssertFalse(MuseDockPose(pitch: .nan, yaw: 0).safeReturn)
    }

    func testRussianParaphrasesNeverInventMultipleDirections() {
        XCTAssertEqual(MuseDockDirection.parse("  Посмотри вправо!"), .right)
        XCTAssertEqual(MuseDockDirection.parse("Налево"), .left)
        XCTAssertEqual(MuseDockDirection.parse("следи за мной"), .follow)
        XCTAssertEqual(MuseDockDirection.parse("замри"), .hold)
        XCTAssertNil(MuseDockDirection.parse("не поворачивай вправо"))
        XCTAssertNil(MuseDockDirection.parse("вверх или вниз"))
    }

    func testObservationHasDebounceAndStaleSamplesAreUnknown() {
        var scene = PalScene()
        let first = scene.cursor
        scene.observe(count: 1, ev: 2, now: 0)
        XCTAssertNil(scene.faces)
        scene.observe(count: 1, ev: 2, now: 1)
        XCTAssertEqual(scene.faces, 1)
        XCTAssertNotEqual(first, scene.cursor)
        scene.observe(count: 0, ev: 2, now: 2)
        XCTAssertEqual(scene.light, "dim")
        scene.observe(count: 1, ev: 2, now: 3)
        XCTAssertEqual(scene.faces, 1)
        for second in 4...7 { scene.observe(count: 0, ev: 10, now: Double(second)) }
        XCTAssertEqual(scene.faces, 0)
        XCTAssertEqual(scene.light, "bright")
        XCTAssertEqual(scene.read(at: 10)["visibility"] as? String, "unknown")
        scene.observe(count: 2, ev: nil, now: 11)
        scene.observe(count: 2, ev: nil, now: 12)
        XCTAssertEqual(scene.read(at: 12)["visibility"] as? String, "multiple_in_view")
        scene.suspend()
        XCTAssertNil(scene.faces)
        XCTAssertNil(scene.light)
    }

    func testEventHistoryIsBoundedAndEachSessionHasItsOwnCursor() {
        var scene = PalScene()
        XCTAssertNotEqual(scene.cursor, PalScene().cursor)
        for index in 1...50 { scene.note("test", at: Double(index)) }
        let events = scene.read(at: 50)["events"] as? [[String:Any]]
        XCTAssertEqual(events?.count, 12)
        XCTAssertEqual(events?.last?["index"] as? Int, 50)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(scene.read(at: 50)))
    }

    func testSearchStartsAtLastKnownHeadingAndBoundsEachMotorStep() {
        let start = MuseDockPose(pitch: 0, yaw: 80 * .pi / 180)
        let person = MuseDockPose(pitch: -0.3, yaw: 0)
        let plan = PalSearch.sector(origin: start, hint: person)
        XCTAssertTrue(plan.first!.near(person))
        XCTAssertTrue(plan.last!.near(person))
        XCTAssertEqual(plan.count, 4)
        let step = start.offset(to: person).bounded
        XCTAssertEqual(step.yaw * 180 / .pi, -18, accuracy: 0.01)
        XCTAssertEqual(step.pitch * 180 / .pi, -8, accuracy: 0.01)
        XCTAssertTrue(step.safeReturn)
    }

    func testReferenceMatchesEveryRegisteredCommandAndGuideBudget() {
        let grants = MuseGrantStore()
        let registry = IOSCommandRegistry.defaultRegistry(
            nativeServices: NativeCommandServices(permissions: PermissionCenter()),
            shortcuts: MuseShortcutsBridge(grants: grants, approvals: MuseApprovalCenter()),
            grants: grants, lan: MuseLANServices(permissions: PermissionCenter(), grants: grants, approvals: MuseApprovalCenter()),
            images: MuseVMImageService())
        MuseHealthKit().register(in: registry, force: true)
        let missing = Set(registry.names).subtracting(PalCommandBook.byID.keys)
        XCTAssertTrue(missing.isEmpty, "\(missing)")
        XCTAssertLessThanOrEqual(MuseDeviceDescription.guide.utf8.count, 4096)
        XCTAssertEqual(PalCommandBook.entries.count, PalCommandBook.byID.count)
        for entry in PalCommandBook.entries {
            XCTAssertFalse(entry.first.isEmpty || entry.second.isEmpty || entry.purpose.isEmpty)
            XCTAssertNotEqual(entry.first, entry.second)
        }
    }

    func testDockExtraRejectsExtraFieldsAndNoHandler() {
        let registry = IOSCommandRegistry()
        registry.registerDockCommands()
        let done = expectation(description: "rejected")
        done.expectedFulfillmentCount = 2
        registry.invoke(name: "dock.find", arguments: ["speed":2]) { result in
            XCTAssertEqual(result.value["error"] as? String, "invalid_arguments")
            done.fulfill()
        }
        registry.invoke(name: "dock.gesture", arguments: ["name":"да"]) { result in
            XCTAssertEqual(result.value["error"] as? String, "dock_inactive")
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }
}
