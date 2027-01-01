import AVFoundation
import XCTest
@testable import MuseGadgetLegacy

final class VoiceSessionIdentityTests: XCTestCase {
    func testFullDuplexVideoRemovesAndDisablesManualInterrupt() {
        XCTAssertFalse(MuseManualInterruptPolicy.permits(isVideo:true,fullDuplex:true))
        XCTAssertTrue(MuseManualInterruptPolicy.permits(isVideo:true,fullDuplex:false))
        XCTAssertTrue(MuseManualInterruptPolicy.permits(isVideo:false,fullDuplex:true))
        XCTAssertTrue(MuseManualInterruptPolicy.permits(isVideo:false,fullDuplex:false))
    }

    func testAcceptsMatchingFreshCallAndThread() {
        let identity = MuseVoiceSessionIdentity.validate(
            event: ["call_id": "call-1", "session_id": "session-1", "thread_id": "thread-1"],
            callID: "call-1",
            requestedThreadID: "thread-1",
            existingSessionID: nil
        )

        XCTAssertEqual(identity, MuseVoiceSessionIdentity(sessionID: "session-1", threadID: "thread-1"))
    }

    func testRejectsMismatchedCallIdentity() {
        XCTAssertNil(MuseVoiceSessionIdentity.validate(
            event: ["call_id": "old-call", "session_id": "session-1"],
            callID: "new-call",
            requestedThreadID: nil,
            existingSessionID: nil
        ))
    }

    func testRejectsMissingSessionIdentity() {
        XCTAssertNil(MuseVoiceSessionIdentity.validate(
            event: ["call_id": "call-1"],
            callID: "call-1",
            requestedThreadID: nil,
            existingSessionID: nil
        ))
    }

    func testRejectsMismatchedRequestedThread() {
        XCTAssertNil(MuseVoiceSessionIdentity.validate(
            event: ["call_id": "call-1", "session_id": "session-1", "thread_id": "other-thread"],
            callID: "call-1",
            requestedThreadID: "requested-thread",
            existingSessionID: nil
        ))
    }

    func testRejectsDuplicateReadinessForEstablishedSession() {
        XCTAssertNil(MuseVoiceSessionIdentity.validate(
            event: ["call_id": "call-1", "session_id": "session-1"],
            callID: "call-1",
            requestedThreadID: nil,
            existingSessionID: "session-1"
        ))
    }
}

final class VoiceInputGateTests: XCTestCase {
    func testServerHoldClosesInputEvenWhenEverythingElseIsOpen() {
        XCTAssertFalse(MuseVoiceInputGate.isOpen(
            ready: true,
            muted: false,
            shortcutMuted: false,
            serverHeld: true,
            fullDuplex: true,
            museSpeaking: false
        ))
    }

    func testRemovingServerHoldReopensOtherwiseReadyInput() {
        XCTAssertTrue(MuseVoiceInputGate.isOpen(
            ready: true,
            muted: false,
            shortcutMuted: false,
            serverHeld: false,
            fullDuplex: true,
            museSpeaking: false
        ))
    }
}

final class LocalVoiceInterruptionTests: XCTestCase {
    #if os(iOS)
    func testSpeakerAndUnknownRoutesNeverAuthorizeLocalCut() {
        for outputs: [AVAudioSession.Port] in [[], [.builtInSpeaker], [.builtInReceiver], [.headphones, .builtInSpeaker], [.airPlay]] {
            XCTAssertFalse(MuseLocalVoiceInterruption.allowsLocalInterruption(outputs: outputs, captured: false))
        }
    }

    func testHeadphonesKeepLocalCutUnlessCaptured() {
        for port: AVAudioSession.Port in [.headphones, .bluetoothHFP, .bluetoothA2DP, .usbAudio] {
            XCTAssertTrue(MuseLocalVoiceInterruption.allowsLocalInterruption(outputs: [port], captured: false))
            XCTAssertFalse(MuseLocalVoiceInterruption.allowsLocalInterruption(outputs: [port], captured: true))
        }
    }
    #endif

    func testLoudSpeakerEchoCannotAccumulateInterruptFrames() {
        var frames = 0
        for _ in 0..<50 {
            frames = MuseLocalVoiceInterruption.nextFrameCount(previous: frames, allowed: false, speaking: true, rms: 2500, threshold: 360)
            XCTAssertEqual(frames, 0)
        }
        // Server-side full-duplex input remains open.
        XCTAssertTrue(MuseVoiceInputGate.isOpen(ready: true, muted: false, shortcutMuted: false, serverHeld: false, fullDuplex: true, museSpeaking: true))
    }

    func testHeadphoneVoiceStillAccumulatesEightFramesAndRouteChangeResets() {
        var frames = 0
        for index in 1...8 {
            frames = MuseLocalVoiceInterruption.nextFrameCount(previous: frames, allowed: true, speaking: true, rms: 2500, threshold: 360)
            XCTAssertEqual(frames, index)
        }
        XCTAssertEqual(MuseLocalVoiceInterruption.nextFrameCount(previous: frames, allowed: false, speaking: true, rms: 2500, threshold: 360), 0)
        XCTAssertEqual(MuseLocalVoiceInterruption.nextFrameCount(previous: frames, allowed: true, speaking: false, rms: 2500, threshold: 360), 0)
        XCTAssertEqual(MuseLocalVoiceInterruption.nextFrameCount(previous: frames, allowed: true, speaking: true, rms: 100, threshold: 360), 0)
    }
}

final class EndCallAcknowledgementTests: XCTestCase {
    func testAcceptsNestedServerAcknowledgement() throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "ok": true,
            "result": ["ok": true]
        ])
        XCTAssertTrue(MuseEndCallAcknowledgement.isAcknowledged(status: 200, body: body))
    }

    func testRejectsHTTPFailureEvenWithPositiveBody() throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "ok": true,
            "result": ["ok": true]
        ])
        XCTAssertFalse(MuseEndCallAcknowledgement.isAcknowledged(status: 500, body: body))
    }

    func testRejectsMissingNestedAcknowledgement() throws {
        let body = try JSONSerialization.data(withJSONObject: ["ok": true])
        XCTAssertFalse(MuseEndCallAcknowledgement.isAcknowledged(status: 200, body: body))
    }
}

final class VoiceReplyIdentityGateTests: XCTestCase {
    private func audio(_ responseID: String) -> [String: Any] {
        ["type": "continuous_audio_video.delta", "response_id": responseID]
    }

    func testKnownProviderBecomesStaleAfterInterruption() {
        let gate = MuseVoiceReplyIdentityGate()
        XCTAssertEqual(gate.audioVerdict(for: audio("response-old")), .play)

        gate.observe(["type": "input_audio_buffer.speech_started", "item_id": "item-new"])

        XCTAssertEqual(gate.audioVerdict(for: audio("response-old")), .drop)
    }

    func testNewProviderWaitsUntilMatchingTurnConfirmsLineage() {
        let gate = MuseVoiceReplyIdentityGate()
        gate.observe(["type": "input_audio_buffer.speech_started", "item_id": "item-new"])

        XCTAssertEqual(gate.audioVerdict(for: audio("response-new")), .hold)
        XCTAssertTrue(gate.holding)

        gate.observe([
            "type": "hatch.voice.turn_started",
            "item_id": "item-new",
            "submission_message_id": "submission-new"
        ])

        XCTAssertTrue(gate.confirmed)
        XCTAssertFalse(gate.holding)
        XCTAssertEqual(gate.audioVerdict(for: audio("response-new")), .play)
    }

    func testMismatchedTurnDropsWaitingAndFutureProviderAudio() {
        let gate = MuseVoiceReplyIdentityGate()
        gate.observe(["type": "input_audio_buffer.speech_started", "item_id": "item-new"])
        XCTAssertEqual(gate.audioVerdict(for: audio("response-waiting")), .hold)

        gate.observe([
            "type": "hatch.voice.turn_started",
            "item_id": "foreign-item",
            "submission_message_id": "foreign-submission"
        ])

        XCTAssertFalse(gate.confirmed)
        XCTAssertEqual(gate.audioVerdict(for: audio("response-waiting")), .drop)
        XCTAssertEqual(gate.audioVerdict(for: audio("response-foreign")), .drop)
    }

    func testUnidentifiedAudioIsDroppedWhileFenced() {
        let gate = MuseVoiceReplyIdentityGate()
        gate.interrupt()
        XCTAssertEqual(gate.audioVerdict(for: ["type": "response.audio.delta"]), .drop)
    }
}

final class InvocationLifecycleTests: XCTestCase {
    private final class TestDispatcher: MuseCommandDispatching {
        var commandSpecs: [String: Any] = ["device.health": [:] as [String: Any]]
        var executed: [String] = []
        func dispatchCommand(name: String, arguments: [String: Any], timeoutMS: Int?,
                             onWorkerFinished: @escaping () -> Void,
                             completion: @escaping (Bool, [String: Any]) -> Void) {
            executed.append(name)
            completion(true, arguments)
            onWorkerFinished()
        }
    }

    func testUnadvertisedOrRevokedCommandsNeverReachDispatcher() {
        let dispatcher = TestDispatcher()
        let denied: [(String, Set<String>)] = [
            ("system.run", ["device.health"]),
            ("device.health", []),
            ("computer.click", ["computer.click"])
        ]
        for (name, advertised) in denied {
            var callbacks: [String] = []
            dispatcher.dispatchRegisteredCommand(name: name, advertised: advertised, arguments: [:],
                                                 timeoutMS: nil, onWorkerFinished: {
                callbacks.append("finished")
            }) { ok, value in
                XCTAssertFalse(ok)
                XCTAssertEqual(value["error"] as? String, "unsupported_command")
                callbacks.append("result")
            }
            XCTAssertEqual(callbacks, ["result", "finished"])
        }
        XCTAssertTrue(dispatcher.executed.isEmpty)
    }

    func testAdvertisedEnabledCommandPreservesDispatcherAndCallbacks() {
        let dispatcher = TestDispatcher()
        var callbacks: [String] = []
        dispatcher.dispatchRegisteredCommand(name: "device.health", advertised: ["device.health"],
                                             arguments: ["test": 42], timeoutMS: 100,
                                             onWorkerFinished: { callbacks.append("finished") }) { ok, value in
            XCTAssertTrue(ok)
            XCTAssertEqual(value["test"] as? Int, 42)
            callbacks.append("result")
        }
        XCTAssertEqual(dispatcher.executed, ["device.health"])
        XCTAssertEqual(callbacks, ["result", "finished"])
    }
    func testDisconnectedInvocationKeepsSlotUntilWorkerFinishes() throws {
        let book = MuseInvocationBook(maxConcurrent: 1)
        let old = try accepted(book.begin(id: "old", ownerGeneration: 7, timeoutMS: 5_000))

        book.advanceSession()
        XCTAssertEqual(book.begin(id: "new", ownerGeneration: 7, timeoutMS: nil), .busy)
        XCTAssertFalse(book.complete(old, currentOwnerGeneration: 7))
        XCTAssertEqual(book.activeCount, 0)
        XCTAssertNotNil(try? accepted(book.begin(id: "new", ownerGeneration: 7, timeoutMS: nil)))
    }

    func testOldSessionCannotCompleteSameIDInNewSession() throws {
        let book = MuseInvocationBook(maxConcurrent: 2)
        let old = try accepted(book.begin(id: "same", ownerGeneration: 3, timeoutMS: nil))
        book.advanceSession()
        let current = try accepted(book.begin(id: "same", ownerGeneration: 3, timeoutMS: nil))

        XCTAssertFalse(book.complete(old, currentOwnerGeneration: 3))
        XCTAssertTrue(book.complete(current, currentOwnerGeneration: 3))
    }

    func testDifferentOwnerCannotReceiveCompletion() throws {
        let book = MuseInvocationBook(maxConcurrent: 1)
        let invocation = try accepted(book.begin(id: "owned", ownerGeneration: 4, timeoutMS: nil))
        XCTAssertFalse(book.complete(invocation, currentOwnerGeneration: 5))
    }

    func testServerTimeoutValidation() {
        XCTAssertEqual(MuseInvocationBook.timeoutMS(NSNumber(value: 12_345)), 12_345)
        XCTAssertNil(MuseInvocationBook.timeoutMS(NSNumber(value: true)))
        XCTAssertNil(MuseInvocationBook.timeoutMS(NSNumber(value: 12.5)))
        XCTAssertNil(MuseInvocationBook.timeoutMS(NSNumber(value: 0)))
        XCTAssertNil(MuseInvocationBook.timeoutMS(NSNumber(value: 600_001)))
        XCTAssertNil(MuseInvocationBook.timeoutMS("5000"))
    }

    func testTimeoutDeliveryKeepsSlotOccupiedUntilWorkerFinishes() throws {
        let book = MuseInvocationBook(maxConcurrent: 1)
        let invocation = try accepted(book.begin(id: "slow", ownerGeneration: 1, timeoutMS: 10))
        XCTAssertTrue(book.deliverResult(invocation, currentOwnerGeneration: 1))
        XCTAssertFalse(book.deliverResult(invocation, currentOwnerGeneration: 1))
        XCTAssertEqual(book.activeCount, 1)
        XCTAssertEqual(book.begin(id: "next", ownerGeneration: 1, timeoutMS: nil), .busy)

        book.finishWorker(invocation)
        XCTAssertEqual(book.activeCount, 0)
        XCTAssertEqual(book.begin(id: "slow", ownerGeneration: 1, timeoutMS: nil), .duplicate)
        _ = try accepted(book.begin(id: "next", ownerGeneration: 1, timeoutMS: nil))
    }

    func testLinkSuccessSurvivesTelemetryHopBeforeWorkerRelease() throws {
        let registry = IOSCommandRegistry()
        let link = DispatchQueue(label: "test.link.serial")
        let book = MuseInvocationBook(maxConcurrent: 2)
        let names = ["call.status", "dock.status"]
        for name in names {
            registry.register(CommandDefinition(name: name, summary: "Status", parameters: [:])) { _, finish in
                finish(CommandResult(success: true, value: ["name": name]))
            }
        }
        registry.liveDockFrame = {
            XCTAssertTrue(Thread.isMainThread)
            return ["yaw_deg": 12.5]
        }
        let finished = expectation(description: "Both workers released")
        finished.expectedFulfillmentCount = names.count
        let delivered = expectation(description: "Both results admitted")
        delivered.expectedFulfillmentCount = names.count
        for name in names {
            let invocation = try link.sync { try accepted(book.begin(id: name, ownerGeneration: 1, timeoutMS: nil)) }
            link.async {
                registry.dispatchRegisteredCommand(name: name, advertised: Set(names), arguments: [:],
                    timeoutMS: 3000, onWorkerFinished: {
                        link.async {
                            book.finishWorker(invocation)
                            finished.fulfill()
                        }
                    }) { ok, value in
                        link.async {
                            XCTAssertTrue(ok)
                            XCTAssertEqual(value["name"] as? String, name)
                            XCTAssertEqual((value["dock_live"] as? [String: Any])?["yaw_deg"] as? Double, 12.5)
                            XCTAssertTrue(book.deliverResult(invocation, currentOwnerGeneration: 1))
                            delivered.fulfill()
                        }
                    }
            }
        }
        wait(for: [delivered, finished], timeout: 5)
        XCTAssertEqual(link.sync { book.activeCount }, 0)
    }

    func testRegistrySeparatesTimeoutDeliveryFromWorkerCompletion() throws {
        var scheduled: (Int, DispatchWorkItem)?
        let registry = IOSCommandRegistry(scheduleTimeout: { scheduled = ($0, $1) })
        var finishHandler: ((CommandResult) -> Void)?
        registry.register(CommandDefinition(
            name: "test.slow",
            summary: "Slow",
            parameters: [:],
            timeoutMS: 5_000
        )) { _, completion in
            finishHandler = completion
        }
        var results: [CommandResult] = []
        var workerFinishes = 0
        registry.invoke(
            name: "test.slow",
            arguments: [:],
            timeoutMS: 20,
            onWorkerFinished: { workerFinishes += 1 }
        ) { result in
            results.append(result)
        }
        let (milliseconds, deadline) = try XCTUnwrap(scheduled)
        XCTAssertEqual(milliseconds, 20)
        XCTAssertTrue(results.isEmpty)
        deadline.perform()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.success, false)
        XCTAssertEqual(results.first?.value["error"] as? String, "command_timeout")
        XCTAssertEqual(workerFinishes, 0)

        let finish = try XCTUnwrap(finishHandler)
        finish(CommandResult(success: true, value: [:]))
        finish(CommandResult(success: true, value: [:]))
        XCTAssertEqual(workerFinishes, 1)
        XCTAssertEqual(results.count, 1) // No late result or duplicate worker completion.
    }

    func testRegistryUsesServerTimeout() throws {
        var scheduled: (Int, DispatchWorkItem)?
        let registry = IOSCommandRegistry(scheduleTimeout: { scheduled = ($0, $1) })
        registry.register(CommandDefinition(
            name: "test.wait",
            summary: "Wait",
            parameters: [:],
            timeoutMS: 5_000
        )) { _, _ in }
        var result: CommandResult?
        registry.invoke(name: "test.wait", arguments: [:], timeoutMS: 20) { result = $0 }
        let (milliseconds, deadline) = try XCTUnwrap(scheduled)
        XCTAssertEqual(milliseconds, 20) // Not the definition's 5-second default.
        XCTAssertNil(result)
        deadline.perform()
        XCTAssertEqual(result?.success, false)
        XCTAssertEqual(result?.value["error"] as? String, "command_timeout")
    }

    func testRegistryUsesDefinitionTimeoutAndCancelsItWhenWorkerFinishes() throws {
        var scheduled: (Int, DispatchWorkItem)?
        let registry = IOSCommandRegistry(scheduleTimeout: { scheduled = ($0, $1) })
        registry.register(CommandDefinition(
            name: "test.fast", summary: "Fast", parameters: [:], timeoutMS: 5_000
        )) { _, completion in completion(CommandResult(success: true, value: [:])) }
        var delivered = 0
        registry.invoke(name: "test.fast", arguments: [:]) { result in
            XCTAssertTrue(result.success)
            delivered += 1
        }
        let (milliseconds, deadline) = try XCTUnwrap(scheduled)
        XCTAssertEqual(milliseconds, 5_000)
        XCTAssertTrue(deadline.isCancelled)
        XCTAssertEqual(delivered, 1)
    }

    func testRegistryProductionSchedulerEventuallyDeliversTimeout() {
        let registry = IOSCommandRegistry()
        registry.register(CommandDefinition(
            name: "test.real", summary: "Real deadline", parameters: [:], timeoutMS: 60_000
        )) { _, _ in }
        let finished = expectation(description: "real dispatch deadline")
        registry.invoke(name: "test.real", arguments: [:], timeoutMS: 20) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "command_timeout")
            finished.fulfill()
        }
        // Exact timeout selection is verified without a real clock above. This integration
        // check must tolerate runner scheduling delays without accepting the 60-second default.
        wait(for: [finished], timeout: 10)
    }

    private func accepted(
        _ admission: MuseInvocationAdmission,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> MuseInvocation {
        guard case let .accepted(invocation) = admission else {
            XCTFail("Expected accepted invocation, got \(admission)", file: file, line: line)
            throw NSError(domain: "InvocationLifecycleTests", code: 1)
        }
        return invocation
    }
}

final class ChatOwnershipTests: XCTestCase {
    func testQueuedRecordIsInvalidAfterChatSwitch() {
        let fence = MuseChatDeliveryFence()
        let oldChat = fence.capture()
        XCTAssertTrue(fence.isCurrent(oldChat))

        fence.advance()

        XCTAssertFalse(fence.isCurrent(oldChat))
        XCTAssertTrue(fence.isCurrent(fence.capture()))
    }

    func testUncreatedSideChatNeverFallsBackToMain() {
        XCTAssertEqual(
            MuseChatCallRoute.resolve(activeSessionID: "side-chat", existsInMuse: false),
            .unavailable
        )
        XCTAssertEqual(
            MuseChatCallRoute.resolve(activeSessionID: "side-chat", existsInMuse: true),
            .thread("side-chat")
        )
        XCTAssertEqual(
            MuseChatCallRoute.resolve(activeSessionID: nil, existsInMuse: true),
            .main
        )
    }

    func testSideChatTimelineRejectsMismatchedSessionAck() {
        let timeline = MuseChatTimeline()
        timeline.setActiveSession("side-1")
        timeline.expectRequest()

        let updates = timeline.acknowledge([
            "result": [
                "message_id": "m1",
                "session_id": "other-chat"
            ]
        ])
        XCTAssertTrue(updates.isEmpty)
        XCTAssertFalse(timeline.hasBoundRequest)
    }

    func testCallResultParserValidatesServerOKFlag() {
        let okBody = Data(#"{"ok":true,"result":{"host":"edge.example","port":443}}"#.utf8)
        XCTAssertNotNil(MuseCallResultParser.resultDictionary(status: 200, body: okBody))

        let rootFalse = Data(#"{"ok":false,"result":{"host":"edge.example"}}"#.utf8)
        XCTAssertNil(MuseCallResultParser.resultDictionary(status: 200, body: rootFalse))

        let resultFalse = Data(#"{"ok":true,"result":{"ok":false}}"#.utf8)
        XCTAssertNil(MuseCallResultParser.resultDictionary(status: 200, body: resultFalse))

        XCTAssertNil(MuseCallResultParser.resultDictionary(status: 500, body: okBody))
    }

    func testReplyIdentityGateChecksTurnSettlementMessageID() {
        let gate = MuseVoiceReplyIdentityGate()
        gate.observe(["type": "input_audio_buffer.speech_started", "item_id": "item-1"])
        XCTAssertFalse(gate.allowsTurnSettlement(for: ["type": "hatch.voice.turn_settled"]))

        gate.observe([
            "type": "hatch.voice.turn_started",
            "item_id": "item-1",
            "submission_message_id": "sub-1",
            "response_message_id": "resp-msg-1"
        ])
        XCTAssertTrue(gate.allowsTurnSettlement(for: [
            "type": "hatch.voice.turn_settled",
            "response_message_id": "resp-msg-1"
        ]))
        XCTAssertFalse(gate.allowsTurnSettlement(for: [
            "type": "hatch.voice.turn_settled",
            "response_message_id": "resp-msg-other"
        ]))
    }
}

final class MediaTransportAndAudioCoordinatorTests: XCTestCase {
    func testRTCPValidatorAcceptsValidByeAndRejectsMalformedPackets() {
        // Version 2, SC=1, PT=203 (BYE), length=1 (8 bytes total)
        let validBye = Data([0x81, 0xCB, 0x00, 0x01, 0x00, 0x00, 0x00, 0xC8])
        XCTAssertTrue(MuseRTCPValidator.isValidCompound(validBye))
        XCTAssertTrue(MuseRTCPValidator.containsBye(validBye))

        // Version 2, PT=200 (SR), length=0 (4 bytes)
        let validSR = Data([0x80, 0xC8, 0x00, 0x00])
        XCTAssertTrue(MuseRTCPValidator.isValidCompound(validSR))
        XCTAssertFalse(MuseRTCPValidator.containsBye(validSR))

        // Wrong version (v=1)
        let wrongVersion = Data([0x41, 0xCB, 0x00, 0x01, 0x00, 0x00, 0x00, 0xC8])
        XCTAssertFalse(MuseRTCPValidator.isValidCompound(wrongVersion))
        XCTAssertFalse(MuseRTCPValidator.containsBye(wrongVersion))

        // Truncated length
        let truncated = Data([0x81, 0xCB, 0x00, 0x02, 0x00, 0x00, 0x00, 0xC8])
        XCTAssertFalse(MuseRTCPValidator.isValidCompound(truncated))
        XCTAssertFalse(MuseRTCPValidator.containsBye(truncated))
    }

    func testCallProfilerRedactsSecretsAndExportsBoundedTimeline() throws {
        let corrA = MuseCallProfiler.opaqueCorrelationID("call-secret-123")
        let corrB = MuseCallProfiler.opaqueCorrelationID("call-secret-123")
        XCTAssertNotNil(corrA)
        XCTAssertEqual(corrA, corrB)
        XCTAssertFalse(corrA!.contains("call-secret-123"))

        let redacted = MuseCallProfiler.redact("token=mgst_abc123XYZ and Bearer secret.jwt.token")
        XCTAssertFalse(redacted.contains("mgst_abc123XYZ"))
        XCTAssertFalse(redacted.contains("secret.jwt.token"))
        XCTAssertTrue(redacted.contains("[REDACTED]"))

        let profiler = MuseCallProfiler.shared
        profiler.start(callID: "test-call-999", isVideo: true, fullDuplex: true)
        profiler.event(cat: "http", name: "join", detail: "Bearer secret_val", correlationID: "test-call-999")
        profiler.stop(reason: "done")

        let ndjson = String(decoding: profiler.exportTimelineNDJSON(), as: UTF8.self)
        XCTAssertTrue(ndjson.contains("\"type\":\"start\""))
        XCTAssertTrue(ndjson.contains("\"type\":\"end\""))
        XCTAssertFalse(ndjson.contains("test-call-999"))
        XCTAssertFalse(ndjson.contains("secret_val"))
    }

    func testAudioSessionCoordinatorEnforcesLeasePriorityAndResetSignals() throws {
        let center = NotificationCenter()
        let coordinator = MuseAudioSessionCoordinator(notificationCenter: center)
        let callID = UUID()
        let wakeID = UUID()

        try coordinator.acquire(id: callID, kind: .call, activate: false, configure: {})
        XCTAssertEqual(coordinator.activeHighestLease, .call)
        XCTAssertFalse(coordinator.canActivate(kind: .wakeWord))
        XCTAssertTrue(coordinator.canActivate(kind: .call))

        let resetExpectation = expectation(description: "media services reset forwarded")
        let observer = center.addObserver(forName: .museAudioSessionMediaServicesReset, object: nil, queue: .main) { _ in
            resetExpectation.fulfill()
        }
        defer { center.removeObserver(observer) }
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        wait(for: [resetExpectation], timeout: 1)
        XCTAssertEqual(coordinator.mediaServicesResetCount, 1)

        coordinator.release(id: wakeID, deactivateIfLast: false)
        XCTAssertEqual(coordinator.activeHighestLease, .call)
        coordinator.release(id: callID, deactivateIfLast: false)
        XCTAssertNil(coordinator.activeHighestLease)
        XCTAssertTrue(coordinator.canActivate(kind: .wakeWord))
    }

    func testSpeakerMuteSilencesOutputWithoutDisruptingRingBuffer() {
        let ring = MuseAudioRingBuffer()
        let samplesCount = MuseAudioRingBuffer.prebufferSamples
        var pcm = Data(count: samplesCount * 2)
        pcm.withUnsafeMutableBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for i in 0..<samplesCount { ptr[i] = 8_000 }
        }
        ring.enqueuePCM16(pcm, sampleRate: MuseAudioRingBuffer.sampleRate, audible: true, keepSilence: true)
        ring.setSpeakerMuted(true)

        var output = [Float](repeating: 1.0, count: 960)
        output.withUnsafeMutableBufferPointer { buf in
            ring.render(into: buf.baseAddress!, frameCount: 960)
        }
        XCTAssertTrue(output.allSatisfy { $0 == 0 })
        XCTAssertEqual(ring.snapshot().bufferedSamples, samplesCount - 960)

        ring.setSpeakerMuted(false)
        output.withUnsafeMutableBufferPointer { buf in
            ring.render(into: buf.baseAddress!, frameCount: 960)
        }
        XCTAssertTrue(output.contains { $0 > 0.1 })
    }

    func testLiveActivityAvailabilityRespectsIOSBaseline() {
        XCTAssertFalse(MuseLiveActivitySupport.isAvailable(osMajorVersion: 15, systemEnabled: true))
        XCTAssertFalse(MuseLiveActivitySupport.isAvailable(osMajorVersion: 16, systemEnabled: false))
        XCTAssertTrue(MuseLiveActivitySupport.isAvailable(osMajorVersion: 16, systemEnabled: true))
        XCTAssertTrue(MuseLiveActivitySupport.isAvailable(osMajorVersion: 17, systemEnabled: true))
    }

    private func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://example.test/vm/wake")!, statusCode: status,
                        httpVersion: nil, headerFields: headers)!
    }

    func testWakeOnlyForUnreachableVMAndGlobalFloor() {
        for status in [401, 403, 429, 500, 501, 502, 503, 504, 505, 599] {
            let schedule = MuseVMWakeSchedule()
            XCTAssertEqual(schedule.begin("A", status: status, now: 0), [502, 503, 504].contains(status))
        }
        let schedule = MuseVMWakeSchedule()
        XCTAssertFalse(schedule.begin("", status: 502, now: 0))
        XCTAssertTrue(schedule.begin("A", status: 502, now: 0, jitter: 0))
        XCTAssertFalse(schedule.begin("B", status: 502, now: 32))
        schedule.finish("A", response: nil, now: 1)
        XCTAssertFalse(schedule.begin("B", status: 502, now: 29))
        XCTAssertTrue(schedule.begin("B", status: 502, now: 30))
    }

    func testRefusalIsLocalToOneVM() {
        for status in [401, 403, 404] {
            let schedule = MuseVMWakeSchedule()
            XCTAssertTrue(schedule.begin("A", status: 503, now: 0, jitter: 0))
            XCTAssertTrue(schedule.finish("A", response: response(status), now: 1, jitter: 0))
            XCTAssertTrue(schedule.begin("B", status: 503, now: 30))
            schedule.finish("B", response: response(204), now: 31)
            XCTAssertFalse(schedule.begin("A", status: 503, now: 600))
            XCTAssertTrue(schedule.begin("A", status: 503, now: 601))
            XCTAssertFalse(schedule.finish("A", response: response(status), now: 602))
        }
    }

    func testWakeBackoffSurvivesServerErrorAndResetsOnSuccess() {
        let schedule = MuseVMWakeSchedule()
        for (now, status, wait) in [(0, 429, 60), (60, 500, 30), (90, 429, 120),
                                    (210, 204, 30), (240, 429, 60)] {
            XCTAssertTrue(schedule.begin("A", status: 502, now: Double(now), jitter: 0))
            schedule.finish("A", response: response(status), now: Double(now), jitter: 0)
            XCTAssertFalse(schedule.begin("A", status: 502, now: Double(now + wait - 1)))
        }
    }

    func testWakeRetryAfterUsesServerClockAndBounds() {
        let headers = ["Date": "Wed, 21 Oct 2015 07:28:00 GMT", "Retry-After": "Wed, 21 Oct 2015 07:30:00 GMT"]
        XCTAssertEqual(MuseVMWakeSchedule.retryAfter(response(503, headers)), 120)
        for (value, wait) in [("0", 30), ("90", 90), ("86400", 3600), ("invalid", 30)] {
            let schedule = MuseVMWakeSchedule()
            XCTAssertTrue(schedule.begin("A", status: 503, now: 0, jitter: 0))
            schedule.finish("A", response: response(503, ["Retry-After": value]), now: 0, jitter: 0)
            XCTAssertFalse(schedule.begin("A", status: 503, now: Double(wait - 1)))
            XCTAssertTrue(schedule.begin("A", status: 503, now: Double(wait)))
        }
    }
}
