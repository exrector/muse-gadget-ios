import AVFoundation
import Combine
import Foundation
import OSLog
import UIKit

struct MuseStartupWakeIntent: Equatable {
    static let lifetime: TimeInterval = 6
    let generation: Int
    let chat: String?
    let expires: TimeInterval
    func matches(generation: Int?, chat: String?, now: TimeInterval) -> Bool {
        generation == self.generation && chat == self.chat && now < expires
    }
}

enum MuseWakeWordPolicy {
    static func shouldListen(
        enabled: Bool,
        foreground: Bool,
        runtimeReady: Bool,
        voiceCallsEnabled: Bool,
        callActive: Bool,
        mainScreenVisible: Bool = true,
        audioInterrupted: Bool = false,
        microphoneMuted: Bool = false
    ) -> Bool {
        enabled && !microphoneMuted && foreground && runtimeReady && voiceCallsEnabled && mainScreenVisible && !callActive && !audioInterrupted
    }
}

/// A RAM-only bridge from confirmed wake detection to CallKit. Like the SDK,
/// hold one second around detection locally so the first post-phrase syllables are
/// not lost to detector smoothing. No audio is releasable before confirmed wake.
final class MusePostWakeCapture {
    // A confirmed cold wake may wait for registration (up to six seconds)
    // and CallKit activation. Keep the short RAM-only bridge alive across both.
    static let lifetime: TimeInterval = MuseStartupWakeIntent.lifetime + 2
    static let prerollSamples = 16_000 // one second, official SDK wakeword_input.py
    static let verificationRingSamples = 48_000 // 3 s, local only
    static let maxSamples = Int(lifetime * 16_000) + verificationRingSamples
    private let lock = NSLock()
    private var deadline: TimeInterval?
    private var samples: [Int16] = []
    private var preroll: [Int16] = []
    private var quietFrames = 0
    private static let quietForHandoffFrames = 4_800 // 300 ms at 16 kHz
    private static let quietRMS: Double = 150 // only schedules handoff; never discards PCM

    var hasSpeechPause: Bool {
        lock.lock(); defer { lock.unlock() }
        return deadline != nil && quietFrames >= Self.quietForHandoffFrames
    }

    // Only mono PCM from the current local detector run. Not persisted, not exposed
    // through any getter; an unconfirmed near miss never arms or exports the ring.
    func appendPreroll(_ pcm: [Int16]) {
        lock.lock(); defer { lock.unlock() }
        guard deadline == nil else { return }
        if pcm.count >= Self.verificationRingSamples { preroll = Array(pcm.suffix(Self.verificationRingSamples)); return }
        preroll.append(contentsOf: pcm)
        if preroll.count > Self.verificationRingSamples { preroll.removeFirst(preroll.count - Self.verificationRingSamples) }
    }

    /// Only the local wake verifier receives this short snapshot, never the transport.
    func verificationSnapshot() -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        guard deadline == nil else { return [] }
        return Array(preroll.suffix(25_600))
    }

    func begin(now: TimeInterval, confirmedPrerollSamples: Int = MusePostWakeCapture.prerollSamples) {
        lock.lock(); defer { lock.unlock() }
        samples = Array(preroll.suffix(min(Self.verificationRingSamples, max(0, confirmedPrerollSamples))))
        quietFrames = 0
        preroll.removeAll(keepingCapacity: true)
        deadline = now + Self.lifetime
    }

    /// Returns true once a real run of captured quiet frames begins. All PCM,
    /// including quiet or very soft speech, remains in the original FIFO.
    @discardableResult func append(_ pcm: [Int16], now: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let deadline else { return false }
        guard now < deadline, pcm.count <= Self.maxSamples - samples.count else {
            self.deadline = nil; samples.removeAll(); quietFrames = 0; return false
        }
        samples.append(contentsOf: pcm)
        guard !pcm.isEmpty else { return false }
        let wasQuiet = quietFrames >= Self.quietForHandoffFrames
        let sum = pcm.reduce(0.0) { acc, value in
            let v = Double(value)
            return acc + v * v
        }
        if sum / Double(pcm.count) < Self.quietRMS * Self.quietRMS {
            quietFrames = min(Self.quietForHandoffFrames, quietFrames + pcm.count)
        } else { quietFrames = 0 }
        return !wasQuiet && quietFrames >= Self.quietForHandoffFrames
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        deadline = nil; samples.removeAll(); preroll.removeAll(); quietFrames = 0
    }

    func take(now: TimeInterval) -> [Int16] {
        lock.lock(); defer { lock.unlock() }
        defer { deadline = nil; samples.removeAll(); preroll.removeAll(); quietFrames = 0 }
        guard let deadline, now < deadline else { return [] }
        return samples
    }
}

/// Two independent checks are needed for a fallback wake: the SDK acoustic
/// near miss and a local ASR transcript starting with the explicit invocation.
enum MuseWakeCandidatePhrase {
    static func matches(_ text: String) -> Bool {
        let tokens = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard tokens.count >= 2 else { return false }
        let first = tokens[0], second = tokens[1]
        if first == "hey" { return ["muse", "mews", "moose"].contains(second) }
        return ["хей", "хэй", "эй"].contains(first) && ["мьюз", "мюз", "мус"].contains(second)
    }
}

/// Runs only on a weak acoustic candidate. No continuous ASR, file writes,
/// transcript output or server calls; the model is loaded lazily, once.
private final class MuseWakeCandidateVerifier {
    private let queue = DispatchQueue(label: "PalAgain.wake.secondary", qos: .userInitiated)
    #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
    private var model: OpaquePointer?
    private var triedLoad = false
    deinit { if let model { tinyasr_free(model) } }
    #endif

    func verify(_ pcm: [Int16], completion: @escaping (Double?, Int) -> Void) {
        queue.async { [self] in
            let start = ProcessInfo.processInfo.systemUptime
            let wakeStart = detect(pcm)
            completion(wakeStart, Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
        }
    }

    private func detect(_ pcm: [Int16]) -> Double? {
        #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
        guard pcm.count >= 8_000 else { return nil }
        if !triedLoad {
            triedLoad = true
            guard let paths = MusePrecallLocalWorker.modelPaths else { return nil }
            var error = [CChar](repeating: 0, count: 1024)
            model = paths.0.withCString { asr in
                paths.1.withCString { vad in tinyasr_load_file(asr, vad, &error, error.count) }
            }
            if let model { tinyasr_set_threads(model, 1) }
        }
        guard let model else { return nil }
        let values = pcm.map { Float($0) / 32768 }
        // The invocation is English, even when the command that follows is Russian.
        for language in ["en", "ru"] {
            var error = [CChar](repeating: 0, count: 1024)
            guard let file = language.withCString({ tinyasr_file_new(model, $0, 4, &error, error.count) }) else { continue }
            var words: [(text: String, start: Double)] = []
            func drain() {
                while let ptr = tinyasr_file_next(file) {
                    if let list = try? JSONSerialization.jsonObject(with: Data(String(cString: ptr).utf8)) as? [[String: Any]] {
                        words.append(contentsOf: list.compactMap { item in
                            guard let text = item["text"] as? String,
                                  let start = (item["start"] as? NSNumber)?.doubleValue else { return nil }
                            return (text, start)
                        })
                    }
                }
            }
            values.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                var offset = 0
                while offset < buffer.count {
                    let count = min(1600, buffer.count - offset)
                    tinyasr_file_push(file, base.advanced(by: offset), count)
                    drain()
                    offset += count
                }
            }
            tinyasr_file_finish(file)
            drain()
            tinyasr_file_free(file)
            if MuseWakeCandidatePhrase.matches(words.map(\.text).joined(separator: " ")),
               let start = words.first?.start, start.isFinite, start >= 0,
               start < Double(pcm.count) / 16_000 { return start }
        }
        #endif
        return nil
    }
}

/// Local final text only. Timestamps use device monotonic time, not wall clock.
struct MusePrecallTextRing {
    struct Word: Equatable {
        let session: UUID
        let start: TimeInterval
        let end: TimeInterval
        let text: String
        let join: Bool
    }
    private(set) var words: [Word] = []
    let seconds: TimeInterval
    let maxBytes: Int
    let maxWords: Int

    init(minutes: Int = 5, maxBytes: Int = 48 * 1024, maxWords: Int = 4096) {
        seconds = minutes == 10 ? 600 : 300
        self.maxBytes = max(0, maxBytes)
        self.maxWords = max(0, maxWords)
    }

    var byteCount: Int { words.reduce(0) { $0 + $1.text.utf8.count + 1 } }

    mutating func update(session: UUID, words incoming: [Word], replace: Bool, now: TimeInterval) {
        guard now.isFinite else { clear(); return }
        if replace { words.removeAll { $0.session == session } }
        let valid = incoming.filter {
            $0.session == session && $0.start.isFinite && $0.end.isFinite &&
            $0.start >= 0 && $0.end >= $0.start && $0.end <= now + 0.5 &&
            $0.end > now - seconds && !$0.text.isEmpty &&
            $0.text.utf8.count <= 512 && $0.text.utf8.count + 1 <= maxBytes
        }
        for word in valid {
            // Deduplicate repeated decoder results, not the same spoken word at a new time.
            if let existing = words.firstIndex(where: {
                $0.session == word.session && $0.start == word.start && $0.end == word.end
            }) {
                words[existing] = word
            } else { words.append(word) }
        }
        words.sort { $0.start < $1.start }
        trim(now: now)
    }

    mutating func trim(now: TimeInterval) {
        guard now.isFinite else { clear(); return }
        words.removeAll { $0.end <= now - seconds || $0.end > now + 0.5 }
        var bytes = byteCount
        var remove = 0
        while remove < words.count && (words.count - remove > maxWords || bytes > maxBytes) {
            bytes -= words[remove].text.utf8.count + 1
            remove += 1
        }
        if remove > 0 { words.removeFirst(remove) }
    }

    mutating func clear() { words.removeAll(keepingCapacity: false) }
}

/// Shared-tap transcription is never allowed to start the wake-word engine or capture a separate stream.
struct MusePrecallLocalGate {
    let enabled: Bool
    let paired: Bool
    let foreground: Bool
    let permitted: Bool
    let muted: Bool
    let heyMuseEnabled: Bool
    let runtimeReady: Bool
    let callsEnabled: Bool
    let interrupted: Bool

    var hardAllowed: Bool {
        enabled && paired && foreground && permitted && !muted && heyMuseEnabled &&
        runtimeReady && callsEnabled && !interrupted
    }

    func mayCollect(mainScreenVisible: Bool, callActive: Bool, sharedTapActive: Bool) -> Bool {
        hardAllowed && mainScreenVisible && !callActive && sharedTapActive
    }
}

/// No logging, disk writes, networking, raw/audio store or exposed transcript API.
final class MusePrecallLocalWorker {
    enum State: String, Equatable {
        case off, unavailable, paused, loading, collecting, frozen, overloaded, failed
    }
    struct Configuration: Equatable {
        let minutes: Int
        let language: String
    }
    struct Status: Equatable {
        let state: State
        let words: Int
    }
    private let queue = DispatchQueue(label: "PalAgain.precall.localASR", qos: .userInitiated)
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var phase: State = .off
    private var settings: Configuration?
    private var ring = MusePrecallTextRing()
    private var frozen: [MusePrecallTextRing.Word] = []
    private var pendingFrames = 0
    private var needsNewSession = false
    private let maxPendingFrames = 16_000 // one second: bounded independently of wake-word inference
    private var expiry: DispatchWorkItem?
    var onStatus: ((Status) -> Void)?
    #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
    private var model: OpaquePointer?
    private var decoder: OpaquePointer?
    private var session = UUID()
    private var origin: TimeInterval?
    private var sessionFrames = 0
    #endif

    static var modelPaths: (String, String)? {
        #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
        if let asr = Bundle.main.url(forResource: "en-ru-uk", withExtension: "tzf"),
           let vad = Bundle.main.url(forResource: "silero_vad", withExtension: "onnx") {
            return (asr.path, vad.path)
        }
        #if DEBUG
        if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let fixtures = cache.appendingPathComponent("PalTinyASRFixtures")
            let asr = fixtures.appendingPathComponent("en-ru-uk.tzf").path
            let vad = fixtures.appendingPathComponent("silero_vad.onnx").path
            if FileManager.default.fileExists(atPath: asr) && FileManager.default.fileExists(atPath: vad) {
                return (asr, vad)
            }
        }
        #endif
        #endif
        return nil
    }

    var isFrozen: Bool { lock.lock(); defer { lock.unlock() }; return phase == .frozen }

    private func publishLocked() {
        let status = Status(state: phase, words: phase == .frozen ? frozen.count : ring.words.count)
        let epoch = generation
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation == epoch
            self.lock.unlock()
            if current { self.onStatus?(status) }
        }
    }

    func start(_ configuration: Configuration) {
        guard let paths = Self.modelPaths else { stop(.unavailable); return }
        lock.lock()
        guard phase != .frozen else { lock.unlock(); return }
        if settings == configuration && [.loading, .collecting, .overloaded, .failed].contains(phase) {
            lock.unlock(); return
        }
        generation &+= 1
        let epoch = generation
        settings = configuration
        ring = MusePrecallTextRing(minutes: configuration.minutes)
        frozen.removeAll(keepingCapacity: false)
        needsNewSession = false
        phase = .loading
        publishLocked()
        lock.unlock()
        queue.async { [weak self] in self?.prepare(paths: paths, configuration: configuration, epoch: epoch) }
    }

    /// Freeze committed text immediately without waiting on inference or finishing the buffered audio.
    /// No transport getter exists in this stage. The snapshot is discarded at call end or expiry.
    func freeze() {
        lock.lock()
        guard phase == .collecting || phase == .overloaded else { lock.unlock(); return }
        generation &+= 1
        let epoch = generation
        ring.trim(now: ProcessInfo.processInfo.systemUptime)
        frozen = ring.words
        ring.clear()
        phase = .frozen
        publishLocked()
        lock.unlock()
        queue.async { [weak self] in self?.releaseDecoder() }
        let event = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let expired = self.generation == epoch && self.phase == .frozen
            self.lock.unlock()
            if expired { self.stop(.paused) }
        }
        expiry?.cancel()
        expiry = event
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: event)
    }

    func stop(_ state: State) {
        expiry?.cancel()
        expiry = nil
        lock.lock()
        if phase == state && settings == nil { lock.unlock(); return }
        generation &+= 1
        settings = nil
        ring.clear()
        frozen.removeAll(keepingCapacity: false)
        needsNewSession = false
        phase = state
        publishLocked()
        lock.unlock()
        queue.async { [weak self] in self?.releaseDecoder() }
    }

    /// Even when no committed words arrive, old words expire while silence is observed.
    func trim() {
        lock.lock(); defer { lock.unlock() }
        guard phase == .collecting || phase == .overloaded else { return }
        let count = ring.words.count
        ring.trim(now: ProcessInfo.processInfo.systemUptime)
        if count != ring.words.count { publishLocked() }
    }

    func captureTicket() -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        return (phase == .collecting || phase == .overloaded) ? generation : nil
    }

    func enqueue(_ pcm: [Int16], endedAt: TimeInterval, ticket: UInt64?) {
        lock.lock()
        guard let ticket, ticket == generation, (phase == .collecting || phase == .overloaded), !pcm.isEmpty else { lock.unlock(); return }
        guard pcm.count <= maxPendingFrames - pendingFrames else {
            needsNewSession = true // Do not bridge a missing audio interval in the decoder.
            if phase != .overloaded { phase = .overloaded; publishLocked() }
            lock.unlock(); return
        }
        let epoch = generation
        let newSession = needsNewSession
        needsNewSession = false
        pendingFrames += pcm.count
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.pendingFrames -= pcm.count
                self.lock.unlock()
            }
            guard self.accepts(epoch) else { return }
            self.process(pcm: pcm, endedAt: endedAt, reset: newSession, epoch: epoch)
        }
    }

    private func accepts(_ epoch: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == epoch && (phase == .collecting || phase == .overloaded)
    }

    private func prepare(paths: (String, String), configuration: Configuration, epoch: UInt64) {
        releaseDecoder()
        lock.lock(); let current = generation == epoch && phase == .loading; lock.unlock()
        guard current else { return }
        #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
        var error = [CChar](repeating: 0, count: 1024)
        model = paths.0.withCString { asr in
            paths.1.withCString { vad in tinyasr_load_file(asr, vad, &error, error.count) }
        }
        if let model { tinyasr_set_threads(model, 1) }
        let ready = startDecoder(language: configuration.language)
        #else
        let ready = false
        #endif
        lock.lock()
        if generation == epoch {
            phase = ready ? .collecting : .failed
            publishLocked()
            lock.unlock()
            if !ready { releaseDecoder() }
        } else {
            lock.unlock()
            releaseDecoder()
        }
    }

    #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
    private func startDecoder(language: String) -> Bool {
        if let decoder { tinyasr_session_free(decoder) }
        decoder = nil
        origin = nil
        session = UUID()
        sessionFrames = 0
        guard let model else { return false }
        var error = [CChar](repeating: 0, count: 1024)
        decoder = language.withCString { tinyasr_session_new(model, $0, nil, 4, 0, &error, error.count) }
        return decoder != nil
    }
    #endif

    private func process(pcm: [Int16], endedAt: TimeInterval, reset: Bool, epoch: UInt64) {
        #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
        lock.lock()
        let language = settings?.language
        lock.unlock()
        guard let language else { return }
        // Bound decoder history too; partial utterances at a gap/rotation are deliberately discarded.
        if reset || sessionFrames >= 16_000 * 120 {
            guard startDecoder(language: language) else {
                lock.lock()
                if generation == epoch { phase = .failed; publishLocked() }
                lock.unlock()
                releaseDecoder()
                return
            }
        }
        guard let decoder else { return }
        if origin == nil { origin = endedAt - Double(pcm.count) / 16_000 }
        guard let origin else { return }
        sessionFrames += pcm.count
        let floats = pcm.map { Float($0) / 32768 }
        let pointer = floats.withUnsafeBufferPointer { tinyasr_session_push(decoder, $0.baseAddress, $0.count) }
        guard let pointer,
              let events = (try? JSONSerialization.jsonObject(with: Data(String(cString: pointer).utf8))) as? [[String: Any]] else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard generation == epoch, phase == .collecting || phase == .overloaded else { return }
        let count = ring.words.count
        for event in events {
            guard let kind = event["type"] as? String, kind == "commit" || kind == "replace" else { continue }
            let items = (event["words"] as? [[String: Any]] ?? []).compactMap { word -> MusePrecallTextRing.Word? in
                guard let text = word["text"] as? String,
                      let start = (word["start"] as? NSNumber)?.doubleValue,
                      let end = (word["end"] as? NSNumber)?.doubleValue else { return nil }
                return .init(session: session, start: origin + start, end: origin + end,
                             text: text, join: word["join"] as? Bool ?? false)
            }
            ring.update(session: session, words: items, replace: kind == "replace", now: now)
        }
        ring.trim(now: now)
        if phase == .overloaded && !needsNewSession { phase = .collecting; publishLocked() }
        else if count != ring.words.count { publishLocked() }
        #endif
    }

    deinit { releaseDecoder() }

    private func releaseDecoder() {
        #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
        if let decoder { tinyasr_session_free(decoder) }
        decoder = nil
        if let model { tinyasr_free(model) }
        model = nil
        origin = nil
        sessionFrames = 0
        #endif
    }
}

private func museWakeWordScoreHook(_ context: UnsafeMutableRawPointer?, _ probability: Float) {
    guard let context else { return }
    Unmanaged<MuseWakeWordService>.fromOpaque(context).takeUnretainedValue().receiveScore(probability)
}

final class MuseWakeWordService: ObservableObject {
    @Published private(set) var status = PalL10n.text("Hey Muse выключен")
    @Published private(set) var isListening = false
    var onWakeWord: (() -> Void)?
    var onWakeCandidate: (() -> Void)?
    var onDiagnostic: ((String) -> Void)?
    @Published private(set) var precallStatus = MusePrecallLocalWorker.Status(state: .off, words: 0)
    private let precallWorker = MusePrecallLocalWorker()
    private var precallEnabled = false
    private var precallConfiguration = MusePrecallLocalWorker.Configuration(minutes: 5, language: "ru")
    private var precallPaired = false
    private var precallFreezePending = false

    private static let logger = Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "hey-muse")

    private var engine = AVAudioEngine()
    private let audioLeaseID = UUID()
    private let processingQueue = DispatchQueue(label: "MuseWakeWordService.processing", qos: .userInitiated)
    private let processingQueueKey = DispatchSpecificKey<UInt8>()
    private var runner: OpaquePointer?
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var tapInstalled = false
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!
    private var enabled = false
    private var microphoneMuted = false
    private var runtimeReady = false
    private var localStartupAllowed = false
    private var voiceCallsEnabled = false
    private var callActive = false
    private var mainScreenVisible = true
    private var foreground = UIApplication.shared.applicationState == .active
    private var audioInterrupted = false
    private var preparingRunner = false
    private var requestingPermission = false
    private var hasDetectedWakeWord = false
    private let postWakeCapture = MusePostWakeCapture()
    private var wakeHandoffActive = false
    private var wakeHandoffID = UUID()
    private var pendingSpeechPause: (() -> Void)?
    private var captureSessionActive = false
    private var observers: [NSObjectProtocol] = []
    private var diagnosticPeakScore: Float = 0
    private var lastCandidateUptime: TimeInterval = -10
    private let secondaryVerifier = MuseWakeCandidateVerifier()
    private var weakScoreRun = 0
    private var secondaryPending = false
    private var lastProcessedWakeUptime: TimeInterval = 0
    private var lastSecondaryUptime: TimeInterval = -10
    private var diagnosticPeakPCM: Int16 = 0
    private var lastDiagnosticAt = Date.distantPast
    private var retryWorkItem: DispatchWorkItem?
    private var retryCount = 0
    private let captureGenerationLock = NSLock()
    private var captureGeneration: UInt64 = 0

    private func nextCaptureGeneration() -> UInt64 {
        captureGenerationLock.lock(); defer { captureGenerationLock.unlock() }
        captureGeneration &+= 1
        return captureGeneration
    }

    private func currentCaptureGeneration() -> UInt64 {
        captureGenerationLock.lock(); defer { captureGenerationLock.unlock() }
        return captureGeneration
    }

    private func isCaptureGeneration(_ generation: UInt64) -> Bool {
        captureGenerationLock.lock(); defer { captureGenerationLock.unlock() }
        return captureGeneration == generation
    }
    private let bufferTimeLock = NSLock()
    private var lastAudioBufferUptime: TimeInterval = 0
    private var watchdogTimer: Timer?

    init() {
        processingQueue.setSpecific(key: processingQueueKey, value: 1)
        precallWorker.onStatus = { [weak self] status in self?.precallStatus = status }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.foreground = false
            self?.refresh()
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.foreground = true
            self?.audioInterrupted = false
            self?.refresh()
        })
        observers.append(center.addObserver(
            forName: .museAudioSessionCallLeaseReleased,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Self.logger.notice("Hey Muse received callLeaseReleased; restarting capture")
            self.audioInterrupted = false
            self.stopCapture()
            self.scheduleRetry(delay: 0.25, resetCounter: true)
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let self, (self.shouldListen || self.wakeHandoffActive), self.engine.isRunning else { return }
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
            self.stopCapture()
            self.scheduleRetry(delay: 0.25, resetCounter: true)
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, note.object as AnyObject? === self.engine, self.shouldListen else { return }
            self.stopCapture()
            self.scheduleRetry(delay: 0.25, resetCounter: true)
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
        }
        engine.stop()
        if captureSessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        let destroyRunner = { [self] in
            if let runner = self.runner {
                ww_runner_destroy(runner)
                self.runner = nil
            }
        }
        if DispatchQueue.getSpecific(key: processingQueueKey) != nil {
            destroyRunner()
        } else {
            processingQueue.sync(execute: destroyRunner)
        }
    }

    func configure(enabled: Bool, runtimeReady: Bool, voiceCallsEnabled: Bool, callActive: Bool, mainScreenVisible: Bool,
                   microphoneMuted: Bool = false, localStartupAllowed: Bool = false,
                   precallEnabled: Bool = false, precallMinutes: Int = 5,
                   precallLanguage: String = "ru", precallPaired: Bool = false) {
        let wasCallActive = self.callActive
        let configuration = MusePrecallLocalWorker.Configuration(minutes: precallMinutes == 10 ? 10 : 5,
                                                                  language: precallLanguage == "en" ? "en" : "ru")
        if configuration != precallConfiguration || (wasCallActive && !callActive) {
            clearPrecallContext()
        }
        self.precallEnabled = precallEnabled
        self.precallConfiguration = configuration
        self.precallPaired = precallPaired
        self.enabled = enabled
        self.microphoneMuted = microphoneMuted
        self.runtimeReady = runtimeReady
        self.localStartupAllowed = localStartupAllowed
        self.voiceCallsEnabled = voiceCallsEnabled
        self.callActive = callActive
        self.mainScreenVisible = mainScreenVisible
        if wasCallActive && !callActive {
            audioInterrupted = false
        }
        refresh()
    }

    private var shouldListen: Bool {
        MuseWakeWordPolicy.shouldListen(
            enabled: enabled,
            foreground: foreground,
            runtimeReady: runtimeReady || localStartupAllowed,
            voiceCallsEnabled: voiceCallsEnabled,
            callActive: callActive,
            mainScreenVisible: mainScreenVisible,
            audioInterrupted: audioInterrupted,
            microphoneMuted: microphoneMuted
        )
    }

    private var precallGate: MusePrecallLocalGate {
        .init(enabled: precallEnabled, paired: precallPaired, foreground: foreground,
              permitted: AVAudioSession.sharedInstance().recordPermission == .granted,
              muted: microphoneMuted, heyMuseEnabled: enabled, runtimeReady: runtimeReady,
              callsEnabled: voiceCallsEnabled, interrupted: audioInterrupted)
    }

    private func refreshPrecallContext() {
        guard precallGate.hardAllowed else {
            precallFreezePending = false
            precallWorker.stop(precallEnabled ? .paused : .off)
            return
        }
        if callActive {
            if !precallWorker.isFrozen { precallWorker.stop(.paused) }
            precallFreezePending = false
            return
        }
        if precallWorker.isFrozen && precallFreezePending { return }
        guard precallGate.mayCollect(mainScreenVisible: mainScreenVisible, callActive: callActive,
                                     sharedTapActive: engine.isRunning && tapInstalled) else {
            precallWorker.stop(.paused); return
        }
        precallWorker.start(precallConfiguration)
    }

    /// Called on main at the explicit local call boundary, before the shared wake tap stops.
    func freezePrecallContextForUserCall() {
        guard precallGate.hardAllowed && mainScreenVisible else { clearPrecallContext(); return }
        precallWorker.freeze()
        precallFreezePending = precallWorker.isFrozen
    }

    /// Clearing also invalidates every queued inference epoch; future allowed capture starts fresh.
    func clearPrecallContext() {
        precallFreezePending = false
        precallWorker.stop(precallEnabled ? .paused : .off)
    }

    private var wakeHandoffAllowed: Bool {
        wakeHandoffActive && callActive && enabled && foreground && (runtimeReady || localStartupAllowed) &&
        voiceCallsEnabled && mainScreenVisible && !microphoneMuted && !audioInterrupted &&
        AVAudioSession.sharedInstance().recordPermission == .granted
    }

    /// The detector may fire while the user is still speaking the command. Leave its
    /// live tap running while JOIN proceeds, and request CallKit on a real speech pause.
    /// Timeout is a fallback for continuous speech/noise, not an added fixed delay.
    func waitForWakeSpeechPause(_ completion: @escaping () -> Void) {
        guard wakeHandoffAllowed, engine.isRunning, !postWakeCapture.hasSpeechPause else { completion(); return }
        let handoffID = wakeHandoffID
        pendingSpeechPause = completion
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self, self.wakeHandoffID == handoffID else { return }
            self.releaseSpeechPause()
        }
    }

    private func releaseSpeechPause() {
        let completion = pendingSpeechPause
        pendingSpeechPause = nil
        completion?()
    }

    /// Stop the wake engine before starting the call engine. One owner of microphone
    /// hardware at a time. The returned audio is still subject to the call's scope gate.
    func finishWakeHandoff() -> Data {
        guard wakeHandoffAllowed else { cancelWakeHandoff(); return Data() }
        stopCapture(preservingWakePCM: true)
        processingQueue.sync {}
        let samples = postWakeCapture.take(now: ProcessInfo.processInfo.systemUptime)
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let dst = buffer.int16ChannelData?[0] else { return Data() }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { dst.update(from: base, count: src.count) }
        }
        return MuseVoiceResampler(sampleRate: 48_000).convert(buffer)
    }

    func cancelWakeHandoff() {
        guard wakeHandoffActive else { postWakeCapture.clear(); return }
        stopCapture()
    }

    private func refresh() {
        refreshPrecallContext()
        if wakeHandoffAllowed { return }
        guard shouldListen else {
            retryWorkItem?.cancel()
            retryWorkItem = nil
            retryCount = 0
            stopCapture()
            status = enabled ? PalL10n.text("Hey Muse приостановлен") : PalL10n.text("Hey Muse выключен")
            if enabled {
                let reason = "blocked[fg=\(foreground),rt=\(runtimeReady),vc=\(voiceCallsEnabled),call=\(callActive),main=\(mainScreenVisible),int=\(audioInterrupted)]"
                Self.logger.notice("Hey Muse not listening: \(reason, privacy: .public)")
            }
            return
        }
        guard !engine.isRunning, !preparingRunner else { return }
        guard !requestingPermission else { return }

        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted:
            prepareRunnerAndCapture()
        case .denied:
            status = PalL10n.text("Нет доступа к микрофону для Hey Muse")
        case .undetermined:
            requestingPermission = true
            status = PalL10n.text("Запрос доступа к микрофону")
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.requestingPermission = false
                    if granted {
                        self.refresh()
                    } else {
                        self.status = PalL10n.text("Нет доступа к микрофону для Hey Muse")
                    }
                }
            }
        @unknown default:
            status = PalL10n.text("Микрофон недоступен")
        }
    }

    private func prepareRunnerAndCapture() {
        preparingRunner = true
        processingQueue.async { [weak self] in
            guard let self else { return }
            if self.runner == nil {
                var config = ww_config_t(
                    model: nil,
                    model_len: 0,
                    sample_rate_hz: 16_000,
                    sensitivity: WW_SENSITIVITY_HIGH,
                    vad: WW_VAD_ENERGY
                )
                self.runner = withUnsafePointer(to: &config) { ww_runner_create($0) }
                if let runner = self.runner {
                    ww_runner_set_score_hook(
                        runner,
                        museWakeWordScoreHook,
                        Unmanaged.passUnretained(self).toOpaque()
                    )
                }
            }
            let ready = self.runner.map { ww_runner_ok($0) } ?? false
            DispatchQueue.main.async {
                self.preparingRunner = false
                guard self.shouldListen else { return }
                guard ready else {
                    Self.logger.error("Hey Muse runner not ready (model failed to load)")
                    self.onDiagnostic?("runner_not_ready")
                    self.status = PalL10n.text("Не удалось загрузить модель Hey Muse")
                    return
                }
                self.startCapture()
            }
        }
    }

    private func startCapture() {
        do {
            guard MuseAudioSessionCoordinator.shared.canActivate(kind: .wakeWord) else {
                // After a call ends, audio lease release / CallKit teardown can take a few seconds.
                Self.logger.notice("Hey Muse waiting for audio lease (retry=\(self.retryCount, privacy: .public))")
                if shouldListen && retryCount < 20 {
                    scheduleRetry(delay: 0.25, resetCounter: false)
                } else if shouldListen {
                    onDiagnostic?("lease_wait_timeout[retries=\(retryCount),lease=\(audioLeaseLabel)]")
                }
                return
            }
            try MuseAudioSessionCoordinator.shared.acquire(id: audioLeaseID, kind: .wakeWord, activate: true) {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .palAllowBluetoothHFP])
                try? session.setPreferredSampleRate(48_000)
                try? session.setPreferredIOBufferDuration(0.02)
            }
            captureSessionActive = true
            // Recreate AVAudioEngine on each capture start so a stale AU graph left over after
            // a call teardown or route switch cannot raise an uncaught Obj-C NSException inside
            // AUGraphNodeBaseV3::CreateRecordingTap (observed on iPhone14,3 / iOS 27.3 after HTTP 404).
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
            engine = AVAudioEngine()

            let input = engine.inputNode
            let hardwareFormat = input.inputFormat(forBus: 0)
            let nodeOutputFormat = input.outputFormat(forBus: 0)
            guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0,
                  nodeOutputFormat.sampleRate > 0, nodeOutputFormat.channelCount > 0 else {
                throw MuseWakeWordAudioError.inputUnavailable
            }
            inputFormat = nil
            converter = nil
            input.removeTap(onBus: 0)
            // Do not ask the input I/O node to adopt its own reported output format. On older
            // devices (observed on iPad7,5 / iPadOS 17.7) AVAudioEngine can report a valid-looking
            // format here but abort inside SetOutputFormat when that same format is supplied to
            // installTap. A nil tap format preserves the hardware format and still delivers it in
            // each AVAudioPCMBuffer; the converter above uses the corresponding reported format.
            let generation = nextCaptureGeneration()
            processingQueue.async { [weak self] in
                guard let self, self.isCaptureGeneration(generation), let runner = self.runner else { return }
                self.hasDetectedWakeWord = false
                self.weakScoreRun = 0
                self.secondaryPending = false
                self.postWakeCapture.clear()
                ww_runner_reset(runner)
                ww_runner_set_listening(runner, true)
            }
            input.installTap(onBus: 0, bufferSize: 1_024, format: nil) { [weak self] buffer, _ in
                self?.process(buffer, generation: generation)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            isListening = true
            refreshPrecallContext()
            retryCount = 0
            retryWorkItem?.cancel()
            setLastAudioBufferUptime(ProcessInfo.processInfo.systemUptime)
            startWatchdog()
            retryWorkItem = nil
            status = PalL10n.text("Hey Muse слушает локально")
            let info = "listening[sr=\(Int(hardwareFormat.sampleRate)),ch=\(hardwareFormat.channelCount)]"
            Self.logger.notice("Hey Muse \(info, privacy: .public)")
            onDiagnostic?(info)
        } catch {
            let session = AVAudioSession.sharedInstance()
            let sr = Int(engine.inputNode.inputFormat(forBus: 0).sampleRate)
            let inputs = session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: "+")
            let outputs = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
            let cat = session.category.rawValue
            let mode = session.mode.rawValue
            let other = session.isOtherAudioPlaying ? 1 : 0
            let diag = "capture_error:\(error.localizedDescription)[sr=\(sr),in=\(inputs),out=\(outputs),cat=\(cat),mode=\(mode),lease=\(audioLeaseLabel),other=\(other)]"
            Self.logger.error("\(diag, privacy: .public)")
            onDiagnostic?(diag)
            stopCapture()
            if shouldListen && retryCount < 6 {
                let delay = retryCount < 4 ? 0.4 : 1.5
                scheduleRetry(delay: delay, resetCounter: false)
            } else {
                status = PalL10n.text("Не удалось запустить Hey Muse")
            }
        }
    }

    private func scheduleRetry(delay: TimeInterval, resetCounter: Bool) {
        retryWorkItem?.cancel()
        if resetCounter { retryCount = 0 }
        retryCount += 1
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.shouldListen else { return }
            self.refresh()
        }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func process(_ input: AVAudioPCMBuffer, generation: UInt64) {
        guard isCaptureGeneration(generation) else { return }
        let precallTicket = precallWorker.captureTicket()
        let endedAt = ProcessInfo.processInfo.systemUptime
        setLastAudioBufferUptime(endedAt)
        let format = input.format
        if inputFormat?.isEqual(format) != true {
            inputFormat = format
            converter = AVAudioConverter(from: format, to: outputFormat)
        }
        guard let converter, let inputFormat,
              let output = AVAudioPCMBuffer(
                pcmFormat: outputFormat,
                frameCapacity: AVAudioFrameCount(
                    ceil(Double(input.frameLength) * outputFormat.sampleRate / inputFormat.sampleRate) + 32
                )
              ) else { return }
        var suppliedInput = false
        var conversionError: NSError?
        let result = converter.convert(to: output, error: &conversionError) { _, status in
            guard !suppliedInput else {
                status.pointee = .noDataNow
                return nil
            }
            suppliedInput = true
            status.pointee = .haveData
            return input
        }
        guard result != .error, conversionError == nil,
              output.frameLength > 0,
              let samples = output.int16ChannelData?.pointee else {
            if result == .error {
                DispatchQueue.main.async { [weak self] in
                    self?.status = PalL10n.text("Ошибка обработки аудио Hey Muse")
                }
            }
            return
        }

        let pcm = Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
        processingQueue.async { [weak self] in
            guard let self, self.isCaptureGeneration(generation), let runner = self.runner else { return }
            self.lastProcessedWakeUptime = endedAt
            if self.hasDetectedWakeWord {
                if self.postWakeCapture.append(pcm, now: endedAt) {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isCaptureGeneration(generation), self.postWakeCapture.hasSpeechPause else { return }
                        self.releaseSpeechPause()
                    }
                }
                return
            }
            self.postWakeCapture.appendPreroll(pcm)
            self.diagnosticPeakPCM = max(
                self.diagnosticPeakPCM,
                pcm.reduce(Int16(0)) { current, sample in
                    max(current, Int16(clamping: abs(Int32(sample))))
                }
            )
            let event = pcm.withUnsafeBufferPointer { buffer in
                ww_runner_feed(runner, buffer.baseAddress, buffer.count)
            }
            self.publishDiagnosticIfNeeded()
            guard event == WW_EVENT_WAKE else {
                // Only the already-converted local PCM; never block wake detection on recognition.
                self.precallWorker.enqueue(pcm, endedAt: endedAt, ticket: precallTicket)
                return
            }
            self.confirmWake(generation: generation, now: endedAt, sampleRate: Int(inputFormat.sampleRate),
                             score: self.diagnosticPeakScore, source: "sdk")
        }
    }

    /// Both paths converge on the same confirmed-wake state and call admission.
    /// Called only on the detector queue.
    private func confirmWake(generation: UInt64, now: TimeInterval, sampleRate: Int, score: Float,
                             source: String, prerollCount: Int = MusePostWakeCapture.prerollSamples) {
        guard isCaptureGeneration(generation), !hasDetectedWakeWord else { return }
        hasDetectedWakeWord = true
        secondaryPending = false
        postWakeCapture.begin(now: now, confirmedPrerollSamples: prerollCount)
        DispatchQueue.main.async {
            guard self.isCaptureGeneration(generation) else { return }
            guard self.shouldListen else { self.postWakeCapture.clear(); return }
            self.onDiagnostic?(String(format: "detected[sr=%d,score=%.3f,source=%@]", sampleRate, score, source))
            self.freezePrecallContextForUserCall()
            self.callActive = true
            self.wakeHandoffActive = MuseVoiceCall.usesMedia
            self.wakeHandoffID = UUID()
            let handoffID = self.wakeHandoffID
            self.refresh()
            if self.wakeHandoffActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + MusePostWakeCapture.lifetime) { [weak self] in
                    guard let self, self.wakeHandoffActive, self.wakeHandoffID == handoffID else { return }
                    self.cancelWakeHandoff()
                }
            }
            self.onWakeWord?()
        }
    }

    private func scheduleSecondaryVerification(candidateAt: TimeInterval) {
        let generation = currentCaptureGeneration()
        secondaryPending = true
        lastSecondaryUptime = candidateAt
        processingQueue.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self, self.isCaptureGeneration(generation), !self.hasDetectedWakeWord, self.secondaryPending else { return }
            let pcm = self.postWakeCapture.verificationSnapshot()
            let clipStart = self.lastProcessedWakeUptime - Double(pcm.count) / 16_000
            self.secondaryVerifier.verify(pcm) { [weak self] wakeStart, elapsed in
                guard let self else { return }
                self.processingQueue.async {
                    guard self.isCaptureGeneration(generation), !self.hasDetectedWakeWord, self.secondaryPending else { return }
                    self.secondaryPending = false
                    let now = ProcessInfo.processInfo.systemUptime
                    // A late result may not wake a new conversation or reuse stale audio.
                    let age = now - candidateAt
                    let available = wakeStart.map { self.lastProcessedWakeUptime - (clipStart + $0 - 0.08) }
                    let valid = age <= 1.8 && available.map {
                        $0 > 0 && $0 <= Double(MusePostWakeCapture.verificationRingSamples) / 16_000
                    } == true
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isCaptureGeneration(generation) else { return }
                        self.onDiagnostic?("secondary_wake[matched=\(valid ? 1 : 0),ms=\(elapsed)]")
                    }
                    guard valid, let available else { return }
                    let count = min(MusePostWakeCapture.verificationRingSamples, Int(available * 16_000))
                    self.confirmWake(generation: generation, now: now, sampleRate: 16_000,
                                     score: 0, source: "local_verifier", prerollCount: count)
                }
            }
        }
    }

    fileprivate func receiveScore(_ probability: Float) {
        diagnosticPeakScore = max(diagnosticPeakScore, probability)
        // SDK HIGH uses the mean of five 30 ms scores >0.13. A raw 0.70 is not
        // necessarily early. Treat 0.20 as an experimental *warmup* candidate only.
        let now = ProcessInfo.processInfo.systemUptime
        if probability >= 0.055 { weakScoreRun += 1 } else { weakScoreRun = 0 }
        #if PAL_TINYASR_PROBE || PAL_TINYASR_CONTEXT
        if weakScoreRun >= 2, probability < 0.20, !hasDetectedWakeWord,
           !secondaryPending, now - lastSecondaryUptime >= 3 {
            scheduleSecondaryVerification(candidateAt: now)
        }
        #endif
        if probability >= 0.20, now - lastCandidateUptime >= 3 {
            lastCandidateUptime = now
            DispatchQueue.main.async { [weak self] in
                guard let self, self.shouldListen else { return }
                self.onWakeCandidate?()
            }
        }
    }

    private func publishDiagnosticIfNeeded() {
        let now = Date()
        let isNearMiss = diagnosticPeakScore >= 0.05
        guard isNearMiss || now.timeIntervalSince(lastDiagnosticAt) >= 300 else { return }
        lastDiagnosticAt = now
        let detail = String(format: "pcm_peak=%d,score=%.3f", diagnosticPeakPCM, diagnosticPeakScore)
        diagnosticPeakPCM = 0
        diagnosticPeakScore = 0
        DispatchQueue.main.async { [weak self] in self?.onDiagnostic?(detail) }
    }

    private func setLastAudioBufferUptime(_ value: TimeInterval) {
        bufferTimeLock.lock()
        lastAudioBufferUptime = value
        bufferTimeLock.unlock()
    }

    private func getLastAudioBufferUptime() -> TimeInterval {
        bufferTimeLock.lock()
        defer { bufferTimeLock.unlock() }
        return lastAudioBufferUptime
    }

    var isActivelyReceivingAudio: Bool {
        guard isListening, engine.isRunning else { return false }
        let last = getLastAudioBufferUptime()
        guard last > 0 else { return false }
        return (ProcessInfo.processInfo.systemUptime - last) <= 2.5
    }

    private var audioLeaseLabel: String {
        switch MuseAudioSessionCoordinator.shared.activeHighestLease {
        case .call: return "call"
        case .wakeWord: return "wakeWord"
        case .speech: return "speech"
        case nil: return "none"
        }
    }

    private func startWatchdog() {
        watchdogTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.isListening, self.shouldListen else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.refreshPrecallContext()
            self.precallWorker.trim()
            let silentFor = now - self.getLastAudioBufferUptime()
            if !self.engine.isRunning || silentFor > 2.5 {
                let running = self.engine.isRunning
                let msg = String(format: "watchdog_restart[eng=%d,silent=%.1f,lease=%@]", running ? 1 : 0, silentFor, self.audioLeaseLabel)
                Self.logger.notice("Hey Muse \(msg, privacy: .public)")
                self.onDiagnostic?(msg)
                self.stopCapture()
                self.scheduleRetry(delay: 0.25, resetCounter: true)
            }
        }
        watchdogTimer = timer
    }

    private func stopCapture(preservingWakePCM: Bool = false) {
        wakeHandoffActive = false
        let pause = pendingSpeechPause
        pendingSpeechPause = nil
        if let pause { DispatchQueue.main.async(execute: pause) }
        let stoppedGeneration = preservingWakePCM ? nil : nextCaptureGeneration()
        if !preservingWakePCM { postWakeCapture.clear() }
        // Preserve only a deliberately frozen local-call snapshot. Any ordinary tap loss clears.
        if !precallWorker.isFrozen || !precallGate.hardAllowed {
            precallWorker.stop(precallEnabled ? .paused : .off)
        }
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        isListening = false
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning {
            engine.stop()
        }
        engine = AVAudioEngine()
        converter = nil
        inputFormat = nil
        if captureSessionActive {
            captureSessionActive = false
            // Do not deactivate AVAudioSession when handing straight off to a live call.
            MuseAudioSessionCoordinator.shared.release(id: audioLeaseID, deactivateIfLast: !callActive)
        }
        if preservingWakePCM { processingQueue.sync {} }
        let generation = stoppedGeneration ?? nextCaptureGeneration()
        processingQueue.async { [weak self] in
            guard let self, self.isCaptureGeneration(generation), let runner = self.runner else { return }
            ww_runner_set_listening(runner, false)
            ww_runner_reset(runner)
            self.hasDetectedWakeWord = false
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            Self.logger.notice("Hey Muse interruption began (callActive=\(self.callActive, privacy: .public))")
            guard !callActive || wakeHandoffActive else { return }
            audioInterrupted = true
            stopCapture()
            status = PalL10n.text("Hey Muse приостановлен аудиопрерыванием")
        case .ended:
            Self.logger.notice("Hey Muse interruption ended")
            audioInterrupted = false
            refresh()
        @unknown default:
            break
        }
    }
}

extension AVAudioSession.CategoryOptions {
    /// Stable bitmask (0x4) for Bluetooth HFP (`allowBluetooth` in iOS 15–18 SDK, renamed
    /// `allowBluetoothHFP` in iOS 26+ SDK) so both Xcode 16 CI and newer Xcode Cloud build cleanly.
    static let palAllowBluetoothHFP = AVAudioSession.CategoryOptions(rawValue: 1 << 2)
}

private enum MuseWakeWordAudioError: Error {
    case inputUnavailable
}
