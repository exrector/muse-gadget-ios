import XCTest
@testable import MuseGadgetLegacy

final class MuseDockTests: XCTestCase {
    private let both: Set<String> = ["idle", "wave", "sleepy"]
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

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
        let clipped = try XCTUnwrap(MuseDockDirection.down.displacement(position: 0.45, range: range))
        XCTAssertEqual(0.45 + clipped, 0.52 - .pi / 180, accuracy: 0.0001)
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
        registry.dockHandler = { _, _, _ in XCTFail("Unexpected motor request") }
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
        registry.dockHandler = { direction, _, reply in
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
        registry.dockHandler = { _, _, done in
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
