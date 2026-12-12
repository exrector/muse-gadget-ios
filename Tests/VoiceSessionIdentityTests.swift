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
