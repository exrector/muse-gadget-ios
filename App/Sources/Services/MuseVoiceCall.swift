import Accelerate
import AVFoundation
#if os(iOS)
import CallKit
#endif
import Combine
import Foundation
import os.lock
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

#if !os(iOS)
private enum MuseDiagnostics {
    static func label(_ value: Any) -> String { String(describing: value) }
}
#endif

/// A live, hands-free voice call with Muse over the gadget's Noise connection, as the SDK's
/// realtime voice client runs it: `POST /voice/realtime` with a `hatch.voice.call.start`
/// admission, 40 ms `input_audio_buffer.append` frames of 24 kHz PCM16, Muse's voice back as
/// audio deltas, and `POST /voice/end-call` at the end. Muse's server detects when the person
/// stops talking. As in the SDK's hands-free call, the microphone sends raw audio and is closed
/// while Muse's voice plays, plus the speaker's lag and a short tail, so Muse does not hear
/// itself; replies wait for 600 ms of audio before playing, like the SDK's voice player.
enum MuseVoiceCallError: Error {
    case microphoneNotReady
}

enum MuseCallEndCause: String {
    case userHangup = "user_hangup"
    case callKitEnd = "callkit_end"
    case mediaTimeout = "media_timeout"
    case transportLost = "transport_lost"
    case serverEnd = "server_end"
    case idleTimeout = "idle_timeout"
    case overallTimeout = "overall_timeout"
    case readyTimeout = "ready_timeout"
    case connectFailed = "connect_failed"
    case audioFailed = "audio_failed"
}

struct MuseVoiceSessionIdentity: Equatable {
    let sessionID: String
    let threadID: String?

    static func validate(
        event: [String: Any],
        callID: String,
        requestedThreadID: String?,
        existingSessionID: String?
    ) -> MuseVoiceSessionIdentity? {
        guard existingSessionID == nil,
              let eventCallID = event["call_id"] as? String,
              eventCallID == callID,
              let sessionID = event["session_id"] as? String,
              !sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let threadID: String?
        if let rawThreadID = event["thread_id"], !(rawThreadID is NSNull) {
            guard let value = rawThreadID as? String,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            threadID = value
        } else {
            threadID = nil
        }
        if let requestedThreadID, threadID != requestedThreadID { return nil }
        return MuseVoiceSessionIdentity(sessionID: sessionID, threadID: threadID)
    }
}

enum MuseVoiceInputGate {
    static func isOpen(
        ready: Bool,
        muted: Bool,
        shortcutMuted: Bool,
        serverHeld: Bool,
        fullDuplex: Bool,
        museSpeaking: Bool
    ) -> Bool {
        ready && !muted && !shortcutMuted && !serverHeld && (fullDuplex || !museSpeaking)
    }
}

/// Full-duplex video uses ordinary spoken interruption. The separate manual
/// playback-stop control must not be shown or callable in this mode.
enum MuseManualInterruptPolicy {
    static func permits(isVideo: Bool, fullDuplex: Bool) -> Bool {
        !(isVideo && fullDuplex)
    }
}

/// Amplitude alone cannot tell a human voice from the gadget's own loudspeaker.
enum MuseLocalVoiceInterruption {
    #if os(iOS)
    static func allowsLocalInterruption(outputs: [AVAudioSession.Port], captured: Bool) -> Bool {
        let separatedOutputs: Set<AVAudioSession.Port> = [
            .headphones, .headsetMic, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio
        ]
        return !captured && !outputs.isEmpty && outputs.allSatisfy { separatedOutputs.contains($0) }
    }
    #endif

    static func nextFrameCount(previous: Int, allowed: Bool, speaking: Bool, rms: Double, threshold: Double) -> Int {
        guard allowed, speaking, rms >= threshold else { return 0 }
        return previous + 1
    }
}

enum MuseEndCallAcknowledgement {
    static func isAcknowledged(status: Int, body: Data) -> Bool {
        guard (200..<300).contains(status),
              let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              root["ok"] as? Bool == true,
              let result = root["result"] as? [String: Any],
              result["ok"] as? Bool == true else {
            return false
        }
        return true
    }
}

enum MuseCallResultParser {
    /// Parses SDK `_result` responses (`media-endpoint`, `join`), requiring 2xx status,
    /// `root["ok"] != false` (and `true` when present), and a `result` object.
    static func resultDictionary(status: Int, body: Data) -> [String: Any]? {
        guard (200..<300).contains(status),
              let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return nil
        }
        if let rootOK = root["ok"] as? Bool, !rootOK {
            return nil
        }
        guard let result = root["result"] as? [String: Any] else { return nil }
        if let resultOK = result["ok"] as? Bool, !resultOK {
            return nil
        }
        return result
    }
}

/// A read-only endpoint lookup may overlap the confirmed call and, for a local
/// wake candidate, precede confirmation. Only the admitted call can use the result.
struct MuseVideoMediaEndpoint: Equatable {
    let host: String
    let port: Int
    let vipCode: Int32
    let cosmos: Bool

    static func parse(status: Int, body: Data) -> MuseVideoMediaEndpoint? {
        guard let endpoint = MuseCallResultParser.resultDictionary(status: status, body: body),
              let host = endpoint["host"] as? String, !host.isEmpty,
              let port = endpoint["port"] as? Int, (1...65_535).contains(port),
              let vip = endpoint["vip_type"] as? String, let code = MuseCallJoinOffer.endpointTypes[vip] else { return nil }
        return Self(host: host, port: port, vipCode: code, cosmos: endpoint["enable_media_to_cosmos"] as? Bool ?? false)
    }
}

struct MuseVideoEndpointPrefetch {
    enum Selection: Equatable { case wait, fetch, use(MuseVideoMediaEndpoint) }
    private var owner: String?
    private var pending = false
    private var waiting = false
    private var candidate: MuseVideoMediaEndpoint?
    private var receivedAt: TimeInterval = 0
    static let maxAge: TimeInterval = 3

    mutating func begin(callID: String) {
        self = Self()
        owner = callID
        pending = true
    }
    /// Returns true only if the current admitted call is waiting for this lookup.
    mutating func complete(callID: String, endpoint: MuseVideoMediaEndpoint?, now: TimeInterval) -> Bool {
        guard owner == callID, pending else { return false }
        pending = false
        candidate = endpoint
        receivedAt = now
        return waiting
    }
    mutating func select(callID: String, now: TimeInterval) -> Selection {
        guard owner == callID else { return .fetch }
        if pending {
            waiting = true
            return .wait
        }
        defer { cancel() }
        guard let candidate, now >= receivedAt, now - receivedAt <= Self.maxAge else { return .fetch }
        return .use(candidate)
    }
    mutating func cancel() { self = Self() }
}

/// Temporary read-only media endpoint lookup from the local wake detector.
/// It never creates a call, fetches audio, or changes the actual wake threshold.
struct MuseWakeEndpointWarmup {
    struct Ticket: Equatable {
        let id: UUID
        let scope: MuseWakePhraseRegistrationScope
        let startedAt: TimeInterval
    }
    enum Adoption: Equatable { case none, waiting(Ticket), ready(MuseVideoMediaEndpoint) }
    private(set) var ticket: Ticket?
    private var candidate: MuseVideoMediaEndpoint?
    private var completed = false
    private var completedAt: TimeInterval = 0
    static let lifetime: TimeInterval = 3
    static let requestTimeout: TimeInterval = 1.5

    mutating func begin(scope: MuseWakePhraseRegistrationScope, now: TimeInterval) -> Ticket? {
        guard now.isFinite else { return nil }
        if let ticket, ticket.scope == scope, now >= ticket.startedAt,
           now - ticket.startedAt < Self.lifetime { return nil }
        let next = Ticket(id: UUID(), scope: scope, startedAt: now)
        self = Self()
        ticket = next
        return next
    }
    mutating func complete(_ result: MuseVideoMediaEndpoint?, for ticket: Ticket,
                           scope: MuseWakePhraseRegistrationScope?, now: TimeInterval) -> Bool {
        guard self.ticket == ticket, scope == ticket.scope, !completed,
              now >= ticket.startedAt, now - ticket.startedAt <= Self.requestTimeout else { return false }
        completed = true
        candidate = result
        completedAt = now
        return true
    }
    mutating func adopt(scope: MuseWakePhraseRegistrationScope?, now: TimeInterval) -> Adoption {
        guard let ticket, scope == ticket.scope, now >= ticket.startedAt,
              now - ticket.startedAt <= Self.lifetime else { clear(); return .none }
        if !completed && now - ticket.startedAt < Self.requestTimeout { return .waiting(ticket) }
        defer { clear() }
        guard completed, let candidate, now >= completedAt,
              now - completedAt <= Self.lifetime else { return .none }
        return .ready(candidate)
    }
    mutating func clear() { self = Self() }
}

enum MuseVoiceReplyVerdict: Equatable {
    case drop
    case hold
    case play
}

/// Fences provider audio by the same lineage the SDK uses: CAVD `response_id` identifies PCM,
/// while `item_id` and `submission_message_id` prove that a new turn belongs to this caller.
final class MuseVoiceReplyIdentityGate {
    private enum State {
        case stale
        case waiting
        case playing
        case continuing
    }

    private static let maxIDs = 128
    private var states: [String: State] = [:]
    private var seenItems: Set<String> = []
    private(set) var fenced = false
    private(set) var confirmed = false
    private var blocked = false
    private var pendingItemID: String?
    private var activeResponseMessageID: String?
    private var turnFresh = false
    private var flushRequested = false

    var holding: Bool {
        fenced && pendingItemID != nil && !blocked && !confirmed
    }

    static func identifier(_ value: Any?) -> String? {
        guard let value = value as? String,
              !value.isEmpty,
              !value.contains("\0"),
              value.lengthOfBytes(using: .utf8) <= 128 else {
            return nil
        }
        return value
    }

    func reset() {
        states.removeAll()
        seenItems.removeAll()
        fenced = false
        confirmed = false
        blocked = false
        pendingItemID = nil
        activeResponseMessageID = nil
        turnFresh = false
        flushRequested = false
    }

    func interrupt(itemID: String? = nil) {
        fenced = true
        confirmed = false
        blocked = false
        turnFresh = false
        pendingItemID = itemID
        activeResponseMessageID = nil
        for id in states.keys { states[id] = .stale }
        flushRequested = true
    }

    func observe(_ event: [String: Any]) {
        switch event["type"] as? String {
        case "input_audio_buffer.speech_started":
            let itemID = Self.identifier(event["item_id"])
            if let itemID {
                guard !seenItems.contains(itemID), seenItems.count < Self.maxIDs else { return }
                seenItems.insert(itemID)
            }
            interrupt(itemID: itemID)
        case "hatch.voice.turn_started":
            guard let pendingItemID,
                  let itemID = Self.identifier(event["item_id"]),
                  Self.identifier(event["submission_message_id"]) != nil else {
                return
            }
            guard itemID == pendingItemID else {
                replace([.waiting, .continuing], with: .stale)
                blocked = true
                confirmed = false
                flushRequested = true
                return
            }
            let hadReply = states.values.contains { $0 == .waiting || $0 == .playing || $0 == .continuing }
            replace([.waiting, .continuing], with: .playing)
            activeResponseMessageID = Self.identifier(event["response_message_id"]) ?? Self.identifier(event["submission_message_id"])
            confirmed = true
            blocked = false
            turnFresh = !hadReply
        case "hatch.voice.input_suppressed":
            if let pendingItemID,
               Self.identifier(event["item_id"]) == pendingItemID {
                interrupt()
            }
        default:
            break
        }
    }

    func allowsTurnSettlement(for event: [String: Any]) -> Bool {
        if blocked || (fenced && !confirmed) { return false }
        if let activeResponseMessageID,
           let eventMessageID = Self.identifier(event["response_message_id"]),
           eventMessageID != activeResponseMessageID {
            return false
        }
        return true
    }

    func audioVerdict(for event: [String: Any]) -> MuseVoiceReplyVerdict {
        guard event["type"] as? String == "continuous_audio_video.delta",
              let responseID = Self.identifier(event["response_id"]) else {
            return fenced ? .drop : .play
        }
        return audioVerdict(forResponseID: responseID)
    }

    func audioVerdict(forResponseID responseID: String?) -> MuseVoiceReplyVerdict {
        guard let responseID = Self.identifier(responseID) else {
            return fenced ? .drop : .play
        }
        if let state = states[responseID] { return verdict(for: state) }
        guard states.count < Self.maxIDs else { return .drop }

        let state: State
        if !fenced {
            state = .playing
        } else if pendingItemID == nil || blocked {
            state = .stale
        } else if confirmed {
            if states.values.contains(where: { $0 == .playing || $0 == .continuing }) {
                flushRequested = true
            }
            replace([.playing, .continuing], with: .stale)
            state = turnFresh ? .playing : .continuing
            turnFresh = false
        } else {
            replace([.waiting], with: .stale)
            state = .waiting
        }
        states[responseID] = state
        return verdict(for: state)
    }

    func takeFlushRequest() -> Bool {
        let result = flushRequested
        flushRequested = false
        return result
    }

    private func verdict(for state: State) -> MuseVoiceReplyVerdict {
        switch state {
        case .stale: return .drop
        case .waiting: return .hold
        case .playing, .continuing: return .play
        }
    }

    private func replace(_ source: Set<State>, with target: State) {
        let matching = states.compactMap { source.contains($0.value) ? $0.key : nil }
        for id in matching { states[id] = target }
    }
}

enum MuseCallIdleTimeout: Int, CaseIterable, Identifiable {
    case seconds30 = 30
    case seconds45 = 45
    case minute1 = 60
    case minutes2 = 120
    case minutes5 = 300
    case minutes15 = 900
    case minutes30 = 1_800
    case hour1 = 3_600

    var id: Int { rawValue }

    var localizedTitle: String {
        switch self {
        case .seconds30: return PalL10n.text("30 сек")
        case .seconds45: return PalL10n.text("45 сек")
        case .minute1: return PalL10n.text("1 мин")
        case .minutes2: return PalL10n.text("2 мин")
        case .minutes5: return PalL10n.text("5 мин")
        case .minutes15: return PalL10n.text("15 мин")
        case .minutes30: return PalL10n.text("30 мин")
        case .hour1: return PalL10n.text("1 час")
        }
    }
}

/// Short post-activation startup input only, independent of the opt-in pre-call transcript.
/// Diagnostic-only echo reference from actual rendered speaker PCM, not remote
/// packet arrival. Never mutes, modifies or sends microphone samples. A short 4 kHz
/// reference ring and aggregate similarity metrics remain local.
final class MuseEchoCorrelationProbe {
    struct Match {
        let correlation: Double
        let lagMS: Int
    }

    static func correlate(reference: [Float], mic: [Float]) -> Match? {
        guard mic.count >= 40, reference.count >= mic.count else { return nil }
        let n = Double(mic.count)
        let mean = mic.reduce(0.0) { $0 + Double($1) } / n
        let centered = mic.map { Double($0) - mean }
        let micEnergy = centered.reduce(0) { $0 + $1 * $1 }
        guard micEnergy / n > 0.000_001 else { return nil }
        var best: Match?
        // ±0.5 ms search granularity at the analysis rate. Absolute correlation
        // allows polarity inversion and does not depend on loudspeaker volume.
        for offset in stride(from: 0, through: reference.count - mic.count, by: 2) {
            var sum = 0.0, energy = 0.0, dot = 0.0
            for i in 0..<mic.count {
                let v = Double(reference[offset+i])
                sum += v; energy += v*v; dot += centered[i]*v
            }
            let variance = max(0, energy - sum*sum/n)
            guard variance / n > 0.000_004 else { continue }
            let correlation = min(1, abs(dot) / sqrt(micEnergy * variance))
            if correlation > (best?.correlation ?? 0) {
                best = Match(correlation: correlation, lagMS: (reference.count - offset - mic.count) / 4)
            }
        }
        return best
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "PalAgain.echo-diagnostics", qos: .utility)
    private var enabled = false
    private var epoch = 0
    private var ring = [Float](repeating: 0, count: 2_048)
    private var head = 0, filled = 0
    private var renderSum: Float = 0
    private var renderCount = 0
    private var lastTrial: TimeInterval = -1
    private var pending = false
    private var examined = 0, high = 0
    private var attempted = 0, renders = 0
    private var micPeak: Float = 0, referencePeak: Float = 0
    private var peak = 0.0, peakLag = 0

    func setEnabled(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard enabled != value else { return }
        enabled = value
        epoch &+= 1
        head = 0; filled = 0; renderSum = 0; renderCount = 0
        examined = 0; high = 0; attempted = 0; renders = 0
        micPeak = 0; referencePeak = 0; peak = 0; peakLag = 0; lastTrial = -1
    }

    /// Called on the render thread; skip instrumentation instead of waiting.
    func rendered(_ pointer: UnsafePointer<Float>, count: Int) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard enabled else { return }
        renders += 1
        for i in 0..<count {
            renderSum += pointer[i]
            renderCount += 1
            if renderCount == 12 {
                ring[head] = renderSum / 12
                head = (head + 1) % ring.count
                filled = min(ring.count, filled + 1)
                renderSum = 0; renderCount = 0
            }
        }
    }

    /// Capture work is bounded and analysis is off the audio thread. A skipped
    /// probe changes no audio or transport state.
    func microphone(_ pcm: Data, now: TimeInterval) {
        guard lock.try() else { return }
        guard enabled, !pending, now - lastTrial >= 0.08, filled >= 320 else { lock.unlock(); return }
        lastTrial = now
        let generation = epoch
        var reference = [Float]()
        reference.reserveCapacity(filled)
        let first = (head + ring.count - filled) % ring.count
        for i in 0..<filled { reference.append(ring[(first+i)%ring.count]) }
        pending = true
        attempted += 1
        lock.unlock()
        let snapshot = reference
        queue.async { [self] in
            let mic: [Float] = pcm.withUnsafeBytes { bytes in
                let samples = bytes.bindMemory(to: Int16.self)
                let groups = samples.count / 12
                return (0..<groups).map { group in
                    var sum = 0
                    for j in 0..<12 { sum += Int(samples[group*12+j]) }
                    return Float(sum) / (12 * 32768)
                }
            }
            let result = Self.correlate(reference: snapshot, mic: mic)
            let localPeak = mic.reduce(Float(0)) { max($0, abs($1)) }
            let speakerPeak = snapshot.reduce(Float(0)) { max($0, abs($1)) }
            lock.lock(); defer { lock.unlock() }
            pending = false
            guard epoch == generation, enabled else { return }
            micPeak = max(micPeak, localPeak)
            referencePeak = max(referencePeak, speakerPeak)
            guard let result else { return }
            examined += 1
            if result.correlation >= 0.7 { high += 1 }
            if result.correlation > peak { peak = result.correlation; peakLag = result.lagMS }
        }
    }

    func drainMetrics() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard enabled, attempted > 0 || renders > 0 else { return nil }
        let value = "echo_probe[attempts=\(attempted),frames=\(examined),high=\(high),peak=\(Int(peak * 1000)),lag_ms=\(peakLag),render=\(renders),mic=\(Int(micPeak * 32768)),ref=\(Int(referencePeak * 32768))]"
        examined = 0; high = 0; attempted = 0; renders = 0
        micPeak = 0; referencePeak = 0; peak = 0; peakLag = 0
        return value
    }
}

/// Owned exclusively beneath the call gate lock. Whole PCM samples, confirmed wake with bounded preroll,
/// no persistent storage. Overflow/expiry fails closed rather than selecting part of a phrase.
struct MuseWakePhraseRegistrationScope: Equatable {
    let node: String
    let vm: String
    let registration: String
    let generation: Int
}

struct MuseWakePhraseBuffer {
    static let packetBytes = 1_920
    static let maximumBytes = 576_000 // 6 seconds for verified wake, speech-safe handoff and local verifier latency, mono PCM16 at 48 kHz
    static let maximumDrainBytes = 595_200 // bounded 200 ms allowance for tap/pacer phase jitter
    static let coldMaximumBytes = 1_056_000 // cold wake and up to 3 seconds of verified local history
    static let coldDrainSeconds: TimeInterval = 19
    static let admissionSeconds: TimeInterval = 6
    static let drainSeconds: TimeInterval = 11
    static let normalIntervalMS = 20
    static let catchUpIntervalMS = 12 // bounded 1.67x, never a burst
    private(set) var scope: MuseWakePhraseRegistrationScope?
    private(set) var draining = false
    private var expires: TimeInterval = 0
    private var data = Data()
    private var cold = false
    var collecting: Bool { scope != nil && !draining }
    var bufferedBytes: Int { data.count }

    mutating func arm(scope: MuseWakePhraseRegistrationScope, now: TimeInterval, coldStartup: Bool = false) {
        clear()
        cold = coldStartup
        guard now.isFinite else { return }
        self.scope = scope
        expires = now + Self.admissionSeconds
    }
    mutating func clear() {
        scope = nil
        draining = false
        cold = false
        expires = 0
        data.removeAll()
    }
    mutating func expire(now: TimeInterval) -> Bool {
        guard scope != nil, !now.isFinite || now >= expires else { return false }
        clear()
        return true
    }
    @discardableResult mutating func append(_ pcm: Data, now: TimeInterval) -> Bool {
        _ = expire(now: now)
        guard scope != nil else { return false }
        let limit = cold ? Self.coldMaximumBytes + (draining ? 19_200 : 0) : (draining ? Self.maximumDrainBytes : Self.maximumBytes)
        guard pcm.count % 2 == 0, pcm.count <= limit - data.count else {
            clear()
            return false
        }
        data.append(pcm)
        return true
    }
    mutating func admit(scope: MuseWakePhraseRegistrationScope?, now: TimeInterval) -> Bool {
        _ = expire(now: now)
        guard collecting, let scope, scope == self.scope, !data.isEmpty else {
            clear()
            return false
        }
        draining = true
        expires = now + (cold ? Self.coldDrainSeconds : Self.drainSeconds)
        return true
    }
    /// Returns exactly one full frame, padding only the final sub-frame with less than
    /// 20 ms of silence so no sample is lost or transferred without its authorization.
    mutating func take(now: TimeInterval) -> (packet: Data, scope: MuseWakePhraseRegistrationScope, expires: TimeInterval)? {
        _ = expire(now: now)
        guard draining, let scope, !data.isEmpty else { return nil }
        let deadline = expires
        let count = min(data.count, Self.packetBytes)
        var packet = Data(data.prefix(count))
        data.removeFirst(count)
        if count < Self.packetBytes { packet.append(Data(count: Self.packetBytes - count)) }
        if data.isEmpty { clear() }
        return (packet, scope, deadline)
    }

}

final class MuseVoiceCall: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case listening
        case thinking
        case speaking
        case ended(String)

        var isActive: Bool {
            switch self {
            case .connecting, .listening, .thinking, .speaking: return true
            case .idle, .ended: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle {
        didSet {
            if phase == .listening && oldValue == .connecting {
                #if DEBUG && os(iOS)
                precallCanary.bindAdmission(thread: threadID, session: sessionID)
                #endif
                if !isSpeakerMuted { playCallCue(named: "call_listening") }
            }
            if !phase.isActive && oldValue.isActive {
                voiceMotionTurnGate.reset()
                invalidateWakePhrase()
                clearModernSubtitle()
                #if DEBUG && os(iOS)
                precallCanary.clear(reason: "call_ended")
                #endif
            }
            #if os(iOS)
            // Permission and audio startup failures can end a call before end() runs.
            if !phase.isActive && oldValue.isActive {
                if video.pipCoordinator != nil { video.endPictureInPicture() }
                if isVideoCall { isVideoCall = false }
            }
            #endif
        }
    }
    /// What Muse heard the person say last.
    @Published private(set) var heard = ""
    /// What Muse is saying, from its transcript events.
    @Published private(set) var reply = ""
    @Published private(set) var modernSubtitle = MuseModernSubtitle()
    @Published private(set) var callerSubtitle = MuseModernSubtitle()
    private var callerBand = MuseCallBand()
    private var answerBand = MuseCallBand()
    private var audioTurn = 0
    var captionWidth: CGFloat = 260

    func lineFits(_ text: String) -> Bool {
        #if os(iOS)
        let font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .medium)
        return (text as NSString).size(withAttributes: [.font: font]).width <= captionWidth
        #elseif os(macOS)
        let font = NSFont.systemFont(ofSize: 18, weight: .medium)
        return (text as NSString).size(withAttributes: [.font: font]).width <= captionWidth
        #else
        return text.count <= 36
        #endif
    }

    private func advanceCaptions(_ now: Date) {
        let caller = callerBand.visible(now: now, playing: true) ?? ""
        let answer = answerBand.visible(now: now, playing: isVoiceAudible || phase == .speaking, holdDuringPlayback: true) ?? ""
        if callerSubtitle.text != caller { callerSubtitle.replace(caller, now: now) }
        if modernSubtitle.text != answer {
            if isVideoCall && modernSubtitle.text.isEmpty && !answer.isEmpty { trace("video_server_caption_received") }
            if isVideoCall && answer.isEmpty { trace("video_caption_band_hidden") }
            modernSubtitle.replace(answer, now: now)
        }
    }
    #if os(macOS)
    // The floating chat may be browsing another room during a gadget call.
    private var captionTimeline = MuseChatTimeline()
    func ingestVideoCaption(_ record: [String: Any]) {
        guard phase.isActive, isVideoCall else { return }
        captionTimeline.setActiveSession(requestedThread)
        let updates = captionTimeline.feed(record)
        applyVideoCaption(record, updates: updates, visibleThread: requestedThread,
                          subscribedThread: captionTimeline.currentSessionID)
    }

    func macCaptionLines(now: Date) -> (caller: String?, answer: String?) {
        (callerLine(for: requestedThread, now: now), subtitle(for: requestedThread, now: now))
    }
    #endif

    private var serverCallCaptionGate = MuseServerCallCaptionGate()
    private var voiceMotionTurnGate = PalVoiceMotionTurnGate()
    private var videoChatObservedShapes: Set<String> = []

    func applyVideoCaption(_ event: [String: Any], updates: [MuseChatUpdate],
                           visibleThread: String?, subscribedThread: String?) {
        guard phase.isActive, isVideoCall, requestedThread == visibleThread else { return }
        #if DEBUG
        if videoChatObservedShapes.count < 32, let name = event["event"] as? String,
           ["message.user", "message.assistant", "delta.message_start", "delta.text_append", "delta.message_done"].contains(name) {
            let payload = event["payload"] as? [String: Any] ?? [:]
            let schema = videoCaptionShape(payload)
            let meta = ["metadata", "message", "data", "voice", "call", "origin"].compactMap { key -> String? in
                guard let value = payload[key] as? [String: Any] else { return nil }
                return key + "(" + videoCaptionShape(value) + ")"
            }.joined(separator: "/")
            let metadata = payload["metadata"] as? [String: Any]
            // The sender's semantic source label is the only additional value inspected.
            // Exclude free-form data, URLs and opaque IDs; never persist source objects.
            let label = (metadata?["source"] as? String).flatMap { value -> String? in
                guard value.range(of: #"^[a-z]{2,16}([_.-][a-z]{2,16}){0,3}$"#,
                                  options: .regularExpression) != nil,
                      value.count <= 40 else { return nil }
                return value
            }
            let shape = name + " payload=" + schema + " meta=" + meta +
                (label.map { " source_label=" + $0 } ?? "")
            if videoChatObservedShapes.insert(shape).inserted {
                MuseCallProfiler.shared.event(cat: "call", name: "video_caption_schema", detail: shape)
            }
        }
        #endif
        let room = visibleThread ?? subscribedThread
        for update in updates {
            if case .userMessage(let id, let text) = update {
                guard MuseVideoCallerLine.accepts(event, thread: room, call: callID, id: id) else {
                    trace("video_caller_scope_rejected")
                    continue
                }
                if serverCallCaptionGate.beginUser(id) {
                    let callTagged = MuseVideoCallerLine.hasExactCallTag(event, call: callID)
                    let lastSpeech = withGate { lastMicSpeech }
                    let accepted = voiceMotionTurnGate.acceptUser(id, explicitCallTag: callTagged, lastLocalSpeech: lastSpeech)
                    if accepted {
                        trace("voice_turn_motion_interrupt")
                        onAcceptedVoiceInterruption?()
                    }
                    answerBand = MuseCallBand()
                    modernSubtitle.clear()
                }
                callerBand.receive(text, id: id, done: true, waitForAudio: false, now: Date(), fits: lineFits)
                advanceCaptions(Date())
                trace("video_caller_chat_line")
                continue
            }
            guard case .reply(let id, let text, let done) = update else { continue }
            let time = ProcessInfo.processInfo.systemUptime
            let before = serverCallCaptionGate.segmentCount
            guard serverCallCaptionGate.accepts(event, callID: callID, threadID: room,
                                                messageID: id, allowVoiceSource: true,
                                                playing: isVoiceAudible || phase == .speaking, now: time),
                  let reply = serverCallCaptionGate.snapshot(id: id, text: text, done: done, now: time) else {
                if event["event"] as? String == "delta.message_start" { trace("video_caption_start_rejected") }
                continue
            }
            let count = serverCallCaptionGate.segmentCount
            if count != before { trace(count == 1 ? "video_caption_start" : "video_caption_continuation") }
            if done {
                MuseCallProfiler.shared.event(cat: "call", name: "video_caption_part_done",
                    detail: "parts=\(count) chars=\(text.count) total=\(reply.text.count)")
            }
            answerBand.receive(reply.text, id: reply.id, done: reply.done,
                               waitForAudio: serverCallCaptionGate.needsLocalPlayback(reply.id),
                               now: Date(), fits: lineFits)
            advanceCaptions(Date())
        }
    }


    #if DEBUG
    // Names from a fixed vocabulary only. Never record transcript text, IDs, or arbitrary keys.
    private func videoCaptionShape(_ fields: [String: Any]) -> String {
        let keys = ["id", "message_id", "reply_to_message_id", "parent_message_id", "session_id", "thread_id",
                    "call_id", "voice_call_id", "device_id", "device_node_id", "agent_id", "metadata", "message",
                    "role", "recipient", "source", "origin", "modality", "input_modality", "kind", "type",
                    "content", "display_text", "text", "transcript", "data", "voice", "call", "created_at",
                    "voice_note", "audio", "audio_url", "display_text_ready", "client_type"]
        let safeEnums: Set<String> = ["voice", "video", "audio", "text", "voice_call", "video_call",
                                      "phone_call", "call", "chat", "gadget", "user", "assistant"]
        return keys.compactMap { key -> String? in
            guard let value = fields[key] else { return nil }
            if ["source", "origin", "modality", "input_modality", "type", "kind"].contains(key),
               let label = value as? String, safeEnums.contains(label) { return key + "=" + label }
            if ["call_id", "voice_call_id", "id"].contains(key),
               let id = value as? String, id == callID { return key + "=active" }
            if ["device_id", "device_node_id"].contains(key),
               let id = value as? String, id == runtime.deviceNodeID { return key + "=local" }
            return key
        }.joined(separator: ",")
    }
    #endif

    func callerLine(for sessionID: String?, now: Date) -> String? {
        guard phase.isActive, requestedThread == sessionID else { return nil }
        return callerSubtitle.visibleText(now: now)
    }

    func noteCaptionAppearance(caller: Bool) {
        guard phase.isActive else { return }
        trace(caller ? "caption_view_caller" : "caption_view_muse")
    }

    private func clearModernSubtitle() {
        #if os(macOS)
        captionTimeline = MuseChatTimeline()
        #endif
        serverCallCaptionGate = MuseServerCallCaptionGate()
        callerBand = MuseCallBand()
        answerBand = MuseCallBand()
        callerSubtitle.clear()
        modernSubtitle.clear()
    }

    func subtitle(for sessionID: String?, now: Date) -> String? {
        guard phase.isActive, requestedThread == sessionID, !isUserSpeaking else { return nil }
        // The band owns expiry. A second chat TTL would hide an unchanged
        // final line while its associated audio is still playing.
        return modernSubtitle.text.isEmpty ? nil : modernSubtitle.text
    }
    /// Each finished sentence of a voice call, yours (`true`) or Muse's, for the chat to show at
    /// once: Muse posts the call to the chat only after it ends (muse-gadget-sdk#330).
    var onTranscript: ((_ fromUser: Bool, _ text: String) -> Void)?
    /// True while Muse is answering, for the talking animation: from the first sound of a reply
    /// until Muse's server says that reply's audio is done and the player has played it all.
    /// A stall in delivery mid-sentence does not end it, so the animation does not restart.
    @Published private(set) var isVoiceAudible = false
    private var replyAudioOpen = false

    private var replyHeard = false
    /// True from Muse's server hearing the person start to speak until it hears them stop.
    @Published private(set) var isUserSpeaking = false
    /// True while iOS temporarily interrupted the audio route (e.g. during another app's audio).
    @Published private(set) var isAudioInterrupted = false
    /// False until Muse has greeted or answered: before that its server drops what it hears.
    @Published private(set) var isMuseReady = false
    /// Set for a few seconds when Muse's server dropped a sentence (hatch.voice.input_suppressed).
    @Published private(set) var missedSentence = false
    #if os(macOS)
    /// Normalized 0...1 real-time microphone and speaker RMS levels for macOS skin visualizers.
    @Published private(set) var inputAudioLevel: Double = 0
    @Published private(set) var outputAudioLevel: Double = 0
    #endif
    private var missedReset: DispatchWorkItem?
    private static let readyFallback: TimeInterval = 20
    /// Content-free timing of each step, for finding where a call loses time: an event name
    /// and the milliseconds since the call started. Set by the app to its diagnostics log.
    var onTrace: ((String) -> Void)?
    var onAcceptedVoiceInterruption: (() -> Void)?

    func armMotionForCurrentVoiceTurn() {
        guard phase.isActive, isVideoCall else { return }
        voiceMotionTurnGate.arm(now: uptime())
    }

    func clearMotionVoiceTurn() { voiceMotionTurnGate.disarm() }
    private var firstAudioOfTurn = true
    private let replyIdentityGate = MuseVoiceReplyIdentityGate()
    private var heldReplyAudio: [(responseID: String?, data: Data)] = []
    private var heldReplyAudioBytes = 0
    private static let maxHeldReplyAudioBytes = 2 * 1024 * 1024

    @Published var isMuted = false {
        didSet {
            withGate {
                gateMuted = isMuted
                if isMuted {
                    discardWakePhraseLocked()
                    #if DEBUG && os(iOS)
                    discardInputCanaryLocked("muted")
                    #endif
                    mediaMicBuffer48k.removeAll()
                    mediaOutQueue.removeAll()
                    gateMicEpoch &+= 1
                    micBuffer.removeAll()
                    pendingLines.removeAll()
                    pendingFrames = 0
                    bargeInFrames = 0
                }
            }
            if phase.isActive { trace(isMuted ? "mic_muted=1" : "mic_muted=0") }
            #if DEBUG && os(iOS)
            if isMuted { precallCanary.clear(reason: "muted") }
            #endif
            #if os(iOS)
            if !syncingMuteFromCallKit {
                callKit.setMuted(isMuted, callID: callID)
            }
            #endif
        }
    }

    @Published var isSpeakerMuted = false {
        didSet {
            ringBuffer.setSpeakerMuted(isSpeakerMuted)
            trace(isSpeakerMuted ? "speaker_muted=1" : "speaker_muted=0")
        }
    }

    @Published var isVideoHidden = false {
        didSet {
            trace(isVideoHidden ? "video_hidden=1" : "video_hidden=0")
        }
    }

    private static let readyTimeout: TimeInterval = 40
    static let idleTimeoutKey = "callIdleTimeoutSeconds"
    static let fullDuplexKey = "callFullDuplex"
    static let callSoundsEnabledKey = "callSoundsEnabled"

    static var idleTimeoutOption: MuseCallIdleTimeout {
        let raw = UserDefaults.standard.integer(forKey: idleTimeoutKey)
        return MuseCallIdleTimeout(rawValue: raw) ?? .seconds45
    }

    static var fullDuplex: Bool {
        UserDefaults.standard.object(forKey: fullDuplexKey) as? Bool ?? true
    }

    static var callSoundsEnabled: Bool {
        UserDefaults.standard.object(forKey: callSoundsEnabledKey) as? Bool ?? true
    }

    private static var idleTimeout: TimeInterval { TimeInterval(idleTimeoutOption.rawValue) }
    private static var maxDuration: TimeInterval { max(15 * 60, idleTimeout + 5 * 60) }
    private static let settle: TimeInterval = 0.2
    /// The SDK's CALL_SPEAKER_LAG_US: sound leaves the speaker this long after it is queued.
    private static let speakerLag: TimeInterval = 0.12
    private static let audibleRMS: Double = 300
    /// Audio collected before playback starts, so uneven delivery does not cut words: the SDK's
    /// voice player waits for 600 ms (PREBUFFER_BYTES in esp32/main/voice_player.c).
    private static let prebuffer: TimeInterval = 0.6
    private var underruns = 0
    /// How long a reply waits for Muse's server before the call gives up on connecting.
    private static let connectWait: TimeInterval = 15
    private var connectAttemptsUntil = Date()

    private let runtime: MuseRuntime
    private var media: MuseMediaSession?
    /// Muse's own video in a media call: its avatar, talking in sync, drawn by the server.
    let video = MuseVideoRenderer()
    @Published private(set) var hasVideo = false
    /// Width over height of Muse's video, so its window has no bars.
    @Published private(set) var videoAspect: CGFloat = 9.0 / 16.0
    @Published private(set) var videoSize: CGSize?
    /// Where Muse's avatar is in its picture, normalized, once a keyframe has been looked at.
    @Published private(set) var videoSubject: CGRect?
    private var videoRevealWork: DispatchWorkItem?
    private var firstFrameQueued = false
    static let videoCallsKey = "videoCallsWithAvatar"
    static let greetingKey = "museGreetsFirst"
    /// "Muse Greets First", on unless turned off, for both kinds of call.
    static var greets: Bool { UserDefaults.standard.object(forKey: greetingKey) as? Bool ?? false }
    /// The "Video Calls with Muse's Avatar (Beta)" setting, on unless turned off: a call over the
    /// video-call media path, with Muse's own video. Off keeps the realtime voice call.
    static var usesMedia: Bool {
        #if DEBUG
        if let forced = ProcessInfo.processInfo.environment["PAL_CALL_TRANSPORT"] { return forced == "media" }
        #endif
        return UserDefaults.standard.object(forKey: videoCallsKey) as? Bool ?? true
    }

    /// Fixed for the length of one call, so changing the setting mid-call changes nothing.
    @Published private(set) var isVideoCall = false
    private let engine = AVAudioEngine()
    private let ringBuffer = MuseAudioRingBuffer()
    private let echoProbe = MuseEchoCorrelationProbe()
    private let playbackFormat48k = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(MuseAudioRingBuffer.sampleRate),
        channels: 1,
        interleaved: false
    )!
    private lazy var sourceNode: AVAudioSourceNode = {
        let buffer = self.ringBuffer
        let echoProbe = self.echoProbe
        return AVAudioSourceNode(format: self.playbackFormat48k) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let first = abl.first, let mData = first.mData else { return noErr }
            let dst = mData.assumingMemoryBound(to: Float.self)
            buffer.render(into: dst, frameCount: Int(frameCount))
            #if DEBUG && os(iOS)
            echoProbe.rendered(UnsafePointer(dst), count: Int(frameCount))
            #endif
            return noErr
        }
    }()
    private let resampler = MuseVoiceResampler()
    private let resampler48 = MuseVoiceResampler(sampleRate: Double(MuseAudioRingBuffer.sampleRate))
    private var lines = MuseNDJSONLines()
    private var callID = ""
    #if DEBUG && os(iOS)
    private var precallCanary = MusePrecallCanary(configuration: MusePrecallCanaryConfiguration.parse(ProcessInfo.processInfo.arguments))
    /// Only a connected, foreground user-originated call can read the synthetic sample.
    func readPrecallCanary(challenge: String?) -> CommandResult {
        let active = phase.isActive && phase != .connecting && !stopRequested && !isMuted
            && UIApplication.shared.applicationState == .active && withGate { gateReady }
        let result = precallCanary.read(challenge: challenge, active: active,
            registration: runtime.debugPrecallRegistration(), callID: callID,
            requestedThread: requestedThread, admittedThread: threadID, admittedSession: sessionID, now: uptime())
        // Fixed labels only; never IDs, marker, challenge, transcript or audio.
        trace("precall_canary=" + (result.success ? "delivered" : (result.value["error"] as? String ?? "denied")))
        return result
    }
    #endif
    private var sessionID: String?
    private var threadID: String?
    /// The chat the call should join, as the SDK's `--thread-id`; nil is the primary thread.
    private var requestedThread: String?
    private var startedAt = Date()
    private var lastActivity = Date()
    private static let talkingHold: TimeInterval = 0.6
    private var stopRequested = false
    private var remoteHangUpTurnSettled = false
    var isAwaitingRemoteHangUp: Bool { stopRequested && phase.isActive }
    private var timer: Timer?
    private var engineRunning = false
    private var routeObserver: NSObjectProtocol?
    private var configurationObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var wentBackgroundDuringCall = false
    private var engineSampleRate = 0
    #if os(iOS)
    private var callCuePlayer: AVAudioPlayer?
    #else
    private var callCueSound: NSSound?
    #endif
    private var callEndReleaseWork: DispatchWorkItem?
    #if os(iOS)
    private var syncingMuteFromCallKit = false
    private var usingCallKit = false
    private var callKitAudioActivated = false
    private var previousSystemAlertPreference: Bool?
    private var secondaryAudioHintObserver: NSObjectProtocol?
    private lazy var callKit: MuseCallKitCoordinator = {
        let coordinator = MuseCallKitCoordinator()
        coordinator.onAudioActivated = { [weak self] in
            self?.handleCallKitAudioActivated()
        }
        coordinator.onAudioDeactivated = { [weak self] in
            self?.handleCallKitAudioDeactivated()
        }
        coordinator.onEndRequested = { [weak self] in
            guard let self, self.phase.isActive else { return }
            self.trace("callkit=end_action")
            self.end(PalL10n.text("Разговор завершён"), cause: .callKitEnd)
        }
        coordinator.onMuteChanged = { [weak self] muted in
            guard let self else { return }
            self.syncingMuteFromCallKit = true
            self.isMuted = muted
            self.syncingMuteFromCallKit = false
        }
        return coordinator
    }()
    #endif

    // Shared with the audio thread, under `lock`.
    private let lock = NSLock()
    private let audioLeaseID = UUID()
    private var mediaServicesResetObserver: NSObjectProtocol?
    private var gateStream: MuseDuplexStream?
    /// Video-call media (Docs/VIDEO-CALLS-PLAN.md step 3): SRTP straight to Muse's media
    /// endpoint instead of the realtime stream. Audio only for now.
    private var gateMedia: MuseMediaSession?
    private var lastMicSpeech: TimeInterval = 0
    private var gateReady = false
    private var gateMuted = false
    private var gateShortcutMuted = false
    private var gateServerHeld = false
    private var gateMicEpoch: UInt64 = 0
    private var gateWakePhrase = MuseWakePhraseBuffer()
    private var gateWakePhraseEpoch: UInt64 = 0
    #if DEBUG && os(iOS)
    private var gateInputCanary = DebugInputMediaCanary(arguments: ProcessInfo.processInfo.arguments)
    private var gateInputCanaryEpoch: UInt64 = 0
    private var inputCanaryReadyAt: TimeInterval?
    private var inputCanaryLastLoggedStatus = "disabled"
    private var gateLastRealMicAt: TimeInterval = 0

    private func discardInputCanaryLocked(_ reason: String) {
        gateInputCanary.clear(reason: reason)
        gateInputCanaryEpoch &+= 1
    }

    private func inputCanaryAllowedLocked(now: TimeInterval) -> Bool {
        gateReady && gateMedia != nil && gateEngineRunning && !gateInBackground && !gateMuted
            && !gateShortcutMuted && !gateServerHeld && now >= gatePlayingUntil
            && !gateWakePhrase.collecting && !gateWakePhrase.draining
            && now - gateLastRealMicAt < 0.25 && now - lastMicSpeech >= DebugInputMediaCanary.quietSeconds
    }

    /// Checked on main, after ordinary media readiness, greeting and listening cue.
    private func maybeBeginInputCanary() {
        guard let readyAt = inputCanaryReadyAt else { return }
        let now = uptime()
        guard now - readyAt >= 2, phase == .listening, isMuseReady, !isVoiceAudible,
              !stopRequested, !isMuted, UIApplication.shared.applicationState == .active,
              callCuePlayer?.isPlaying != true else { return }
        let eligible = withGate { () -> Bool in
            gateInputCanary.expire(now: now)
            return gateInputCanary.status == "armed" && inputCanaryAllowedLocked(now: now)
        }
        guard eligible else { return }
        let scope = runtime.wakePhraseRegistration()
        guard let pcm = DebugSyntheticInputFixture.pcm48k() else {
            withGate { discardInputCanaryLocked("fixture_invalid") }
            trace("input_canary=fixture_invalid")
            return
        }
        let started = withGate {
            gateInputCanary.begin(pcm: pcm, scope: scope, eligible: inputCanaryAllowedLocked(now: uptime()), now: uptime())
        }
        if started { trace("input_canary=started") }
    }
    #endif

    /// Called only while the gate lock is held. Invalidates queued media authorizations too.
    private func discardWakePhraseLocked() {
        gateWakePhrase.clear()
        gateWakePhraseEpoch &+= 1
    }

    /// Called by the owner of the pairing/runtime lifecycle, not by a remote command.
    func invalidateWakePhrase(preserveUnstartedInputCanary: Bool = false) {
        withGate {
            discardWakePhraseLocked()
            #if DEBUG && os(iOS)
            // The expected initial CallKit route configuration may occur before
            // the video media gate opens. No synthetic frame is queued yet.
            // Never preserve a started test, or tolerate a physical route change.
            if !(preserveUnstartedInputCanary && !gateReady && gateInputCanary.status == "armed") {
                discardInputCanaryLocked("invalidated")
            }
            #endif
        }
    }
    private let voiceSendQueue = DispatchQueue(label: "MuseGadgetLegacy.voiceSend", qos: .userInteractive)
    private var pendingVideoJoinCallID: String?
    private var videoEndpointPrefetch = MuseVideoEndpointPrefetch()
    private var wakeEndpointWarmup = MuseWakeEndpointWarmup()
    private var adoptedWakeEndpointCallID: String?
    private var confirmedWakeActivation = false
    private var confirmedColdWake = false
    #if os(iOS)
    var finishWakeCapture: (() -> Data)?
    var waitForWakeSpeechPause: ((@escaping () -> Void) -> Void)?
    var cancelWakeCapture: (() -> Void)?
    private var pendingWakeCapture = false
    private var wakeCaptureRoute: [String] = []
    private static func currentAudioRouteIDs() -> [String] {
        let route = AVAudioSession.sharedInstance().currentRoute
        return route.inputs.map { "in:" + $0.uid } + route.outputs.map { "out:" + $0.uid }
    }
    #endif
    private var callStartRequestUptime: TimeInterval = 0
    private var videoNetworkStarted = false
    private var pendingVideoICE: (() -> Void)?

    /// This is the only operation triggered by an uncertain wake-word score. It is a
    /// read-only endpoint request on the already registered Noise link, with no audio.
    #if os(iOS)
    func warmVideoEndpointForWake() {
        guard !phase.isActive, Self.usesMedia, !isMuted,
              UIApplication.shared.applicationState == .active,
              AVAudioSession.sharedInstance().recordPermission == .granted,
              let scope = runtime.wakePhraseRegistration(),
              let ticket = wakeEndpointWarmup.begin(scope: scope, now: uptime()) else { return }
        runtime.requestJSON(method: "GET", path: "/voice/calls/media-endpoint") { [weak self] result in
            guard let self else { return }
            let endpoint = (try? result.get()).flatMap { MuseVideoMediaEndpoint.parse(status: $0.status, body: $0.body) }
            guard self.wakeEndpointWarmup.complete(endpoint, for: ticket,
                      scope: self.runtime.wakePhraseRegistration(), now: self.uptime()) else { return }
            guard let accepted = self.adoptedWakeEndpointCallID, self.phase == .connecting,
                  self.callID == accepted else { return }
            self.adoptedWakeEndpointCallID = nil
            self.wakeEndpointWarmup.clear()
            self.trace(endpoint == nil ? "wake_endpoint_warm_miss" : "wake_endpoint_warm_ready")
            if self.videoEndpointPrefetch.complete(callID: accepted, endpoint: endpoint, now: self.uptime()) {
                self.connectMedia(expectedCallID: accepted)
            }
        }
    }
    #endif

    func discardUnconfirmedWakeEndpoint() {
        guard !phase.isActive else { return }
        wakeEndpointWarmup.clear()
        adoptedWakeEndpointCallID = nil
    }

    /// Begin the confirmed call's JOIN in parallel with the audio startup. ICE and
    /// the incoming audio are only enabled once the real call audio engine is running.
    private func beginVideoNetwork(expectedCallID: String) {
        guard phase == .connecting, callID == expectedCallID, !videoNetworkStarted else { return }
        videoNetworkStarted = true
        connectAttemptsUntil = Date().addingTimeInterval(Self.connectWait)
        connectMedia(expectedCallID: expectedCallID)
    }

    private func startPendingVideoICE() {
        guard phase == .connecting, engineRunning, let start = pendingVideoICE else { return }
        pendingVideoICE = nil
        start()
    }

    private var gateFullDuplex = false
    // Keep the server's full-duplex audio independent of the local playback-cut heuristic.
    private var gateLocalVoiceInterruptAllowed = false
    private var gateInBackground = false
    private var gateEngineRunning = false
    private var gateFenced = false
    private var gateFenceQuietSince: TimeInterval?
    private var gatePhaseSpeaking = false
    private var gateFirstFrameQueued = false
    #if os(macOS)
    private var gateLastMicRMS: Double = 0
    private var gateLastMicUptime: TimeInterval = 0
    private var gateLastOutRMS: Double = 0
    private var gateLastOutUptime: TimeInterval = 0
    #endif
    private var bargeInFrames = 0
    private var remoteHangUpFallback: DispatchWorkItem?
    private var gatePlayingUntil: TimeInterval = 0
    private var micBuffer = Data()
    private var mediaMicBuffer48k = Data()
    private var mediaOutQueue: [Data] = []
    private let mediaPacerQueue = DispatchQueue(label: "MuseGadgetLegacy.mediaPacer", qos: .userInteractive)
    private var mediaPacerTimer: DispatchSourceTimer?
    private let profilerQueue = DispatchQueue(label: "MuseGadgetLegacy.callProfilerTimer", qos: .userInteractive)
    private let profilerUtilityQueue = DispatchQueue(label: "MuseGadgetLegacy.callProfilerUtil", qos: .utility)
    private var profilerTimer: DispatchSourceTimer?
    private var profPrevCPUMS = 0
    private var profLastUtilLagMS = -1
    private var profLastMediaLagMS = -1
    private var profMicCallbacks = 0
    private var profMicEmptyReads = 0
    private var profMicPCM = MusePCMObservationCounts()
    private var profPlayPCM = MusePCMObservationCounts()
    private var profPlayEngineDrops = 0
    private var profPlayFencedDrops = 0
    private var profMicSent = 0
    private var profMicRMSSum: Double = 0
    private var profMicRMSCount = 0
    private var profPacerSilence = 0
    private var profPlayCallbacks = 0
    private var profPlayMaxGapMS = 0
    private var profLastPlayUptime: TimeInterval = 0
    private var gateFirstIncomingPCM = false
    private var gateFirstAudiblePCM = false
    private var profPrevMediaStats = MuseMediaSession.Stats()
    private var profPrevFramesShown = 0
    private var profPrevRenderedSamples: Int64 = 0
    private static let mediaPacketBytes48k = 1_920
    private static let silenceMediaFrame48k = Data(count: mediaPacketBytes48k)
    private static let maxBufferedMediaPackets = 10
    /// Append lines waiting to go out together. One socket message per 40 ms frame was more
    /// than an iPhone 6s could send, so its audio reached Muse later and later; five frames
    /// per message keeps up, for at most 200 ms of extra delay.
    private var pendingLines = Data()
    private var pendingFrames = 0
    private static let framesPerMessage = 5
    // Microphone levels for the diagnostics log only: the device's noise floor, and `silenced`
    // counting frames near it. Nothing is altered.
    private var noiseFloor: Double = 120
    private var floorFrames = 0
    private var lastSpeech: TimeInterval = 0
    private var rmsSum: Double = 0
    private var rmsCount = 0
    private var silenced = 0
    private var micSent = 0
    private var micClosed = 0
    private var audibleIn = 0
    private var quietIn = 0
    private var lastCounters = Date()

    init(runtime: MuseRuntime) {
        self.runtime = runtime
    }

    // MARK: Starting and ending

    func start(threadID: String? = nil, userInitiated: Bool = false, wakeActivated: Bool = false, coldStartupWake: Bool = false) {
        guard !phase.isActive else { return }
        requestedThread = threadID?.isEmpty == false ? threadID : nil
        callStartRequestUptime = uptime()
        confirmedWakeActivation = wakeActivated && userInitiated
        confirmedColdWake = confirmedWakeActivation && coldStartupWake
        if !confirmedWakeActivation { discardUnconfirmedWakeEndpoint() }

        // Only a locally detected Hey Muse activation may arm this buffer. A normal tap,
        // remote call, or audio-only call cannot change startup microphone semantics.
        #if os(iOS)
        let wakeScope = wakeActivated && userInitiated && Self.usesMedia && !isMuted
            && AVAudioSession.sharedInstance().recordPermission == .granted
            && UIApplication.shared.applicationState == .active ? runtime.wakePhraseRegistration() : nil
        #else
        let wakeScope: MuseWakePhraseRegistrationScope? = nil
        #endif
        #if os(iOS)
        pendingWakeCapture = wakeScope != nil
        wakeCaptureRoute = Self.currentAudioRouteIDs()
        #endif
        let wakeEpoch = withGate {
            discardWakePhraseLocked()
            if let wakeScope { gateWakePhrase.arm(scope: wakeScope, now: uptime(), coldStartup: coldStartupWake) }
            return gateWakePhraseEpoch
        }
        if wakeScope != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + MuseWakePhraseBuffer.admissionSeconds) { [weak self] in
                self?.withGate {
                    guard let self, self.gateWakePhraseEpoch == wakeEpoch,
                          self.gateWakePhrase.collecting,
                          self.gateWakePhrase.expire(now: self.uptime()) else { return }
                    self.discardWakePhraseLocked()
                }
            }
        }
        #if DEBUG && os(iOS)
        inputCanaryReadyAt = nil
        inputCanaryLastLoggedStatus = "disabled"
        let autoInputCanary = withGate { gateInputCanary.wantsActivation && !gateInputCanary.manualMode }
        let inputScope = autoInputCanary && userInitiated && Self.usesMedia && !wakeActivated && !isMuted
            && UIApplication.shared.applicationState == .active
            && AVAudioSession.sharedInstance().recordPermission == .granted
            ? runtime.wakePhraseRegistration() : nil
        let inputCanaryArmed = withGate {
            discardInputCanaryLocked("new_call")
            gateLastRealMicAt = 0
            if autoInputCanary {
                gateInputCanary.arm(localVideo: userInitiated && Self.usesMedia && !wakeActivated, scope: inputScope, now: uptime())
            }
            return gateInputCanary.status == "armed"
        }
        if inputCanaryArmed {
            let epoch = withGate { gateInputCanaryEpoch }
            DispatchQueue.main.asyncAfter(deadline: .now() + DebugInputMediaCanary.startupSeconds) { [weak self] in
                guard let self else { return }
                self.withGate {
                    guard self.gateInputCanaryEpoch == epoch else { return }
                    self.gateInputCanary.expire(now: self.uptime())
                }
            }
        }
        if userInitiated {
            precallCanary.arm(localUserInitiated: true, registration: !isMuted ? runtime.debugPrecallRegistration() : nil,
                              requestedThread: requestedThread, now: uptime())
            if precallCanary.status == "armed" {
                DispatchQueue.main.asyncAfter(deadline: .now() + MusePrecallCanary.lifetime) { [weak self] in
                    guard let self, self.precallCanary.status == "armed" else { return }
                    self.precallCanary.expire(now: self.uptime())
                    if self.precallCanary.status == "expired" { self.trace("precall_canary=expired") }
                }
            }
        }
        #endif
        videoChatObservedShapes.removeAll()
        heard = ""
        reply = ""
        clearModernSubtitle()
        phase = .connecting
        trace("start thread=\(requestedThread ?? "main")")
        #if os(iOS)
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            DispatchQueue.main.async {
                guard self.phase == .connecting else { return }
                self.trace("mic_perm=\(granted)")
                guard granted else {
                    self.cancelWakeCapture?()
                    self.phase = .ended(PalL10n.text("Нет доступа к микрофону. Разрешите его в настройках iOS."))
                    return
                }
                self.connect()
            }
        }
        #else
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                self.trace("mic_perm=\(granted)")
                guard granted else {
                    self.phase = .ended("Нет доступа к микрофону. Разрешите его в настройках macOS.")
                    return
                }
                self.connect()
            }
        }
        #endif
    }

    /// Whether this device offers microphone modes such as Voice Isolation (A12 chips and later).
    static var canPickMicrophoneMode: Bool {
        #if os(iOS)
        guard #available(iOS 15.0, *) else { return false }
        return AVCaptureDevice.activeMicrophoneMode != .standard || supportsMicrophoneModes
        #else
        return false
        #endif
    }

    private static var supportsMicrophoneModes: Bool {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        // Older than A12: iPhone 8/X and before are iPhone10,x or lower; iPad 7 and before iPad7,x.
        guard let major = Int(model.drop { !$0.isNumber }.prefix { $0.isNumber }) else { return false }
        if model.hasPrefix("iPhone") { return major >= 11 }
        if model.hasPrefix("iPad") { return major >= 11 }
        return false
    }

    static func showMicrophoneModes() {
        if #available(iOS 15.0, *) {
            AVCaptureDevice.showSystemUserInterface(.microphoneModes)
        }
    }

    func hangUp() {
        end(PalL10n.text("Разговор завершён"), cause: .userHangup)
    }

    /// Invoked by `call.hangup` when the person asks Muse to hang up: waits for the server's
    /// actual turn-completion event (`delta.message_done` / `agent.status(idle)` / `response.done`
    /// / `RTCP BYE`) before posting `/voice/end-call`, so Muse never aborts its own turn with
    /// "I'm sorry, I couldn't complete that one."
    func requestRemoteHangUp() -> Bool {
        guard phase.isActive else { return stopRequested }
        if stopRequested { return true }
        stopRequested = true
        #if DEBUG && os(iOS)
        precallCanary.clear(reason: "call_ending")
        #endif
        remoteHangUpTurnSettled = false
        // Mute outgoing mic while waiting for the server turn to finish so room noise cannot
        // start a new turn.
        withGate {
            gateMuted = true; discardWakePhraseLocked()
            #if DEBUG && os(iOS)
            discardInputCanaryLocked("call_ending")
            #endif
        }
        remoteHangUpFallback?.cancel()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.phase.isActive, self.stopRequested else { return }
            self.end(PalL10n.text("Muse завершил разговор"), cause: .serverEnd)
        }
        remoteHangUpFallback = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0, execute: fallback)
        return true
    }

    /// Called when `/chat/subscribe` or `/voice/realtime` reports the server finished its hangup
    /// turn (`delta.message_done`, `message.assistant`, `agent.status(idle)`, `task.status(done)`,
    /// `response.done`, or `hatch.voice.turn_settled`).
    func notifyServerTurnSettled() {
        guard phase.isActive, stopRequested else { return }
        remoteHangUpTurnSettled = true
        if phase != .speaking {
            end(PalL10n.text("Muse завершил разговор"), cause: .serverEnd)
        }
    }

    /// Suspends microphone capture while another app (such as Shortcuts) is open so switch clicks
    /// are replaced by clean digital silence from the 20 ms pacer.
    func setShortcutMicMuted(_ muted: Bool) {
        withGate {
            gateShortcutMuted = muted
            if muted {
                discardWakePhraseLocked()
                #if DEBUG && os(iOS)
                discardInputCanaryLocked("shortcut_muted")
                #endif
            }
        }
        if phase.isActive {
            traceAudioSnapshot(when: muted ? "shortcut_start" : "shortcut_end")
        }
    }

    /// Waits briefly for Muse to finish the current spoken phrase before switching apps.
    func waitUntilSpeechPauses(maxWait: TimeInterval = 2.5, completion: @escaping () -> Void) {
        guard phase.isActive, phase == .speaking || isVoiceAudible else {
            completion()
            return
        }
        let deadline = Date().addingTimeInterval(maxWait)
        func poll() {
            guard phase.isActive else { completion(); return }
            if (phase != .speaking && !isVoiceAudible) || Date() >= deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: completion)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
        }
        poll()
    }

    /// Stops Muse mid-sentence. The rest of that answer is dropped until the person speaks again.
    var canInterruptOrTestInput: Bool {
        guard MuseManualInterruptPolicy.permits(isVideo: isVideoCall, fullDuplex: Self.fullDuplex) else { return false }
        #if DEBUG && os(iOS)
        if isVideoCall && (phase == .listening || phase == .speaking) &&
            withGate({ gateInputCanary.manualMode && gateInputCanary.wantsActivation && gateReady }) { return true }
        #endif
        return phase == .speaking
    }

    func interrupt() {
        guard MuseManualInterruptPolicy.permits(isVideo: isVideoCall, fullDuplex: Self.fullDuplex) else { return }
        #if DEBUG && os(iOS)
        if isVideoCall && (phase == .listening || phase == .speaking) &&
            withGate({ gateInputCanary.manualMode && gateInputCanary.wantsActivation && gateReady }) {
            guard !isMuted, !stopRequested, UIApplication.shared.applicationState == .active,
                  AVAudioSession.sharedInstance().recordPermission == .granted,
                  let scope = runtime.wakePhraseRegistration() else {
                trace("input_canary_manual=refused"); return
            }
            let armed = withGate { () -> Bool in
                guard gateReady && gateEngineRunning && !gateInBackground && !gateMuted
                    && !gateShortcutMuted && !gateServerHeld else { return false }
                gateInputCanary.arm(localVideo: true, scope: scope, now: uptime())
                return gateInputCanary.status == "armed"
            }
            guard armed else { trace("input_canary_manual=not_ready"); return }
            trace("input_canary_manual=armed")
            // A present, owner-tapped control authorizes this one test. The
            // ordinary local interruption still applies if Muse is speaking.
            if phase == .speaking { interruptPlayback(origin: "manual") }
            inputCanaryReadyAt = uptime() - 2
            inputCanaryLastLoggedStatus = "disabled"
            return
        }
        #endif
        interruptPlayback(origin: "manual")
    }

    private func interruptPlayback(origin: String) {
        guard phase == .speaking else { return }
        trace("interrupt_playback=\(origin)")
        replyIdentityGate.interrupt()
        heldReplyAudio.removeAll()
        heldReplyAudioBytes = 0
        withGate {
            gateFenced = true
            gateFenceQuietSince = nil
            gatePhaseSpeaking = false
        }
        flushPlayback()
        phase = .listening
    }

    private func requestLocalVoiceInterruption() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let allowed = self.withGate {
                self.gateLocalVoiceInterruptAllowed && self.gateReady && self.gateFullDuplex
                    && !self.gateMuted && !self.gateShortcutMuted && !self.gateServerHeld
                    && self.uptime() < self.gatePlayingUntil
            }
            guard allowed else { return }
            self.interruptPlayback(origin: "local_voice")
        }
    }

    private func connect() {
        callEndReleaseWork?.cancel()
        callEndReleaseWork = nil
        videoEndpointPrefetch.cancel()
        adoptedWakeEndpointCallID = nil
        pendingVideoICE = nil
        videoNetworkStarted = false
        let newCallID = UUID().uuidString.lowercased()
        callID = newCallID
        #if DEBUG && os(iOS)
        precallCanary.bindCall(newCallID)
        #endif
        sessionID = nil
        threadID = requestedThread
        startedAt = Date()
        #if DEBUG && os(iOS)
        if precallCanary.status == "armed" { trace("precall_canary=armed") }
        #endif
        lastActivity = Date()
        stopRequested = false
        remoteHangUpTurnSettled = false
        withGate {
            gateFenced = false
            gateFenceQuietSince = nil
            gateLocalVoiceInterruptAllowed = false
            bargeInFrames = 0
            gateInBackground = false
            gateServerHeld = false
            gatePhaseSpeaking = false
            gateFirstFrameQueued = false
            gateFirstIncomingPCM = false
            gateFirstAudiblePCM = false
        }
        lines = MuseNDJSONLines()
        replyIdentityGate.reset()
        heldReplyAudio.removeAll()
        heldReplyAudioBytes = 0
        isVideoCall = Self.usesMedia
        if !isVideoCall { invalidateWakePhrase() }
        #if os(iOS)
        callKitAudioActivated = false
        #endif
        MuseCallProfiler.shared.start(callID: newCallID, isVideo: isVideoCall, fullDuplex: Self.fullDuplex)
        if confirmedWakeActivation { trace("wake_to_connect_ms=\(Int(max(0, uptime() - callStartRequestUptime) * 1000))") }
        #if DEBUG && os(iOS)
        if ProcessInfo.processInfo.arguments.contains(where: { $0 == DebugInputMediaCanary.flag || $0 == DebugInputMediaCanary.manualFlag }) {
            trace("input_canary=\(withGate { gateInputCanary.status })")
        }
        #endif
        startProfilerTimer()
        #if os(iOS)
        // The read-only endpoint request can start before synchronous iOS audio
        // configuration; no remote call is created until configuration succeeds.
        if isVideoCall && confirmedWakeActivation {
            prefetchVideoEndpoint(expectedCallID: newCallID)
        }
        do {
            try configureAudioSession()
        } catch {
            videoEndpointPrefetch.cancel()
            wakeEndpointWarmup.clear()
            adoptedWakeEndpointCallID = nil
            cancelWakeCapture?()
            invalidateWakePhrase()
            stopAudio()
            phase = .ended(PalL10n.text("Не удалось включить микрофон и динамик"))
            return
        }
        // The endpoint GET overlaps the cue. A physical test showed CallKit can
        // reconfigure the audio route mid-cue, so keep audio playback and the
        // system transaction sequential until a shared audio-engine cue is tested.
        if isVideoCall {
            if !confirmedWakeActivation { prefetchVideoEndpoint(expectedCallID: newCallID) }
            // The detector has confirmed the wake and microphone permission is granted.
            // Overlap JOIN with the startup cue/CallKit; no early remote call for near misses.
            if confirmedWakeActivation { beginVideoNetwork(expectedCallID: newCallID) }
        }
        // A startup sound would be recorded by the still-open wake tap. Use an
        // immediate local haptic instead; do not wait 700 ms for the sound on wake.
        let bridgingWake = confirmedWakeActivation && isVideoCall
        if bridgingWake { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        let startCueDelay = isSpeakerMuted || bridgingWake ? 0 : playCallCue(named: "call_start")
        let beginCallKit = { [weak self] in
            guard let self, self.phase.isActive, self.callID == newCallID else { return }
            self.usingCallKit = true
            self.trace("callkit=request")
            self.callKit.startOutgoingCall(
                callID: newCallID,
                isVideo: self.isVideoCall,
                displayName: MuseAgentName.saved ?? "Muse",
                onStarted: { [weak self] in
                    guard let self, self.phase.isActive, self.callID == newCallID else { return }
                    // `isMuted` may have been inherited from the pre-call microphone preference
                    // before CallKit had an active UUID. Keep the system call state in sync now;
                    // the audio gate was already muted before any transport could start.
                    if self.isMuted {
                        self.callKit.setMuted(true, callID: newCallID)
                    }
                    self.trace("callkit=started")
                    if self.callKitAudioActivated, !self.engineRunning {
                        self.startAudioEngineFromCallKit()
                    }
                    self.startTransport(expectedCallID: newCallID)
                },
                onFallback: { [weak self] error in
                    guard let self, self.phase.isActive, self.callID == newCallID else { return }
                    self.usingCallKit = false
                    self.trace("callkit_fallback=\(MuseDiagnostics.label(error))")
                    do {
                        try self.startAudio()
                        self.startTransport(expectedCallID: newCallID)
                    } catch {
                        self.end(PalL10n.text("Не удалось включить микрофон и динамик"), cause: .audioFailed)
                    }
                }
            )
        }
        // Keep the original audio-safe handoff; the endpoint lookup has already
        // started, so only the system audio transaction waits for the cue.
        if bridgingWake, let waitForWakeSpeechPause {
            trace("wake_wait_speech_pause")
            waitForWakeSpeechPause { [weak self] in
                guard let self, self.phase == .connecting, self.callID == newCallID else { return }
                self.trace("wake_speech_pause_released")
                beginCallKit()
            }
        } else if startCueDelay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + startCueDelay + 0.05, execute: beginCallKit)
        } else {
            beginCallKit()
        }
        #else
        if !isSpeakerMuted {
            _ = playCallCue(named: "call_start")
        }
        trace("mac_start_audio")
        do {
            try startAudio()
            trace("mac_audio_ok -> transport(video=\(isVideoCall))")
            startTransport(expectedCallID: newCallID)
        } catch {
            trace("mac_audio_failed=\(MuseDiagnostics.label(error))")
            stopAudio()
            phase = .ended("Не удалось включить микрофон и динамик")
        }
        #endif
    }

    private func startTransport(expectedCallID: String) {
        guard phase.isActive, callID == expectedCallID else { return }
        if isVideoCall {
            beginVideoNetwork(expectedCallID: expectedCallID)
            startPendingVideoICE()
            return
        }
        // No `device: "mcu-wearable"`, which the SDK sends: with it Muse filtered speech as on a
        // wearable and dropped a call's first sentences (hatch.voice.input_suppressed), see
        // facebookincubator/muse-gadget-sdk#344. Without it the first sentence is heard.
        var start: [String: Any] = [
            "type": "hatch.voice.call.start",
            "call_id": callID,
            "call_media_type": "audio",
            "device_id": runtime.deviceNodeID,
            "proactive_greeting_enabled": Self.greets
        ]
        // As the SDK's voice_call.py: an optional thread_id in the admission targets that chat.
        if let threadID { start["thread_id"] = threadID }
        let admission = MuseVoiceEvents.line(start)
            + MuseVoiceEvents.line(["type": "hatch.voice.capability.offer", "end_call_stop": 1])

        var handlers = MuseDuplexHandlers()
        handlers.onStatus = { [weak self] status in
            guard !(200..<300).contains(status) else { return }
            DispatchQueue.main.async {
                guard let self, self.callID == expectedCallID else { return }
                self.end(PalL10n.format("voice.call_refused_format", status), cause: .connectFailed, notify: false)
            }
        }
        handlers.onData = { [weak self] data in
            guard let self, self.callID == expectedCallID else { return }
            let records = self.lines.feed(data)
            DispatchQueue.main.async {
                guard self.callID == expectedCallID else { return }
                records.forEach { self.handle($0, expectedCallID: expectedCallID) }
            }
        }
        handlers.onClose = { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.phase.isActive, self.callID == expectedCallID else { return }
                self.end(
                    error == nil ? PalL10n.text("Muse завершил разговор") : PalL10n.text("Связь с Muse прервалась"),
                    cause: error == nil ? .serverEnd : .transportLost
                )
            }
        }
        connectAttemptsUntil = Date().addingTimeInterval(Self.connectWait)
        openCallStream(admission: admission, handlers: handlers, expectedCallID: expectedCallID)
    }

    private func prefetchVideoEndpoint(expectedCallID: String) {
        guard phase == .connecting, callID == expectedCallID else { return }
        videoEndpointPrefetch.begin(callID: expectedCallID)
        if confirmedWakeActivation {
            switch wakeEndpointWarmup.adopt(scope: runtime.wakePhraseRegistration(), now: uptime()) {
            case .ready(let endpoint):
                trace("wake_endpoint_warm_hit")
                _ = videoEndpointPrefetch.complete(callID: expectedCallID, endpoint: endpoint, now: uptime())
                return
            case .waiting:
                adoptedWakeEndpointCallID = expectedCallID
                trace("wake_endpoint_warm_wait")
                // Bounded waiting: if the speculative request failed or became stale, use a fresh GET.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self, self.phase == .connecting, self.callID == expectedCallID,
                          self.adoptedWakeEndpointCallID == expectedCallID else { return }
                    self.adoptedWakeEndpointCallID = nil
                    self.wakeEndpointWarmup.clear()
                    if self.videoEndpointPrefetch.complete(callID: expectedCallID, endpoint: nil, now: self.uptime()) {
                        self.connectMedia(expectedCallID: expectedCallID)
                    }
                }
                return
            case .none: break
            }
        }
        trace("media_endpoint_prefetch")
        runtime.requestJSON(method: "GET", path: "/voice/calls/media-endpoint") { [weak self] response in
            guard let self, self.phase == .connecting, self.callID == expectedCallID else { return }
            let endpoint = try? response.get()
            let parsed = endpoint.flatMap { MuseVideoMediaEndpoint.parse(status: $0.status, body: $0.body) }
            self.trace(parsed == nil ? "media_endpoint_prefetch_miss" : "media_endpoint_prefetch_ready")
            if self.videoEndpointPrefetch.complete(callID: expectedCallID, endpoint: parsed, now: self.uptime()) {
                self.connectMedia(expectedCallID: expectedCallID)
            }
        }
        // A stalled speculative request must not block the admitted call. Only discard
        // the prefetch; the normal, bounded endpoint request/retry remains authoritative.
        DispatchQueue.main.asyncAfter(deadline: .now() + (confirmedColdWake ? 2.0 : 1.5)) { [weak self] in
            guard let self, self.phase == .connecting, self.callID == expectedCallID else { return }
            if self.videoEndpointPrefetch.complete(callID: expectedCallID, endpoint: nil, now: self.uptime()) {
                self.trace("media_endpoint_prefetch_timeout")
                self.connectMedia(expectedCallID: expectedCallID)
            }
        }
    }

    /// Media endpoint, JOIN, then SRTP straight to the endpoint, as the SDK's VideoCall._start.
    private func connectMedia(expectedCallID: String) {
        guard videoNetworkStarted, phase == .connecting, callID == expectedCallID, pendingVideoJoinCallID == nil, media == nil else { return }
        switch videoEndpointPrefetch.select(callID: expectedCallID, now: uptime()) {
        case .wait: return
        case .use(let endpoint):
            trace("media_endpoint_prefetch_used")
            join(host: endpoint.host, port: endpoint.port, vipCode: endpoint.vipCode,
                 cosmos: endpoint.cosmos, expectedCallID: expectedCallID)
            return
        case .fetch: break
        }
        trace("media_endpoint")
        runtime.requestJSON(method: "GET", path: "/voice/calls/media-endpoint") { [weak self] response in
            guard let self, self.phase == .connecting, self.callID == expectedCallID else { return }
            guard case .success(let reply) = response else {
                if Date() < self.connectAttemptsUntil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        self.connectMedia(expectedCallID: expectedCallID)
                    }
                } else {
                    self.end(PalL10n.text("Muse сейчас не подключён"), cause: .connectFailed, notify: false)
                }
                return
            }
            guard let endpoint = MuseVideoMediaEndpoint.parse(status: reply.status, body: reply.body) else {
                self.end(PalL10n.format("voice.call_refused_format", reply.status), cause: .connectFailed, notify: false)
                return
            }
            self.join(
                host: endpoint.host,
                port: endpoint.port,
                vipCode: endpoint.vipCode,
                cosmos: endpoint.cosmos,
                expectedCallID: expectedCallID
            )
        }
    }

    private func join(host: String, port: Int, vipCode: Int32, cosmos: Bool, expectedCallID: String) {
        guard phase == .connecting, callID == expectedCallID else { return }
        trace("join")
        let offer = MuseCallJoinOffer.make(threadID: threadID, edgeHost: host, edgePort: port, vipType: vipCode, video: true)
        var body: [String: Any] = [
            "payload_b64": offer.payload.base64EncodedString(),
            "call_id": callID,
            "call_media_type": "video",
            // No mcu-wearable hint here either (see the voice call's admission); Muse admits the
            // video call without it.
            "device_id": runtime.deviceNodeID,
            "proactive_greeting_enabled": Self.greets,
            "enable_media_to_cosmos": cosmos
        ]
        // As video_call.py on Meta's branch: the thread goes in the JOIN's session parameters and
        // in the request body too. With only the first, the call stayed in the main chat.
        if let threadID { body["thread_id"] = threadID }
        pendingVideoJoinCallID = expectedCallID
        runtime.postJSON(path: "/voice/calls/join", fields: body) { [weak self] response in
            guard let self else { return }
            if self.pendingVideoJoinCallID == expectedCallID {
                self.pendingVideoJoinCallID = nil
            }
            guard self.phase == .connecting, self.callID == expectedCallID else { return }
            guard case .success(let reply) = response,
                  let joined = MuseCallResultParser.resultDictionary(status: reply.status, body: reply.body),
                  let encoded = joined["payload_b64"] as? String, let payload = Data(base64Encoded: encoded),
                  let answer = try? MuseCallJoinAnswer.parse(payload) else {
                let status = (try? response.get().status) ?? 0
                self.end(PalL10n.format("voice.call_refused_format", status), cause: .connectFailed)
                return
            }
            let media: MuseMediaSession
            do {
                media = try MuseMediaSession(offer: offer, answer: answer, host: host, port: port)
            } catch {
                // Opus comes from AudioToolbox; an iOS without it cannot make this call.
                self.trace("media_unavailable=\(MuseDiagnostics.label(error))")
                self.end(PalL10n.text("Не удалось включить микрофон и динамик"), cause: .audioFailed)
                return
            }
            self.media = media
            media.onMediaAnomaly = { detail in
                MuseCallProfiler.shared.event(cat: "media", name: "anomaly", detail: detail)
            }
            media.onAudio = { [weak self, weak media] pcm48 in
                // Feed the real-time 48 kHz ring buffer directly on `media.queue` — zero
                // downsampling, zero DispatchQueue.main hop, uninterrupted in background.
                guard let self, self.callID == expectedCallID else {
                    media?.noteDroppedAudioCallback()
                    return
                }
                self.playMediaAudio48k(pcm48)
            }
            media.onVideo = { [weak self] unit in
                guard self?.callID == expectedCallID else { return }
                self?.showOnMediaQueue(unit)
            }
            self.video.onNeedsKeyframe = { [weak media] in media?.requestKeyframe() }
            self.video.onSubject = { [weak self] box in self?.videoSubject = box }
            self.video.onSize = { [weak self] size in
                self?.videoSize = size
                self?.videoAspect = size.width / size.height
                self?.trace("video_size=\(Int(size.width))x\(Int(size.height))")
            }
            media.onLost = { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.callID == expectedCallID else { return }
                    self.end(PalL10n.text("Связь с Muse прервалась"), cause: .transportLost)
                }
            }
            media.onRemoteBye = { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.phase.isActive, self.callID == expectedCallID else { return }
                    self.end(PalL10n.text("Muse завершил разговор"), cause: .serverEnd)
                }
            }
            self.trace("join_accepted")
            self.pendingVideoICE = { [weak self, weak media] in
                guard let self, let media, self.phase == .connecting, self.callID == expectedCallID else { return }
                self.trace("ice")
                media.connect(timeout: 10) { [weak self] transport in
                guard let self, self.phase == .connecting, self.callID == expectedCallID else { return }
                guard let transport else {
                    self.end(PalL10n.text("Связь с Muse прервалась"), cause: .connectFailed)
                    return
                }
                self.trace("media=\(transport)")
                self.finishStartCueBeforeInput()
                self.trace("input_ready")
                #if os(iOS)
                let registration = self.withGate { self.gateWakePhrase.collecting }
                    && UIApplication.shared.applicationState == .active
                    && AVAudioSession.sharedInstance().recordPermission == .granted ? self.runtime.wakePhraseRegistration() : nil
                #else
                let registration: MuseWakePhraseRegistrationScope? = nil
                #endif
                let bufferedMS = self.withGate { () -> Int in
                    self.gateMedia = media
                    self.gateReady = true
                    let allowed = !self.gateMuted && !self.gateShortcutMuted && !self.gateServerHeld
                        && !self.gateInBackground && self.gateEngineRunning
                    guard allowed, self.gateWakePhrase.admit(scope: registration, now: self.uptime()) else {
                        self.discardWakePhraseLocked()
                        return 0
                    }
                    return self.gateWakePhrase.bufferedBytes * 1000 / 96_000
                }
                if bufferedMS > 0 { self.trace("wake_phrase_buffer_ms=\(bufferedMS)") }
                self.startMediaPacer()
                media.requestKeyframe()
                // Ready once the greeting is heard (or after the usual fallback), as in voice calls.
                self.isMuseReady = !Self.greets
                self.lastActivity = Date()
                self.phase = .listening
                #if DEBUG && os(iOS)
                if ProcessInfo.processInfo.arguments.contains(where: { $0 == DebugInputMediaCanary.flag || $0 == DebugInputMediaCanary.manualFlag }) {
                    let status = self.withGate { self.gateInputCanary.status }
                    self.trace("input_canary_at_media_ready=\(status)")
                    if status == "armed" { self.inputCanaryReadyAt = self.uptime() }
                }
                #endif
                #if os(iOS)
                if self.usingCallKit { self.callKit.reportConnected(callID: self.callID) }
                #endif
                self.timer?.invalidate()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
                }
            }
            self.startPendingVideoICE()
            if self.pendingVideoICE != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, self.phase == .connecting, self.callID == expectedCallID,
                          self.pendingVideoICE != nil else { return }
                    self.end(PalL10n.text("Не удалось включить микрофон и динамик"), cause: .audioFailed)
                }
            }
        }
    }

    private func openCallStream(
        admission: Data,
        handlers: MuseDuplexHandlers,
        expectedCallID: String
    ) {
        guard phase == .connecting, callID == expectedCallID else { return }
        runtime.openDuplexStream(
            path: "/voice/realtime?call_id=\(callID)",
            contentType: "application/x-ndjson; charset=utf-8",
            accept: "application/x-ndjson",
            firstBody: admission,
            handlers: handlers
        ) { [weak self] stream in
            guard let self, self.callID == expectedCallID else { return }
            guard let stream else {
                // Turning live calls on reconnects; wait for Muse instead of failing a tap.
                if Date() < self.connectAttemptsUntil, self.phase == .connecting {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        self.openCallStream(
                            admission: admission,
                            handlers: handlers,
                            expectedCallID: expectedCallID
                        )
                    }
                } else {
                    self.end(PalL10n.text("Muse сейчас не подключён"), cause: .connectFailed, notify: false)
                }
                return
            }
            self.withGate { self.gateStream = stream }
            #if os(iOS)
            if self.usingCallKit { self.callKit.reportConnected(callID: self.callID) }
            #endif
            self.timer?.invalidate()
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        }
    }

    private func end(_ reason: String, cause: MuseCallEndCause, notify: Bool = true) {
        guard phase.isActive else { return }
        trace("end_cause=\(cause.rawValue)")
        #if os(iOS)
        pendingWakeCapture = false
        cancelWakeCapture?()
        #endif
        stopProfilerTimer()
        stopMediaPacer()
        remoteHangUpFallback?.cancel()
        remoteHangUpFallback = nil
        timer?.invalidate()
        timer = nil
        let stream = withGate { () -> MuseDuplexStream? in
            let stream = gateStream
            gateStream = nil
            gateMedia = nil
            gateReady = false
            discardWakePhraseLocked()
            #if DEBUG && os(iOS)
            discardInputCanaryLocked("call_ended")
            #endif
            gateEngineRunning = false
            gateInBackground = false
            gateServerHeld = false
            gateMicEpoch &+= 1
            pendingLines.removeAll()
            pendingFrames = 0
            micBuffer.removeAll()
            gatePhaseSpeaking = false
            gateFirstFrameQueued = false
            mediaOutQueue.removeAll()
            mediaMicBuffer48k.removeAll()
            return stream
        }
        pendingVideoJoinCallID = nil
        pendingVideoICE = nil
        adoptedWakeEndpointCallID = nil
        wakeEndpointWarmup.clear()
        videoNetworkStarted = false
        videoEndpointPrefetch.cancel()
        finishStartCueBeforeInput()
        if let media {
            let stats = media.stats
            trace("media_total[transport=\(stats.transport),in=\(stats.bytesIn),audio=\(stats.rtpAudio),audio_empty=\(stats.emptyAudioRTP),video=\(stats.rtpVideo),rtcp=\(stats.rtcp),srtp_errors=\(stats.srtpErrors),decode_errors=\(stats.decodeErrors),late=\(stats.lateAudio),sent=\(stats.audioSent),units=\(stats.videoUnits)]")
            media.close()
            self.media = nil
        }
        trace("video_shown=\(video.framesShown)")
        videoRevealWork?.cancel()
        videoRevealWork = nil
        firstFrameQueued = false
        video.reset()
        let speakerWasMuted = isSpeakerMuted
        hasVideo = false
        isVideoHidden = false
        isSpeakerMuted = false
        videoSize = nil
        videoSubject = nil
        #if os(iOS)
        let cueDuration = speakerWasMuted ? 0 : playCallCue(named: "call_end")
        stopAudio(deferSessionReleaseBy: cueDuration)
        if usingCallKit {
            let endedByUser = cause == .userHangup || cause == .callKitEnd
            let endedCallID = callID
            usingCallKit = false
            callKitAudioActivated = false
            if cueDuration > 0 {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.callKit.endCall(callID: endedCallID, remoteEnded: !endedByUser)
                    MuseAudioSessionCoordinator.shared.release(id: self.audioLeaseID, deactivateIfLast: true)
                    self.callEndReleaseWork = nil
                }
                callEndReleaseWork?.cancel()
                callEndReleaseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + cueDuration + 0.15, execute: work)
            } else {
                callKit.endCall(callID: endedCallID, remoteEnded: !endedByUser)
            }
        }
        #else
        stopAudio()
        if !speakerWasMuted {
            _ = playCallCue(named: "call_end")
        }
        #endif
        ringBuffer.flush()
        heldReplyAudio.removeAll()
        heldReplyAudioBytes = 0
        isVoiceAudible = false
        replyAudioOpen = false
        replyHeard = false
        isUserSpeaking = false
        isAudioInterrupted = false
        isMuseReady = false
        missedSentence = false
        #if os(macOS)
        withGate {
            gateLastMicRMS = 0
            gateLastMicUptime = 0
            gateLastOutRMS = 0
            gateLastOutUptime = 0
        }
        inputAudioLevel = 0
        outputAudioLevel = 0
        #endif
        trace("ended[\(reason)]")
        MuseCallProfiler.shared.stop(reason: "\(cause.rawValue): \(reason)")
        phase = .ended(reason)
        guard notify else { stream?.cancel(); return }
        // The SDK always tells Muse the call is over, even when the stream already broke.
        var body: [String: Any] = [
            "call_id": callID,
            "call_started_at": MuseVoiceTime.rfc3339(startedAt),
            "call_ended_at": MuseVoiceTime.rfc3339(max(Date(), startedAt.addingTimeInterval(0.001)))
        ]
        if let threadID { body["thread_id"] = threadID }
        let endedCallID = callID
        runtime.postJSON(path: "/voice/end-call", fields: body) { [weak self] result in
            let acknowledged: Bool
            if case .success(let response) = result {
                acknowledged = MuseEndCallAcknowledgement.isAcknowledged(
                    status: response.status,
                    body: response.body
                )
            } else {
                acknowledged = false
            }
            if let self, self.callID == endedCallID {
                self.trace(acknowledged ? "end_call=ack" : "end_call=unacknowledged")
            }
            stream?.cancel()
        }
    }

    private func tick() {
        let now = Date()
        #if DEBUG && os(iOS)
        maybeBeginInputCanary()
        if inputCanaryReadyAt != nil {
            let status = withGate { gateInputCanary.status }
            if status != inputCanaryLastLoggedStatus {
                inputCanaryLastLoggedStatus = status
                trace("input_canary_state=\(status)")
            }
        }
        #endif
        if !isMuseReady, phase == .listening, now.timeIntervalSince(startedAt) > Self.readyFallback {
            isMuseReady = true
        }
        let clock = uptime()
        let audioSnap = ringBuffer.snapshot()
        // The media path has no reply events: Muse talks while its audio is audible.
        // Lips move while audible audio is actually playing, as the SDK's mouth follows the voice
        // level, and for a short hold after it so pauses between words do not restart the clip.
        // Muse's quiet background stream between replies no longer counts.
        let talking = audioSnap.audibleSamples > 0 || (audioSnap.lastAudibleReadUptime > 0 && clock - audioSnap.lastAudibleReadUptime < Self.talkingHold)
        if media != nil, phase.isActive, phase != .connecting {
            let spoke = withGate { lastMicSpeech }
            if clock - spoke < 0.5 { lastActivity = now }
        }
        if talking != isVoiceAudible { isVoiceAudible = talking }
        if phase.isActive { advanceCaptions(now) }
        #if os(macOS)
        let levelPair: (mic: Double, out: Double) = withGate {
            let micFresh = (clock - gateLastMicUptime) < 0.25 ? gateLastMicRMS : 0
            let outFresh = (clock - gateLastOutUptime) < 0.28 ? gateLastOutRMS : 0
            return (micFresh, outFresh)
        }
        let normMic = isMuted ? 0 : min(1.0, max(0.0, (levelPair.mic - 120.0) / 2600.0))
        let normOut = isSpeakerMuted ? 0 : min(1.0, max(0.0, (levelPair.out - 120.0) / 2800.0))
        let smoothedMic = inputAudioLevel * 0.45 + normMic * 0.55
        let smoothedOut = outputAudioLevel * 0.45 + normOut * 0.55
        inputAudioLevel = smoothedMic < 0.01 ? 0 : smoothedMic
        outputAudioLevel = smoothedOut < 0.01 ? 0 : smoothedOut
        #endif
        if !talking, !replyAudioOpen { replyHeard = false }
        if now.timeIntervalSince(lastCounters) >= 5 {
            lastCounters = now
            let counts = withGate { () -> String in
                let average = rmsCount > 0 ? Int(rmsSum / Double(rmsCount)) : 0
                let text = "sent=\(micSent),closed=\(micClosed),silenced=\(silenced),rms=\(average),floor=\(Int(noiseFloor)),until=\(Int(max(0, gatePlayingUntil - uptime()) * 1000))"
                micSent = 0
                micClosed = 0
                silenced = 0
                rmsSum = 0
                rmsCount = 0
                return text
            }
            let audioCounts = withGate { () -> (loud: Int, quiet: Int) in
                let pair = (audibleIn, quietIn)
                audibleIn = 0
                quietIn = 0
                return pair
            }
            if let echo = echoProbe.drainMetrics() { trace(echo) }
            trace("mic[\(counts),backlog=\(runtime.outboundBacklog),loud=\(audioCounts.loud),quiet=\(audioCounts.quiet),lead=\(Int(Self.prebuffer * 1000)),gaps=\(audioSnap.underruns),phase=\(MuseDiagnostics.label(phase))]")
        }
        if phase == .connecting, now.timeIntervalSince(startedAt) > Self.readyTimeout {
            end(PalL10n.text("Muse не ответил на звонок"), cause: .readyTimeout)
        } else if now.timeIntervalSince(startedAt) > Self.maxDuration {
            end(PalL10n.text("Разговор завершён по времени"), cause: .overallTimeout)
        } else if phase == .listening, now.timeIntervalSince(lastActivity) > Self.idleTimeout {
            end(PalL10n.format("call.idle_ended_format", Self.idleTimeoutOption.localizedTitle), cause: .idleTimeout)
        } else if phase == .speaking, uptime() > withGate({ gatePlayingUntil }) {
            withGate { gatePhaseSpeaking = false }
            phase = .listening
            if stopRequested && remoteHangUpTurnSettled {
                end(PalL10n.text("Muse завершил разговор"), cause: .serverEnd)
            }
        }
    }

    // MARK: Events from Muse

    private func trace(_ name: String) {
        MuseCallProfiler.shared.event(cat: "call", name: name)
        onTrace?("\(name)@\(Int(Date().timeIntervalSince(startedAt) * 1000))")
    }

    private func handle(_ event: [String: Any], expectedCallID: String) {
        guard phase.isActive, callID == expectedCallID else { return }
        let type = event["type"] as? String ?? ""
        switch type {
        case "hatch.voice.session", "input_audio_buffer.speech_started", "input_audio_buffer.speech_stopped",
             "input_audio_buffer.committed", "conversation.item.input_audio_transcription.completed",
             "hatch.voice.turn_started", "hatch.voice.turn_settled", "response.created", "response.done",
             "hatch.voice.switch_input_hold", "error":
            trace(type.replacingOccurrences(of: "input_audio_buffer.", with: "mic.")
                      .replacingOccurrences(of: "conversation.item.input_audio_transcription.", with: "heard.")
                      .replacingOccurrences(of: "hatch.voice.", with: ""))
            if type == "hatch.voice.turn_started" || type == "response.created" { firstAudioOfTurn = true }
            if type == "error", let error = event["error"] as? [String: Any] {
                trace("error_code=\(MuseDiagnostics.label(error["code"] as? String ?? error["type"] as? String ?? "?"))")
            }
        case "continuous_audio_video.delta", "response.audio.delta", "response.output_audio.delta",
             "response.audio_transcript.delta", "response.output_audio_transcript.delta":
            break
        default:
            // Every other event's type, never its content: the first sentence of a call was being
            // dropped by the server without any event this log knew about.
            trace("event=\(String(type.prefix(64)))")
        }
        let wasHoldingReply = replyIdentityGate.holding
        replyIdentityGate.observe(event)
        if replyIdentityGate.takeFlushRequest() { flushPlayback() }
        if wasHoldingReply && !replyIdentityGate.holding {
            if replyIdentityGate.confirmed {
                withGate { gateFenced = false; gateFenceQuietSince = nil }
                let held = heldReplyAudio
                heldReplyAudio.removeAll()
                heldReplyAudioBytes = 0
                for item in held where replyIdentityGate.audioVerdict(forResponseID: item.responseID) == .play {
                    play(item.data)
                }
            } else {
                heldReplyAudio.removeAll()
                heldReplyAudioBytes = 0
            }
        }
        switch type {
        case "hatch.voice.session":
            guard let identity = MuseVoiceSessionIdentity.validate(
                event: event,
                callID: expectedCallID,
                requestedThreadID: requestedThread,
                existingSessionID: sessionID
            ) else {
                trace("identity_rejected")
                end(PalL10n.text("Muse не смог начать разговор"), cause: .connectFailed)
                return
            }
            sessionID = identity.sessionID
            threadID = identity.threadID
            // Whether Muse put the call in the chat it was asked for, never the IDs themselves.
            trace("thread=" + (threadID == nil ? "none" : (threadID == requestedThread ? "match" : "other")))
            finishStartCueBeforeInput()
            trace("input_ready")
            withGate { gateReady = true }
            lastActivity = Date()
            phase = .listening
            if !Self.greets { isMuseReady = true }
        case "hatch.voice.switch_input_hold":
            guard let held = event["held"] as? Bool else {
                trace("input_hold_invalid")
                end(PalL10n.text("Muse не смог продолжить разговор"), cause: .transportLost)
                return
            }
            withGate {
                gateServerHeld = held
                if held {
                    discardWakePhraseLocked()
                    #if DEBUG && os(iOS)
                    discardInputCanaryLocked("held")
                    #endif
                    gateMicEpoch &+= 1
                    micBuffer.removeAll()
                    pendingLines.removeAll()
                    pendingFrames = 0
                    bargeInFrames = 0
                }
            }
            trace(held ? "input_hold=on" : "input_hold=off")
        case "hatch.voice.input_suppressed":
            isUserSpeaking = false
            missedSentence = true
            missedReset?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.missedSentence = false }
            missedReset = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        case "error":
            let code = (event["error"] as? [String: Any])?["code"] as? String
            if phase == .connecting || code == "session_dead" {
                end(PalL10n.text("Muse не смог начать разговор"), cause: .connectFailed)
            }
        case "input_audio_buffer.speech_started":
            clearModernSubtitle()
            isUserSpeaking = true
            withGate { gateFenced = true; gateFenceQuietSince = nil }
            lastActivity = Date()
            if phase != .speaking { phase = .listening }
        case "input_audio_buffer.speech_stopped", "input_audio_buffer.committed":
            isUserSpeaking = false
        case "conversation.item.input_audio_transcription.completed":
            if let text = event["transcript"] as? String, !text.isEmpty {
                callerBand.receive(text, id: event["item_id"] as? String ?? UUID().uuidString,
                                   done: true, waitForAudio: false, now: Date(), fits: lineFits)
                advanceCaptions(Date())
                heard = text
                onTranscript?(true, text)
            }
        case "response.audio_transcript.done", "response.output_audio_transcript.done":
            let text = ((event["transcript"] as? String) ?? reply).trimmingCharacters(in: .whitespacesAndNewlines)
            if !withGate({ gateFenced }), !text.isEmpty {
                answerBand.receive(text, id: String(audioTurn), done: true, waitForAudio: false, now: Date(), fits: lineFits)
                advanceCaptions(Date())
                onTranscript?(false, text)
            }
        case "hatch.voice.turn_started":
            isMuseReady = true
            missedSentence = false
            if replyIdentityGate.confirmed {
                withGate { gateFenced = false; gateFenceQuietSince = nil }
            }
            reply = ""
            audioTurn += 1
            answerBand = MuseCallBand()
            modernSubtitle.clear()
            lastActivity = Date()
            if phase == .listening { phase = .thinking }
        case "response.audio_transcript.delta", "response.output_audio_transcript.delta":
            if !withGate({ gateFenced }), let delta = event["delta"] as? String {
                reply += delta
                answerBand.receive(reply, id: String(audioTurn), done: false, waitForAudio: false, now: Date(), fits: lineFits)
                advanceCaptions(Date())
            }
        case "response.output_audio.start", "response.created":
            replyAudioOpen = true
        case "response.output_audio.done", "response.done":
            replyAudioOpen = false
            if type == "response.done", stopRequested, replyIdentityGate.allowsTurnSettlement(for: event) {
                notifyServerTurnSettled()
            }
        case "hatch.voice.turn_settled":
            if stopRequested, replyIdentityGate.allowsTurnSettlement(for: event) {
                notifyServerTurnSettled()
            }
        case "conversation.item.added":
            let item = event["item"] as? [String: Any]
            if item?["type"] as? String == "session_control",
               (item?["name"] as? String)?.lowercased() == "stop" {
                stopRequested = true
                if phase != .speaking { end(PalL10n.text("Muse завершил разговор"), cause: .serverEnd) }
            }
        default:
            if let pcm = MuseVoiceEvents.audio(from: event) {
                switch replyIdentityGate.audioVerdict(for: event) {
                case .drop:
                    break
                case .hold:
                    guard heldReplyAudioBytes + pcm.count <= Self.maxHeldReplyAudioBytes else {
                        heldReplyAudio.removeAll()
                        heldReplyAudioBytes = 0
                        trace("reply_audio=hold_overflow")
                        return
                    }
                    let responseID = MuseVoiceReplyIdentityGate.identifier(event["response_id"])
                    heldReplyAudio.append((responseID: responseID, data: pcm))
                    heldReplyAudioBytes += pcm.count
                case .play:
                    if replyIdentityGate.takeFlushRequest() { flushPlayback() }
                    play(pcm)
                }
            }
        }
    }

    // MARK: Audio

    /// Only the startup cue is allowed before the input gate opens. Cut off its
    /// tail if the transport became ready sooner than the sound.
    private func finishStartCueBeforeInput() {
        #if os(iOS)
        if callCuePlayer?.isPlaying == true {
            callCuePlayer?.stop()
            trace("call_start_cue_stopped")
        }
        callCuePlayer = nil
        #endif
    }

    @discardableResult
    private func playCallCue(named resourceName: String) -> TimeInterval {
        guard Self.callSoundsEnabled else { return 0 }
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "wav") else {
            trace("call_cue_missing=\(resourceName)")
            return 0
        }
        #if os(iOS)
        guard let player = try? AVAudioPlayer(contentsOf: url) else {
            trace("call_cue_error=\(resourceName)")
            return 0
        }
        player.volume = 0.85
        player.prepareToPlay()
        callCuePlayer?.stop()
        callCuePlayer = player
        let ok = player.play()
        trace("call_cue=\(resourceName),ok=\(ok)")
        return ok ? player.duration : 0
        #else
        let playOnMain: () -> TimeInterval = { [weak self] in
            guard let self, let sound = NSSound(contentsOf: url, byReference: true) else {
                self?.trace("call_cue_error=\(resourceName)")
                return 0
            }
            sound.volume = 0.85
            self.callCueSound?.stop()
            self.callCueSound = sound
            let ok = sound.play()
            self.trace("call_cue=\(resourceName),ok=\(ok)")
            return ok ? sound.duration : 0
        }
        if Thread.isMainThread {
            return playOnMain()
        } else {
            DispatchQueue.main.async { _ = playOnMain() }
            return 0.7
        }
        #endif
    }

    #if os(iOS)
    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        // Plain play-and-record on the loudspeaker at media volume. The voice modes switch an
        // iPhone to its quieter call volume, and their processing kept Muse's server from hearing
        // the end of speech; the SDK relies on half duplex, not device processing, against echo.
        let options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .palAllowBluetoothHFP]
        if session.category != .playAndRecord || session.mode != .default || session.categoryOptions != options {
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        }
        // Preserve notification banners and incoming-call UI, but ask iOS not to
        // interrupt this recording/playback session for a system alert. A real
        // accepted call or other higher-priority system interruption still wins.
        if previousSystemAlertPreference == nil {
            previousSystemAlertPreference = session.prefersNoInterruptionsFromSystemAlerts
        }
        if !session.prefersNoInterruptionsFromSystemAlerts {
            do {
                try session.setPrefersNoInterruptionsFromSystemAlerts(true)
                trace("system_alert_preference=enabled")
            } catch {
                trace("system_alert_preference_failed=\(MuseDiagnostics.label(error))")
            }
        }
        // Pin to 48 kHz (native hardware & Opus rate, exact 2:1 multiple of 24 kHz) so switching
        // through Shortcuts does not leave AVAudioSession at 44.1 kHz against a 24 kHz engine.
        if abs(session.preferredSampleRate - 48_000) > 1 { try? session.setPreferredSampleRate(48_000) }
        if abs(session.preferredIOBufferDuration - 0.02) > 0.001 { try? session.setPreferredIOBufferDuration(0.02) }
    }

    private func handleCallKitAudioActivated() {
        guard usingCallKit else { return }
        callKitAudioActivated = true
        isAudioInterrupted = false
        trace("callkit=audio_activated")
        guard phase.isActive else { return }
        startAudioEngineFromCallKit()
    }

    private func handleCallKitAudioDeactivated() {
        guard usingCallKit else { return }
        callKitAudioActivated = false
        isAudioInterrupted = true
        trace("callkit=audio_deactivated")
        withGate {
            discardWakePhraseLocked()
            #if DEBUG
            discardInputCanaryLocked("audio_deactivated")
            #endif
            micBuffer.removeAll()
            mediaMicBuffer48k.removeAll()
            mediaOutQueue.removeAll()
            gateEngineRunning = false
        }
        guard engineRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        ringBuffer.flush()
        engine.stop()
        engineRunning = false
    }

    private func startAudioEngineFromCallKit() {
        if engineRunning {
            restartEngine(reason: "callkit_reactivated")
            return
        }
        do {
            try startAudio(activateSession: false)
        } catch {
            trace("callkit_audio_start_failed=\(MuseDiagnostics.label(error))")
        }
    }
    #endif

    private func startAudio(activateSession: Bool = true) throws {
        #if os(iOS)
        if UIApplication.shared.applicationState != .active || AVAudioSession.sharedInstance().recordPermission != .granted {
            invalidateWakePhrase()
        }
        if pendingWakeCapture && !engineRunning {
            pendingWakeCapture = false
            let scope = runtime.wakePhraseRegistration()
            let allowed = UIApplication.shared.applicationState == .active &&
                AVAudioSession.sharedInstance().recordPermission == .granted &&
                scope != nil && Self.currentAudioRouteIDs() == wakeCaptureRoute &&
                withGate { gateWakePhrase.collecting && gateWakePhrase.scope == scope && !gateMuted && !gateShortcutMuted && !gateServerHeld && !gateInBackground }
            if allowed {
                let pcm = finishWakeCapture?() ?? Data()
                let accepted = withGate { gateWakePhrase.append(pcm, now: uptime()) }
                trace("wake_handoff_ms=\(accepted ? pcm.count * 1000 / 96_000 : 0)")
                if accepted && !pcm.isEmpty { trace("wake_handoff_rms=\(Int(Self.rms(pcm)))") }
            } else { cancelWakeCapture?() }
        }
        try MuseAudioSessionCoordinator.shared.acquire(
            id: audioLeaseID,
            kind: .call,
            activate: activateSession,
            configure: { try self.configureAudioSession() }
        )
        if mediaServicesResetObserver == nil {
            mediaServicesResetObserver = NotificationCenter.default.addObserver(
                forName: .museAudioSessionMediaServicesReset, object: nil, queue: .main
            ) { [weak self] _ in
                self?.handleMediaServicesReset()
            }
        }
        isAudioInterrupted = false
        routeToSpeakerIfBuiltIn()
        if routeObserver == nil {
            routeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard let self else { return }
                let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
                if let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                   [.newDeviceAvailable, .oldDeviceUnavailable, .noSuitableRouteForCategory, .routeConfigurationChange].contains(reason) {
                    // The initial CallKit route-configuration notification can describe
                    // the very same ports. Keep startup audio only for that case.
                    let unchangedStartupRoute = reason == .routeConfigurationChange
                        && self.withGate { self.gateWakePhrase.collecting && !self.gateReady }
                        && Self.currentAudioRouteIDs() == self.wakeCaptureRoute
                    if !unchangedStartupRoute {
                        self.invalidateWakePhrase(preserveUnstartedInputCanary: reason == .routeConfigurationChange)
                    }
                }
                self.routeToSpeakerIfBuiltIn()
                self.updateLocalVoiceInterruptPolicy()
                self.traceAudioSnapshot(when: "route_\(reasonRaw)")
            }
        }
        #else
        isAudioInterrupted = false
        #endif
        if !engine.attachedNodes.contains(sourceNode) {
            engine.attach(sourceNode)
            engine.connect(sourceNode, to: engine.mainMixerNode, format: playbackFormat48k)
        }
        #if os(iOS)
        // Use plain Remote IO when using headphones or capturing the screen/audio (QuickTime USB
        // `Valeria` / AirPlay); VoiceProcessingIO drops audio routing to `Valeria` on iOS.
        let wantVoiceProcessing = Self.fullDuplex && !Self.isUsingHeadphones() && !Self.isScreenOrSystemAudioCaptured()
        #else
        let wantVoiceProcessing = Self.fullDuplex
        #endif
        if engine.inputNode.isVoiceProcessingEnabled != wantVoiceProcessing {
            try? engine.inputNode.setVoiceProcessingEnabled(wantVoiceProcessing)
            #if !os(iOS)
            if #available(macOS 14.0, *), wantVoiceProcessing {
                engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(
                    enableAdvancedDucking: false,
                    duckingLevel: .min
                )
            }
            engine.disconnectNodeOutput(sourceNode)
            engine.connect(sourceNode, to: engine.mainMixerNode, format: playbackFormat48k)
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            #endif
        }
        try startEngine()
        // iOS stops the engine when the audio setup changes (a route switch, say) and does not
        // start it again; without this the microphone fell silent for the rest of a call.
        if configurationObserver == nil {
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                self?.traceAudioSnapshot(when: "config_change")
                self?.restartEngine(reason: "configuration")
            }
        }
        #if os(iOS)
        if backgroundObserver == nil {
            backgroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self, self.phase.isActive else { return }
                self.wentBackgroundDuringCall = true
                #if DEBUG
                self.precallCanary.clear(reason: "background")
                #endif
                self.withGate {
                    self.gateInBackground = true; self.discardWakePhraseLocked()
                    #if DEBUG
                    self.discardInputCanaryLocked("background")
                    #endif
                }
                self.traceAudioSnapshot(when: "bg")
            }
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self, self.phase.isActive else { return }
                let returnedFromBackground = self.wentBackgroundDuringCall
                self.wentBackgroundDuringCall = false
                self.withGate { self.gateInBackground = false }
                self.traceAudioSnapshot(when: returnedFromBackground ? "fg_after_bg" : "fg")
                if returnedFromBackground {
                    // iPhones have a built-in earpiece (.builtInReceiver); iOS 15 can drop the
                    // speaker override after switching back from Shortcuts.
                    self.routeToSpeakerIfBuiltIn()
                }
                if !self.engineRunning, (!self.usingCallKit || self.callKitAudioActivated) {
                    self.startAudioEngineFromCallKit()
                } else if returnedFromBackground, self.engineRunning {
                    let currentSR = Int(AVAudioSession.sharedInstance().sampleRate.rounded())
                    if !self.engine.isRunning || (self.engineSampleRate > 0 && currentSR != self.engineSampleRate) {
                        try? self.configureAudioSession()
                        self.restartEngine(reason: currentSR != self.engineSampleRate ? "sr_drift_\(self.engineSampleRate)_to_\(currentSR)" : "foreground_return")
                    }
                }
                // A call that kept showing in Picture in Picture never stopped receiving frames,
                // so its queue is fresh: flushing would throw good frames away for a keyframe wait.
                if returnedFromBackground, !self.video.pictureInPictureActive, let media = self.media {
                    self.video.flushAfterBackground()
                    media.requestKeyframe()
                }
            }
        }
        // Opening another audio app (notably Shortcuts) can temporarily interrupt this session.
        // Keep the call alive and restore the engine when iOS gives the audio route back instead
        // of treating the interruption as a completed call. When CallKit owns the session, only
        // `provider(_:didActivate:)` activates and resumes the audio engine.
        if secondaryAudioHintObserver == nil {
            secondaryAudioHintObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard let self, self.phase.isActive, let raw = notification.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt else { return }
                self.trace("secondary_audio_hint=\(raw)")
                self.traceAudioSnapshot(when: "secondary_audio_hint")
            }
        }
        if interruptionObserver == nil {
            let session = AVAudioSession.sharedInstance()
            interruptionObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification, object: session, queue: .main
            ) { [weak self] notification in
                guard let self,
                      let info = notification.userInfo,
                      let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                switch type {
                case .began:
                    self.isAudioInterrupted = true
                    self.invalidateWakePhrase()
                    let reason = info[AVAudioSessionInterruptionReasonKey] as? UInt
                    self.trace("audio_interruption=began,reason=\(reason.map(String.init) ?? "unknown")")
                    self.traceAudioSnapshot(when: "interruption_began")
                    if !self.usingCallKit {
                        self.withGate {
                            self.micBuffer.removeAll()
                            self.mediaOutQueue.removeAll()
                        }
                    }
                case .ended:
                    let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                    self.trace("audio_interruption=ended_resume_\(options.contains(.shouldResume))")
                    self.traceAudioSnapshot(when: "interruption_ended")
                    guard self.phase.isActive else { return }
                    guard !self.usingCallKit else { return }
                    do {
                        try AVAudioSession.sharedInstance().setActive(true)
                        if self.engineRunning {
                            self.restartEngine(reason: "interruption")
                        } else {
                            try self.startAudio(activateSession: false)
                        }
                    } catch {
                        self.trace("audio_resume_failed=\(MuseDiagnostics.label(error))")
                    }
                @unknown default:
                    break
                }
            }
        }
        routeToSpeakerIfBuiltIn()
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
        trace("route=\(route),volume=\(Int(AVAudioSession.sharedInstance().outputVolume * 100))")
        #endif
        engineRunning = true
        #if os(iOS)
        updateLocalVoiceInterruptPolicy()
        #endif
        ringBuffer.reset()
        underruns = 0
        withGate {
            gateEngineRunning = true
            gatePlayingUntil = 0
            gateMuted = isMuted
            #if os(iOS)
            gateFullDuplex = Self.fullDuplex
            #else
            let vpEnabled = engine.inputNode.isVoiceProcessingEnabled
            gateFullDuplex = Self.fullDuplex && vpEnabled
            gateLocalVoiceInterruptAllowed = gateFullDuplex
            trace("mac_vp=\(vpEnabled),full_duplex=\(gateFullDuplex)")
            #endif
            bargeInFrames = 0
            micBuffer.removeAll()
            mediaMicBuffer48k.removeAll()
            noiseFloor = 120
            floorFrames = 0
            lastSpeech = 0
        }
        trace("audio_engine_ready")
        startPendingVideoICE()
    }

    #if os(iOS)
    /// On a speaker route, Muse may still hear true speech through the normal full-duplex
    /// stream, but a raw RMS measurement must never discard incoming playback locally.
    private func updateLocalVoiceInterruptPolicy() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        let allowed = MuseLocalVoiceInterruption.allowsLocalInterruption(
            outputs: outputs, captured: Self.isScreenOrSystemAudioCaptured()
        )
        withGate {
            gateLocalVoiceInterruptAllowed = allowed
            bargeInFrames = 0
        }
        #if DEBUG
        echoProbe.setEnabled(isVideoCall && Self.fullDuplex && outputs.contains(.builtInSpeaker))
        #endif
        trace("local_voice_interrupt_allowed=\(allowed ? 1 : 0)")
    }

    /// A gadget on a desk is a speakerphone: an iPhone's loudspeaker is used, not its earpiece,
    /// unless headphones or Bluetooth are on.
    private func routeToSpeakerIfBuiltIn() {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map(\.portType)
        guard outputs.contains(.builtInReceiver) || outputs.isEmpty else { return }
        try? session.overrideOutputAudioPort(.speaker)
    }
    #endif

    /// Installs the microphone tap on the input's current format and starts the engine.
    private func startEngine() throws {
        let input = engine.inputNode
        // The hardware's format right now: after a configuration change the old one no longer
        // matches, and a tap on a mismatched format makes AVAudioEngine raise an exception.
        #if os(iOS)
        let format = input.inputFormat(forBus: 0)
        #else
        let inFmt = input.inputFormat(forBus: 0)
        let outFmt = input.outputFormat(forBus: 0)
        let format = (outFmt.sampleRate > 0 && outFmt.channelCount > 0) ? outFmt : inFmt
        trace("mac_fmt in=\(Int(inFmt.sampleRate))/\(inFmt.channelCount)ch out=\(Int(outFmt.sampleRate))/\(outFmt.channelCount)ch vp=\(input.isVoiceProcessingEnabled)")
        #endif
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MuseVoiceCallError.microphoneNotReady }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2_048, format: format) { [weak self] buffer, _ in
            self?.capture(buffer)
        }
        engine.prepare()
        try engine.start()
        #if os(iOS)
        engineSampleRate = Int(AVAudioSession.sharedInstance().sampleRate.rounded())
        #else
        engineSampleRate = Int(format.sampleRate.rounded())
        #endif
    }

    private func restartEngine(reason: String) {
        guard engineRunning, phase.isActive else { return }
        trace("engine_restart=\(reason)")
        invalidateWakePhrase()
        engine.stop()
        // After a configuration change or app switch (e.g. returning from Shortcuts with VoiceProcessingIO)
        // the output format and hardware rate can shift: reconnect sourceNode and mixer cleanly.
        engine.disconnectNodeOutput(sourceNode)
        engine.connect(sourceNode, to: engine.mainMixerNode, format: playbackFormat48k)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        do {
            try startEngine()
            #if os(iOS)
            routeToSpeakerIfBuiltIn()
            #endif
            ringBuffer.flush()
            isVoiceAudible = false
            withGate {
                gatePlayingUntil = 0
                gateEngineRunning = true
            }
        } catch {
            // The microphone is not ready yet; iOS sends another change when it is.
            trace("engine_restart_failed=\(MuseDiagnostics.label(error))")
        }
    }

    private func stopAudio(deferSessionReleaseBy delay: TimeInterval = 0) {
        if let echo = echoProbe.drainMetrics() { trace(echo) }
        echoProbe.setEnabled(false)
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
            self.configurationObserver = nil
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
            self.backgroundObserver = nil
        }
        if let mediaServicesResetObserver {
            NotificationCenter.default.removeObserver(mediaServicesResetObserver)
            self.mediaServicesResetObserver = nil
        }
        wentBackgroundDuringCall = false
        withGate {
            gateInBackground = false
            gateEngineRunning = false
        }
        engineSampleRate = 0
        if engineRunning {
            engine.inputNode.removeTap(onBus: 0)
            ringBuffer.flush()
            engine.stop()
            engineRunning = false
        }
        #if !os(iOS)
        if engine.inputNode.isVoiceProcessingEnabled {
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
        #endif
        #if os(iOS)
        if let secondaryAudioHintObserver {
            NotificationCenter.default.removeObserver(secondaryAudioHintObserver)
            self.secondaryAudioHintObserver = nil
        }
        if let previous = previousSystemAlertPreference {
            previousSystemAlertPreference = nil
            let session = AVAudioSession.sharedInstance()
            if session.prefersNoInterruptionsFromSystemAlerts != previous {
                do {
                    try session.setPrefersNoInterruptionsFromSystemAlerts(previous)
                    trace("system_alert_preference=restored")
                } catch {
                    trace("system_alert_preference_restore_failed=\(MuseDiagnostics.label(error))")
                }
            }
        }
        if delay > 0 {
            let shouldDeactivate = !usingCallKit
            let leaseID = audioLeaseID
            let work = DispatchWorkItem { [weak self] in
                MuseAudioSessionCoordinator.shared.release(id: leaseID, deactivateIfLast: shouldDeactivate)
                self?.callEndReleaseWork = nil
            }
            callEndReleaseWork?.cancel()
            callEndReleaseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.15, execute: work)
        } else {
            MuseAudioSessionCoordinator.shared.release(id: audioLeaseID, deactivateIfLast: !usingCallKit)
        }
        #endif
    }

    #if os(iOS)
    private func handleMediaServicesReset() {
        guard phase.isActive else { return }
        trace("media_services_reset")
        withGate {
            discardWakePhraseLocked()
            #if DEBUG
            discardInputCanaryLocked("media_reset")
            #endif
            micBuffer.removeAll()
            mediaMicBuffer48k.removeAll()
            mediaOutQueue.removeAll()
            gateEngineRunning = false
        }
        if engineRunning {
            engine.inputNode.removeTap(onBus: 0)
            ringBuffer.flush()
            engine.stop()
            engineRunning = false
        }
        do {
            try MuseAudioSessionCoordinator.shared.acquire(
                id: audioLeaseID,
                kind: .call,
                activate: !usingCallKit,
                configure: { try self.configureAudioSession() }
            )
            routeToSpeakerIfBuiltIn()
            if !engine.attachedNodes.contains(sourceNode) {
                engine.attach(sourceNode)
                engine.connect(sourceNode, to: engine.mainMixerNode, format: playbackFormat48k)
            }
            try startEngine()
            trace("media_services_recovered")
        } catch {
            trace("media_services_recovery_failed=\(MuseDiagnostics.label(error))")
        }
    }

    private static func isUsingHeadphones() -> Bool {
        let headphonePorts: Set<AVAudioSession.Port> = [
            .headphones, .headsetMic, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio
        ]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { headphonePorts.contains($0.portType) }
    }

    /// True while the screen or system audio is captured (e.g. QuickTime USB `Valeria`, AirPlay,
    /// or iOS screen recording). `VoiceProcessingIO` is incompatible with `Valeria` and silences
    /// the captured audio track, whereas plain Remote IO (used by native Muse / HatchApp) works.
    private static func isScreenOrSystemAudioCaptured() -> Bool {
        if UIScreen.main.isCaptured { return true }
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { output in
            output.portType == .airPlay
                || output.uid.localizedCaseInsensitiveContains("Valeria")
        }
    }
    #endif

    /// Runs on the audio thread: sends native 48 kHz frames for media calls (zero double-resampling)
    /// or 40 ms 24 kHz frames for realtime voice calls.
    private func capture(_ buffer: AVAudioPCMBuffer) {
        withGate {
            profMicCallbacks += 1
            if buffer.frameLength == 0 { profMicEmptyReads += 1 }
        }
        let startup = withGate { (gateMedia, gateWakePhrase.collecting, gateWakePhraseEpoch) }
        if let media = startup.0 {
            let pcm = resampler48.convert(buffer)
            observeMicPCM(pcm)
            captureForMedia48k(pcm, media: media)
            return
        }
        if startup.1 {
            let pcm48 = resampler48.convert(buffer)
            observeMicPCM(pcm48)
            // The SRTP gate can become ready during conversion. Route this exact sample
            // block either to startup storage or to the newly ready capture path, not both.
            let media = withGate { () -> MuseMediaSession? in
                guard gateWakePhraseEpoch == startup.2 else { return nil }
                if let media = gateMedia { return media }
                guard gateWakePhrase.collecting, !gateReady, gateEngineRunning,
                      !gateMuted, !gateShortcutMuted, !gateServerHeld, !gateInBackground else { return nil }
                if !gateWakePhrase.append(pcm48, now: uptime()) { discardWakePhraseLocked() }
                return nil
            }
            if let media { captureForMedia48k(pcm48, media: media) }
            return
        }
        let pcm = resampler.convert(buffer)
        observeMicPCM(pcm)
        var frames: [Data] = []
        var shouldBargeIn = false
        let capture: (stream: MuseDuplexStream, epoch: UInt64)? = withGate {
            let now = uptime()
            let museSpeaking = now < gatePlayingUntil
            guard let stream = gateStream, MuseVoiceInputGate.isOpen(
                ready: gateReady,
                muted: gateMuted,
                shortcutMuted: gateShortcutMuted,
                serverHeld: gateServerHeld,
                fullDuplex: gateFullDuplex,
                museSpeaking: museSpeaking
            ) else {
                // Audio captured while closed is dropped, never sent late.
                micBuffer.removeAll()
                pendingLines.removeAll()
                pendingFrames = 0
                bargeInFrames = 0
                micClosed += 1
                return nil
            }
            micBuffer.append(pcm)
            while micBuffer.count >= MuseVoiceEvents.frameBytes {
                let frame = micBuffer.prefix(MuseVoiceEvents.frameBytes)
                micBuffer.removeFirst(MuseVoiceEvents.frameBytes)
                let level = Self.rms(frame)
                #if os(macOS)
                gateLastMicRMS = level
                gateLastMicUptime = now
                #endif
                rmsSum += level
                rmsCount += 1
                // The first half second sets the floor; after that it drops at once and rises
                // only on frames that are not speech, so talking never raises it.
                floorFrames += 1
                if floorFrames <= 12 {
                    noiseFloor += (level - noiseFloor) / Double(floorFrames)
                } else if level < noiseFloor {
                    noiseFloor = level
                } else if level < noiseFloor * 3 {
                    noiseFloor += (level - noiseFloor) * 0.02
                }
                if level >= max(12, noiseFloor * 3) { lastSpeech = now } else if now - lastSpeech > 0.4 { silenced += 1 }
                bargeInFrames = MuseLocalVoiceInterruption.nextFrameCount(
                    previous: bargeInFrames, allowed: gateLocalVoiceInterruptAllowed,
                    speaking: museSpeaking, rms: level, threshold: max(Self.audibleRMS * 1.2, noiseFloor * 3.0)
                )
                if bargeInFrames == 4 { shouldBargeIn = true }
                // Raw audio, as the SDK's hands-free call sends it: Muse's server finds the end
                // of speech itself. Levels are only measured for the diagnostics log.
                frames.append(frame)
            }
            micSent += frames.count
            return (stream, gateMicEpoch)
        }
        if shouldBargeIn {
            requestLocalVoiceInterruption()
        }
        guard let capture, !frames.isEmpty else { return }
        let batch: Data? = withGate {
            guard gateMicEpoch == capture.epoch,
                  gateStream === capture.stream,
                  MuseVoiceInputGate.isOpen(
                      ready: gateReady,
                      muted: gateMuted,
                      shortcutMuted: gateShortcutMuted,
                      serverHeld: gateServerHeld,
                      fullDuplex: gateFullDuplex,
                      museSpeaking: uptime() < gatePlayingUntil
                  ) else {
                pendingLines.removeAll()
                pendingFrames = 0
                return nil
            }
            for frame in frames { pendingLines.append(MuseVoiceEvents.appendLine(frame)) }
            pendingFrames += frames.count
            guard pendingFrames >= Self.framesPerMessage else { return nil }
            let batch = pendingLines
            pendingLines = Data()
            pendingFrames = 0
            return batch
        }
        if let batch {
            voiceSendQueue.async { [weak self] in
                guard let self else { return }
                let allowed = self.withGate {
                    self.gateMicEpoch == capture.epoch
                        && self.gateStream === capture.stream
                        && MuseVoiceInputGate.isOpen(
                            ready: self.gateReady,
                            muted: self.gateMuted,
                            shortcutMuted: self.gateShortcutMuted,
                            serverHeld: self.gateServerHeld,
                            fullDuplex: self.gateFullDuplex,
                            museSpeaking: self.uptime() < self.gatePlayingUntil
                        )
                }
                guard allowed else { return }
                capture.stream.send(batch)
            }
        }
    }

    private func observeMicPCM(_ pcm: Data) {
        #if DEBUG
        var observation = MusePCMObservationCounts()
        observation.observe(pcm)
        withGate {
            profMicPCM.empty += observation.empty
            profMicPCM.zeroFilled += observation.zeroFilled
            profMicPCM.nonzero += observation.nonzero
        }
        #endif
    }

    /// The video-call capture path: slices native 48 kHz PCM16 straight into 20 ms (1,920-byte)
    /// Opus packets without downsampling to 24 kHz and upsampling back to 48 kHz.
    private func captureForMedia48k(_ pcm48: Data, media: MuseMediaSession) {
        #if DEBUG && os(iOS)
        echoProbe.microphone(pcm48, now: uptime())
        #endif
        var packets: [Data] = []
        var shouldBargeIn = false
        withGate {
            guard gateMedia === media else { return }
            guard gateReady else {
                mediaMicBuffer48k.removeAll()
                mediaOutQueue.removeAll()
                return
            }
            let now = uptime()
            #if DEBUG && os(iOS)
            gateLastRealMicAt = now
            if (gateInputCanary.status == "sending" || gateInputCanary.status == "queued") && Self.rms(pcm48) >= Self.audibleRMS {
                lastMicSpeech = now
                discardInputCanaryLocked("real_speech")
            }
            #endif
            let museSpeaking = now < gatePlayingUntil
            let open = MuseVoiceInputGate.isOpen(
                ready: gateReady,
                muted: gateMuted,
                shortcutMuted: gateShortcutMuted,
                serverHeld: gateServerHeld,
                fullDuplex: gateFullDuplex,
                museSpeaking: museSpeaking
            )
            if gateWakePhrase.draining {
                if open && !gateInBackground && gateWakePhrase.append(pcm48, now: now) { return }
                discardWakePhraseLocked()
            }
            if !open { micClosed += 1; bargeInFrames = 0 }
            mediaMicBuffer48k.append(open ? pcm48 : Data(count: pcm48.count))
            while mediaMicBuffer48k.count >= Self.mediaPacketBytes48k {
                let packet = Data(mediaMicBuffer48k.prefix(Self.mediaPacketBytes48k))
                mediaMicBuffer48k.removeFirst(Self.mediaPacketBytes48k)
                let level = Self.rms(packet)
                #if os(macOS)
                gateLastMicRMS = level
                gateLastMicUptime = now
                #endif
                rmsSum += level
                rmsCount += 1
                profMicRMSSum += level
                profMicRMSCount += 1
                if level >= Self.audibleRMS { lastMicSpeech = now }
                bargeInFrames = MuseLocalVoiceInterruption.nextFrameCount(
                    previous: bargeInFrames, allowed: open && gateLocalVoiceInterruptAllowed,
                    speaking: museSpeaking, rms: level, threshold: Self.audibleRMS * 1.2
                )
                // 8 × 20 ms on a route eligible for local interruption.
                if bargeInFrames == 8 { shouldBargeIn = true }
                packets.append(packet)
            }
            micSent += packets.count
            profMicSent += packets.count
        }
        if shouldBargeIn {
            requestLocalVoiceInterruption()
        }
        guard !packets.isEmpty else { return }
        withGate {
            mediaOutQueue.append(contentsOf: packets)
            if mediaOutQueue.count > Self.maxBufferedMediaPackets {
                mediaOutQueue.removeFirst(mediaOutQueue.count - Self.maxBufferedMediaPackets)
            }
        }
    }

    private func startMediaPacer() {
        stopMediaPacer()
        let timer = DispatchSource.makeTimerSource(queue: mediaPacerQueue)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(2))
        var interval = MuseWakePhraseBuffer.normalIntervalMS
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let next = self.tickMediaPacer()
            if next != interval, !timer.isCancelled {
                interval = next
                timer.schedule(deadline: .now() + .milliseconds(next), repeating: .milliseconds(next), leeway: .milliseconds(2))
            }
        }
        mediaPacerTimer = timer
        timer.resume()
    }

    private func stopMediaPacer() {
        mediaPacerTimer?.setEventHandler {}
        mediaPacerTimer?.cancel()
        mediaPacerTimer = nil
    }

    private func tickMediaPacer() -> Int {
        let step = withGate { () -> (media: MuseMediaSession, packet: Data, scope: MuseWakePhraseRegistrationScope?, epoch: UInt64, deadline: TimeInterval, interval: Int, synthetic: Bool, last: Bool)? in
            guard gateReady, let media = gateMedia else { return nil }
            if gateWakePhrase.draining {
                let open = MuseVoiceInputGate.isOpen(ready: gateReady, muted: gateMuted,
                    shortcutMuted: gateShortcutMuted, serverHeld: gateServerHeld,
                    fullDuplex: gateFullDuplex, museSpeaking: uptime() < gatePlayingUntil)
                if open, !gateInBackground, gateEngineRunning, let queued = gateWakePhrase.take(now: uptime()) {
                    let level = Self.rms(queued.packet)
                    rmsSum += level
                    rmsCount += 1
                    profMicRMSSum += level
                    profMicRMSCount += 1
                    if level >= Self.audibleRMS { lastMicSpeech = uptime() }
                    micSent += 1
                    profMicSent += 1
                    return (media, queued.packet, queued.scope, gateWakePhraseEpoch, queued.expires,
                            gateWakePhrase.draining ? MuseWakePhraseBuffer.catchUpIntervalMS : MuseWakePhraseBuffer.normalIntervalMS, false, false)
                } else {
                    discardWakePhraseLocked()
                }
            }
            let packet: Data
            if mediaOutQueue.isEmpty {
                profPacerSilence += 1
                packet = Self.silenceMediaFrame48k
            } else {
                packet = mediaOutQueue.removeFirst()
            }
            #if DEBUG && os(iOS)
            let now = uptime()
            if gateInputCanary.status == "sending",
               let synthetic = gateInputCanary.next(eligible: inputCanaryAllowedLocked(now: now),
                    quiet: Self.rms(packet) < Self.audibleRMS, now: now) {
                return (media, synthetic.pcm, synthetic.scope, gateInputCanaryEpoch, synthetic.deadline,
                        MuseWakePhraseBuffer.normalIntervalMS, true, synthetic.last)
            }
            #endif
            return (media, packet, nil, gateWakePhraseEpoch, 0, MuseWakePhraseBuffer.normalIntervalMS, false, false)
        }
        guard let step else { return MuseWakePhraseBuffer.normalIntervalMS }
        #if DEBUG && os(iOS)
        if step.synthetic, let scope = step.scope {
            // Same SRTP/Opus input path and clock as an ordinary mic frame. Revalidate
            // immediately before encoding; no synthetic source ever enters mic buffers.
            step.media.sendAudio(step.packet, authorize: { [weak self] in
                guard let self else { return false }
                let actualScope = self.runtime.wakePhraseRegistration()
                let authorized = self.withGate {
                    guard self.gateInputCanaryEpoch == step.epoch, self.gateMedia === step.media else { return false }
                    let now = self.uptime()
                    let open = actualScope == scope && now < step.deadline
                        && self.gateInputCanary.permits(scope: actualScope, eligible: self.inputCanaryAllowedLocked(now: now),
                            quiet: now - self.lastMicSpeech >= DebugInputMediaCanary.quietSeconds, now: now)
                    if !open { self.discardInputCanaryLocked("interrupted") }
                    return open
                }
                if authorized && step.last {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.withGate({ self.gateInputCanaryEpoch == step.epoch && self.gateMedia === step.media }) else { return }
                        self.trace("input_canary=last_frame_authorized")
                    }
                }
                return authorized
            })
            return step.interval
        }
        #endif
        if let scope = step.scope {
            step.media.sendAudio(step.packet, authorize: { [weak self] in
                guard let self else { return false }
                let matches = self.runtime.wakePhraseRegistration() == scope
                return self.withGate {
                    guard self.gateWakePhraseEpoch == step.epoch, self.gateMedia === step.media else { return false }
                    let open = matches && self.uptime() < step.deadline
                        && self.gateEngineRunning && !self.gateInBackground
                        && MuseVoiceInputGate.isOpen(ready: self.gateReady, muted: self.gateMuted,
                            shortcutMuted: self.gateShortcutMuted, serverHeld: self.gateServerHeld,
                            fullDuplex: self.gateFullDuplex, museSpeaking: self.uptime() < self.gatePlayingUntil)
                    if !open { self.discardWakePhraseLocked() }
                    return open
                }
            })
        } else {
            step.media.sendAudio(step.packet)
        }
        return step.interval
    }

    /// Runs directly on `media.queue` — enqueues H.264 frames straight into `AVSampleBufferDisplayLayer`
    /// without dispatching 24 closures/s to `DispatchQueue.main`. Only the very first frame hops to
    /// main to reveal the video surface and request a confirmation keyframe.
    private func showOnMediaQueue(_ unit: MuseVideoPreparedUnit) {
        let canShow = withGate { gateMedia != nil && (!gateInBackground || video.pictureInPictureActive) }
        guard canShow else { return }
        video.enqueue(unit)
        let shouldReveal: Bool = withGate {
            guard !gateFirstFrameQueued, video.framesShown > 0 else { return false }
            gateFirstFrameQueued = true
            return true
        }
        guard shouldReveal else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.phase.isActive, self.media != nil else { return }
            self.firstFrameQueued = true
            self.trace("video_first")
            let reveal = DispatchWorkItem { [weak self] in
                guard let self, self.phase.isActive, self.media != nil else { return }
                self.hasVideo = true
            }
            self.videoRevealWork = reveal
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, MuseVideoRenderer.delay - 0.05), execute: reveal)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.media?.requestKeyframe() }
        }
    }

    /// Real-time media playback path: runs directly on `media.queue` (off the main thread),
    /// feeding native 48 kHz PCM16 straight into `MuseAudioRingBuffer` for `AVAudioSourceNode`.
    /// Zero downsampling, zero AVAudioPCMBuffer allocations, and zero DispatchQueue.main hops
    /// during speech except once per turn to transition UI state to `.speaking`.
    private func playMediaAudio48k(_ pcm48: Data) {
        let nowUptime = uptime()
        let rms = Self.rms(pcm48)
        let audible = rms >= Self.audibleRMS
        var shouldNotifyMain = false
        var firstPCM = false
        var firstAudible = false
        let allowed: Bool = withGate {
            if !pcm48.isEmpty, !gateFirstIncomingPCM {
                gateFirstIncomingPCM = true
                firstPCM = true
            }
            if profLastPlayUptime > 0 {
                let gapMS = Int((nowUptime - profLastPlayUptime) * 1_000)
                if gapMS > profPlayMaxGapMS { profPlayMaxGapMS = gapMS }
            }
            profLastPlayUptime = nowUptime
            profPlayCallbacks += 1
            #if DEBUG
            profPlayPCM.observe(pcm48)
            #endif
            guard gateEngineRunning, !pcm48.isEmpty else {
                if !pcm48.isEmpty { profPlayEngineDrops += 1 }
                return false
            }
            if gateFenced {
                if audible {
                    gateFenceQuietSince = nil
                    profPlayFencedDrops += 1
                    return false
                }
                let quietSince = gateFenceQuietSince ?? nowUptime
                gateFenceQuietSince = quietSince
                guard nowUptime - quietSince >= 0.5 else {
                    profPlayFencedDrops += 1
                    return false
                }
                gateFenced = false
                gateFenceQuietSince = nil
            }
            if audible {
                audibleIn += 1
                if !gateFirstAudiblePCM { gateFirstAudiblePCM = true; firstAudible = true }
            } else { quietIn += 1 }
            #if os(macOS)
            gateLastOutRMS = rms
            gateLastOutUptime = nowUptime
            #endif
            return true
        }
        if firstPCM { MuseCallProfiler.shared.event(cat: "audio", name: "first_incoming_pcm") }
        if firstAudible { MuseCallProfiler.shared.event(cat: "audio", name: "first_audible_pcm") }
        guard allowed else { return }
        let snap = ringBuffer.enqueuePCM16(pcm48, sampleRate: MuseAudioRingBuffer.sampleRate, audible: audible, keepSilence: false)
        if audible {
            let bufferedSec = Double(snap.bufferedSamples) / Double(MuseAudioRingBuffer.sampleRate)
            let prebufferWait = snap.isPlaying ? 0 : max(0, Self.prebuffer - bufferedSec)
            let until = nowUptime + bufferedSec + prebufferWait + Self.speakerLag + Self.settle
            withGate {
                gatePlayingUntil = until
                // In half-duplex mode, clear any mic audio captured before Muse spoke.
                // In full-duplex mode, keep mic buffers intact so user speech and barge-in work!
                if !gateFullDuplex {
                    micBuffer.removeAll()
                    mediaMicBuffer48k.removeAll()
                }
                if !gatePhaseSpeaking {
                    gatePhaseSpeaking = true
                    shouldNotifyMain = true
                }
            }
            if shouldNotifyMain {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.phase.isActive else { return }
                    if self.firstAudioOfTurn {
                        self.firstAudioOfTurn = false
                        self.trace("reply_audio")
                    }
                    self.replyHeard = true
                    if !self.isMuseReady { self.isMuseReady = true }
                    self.lastActivity = Date()
                    if self.phase != .speaking { self.phase = .speaking }
                }
            }
        }
    }

    /// Legacy realtime voice-only playback path (24 kHz PCM16 from NDJSON events on main queue).
    private func play(_ pcm: Data) {
        let nowUptime = uptime()
        var firstPCM = false
        withGate {
            if !pcm.isEmpty, !gateFirstIncomingPCM {
                gateFirstIncomingPCM = true
                firstPCM = true
            }
            if profLastPlayUptime > 0 {
                let gapMS = Int((nowUptime - profLastPlayUptime) * 1_000)
                if gapMS > profPlayMaxGapMS { profPlayMaxGapMS = gapMS }
            }
            profLastPlayUptime = nowUptime
            profPlayCallbacks += 1
            #if DEBUG
            profPlayPCM.observe(pcm)
            #endif
        }
        if firstPCM { MuseCallProfiler.shared.event(cat: "audio", name: "first_incoming_pcm") }
        guard engineRunning, !pcm.isEmpty else {
            if !pcm.isEmpty { withGate { profPlayEngineDrops += 1 } }
            return
        }
        let rms = Self.rms(pcm)
        let audible = rms >= Self.audibleRMS
        guard !withGate({ gateFenced }) else {
            withGate { profPlayFencedDrops += 1 }
            return
        }
        var firstAudible = false
        withGate {
            if audible {
                audibleIn += 1
                if !gateFirstAudiblePCM { gateFirstAudiblePCM = true; firstAudible = true }
            } else { quietIn += 1 }
            #if os(macOS)
            gateLastOutRMS = rms
            gateLastOutUptime = nowUptime
            #endif
        }
        if firstAudible { MuseCallProfiler.shared.event(cat: "audio", name: "first_audible_pcm") }
        let snap = ringBuffer.enqueuePCM16(pcm, sampleRate: MuseVoiceEvents.sampleRate, audible: audible, keepSilence: replyAudioOpen)
        if audible {
            if firstAudioOfTurn {
                firstAudioOfTurn = false
                trace("reply_audio")
            }
            replyHeard = true
            if !isMuseReady { isMuseReady = true }
            let bufferedSec = Double(snap.bufferedSamples) / Double(MuseAudioRingBuffer.sampleRate)
            let prebufferWait = snap.isPlaying ? 0 : max(0, Self.prebuffer - bufferedSec)
            let until = nowUptime + bufferedSec + prebufferWait + Self.speakerLag + Self.settle
            withGate {
                gatePlayingUntil = until
                gatePhaseSpeaking = true
                if !gateFullDuplex {
                    micBuffer.removeAll()
                }
            }
            lastActivity = Date()
            if phase != .speaking { phase = .speaking }
        }
    }

    private func flushPlayback() {
        ringBuffer.flush()
        isVoiceAudible = false
        replyAudioOpen = false
        replyHeard = false
        withGate {
            gatePlayingUntil = 0
            gatePhaseSpeaking = false
        }
    }

    private static func rms(_ pcm: Data) -> Double {
        let count = pcm.count / 2
        guard count > 0 else { return 0 }
        return pcm.withUnsafeBytes { raw -> Double in
            guard let src = raw.bindMemory(to: Int16.self).baseAddress else { return 0 }
            var floats = [Float](repeating: 0, count: count)
            vDSP_vflt16(src, 1, &floats, 1, vDSP_Length(count))
            var result: Float = 0
            vDSP_rmsqv(floats, 1, &result, vDSP_Length(count))
            return Double(result)
        }
    }

    private func traceAudioSnapshot(when: String) {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let outPorts = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
        let inPorts = session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: "+")
        let sr = Int(session.sampleRate.rounded())
        let ioMS = Int((session.ioBufferDuration * 1_000).rounded())
        #else
        let outPorts = "mac_out"
        let inPorts = "mac_in"
        let sr = engineSampleRate
        let ioMS = 20
        #endif
        let hasEngine = engineRunning && engine.isRunning
        let outSR = hasEngine ? Int(engine.outputNode.outputFormat(forBus: 0).sampleRate.rounded()) : 0
        let inSR = hasEngine ? Int(engine.inputNode.inputFormat(forBus: 0).sampleRate.rounded()) : 0
        let vp = hasEngine && engine.inputNode.isVoiceProcessingEnabled ? 1 : 0
        let audioSnap = ringBuffer.snapshot()
        let unpPackets = audioSnap.bufferedSamples / MuseAudioRingBuffer.packetSamples
        let stats = media?.stats
        let late = stats?.lateAudio ?? 0
        let decErr = stats?.decodeErrors ?? 0
        let srtpErr = stats?.srtpErrors ?? 0
        let q = withGate { mediaOutQueue.count }
        let untilMS = Int(max(0, withGate { gatePlayingUntil } - uptime()) * 1_000)
        trace("aud[\(when),eng=\(engine.isRunning ? 1 : 0),ply=\(audioSnap.isPlaying ? 1 : 0),vp=\(vp),sr=\(sr),in=\(inSR),out=\(outSR),io=\(ioMS),unp=\(unpPackets),und=\(audioSnap.underruns),until=\(untilMS),q=\(q),late=\(late),dec=\(decErr),srtp=\(srtpErr),r=\(outPorts)/\(inPorts)]")
    }

    private func startProfilerTimer() {
        #if DEBUG
        stopProfilerTimer()
        withGate {
            profMicCallbacks = 0
            profMicEmptyReads = 0
            profMicPCM = MusePCMObservationCounts()
            profPlayPCM = MusePCMObservationCounts()
            profPlayEngineDrops = 0
            profPlayFencedDrops = 0
            profMicSent = 0
            profMicRMSSum = 0
            profMicRMSCount = 0
            profPacerSilence = 0
            profPlayCallbacks = 0
            profPlayMaxGapMS = 0
            profLastPlayUptime = 0
        }
        profPrevMediaStats = MuseMediaSession.Stats()
        profPrevFramesShown = 0
        profPrevRenderedSamples = ringBuffer.snapshot().renderedSamples
        profPrevCPUMS = Self.processCPUMS()
        profLastUtilLagMS = -1
        profLastMediaLagMS = -1
        let timer = DispatchSource.makeTimerSource(queue: profilerQueue)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            let firedAt = ProcessInfo.processInfo.systemUptime
            self?.profilerUtilityQueue.async { [weak self] in
                let lag = max(0, Int((ProcessInfo.processInfo.systemUptime - firedAt) * 1_000))
                self?.withGate { self?.profLastUtilLagMS = lag }
            }
            if let mediaQueue = self?.withGate({ self?.gateMedia?.queue }) {
                mediaQueue.async { [weak self] in
                    let lag = max(0, Int((ProcessInfo.processInfo.systemUptime - firedAt) * 1_000))
                    self?.withGate { self?.profLastMediaLagMS = lag }
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.recordProfilerTick(firedAt: firedAt)
            }
        }
        profilerTimer = timer
        timer.resume()
        #endif
    }

    private func stopProfilerTimer() {
        profilerTimer?.cancel()
        profilerTimer = nil
    }

    private func recordProfilerTick(firedAt: TimeInterval) {
        guard phase.isActive else { return }
        let now = uptime()
        let mainLagMS = max(0, Int((now - firedAt) * 1_000))
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let sr = Int(session.sampleRate.rounded())
        let ioMS = Int((session.ioBufferDuration * 1_000).rounded())
        #else
        let sr = engineSampleRate
        let ioMS = 20
        #endif
        let hasEngine = engineRunning && engine.isRunning
        let outSR = hasEngine ? Int(engine.outputNode.outputFormat(forBus: 0).sampleRate.rounded()) : 0
        let inSR = hasEngine ? Int(engine.inputNode.inputFormat(forBus: 0).sampleRate.rounded()) : 0
        let vp = hasEngine && engine.inputNode.isVoiceProcessingEnabled ? 1 : 0
        let audioSnap = ringBuffer.snapshot()
        let ply = audioSnap.isPlaying ? 1 : 0
        let renderDeltaSamples = audioSnap.renderedSamples - profPrevRenderedSamples
        profPrevRenderedSamples = audioSnap.renderedSamples
        let renderDeltaMS = hasEngine ? Int((Double(renderDeltaSamples) / Double(MuseAudioRingBuffer.sampleRate)) * 1_000) : -1
        let renderSR = hasEngine ? MuseAudioRingBuffer.sampleRate : 0

        let gateSnap: (micCB: Int, micSent: Int, micRMS: Int, pacerSil: Int, pacerQ: Int, untilMS: Int, playCB: Int, playMaxGapMS: Int, micEmptyReads: Int, micPCM: MusePCMObservationCounts,
                       playPCM: MusePCMObservationCounts, playEngineDrops: Int, playFencedDrops: Int) = withGate {
            let rms = profMicRMSCount > 0 ? Int(profMicRMSSum / Double(profMicRMSCount)) : 0
            let snap = (
                micCB: profMicCallbacks,
                micSent: profMicSent,
                micRMS: rms,
                pacerSil: profPacerSilence,
                pacerQ: mediaOutQueue.count,
                untilMS: Int(max(0, gatePlayingUntil - now) * 1_000),
                playCB: profPlayCallbacks,
                playMaxGapMS: profPlayMaxGapMS,
                micEmptyReads: profMicEmptyReads,
                micPCM: profMicPCM,
                playPCM: profPlayPCM,
                playEngineDrops: profPlayEngineDrops,
                playFencedDrops: profPlayFencedDrops
            )
            profMicCallbacks = 0
            profMicEmptyReads = 0
            profMicPCM = MusePCMObservationCounts()
            profPlayPCM = MusePCMObservationCounts()
            profPlayEngineDrops = 0
            profPlayFencedDrops = 0
            profMicSent = 0
            profMicRMSSum = 0
            profMicRMSCount = 0
            profPacerSilence = 0
            profPlayCallbacks = 0
            profPlayMaxGapMS = 0
            return snap
        }

        let stats = media?.stats ?? MuseMediaSession.Stats()
        let rtpAudD = stats.rtpAudio - profPrevMediaStats.rtpAudio
        let rtpVidD = stats.rtpVideo - profPrevMediaStats.rtpVideo
        let bytesInD = stats.bytesIn - profPrevMediaStats.bytesIn
        let audSentD = stats.audioSent - profPrevMediaStats.audioSent
        let vidUnitsD = stats.videoUnits - profPrevMediaStats.videoUnits
        let rtcpD = stats.rtcp - profPrevMediaStats.rtcp
        profPrevMediaStats = stats

        let vidShown = video.framesShown
        let vidShownD = vidShown - profPrevFramesShown
        profPrevFramesShown = vidShown

        let mediaAgeMS = media.map { Int(max(0, ProcessInfo.processInfo.systemUptime - $0.lastMediaUptime) * 1_000) } ?? -1
        let bufferedMS = Int((Double(audioSnap.bufferedSamples) / Double(MuseAudioRingBuffer.sampleRate)) * 1_000)
        let cpuNowMS = Self.processCPUMS()
        let cpuDeltaMS = max(0, cpuNowMS - profPrevCPUMS)
        profPrevCPUMS = cpuNowMS
        let queueLags = withGate { (util: profLastUtilLagMS, media: profLastMediaLagMS) }

        #if os(iOS)
        let appStateRaw = UIApplication.shared.applicationState.rawValue
        #else
        let appStateRaw = 0
        #endif
        MuseCallProfiler.shared.tick([
            "phase": MuseDiagnostics.label(phase),
            "bg": wentBackgroundDuringCall ? 1 : 0,
            "app_state": appStateRaw,
            "main_lag_ms": mainLagMS,
            "util_lag_ms": queueLags.util,
            "media_lag_ms": queueLags.media,
            "cpu_ms_d": cpuDeltaMS,
            "eng": engine.isRunning ? 1 : 0,
            "ply": ply,
            "vp": vp,
            "local_voice_interrupt_allowed": withGate { gateLocalVoiceInterruptAllowed ? 1 : 0 },
            "fenced": withGate { gateFenced ? 1 : 0 },
            "mic_muted": withGate { gateMuted ? 1 : 0 },
            "sr": sr,
            "in_sr": inSR,
            "out_sr": outSR,
            "io_ms": ioMS,
            "unp": audioSnap.bufferedSamples / MuseAudioRingBuffer.packetSamples,
            "aud_unp": audioSnap.audibleSamples / MuseAudioRingBuffer.packetSamples,
            "und": audioSnap.underruns,
            "until_ms": gateSnap.untilMS,
            "q_end_ms": bufferedMS,
            "play_cb_d": gateSnap.playCB,
            "play_gap_ms": gateSnap.playMaxGapMS,
            "render_ms_d": renderDeltaMS,
            "render_sr": renderSR,
            "pacer_q": gateSnap.pacerQ,
            "pacer_sil_d": gateSnap.pacerSil,
            "mic_cb_d": gateSnap.micCB,
            "mic_empty_read_d": gateSnap.micEmptyReads,
            "mic_pcm_empty_d": gateSnap.micPCM.empty,
            "mic_pcm_zero_d": gateSnap.micPCM.zeroFilled,
            "mic_pcm_nonzero_d": gateSnap.micPCM.nonzero,
            "play_pcm_empty_d": gateSnap.playPCM.empty,
            "play_pcm_zero_d": gateSnap.playPCM.zeroFilled,
            "play_pcm_nonzero_d": gateSnap.playPCM.nonzero,
            "play_engine_drop_d": gateSnap.playEngineDrops,
            "play_fenced_drop_d": gateSnap.playFencedDrops,
            "mic_sent_d": gateSnap.micSent,
            "mic_rms": gateSnap.micRMS,
            "rtp_aud_d": rtpAudD,
            "rtp_vid_d": rtpVidD,
            "bytes_in_d": bytesInD,
            "aud_sent_d": audSentD,
            "vid_units_d": vidUnitsD,
            "rtcp_d": rtcpD,
            "aud_seq_gaps": stats.audioSeqGaps,
            "max_aud_gap_ms": stats.maxAudioGapMS,
            "late_aud": stats.lateAudio,
            "dec_err": stats.decodeErrors,
            "audio_callback_drop": stats.audioCallbackDrops,
            "rtp_aud_empty": stats.emptyAudioRTP,
            "srtp_err": stats.srtpErrors,
            "media_age_ms": mediaAgeMS,
            "transport": stats.transport,
            "vid_shown_d": vidShownD,
            "vid_ready": video.layer.isReadyForMoreMediaData ? 1 : 0,
            "vid_status": video.layer.status.rawValue,
            "rt_backlog": runtime.outboundBacklog
        ])
    }

    private static func processCPUMS() -> Int {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        let userMS = Int(usage.ru_utime.tv_sec) * 1_000 + Int(usage.ru_utime.tv_usec) / 1_000
        let sysMS = Int(usage.ru_stime.tv_sec) * 1_000 + Int(usage.ru_stime.tv_usec) / 1_000
        return userMS + sysMS
    }

    private func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    @discardableResult
    private func withGate<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

#if os(iOS)
/// Coordinates outgoing Muse calls with iOS CallKit so switching apps (for example, to Shortcuts)
/// keeps the audio session owned by the active system call instead of tearing it down.
final class MuseCallKitCoordinator: NSObject, CXProviderDelegate {
    var onAudioActivated: (() -> Void)?
    var onAudioDeactivated: (() -> Void)?
    var onEndRequested: (() -> Void)?
    var onMuteChanged: ((Bool) -> Void)?

    private let provider: CXProvider
    private let callController = CXCallController()
    private var activeCallID: String?
    private var activeUUID: UUID?
    private var pendingStart: (id: String, onStarted: () -> Void)?

    static func providerConfiguration(appName: String? = nil) -> CXProviderConfiguration {
        _ = appName
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = false
        return config
    }

    override init() {
        provider = CXProvider(configuration: Self.providerConfiguration())
        super.init()
        provider.setDelegate(self, queue: .main)
    }

    deinit {
        provider.invalidate()
    }

    func startOutgoingCall(
        callID: String,
        isVideo: Bool,
        displayName: String,
        onStarted: @escaping () -> Void,
        onFallback: @escaping (Error) -> Void
    ) {
#if targetEnvironment(simulator)
        // iOS Simulator's callservicesd immediately terminates outgoing CallKit calls
        // with CXEndCallAction ~45 ms after start; fall back to direct AVAudioSession.
        DispatchQueue.main.async {
            onFallback(NSError(
                domain: "MuseCallKit",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "CallKit unavailable on simulator"]
            ))
        }
        return
#else
        let uuid = UUID()
        activeCallID = callID
        activeUUID = uuid
        pendingStart = (callID, onStarted)
        let handle = CXHandle(type: .generic, value: displayName.isEmpty ? "Muse" : displayName)
        let action = CXStartCallAction(call: uuid, handle: handle)
        action.isVideo = isVideo
        action.contactIdentifier = displayName.isEmpty ? "Muse" : displayName
        callController.request(CXTransaction(action: action)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, let error else { return }
                if self.activeCallID == callID {
                    self.activeCallID = nil
                    self.activeUUID = nil
                    self.pendingStart = nil
                }
                onFallback(error)
            }
        }
#endif
    }

    func reportConnected(callID: String) {
        guard activeCallID == callID, let uuid = activeUUID else { return }
        provider.reportOutgoingCall(with: uuid, connectedAt: Date())
    }

    func setMuted(_ muted: Bool, callID: String) {
        guard activeCallID == callID, let uuid = activeUUID else { return }
        let action = CXSetMutedCallAction(call: uuid, muted: muted)
        callController.request(CXTransaction(action: action)) { _ in }
    }

    func endCall(callID: String, remoteEnded: Bool) {
        guard activeCallID == callID, let uuid = activeUUID else { return }
        activeCallID = nil
        activeUUID = nil
        pendingStart = nil
        if remoteEnded {
            provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        } else {
            let action = CXEndCallAction(call: uuid)
            callController.request(CXTransaction(action: action)) { [weak self] error in
                if error != nil {
                    self?.provider.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
                }
            }
        }
    }

    func providerDidReset(_ provider: CXProvider) {
        let hadCall = activeUUID != nil
        activeCallID = nil
        activeUUID = nil
        pendingStart = nil
        if hadCall {
            onAudioDeactivated?()
            onEndRequested?()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard activeUUID == action.callUUID else {
            action.fail()
            return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .palAllowBluetoothHFP])
        try? session.setPreferredSampleRate(48_000)
        try? session.setPreferredIOBufferDuration(0.02)
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        action.fulfill()
        if let pending = pendingStart, pending.id == activeCallID {
            pendingStart = nil
            pending.onStarted()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let matches = activeUUID == action.callUUID
        if matches {
            activeCallID = nil
            activeUUID = nil
            pendingStart = nil
        }
        action.fulfill()
        if matches { onEndRequested?() }
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        if activeUUID == action.callUUID {
            onMuteChanged?(action.isMuted)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        onAudioActivated?()
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        onAudioDeactivated?()
    }
}

extension Notification.Name {
    static let museAudioSessionMediaServicesReset = Notification.Name("MuseAudioSessionCoordinator.mediaServicesReset")
    static let museAudioSessionMediaServicesLost = Notification.Name("MuseAudioSessionCoordinator.mediaServicesLost")
    static let museAudioSessionCallLeaseReleased = Notification.Name("MuseAudioSessionCoordinator.callLeaseReleased")
}

/// Centralized AVAudioSession lease coordinator for calls, wake-word listening, and native speech,
/// plus system `mediaServicesWereLost` / `mediaServicesWereReset` recovery signaling.
final class MuseAudioSessionCoordinator {
    enum LeaseKind: Int, Comparable {
        case speech = 1
        case wakeWord = 2
        case call = 3

        static func < (lhs: LeaseKind, rhs: LeaseKind) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    static let shared = MuseAudioSessionCoordinator()

    private let lock = NSLock()
    private var leases: [UUID: LeaseKind] = [:]
    private(set) var mediaServicesLostCount = 0
    private(set) var mediaServicesResetCount = 0
    private var observers: [NSObjectProtocol] = []

    init(notificationCenter: NotificationCenter = .default) {
        observers.append(notificationCenter.addObserver(
            forName: AVAudioSession.mediaServicesWereLostNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.lock.lock()
            self?.mediaServicesLostCount += 1
            self?.lock.unlock()
            notificationCenter.post(name: .museAudioSessionMediaServicesLost, object: nil)
        })
        observers.append(notificationCenter.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.lock.lock()
            self?.mediaServicesResetCount += 1
            self?.lock.unlock()
            notificationCenter.post(name: .museAudioSessionMediaServicesReset, object: nil)
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var activeHighestLease: LeaseKind? {
        lock.lock()
        defer { lock.unlock() }
        return leases.values.max()
    }

    func hasLease(id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return leases[id] != nil
    }

    func canActivate(kind: LeaseKind) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let highest = leases.values.max() else { return true }
        return kind >= highest
    }

    func acquire(
        id: UUID,
        kind: LeaseKind,
        activate: Bool = true,
        configure: () throws -> Void
    ) throws {
        lock.lock()
        let highest = leases.values.max()
        if let highest, kind < highest {
            lock.unlock()
            return
        }
        leases[id] = kind
        lock.unlock()
        try configure()
        if activate {
            try AVAudioSession.sharedInstance().setActive(true)
        }
    }

    func release(id: UUID, deactivateIfLast: Bool = true) {
        lock.lock()
        let removed = leases.removeValue(forKey: id)
        let isEmpty = leases.isEmpty
        let hasCallLeft = leases.values.contains(.call)
        lock.unlock()
        if isEmpty, deactivateIfLast {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
        if removed == .call && !hasCallLeft {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .museAudioSessionCallLeaseReleased, object: nil)
            }
        }
    }
}
#endif

/// Observes PCM blocks without retaining samples or affecting audio delivery.
struct MusePCMObservationCounts {
    var empty = 0
    var zeroFilled = 0
    var nonzero = 0

    mutating func observe(_ pcm: Data) {
        if pcm.isEmpty {
            empty += 1
        } else if pcm.allSatisfy({ $0 == 0 }) {
            zeroFilled += 1
        } else {
            nonzero += 1
        }
    }
}

/// High-resolution per-call NDJSON trace writer (`PalAgainDiagnostics/call-trace.ndjson`)
/// and bounded in-memory RTAI-style timeline inspector with redacted details and opaque correlation IDs.
final class MuseCallProfiler {
    static let shared = MuseCallProfiler()
    static let maxTimelineEvents = 500

    private let lock = NSLock()
    private var active = false
    private var startUptime: TimeInterval = 0
    private var timelineBuffer: [Data] = []
    private let queue = DispatchQueue(label: "MuseGadgetLegacy.callProfilerIO", qos: .utility)
    private var fileHandle: FileHandle?

    private static var traceURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("PalAgainDiagnostics", isDirectory: true)
            .appendingPathComponent("call-trace.ndjson")
    }

    /// Produces a deterministic, non-reversible correlation tag (FNV-1a 32-bit) so logs
    /// correlate turns/sessions without exposing raw server identifiers.
    static func opaqueCorrelationID(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        var hash: UInt32 = 0x811C9DC5
        for byte in raw.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x01000193
        }
        return String(format: "id#%08x", hash)
    }

    static func redact(_ text: String) -> String {
        var sanitized = text
        let patterns = [
            #"mgst_[A-Za-z0-9_-]+"#,
            #"Bearer\s+[A-Za-z0-9._:-]+"#,
            #"(access_token|refresh_token|token)=[^&\s]+"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(sanitized.startIndex..., in: sanitized)
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "[REDACTED]")
            }
        }
        return sanitized
    }

    func start(callID: String, isVideo: Bool, fullDuplex: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let opaqueCall = Self.opaqueCorrelationID(callID) ?? "id#none"
        let iso = ISO8601DateFormatter().string(from: Date())
        let startRecord: [String: Any] = [
            "type": "start",
            "t_ms": 0,
            "ts": iso,
            "corr": opaqueCall,
            "video": isVideo,
            "full_duplex": fullDuplex
        ]
        lock.lock()
        active = true
        startUptime = now
        timelineBuffer.removeAll(keepingCapacity: true)
        appendTimelineLocked(startRecord)
        lock.unlock()

        #if DEBUG
        queue.async { [weak self] in
            guard let self else { return }
            try? self.fileHandle?.close()
            self.fileHandle = nil
            let url = Self.traceURL
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            FileManager.default.createFile(atPath: url.path, contents: nil)
            self.fileHandle = try? FileHandle(forWritingTo: url)
            self.writeLineLocked(startRecord)
        }
        #endif
    }

    func event(cat: String, name: String, detail: String? = nil, correlationID: String? = nil) {
        guard let tMS = elapsedMSIfActive() else { return }
        var record: [String: Any] = [
            "type": "event",
            "t_ms": tMS,
            "cat": cat,
            "name": name
        ]
        if let corr = Self.opaqueCorrelationID(correlationID) {
            record["corr"] = corr
        }
        if let detail, !detail.isEmpty {
            record["detail"] = Self.redact(detail)
        }
        lock.lock()
        appendTimelineLocked(record)
        lock.unlock()
        #if DEBUG
        queue.async { [weak self] in
            self?.writeLineLocked(record)
        }
        #endif
    }

    func tick(_ fields: [String: Any]) {
        guard let tMS = elapsedMSIfActive() else { return }
        var record = fields
        record["type"] = "tick"
        record["t_ms"] = tMS
        lock.lock()
        appendTimelineLocked(record)
        lock.unlock()
        #if DEBUG
        queue.async { [weak self] in
            self?.writeLineLocked(record)
        }
        #endif
    }

    func stop(reason: String) {
        let tMS = elapsedMSIfActive() ?? 0
        let endRecord: [String: Any] = [
            "type": "end",
            "t_ms": tMS,
            "reason": Self.redact(reason)
        ]
        lock.lock()
        active = false
        appendTimelineLocked(endRecord)
        lock.unlock()

        #if DEBUG
        queue.async { [weak self] in
            guard let self else { return }
            self.writeLineLocked(endRecord)
            try? self.fileHandle?.synchronize()
            try? self.fileHandle?.close()
            self.fileHandle = nil
        }
        #endif
    }

    func exportTimelineNDJSON() -> Data {
        lock.lock()
        let lines = timelineBuffer
        lock.unlock()
        var out = Data()
        for line in lines {
            out.append(line)
            out.append(0x0A)
        }
        return out
    }

    private func appendTimelineLocked(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return
        }
        if timelineBuffer.count >= Self.maxTimelineEvents {
            timelineBuffer.removeFirst()
        }
        timelineBuffer.append(data)
    }

    private func elapsedMSIfActive() -> Int? {
        lock.lock()
        let isOn = active
        let started = startUptime
        lock.unlock()
        guard isOn else { return nil }
        return max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1_000))
    }

    private func writeLineLocked(_ object: [String: Any]) {
        guard let handle = fileHandle,
              var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return
        }
        data.append(0x0A)
        handle.write(data)
    }
}

/// Real-time 48 kHz mono Float32 circular jitter buffer fed directly from `media.queue` and
/// drained inside CoreAudio's `AVAudioSourceNode` render callback with zero heap allocations
/// and zero `DispatchQueue.main` involvement.
final class MuseAudioRingBuffer {
    static let sampleRate = 48_000
    static let packetSamples = 960
    static let prebufferSamples = 28_800 // 600 ms
    static let maxBufferedSamples = 96_000 // 2.0 s cap
    private static let capacity = 48_000 * 4 // 4.0 s backing store

    struct Snapshot {
        let bufferedSamples: Int
        let audibleSamples: Int
        let isPlaying: Bool
        let underruns: Int
        let lastAudibleReadUptime: TimeInterval
        let renderedSamples: Int64
    }

    private var lock = os_unfair_lock()
    private let storage: UnsafeMutablePointer<Float>
    private var readIndex = 0
    private var writeIndex = 0
    private var count = 0
    private var audibleSamples = 0
    private var isPlaying = false
    private var speakerMuted = false
    private var underruns = 0
    private var firstBufferedUptime: TimeInterval = 0
    private var lastAudibleReadUptime: TimeInterval = 0
    private var renderedSamples: Int64 = 0

    init() {
        storage = UnsafeMutablePointer<Float>.allocate(capacity: Self.capacity)
        storage.initialize(repeating: 0, count: Self.capacity)
    }

    deinit {
        storage.deinitialize(count: Self.capacity)
        storage.deallocate()
    }

    func setSpeakerMuted(_ muted: Bool) {
        os_unfair_lock_lock(&lock)
        speakerMuted = muted
        os_unfair_lock_unlock(&lock)
    }

    func reset() {
        os_unfair_lock_lock(&lock)
        readIndex = 0
        writeIndex = 0
        count = 0
        audibleSamples = 0
        isPlaying = false
        underruns = 0
        firstBufferedUptime = 0
        lastAudibleReadUptime = 0
        renderedSamples = 0
        os_unfair_lock_unlock(&lock)
    }

    func flush() {
        os_unfair_lock_lock(&lock)
        readIndex = 0
        writeIndex = 0
        count = 0
        audibleSamples = 0
        isPlaying = false
        firstBufferedUptime = 0
        os_unfair_lock_unlock(&lock)
    }

    func snapshot() -> Snapshot {
        os_unfair_lock_lock(&lock)
        let snap = Snapshot(
            bufferedSamples: count,
            audibleSamples: audibleSamples,
            isPlaying: isPlaying,
            underruns: underruns,
            lastAudibleReadUptime: lastAudibleReadUptime,
            renderedSamples: renderedSamples
        )
        os_unfair_lock_unlock(&lock)
        return snap
    }

    @discardableResult
    func enqueuePCM16(_ pcm: Data, sampleRate: Int, audible: Bool, keepSilence: Bool) -> Snapshot {
        let inSamples = pcm.count / 2
        guard inSamples > 0 else { return snapshot() }
        let now = ProcessInfo.processInfo.systemUptime
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        if count == 0 && !isPlaying && !audible && !keepSilence {
            return Snapshot(
                bufferedSamples: count,
                audibleSamples: audibleSamples,
                isPlaying: isPlaying,
                underruns: underruns,
                lastAudibleReadUptime: lastAudibleReadUptime,
                renderedSamples: renderedSamples
            )
        }
        if count == 0 {
            firstBufferedUptime = now
        }

        let outSamples = sampleRate == Self.sampleRate ? inSamples : inSamples * 2
        if count + outSamples > Self.maxBufferedSamples {
            let drop = min(count, (count + outSamples) - Self.maxBufferedSamples)
            readIndex = (readIndex + drop) % Self.capacity
            count -= drop
            audibleSamples = max(0, audibleSamples - drop)
        }

        pcm.withUnsafeBytes { raw in
            guard let srcBase = raw.bindMemory(to: Int16.self).baseAddress else { return }
            var inv: Float = 1.0 / 32_768.0
            if sampleRate == Self.sampleRate {
                let firstChunk = min(inSamples, Self.capacity - writeIndex)
                let dstFirst = storage.advanced(by: writeIndex)
                vDSP_vflt16(srcBase, 1, dstFirst, 1, vDSP_Length(firstChunk))
                vDSP_vsmul(dstFirst, 1, &inv, dstFirst, 1, vDSP_Length(firstChunk))
                let secondChunk = inSamples - firstChunk
                if secondChunk > 0 {
                    vDSP_vflt16(srcBase.advanced(by: firstChunk), 1, storage, 1, vDSP_Length(secondChunk))
                    vDSP_vsmul(storage, 1, &inv, storage, 1, vDSP_Length(secondChunk))
                }
                writeIndex = (writeIndex + inSamples) % Self.capacity
            } else {
                let src = raw.bindMemory(to: Int16.self)
                for index in 0..<inSamples {
                    let current = Float(Int16(littleEndian: src[index])) * inv
                    let next = Float(Int16(littleEndian: src[index + 1 < inSamples ? index + 1 : index])) * inv
                    storage[writeIndex] = current
                    writeIndex += 1
                    if writeIndex == Self.capacity { writeIndex = 0 }
                    storage[writeIndex] = (current + next) * 0.5
                    writeIndex += 1
                    if writeIndex == Self.capacity { writeIndex = 0 }
                }
            }
        }
        count += outSamples
        if audible {
            audibleSamples = count
        }
        if !isPlaying && count >= Self.prebufferSamples {
            isPlaying = true
        }
        return Snapshot(
            bufferedSamples: count,
            audibleSamples: audibleSamples,
            isPlaying: isPlaying,
            underruns: underruns,
            lastAudibleReadUptime: lastAudibleReadUptime,
            renderedSamples: renderedSamples
        )
    }

    /// Real-time CoreAudio render callback: zero heap allocations, zero Objective-C messaging.
    func render(into output: UnsafeMutablePointer<Float>, frameCount: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        os_unfair_lock_lock(&lock)
        renderedSamples += Int64(frameCount)
        if !isPlaying {
            if count > 0 && (count >= Self.prebufferSamples || now - firstBufferedUptime >= 0.6) {
                isPlaying = true
            } else {
                os_unfair_lock_unlock(&lock)
                memset(output, 0, frameCount * MemoryLayout<Float>.stride)
                return
            }
        }
        if count == 0 {
            isPlaying = false
            if lastAudibleReadUptime > 0 && now - lastAudibleReadUptime < 1.0 {
                underruns += 1
            }
            os_unfair_lock_unlock(&lock)
            memset(output, 0, frameCount * MemoryLayout<Float>.stride)
            return
        }

        let toRead = min(frameCount, count)
        let shouldSilence = speakerMuted
        let firstChunk = min(toRead, Self.capacity - readIndex)
        memcpy(output, storage.advanced(by: readIndex), firstChunk * MemoryLayout<Float>.stride)
        let secondChunk = toRead - firstChunk
        if secondChunk > 0 {
            memcpy(output.advanced(by: firstChunk), storage, secondChunk * MemoryLayout<Float>.stride)
        }
        readIndex = (readIndex + toRead) % Self.capacity
        count -= toRead
        if audibleSamples > 0 {
            audibleSamples = max(0, audibleSamples - toRead)
            lastAudibleReadUptime = now
        }
        if toRead < frameCount {
            memset(output.advanced(by: toRead), 0, (frameCount - toRead) * MemoryLayout<Float>.stride)
            isPlaying = false
            if lastAudibleReadUptime > 0 && now - lastAudibleReadUptime < 1.0 {
                underruns += 1
            }
        }
        if shouldSilence {
            memset(output, 0, frameCount * MemoryLayout<Float>.stride)
        }
        os_unfair_lock_unlock(&lock)
    }
}
