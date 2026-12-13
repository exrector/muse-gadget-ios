import XCTest
@testable import MuseGadgetLegacy

final class VoiceSessionIdentityTests: XCTestCase {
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

    func testRegistrySeparatesTimeoutDeliveryFromWorkerCompletion() {
        let registry = IOSCommandRegistry()
        var finishHandler: ((CommandResult) -> Void)?
        registry.register(CommandDefinition(
            name: "test.slow",
            summary: "Slow",
            parameters: [:],
            timeoutMS: 5_000
        )) { _, completion in
            finishHandler = completion
        }
        let timedOut = expectation(description: "timeout delivered")
        let workerDone = expectation(description: "worker finished")
        registry.invoke(
            name: "test.slow",
            arguments: [:],
            timeoutMS: 20,
            onWorkerFinished: { workerDone.fulfill() }
        ) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "command_timeout")
            timedOut.fulfill()
        }
        wait(for: [timedOut], timeout: 1)
        finishHandler?(CommandResult(success: true, value: [:]))
        wait(for: [workerDone], timeout: 1)
    }

    func testRegistryUsesServerTimeout() {
        let registry = IOSCommandRegistry()
        registry.register(CommandDefinition(
            name: "test.wait",
            summary: "Wait",
            parameters: [:],
            timeoutMS: 5_000
        )) { _, _ in }
        let finished = expectation(description: "server timeout")
        registry.invoke(name: "test.wait", arguments: [:], timeoutMS: 20) { result in
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.value["error"] as? String, "command_timeout")
            finished.fulfill()
        }
        wait(for: [finished], timeout: 1)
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
