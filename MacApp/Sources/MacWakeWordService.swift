import AppKit
import AVFoundation
import Foundation

enum PalWakeWordSensitivity: String, CaseIterable, Identifiable {
    case automatic
    case low
    case `default`
    case high

    var id: String { rawValue }

    var cValue: ww_sensitivity_t {
        switch self {
        case .low: return WW_SENSITIVITY_LOW
        case .automatic, .default: return WW_SENSITIVITY_DEFAULT
        case .high: return WW_SENSITIVITY_HIGH
        }
    }

    var title: String { PalL10n.text("mac.wakeword.sensitivity.\(rawValue)") }
    var hint: String { PalL10n.text("mac.wakeword.sensitivity.\(rawValue).hint") }
}

// Local to the 16 kHz wake-word stream. Keep the SDK decision threshold fixed.
// Estimate background slowly, boost only above it and limit peaks before Int16 conversion.
struct WakeInputLevel {
    private var floorRMS = 80.0
    private(set) var gain = 1.0

    mutating func apply(_ samples: UnsafeMutablePointer<Int16>, count: Int) {
        guard count > 0 else { return }
        var power = 0.0, peak = 0.0
        for i in 0..<count {
            let x = Double(samples[i])
            power += x * x
            peak = max(peak, abs(x))
        }
        let rms = sqrt(power / Double(count))
        let seconds = Double(count) / 16_000
        floorRMS += (rms - floorRMS) * (1 - exp(-seconds / (rms < floorRMS ? 0.15 : 3)))
        let target = rms > max(100, floorRMS * 2.5) ? min(4, max(1, 2400 / rms)) : 1
        let start = gain
        gain += (target - gain) * (1 - exp(-seconds / (target > gain ? 0.04 : 0.12)))
        let limit = max(1, 30_000 / max(1, peak))
        gain = min(gain, limit)
        guard max(start, gain) > 1.001 else { return }
        for i in 0..<count {
            let factor = start + (gain - start) * Double(i + 1) / Double(count)
            samples[i] = Int16(Double(samples[i]) * min(limit, factor))
        }
    }
}

/// Локальный сервис голосовой активации «Hey Muse» для macOS на базе официальной
/// модели `hey_muse.pte` и C-раннера `ww_runner` из Muse Gadget SDK.
/// Слушает микрофон только когда включён, гаджет в сети и не идёт активный звонок.
final class MacWakeWordService: ObservableObject {
    @Published private(set) var isListening = false

    var onWakeWord: (() -> Void)?
    var onLog: ((String) -> Void)?

    private var engine = AVAudioEngine()
    private let processingQueue = DispatchQueue(label: "PalMacAgain.heyMuse", qos: .userInitiated)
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
    private var runtimeReady = false
    private var callActive = false
    private var sleeping = false
    private var preparingRunner = false
    private var hasDetectedWakeWord = false
    private var sensitivity: PalWakeWordSensitivity = .automatic
    // Runner mode and gain are confined to processingQueue.
    private var activeGeneration: Int?
    private var runnerMode: PalWakeWordSensitivity?
    private var level = WakeInputLevel()
    private var generation = 0
    private var retryCount = 0
    private var retryWorkItem: DispatchWorkItem?
    private let bufferTimeLock = NSLock()
    private var lastAudioBufferUptime: TimeInterval = 0
    private var watchdogTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = true
            self?.refresh()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.refresh()
            }
        })
    }

    deinit {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        stopCapture()
        let runner = self.runner
        self.runner = nil
        if let runner {
            processingQueue.async {
                ww_runner_destroy(runner)
            }
        }
    }

    func update(enabled: Bool, runtimeReady: Bool, callActive: Bool, sensitivity: PalWakeWordSensitivity? = nil) {
        let sensitivityChanged = (sensitivity != nil && sensitivity != self.sensitivity)
        if let sensitivity { self.sensitivity = sensitivity }
        self.enabled = enabled
        self.runtimeReady = runtimeReady
        self.callActive = callActive
        if sensitivityChanged { stopCapture() }
        refresh()
    }

    private var shouldListen: Bool {
        enabled && runtimeReady && !callActive && !sleeping
    }

    private func refresh() {
        guard shouldListen else {
            stopCapture()
            return
        }
        guard !tapInstalled, !preparingRunner else { return }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            prepareRunnerAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.refresh()
                    } else {
                        self.onLog?("Нет доступа к микрофону для Hey Muse")
                    }
                }
            }
        case .denied, .restricted:
            onLog?("Микрофон запрещён — Hey Muse не может слушать")
        @unknown default:
            break
        }
    }

    private func prepareRunnerAndStart() {
        preparingRunner = true
        let mode = sensitivity
        let token = generation
        processingQueue.async { [weak self] in
            guard let self else { return }
            if self.runnerMode != mode, let previous = self.runner {
                ww_runner_destroy(previous)
                self.runner = nil
            }
            self.activeGeneration = token
            self.runnerMode = mode
            self.level = WakeInputLevel()
            if self.runner == nil {
                var config = ww_config_t(
                    model: nil,
                    model_len: 0,
                    sample_rate_hz: 16_000,
                    sensitivity: mode.cValue,
                    vad: WW_VAD_ENERGY
                )
                self.runner = withUnsafePointer(to: &config) { ww_runner_create($0) }
            }
            let ready = self.runner.map { ww_runner_ok($0) } ?? false
            DispatchQueue.main.async {
                self.preparingRunner = false
                guard self.generation == token else { self.refresh(); return }
                guard self.shouldListen else { return }
                guard ready else {
                    self.onLog?("Не удалось загрузить модель hey_muse.pte")
                    return
                }
                self.startCapture()
            }
        }
    }

    private func startCapture() {
        guard !tapInstalled else { return }
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onLog?("Некорректный формат микрофона (\(format.sampleRate) Hz / \(format.channelCount) ch)")
            return
        }

        let token = generation
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let copy = Self.copyBuffer(buffer) else { return }
            self?.processingQueue.async {
                self?.processBuffer(copy, token: token)
            }
        }
        tapInstalled = true

        do {
            engine.prepare()
            try engine.start()
            isListening = true
            retryCount = 0
            retryWorkItem?.cancel()
            retryWorkItem = nil
            setLastAudioBufferUptime(ProcessInfo.processInfo.systemUptime)
            startWatchdog()
            processingQueue.async { [weak self] in
                guard let self, self.activeGeneration == token, let runner = self.runner else { return }
                self.hasDetectedWakeWord = false
                ww_runner_reset(runner)
                ww_runner_set_listening(runner, true)
            }
            onLog?("Слушает «Hey Muse» (\(Int(format.sampleRate)) Hz / \(format.channelCount) ch)")
        } catch {
            stopCapture()
            onLog?("Ошибка запуска микрофона для Hey Muse: \(error.localizedDescription)")
            if shouldListen && retryCount < 4 {
                retryCount += 1
                let delay: TimeInterval = retryCount == 1 ? 0.6 : 1.5
                let work = DispatchWorkItem { [weak self] in
                    self?.refresh()
                }
                retryWorkItem?.cancel()
                retryWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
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

    private func startWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.isListening, self.shouldListen else { return }
            let silentFor = ProcessInfo.processInfo.systemUptime - self.getLastAudioBufferUptime()
            if !self.engine.isRunning || silentFor > 2.5 {
                let running = self.engine.isRunning
                self.onLog?(String(format: "Watchdog: перезапуск захвата Hey Muse (eng=%d, silent=%.1fs)", running ? 1 : 0, silentFor))
                self.stopCapture()
                let work = DispatchWorkItem { [weak self] in self?.refresh() }
                self.retryWorkItem?.cancel()
                self.retryWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        }
    }

    private func stopCapture() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        let stopGeneration = generation
        generation &+= 1
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        if engine.isRunning {
            engine.stop()
        }
        engine.reset()
        if isListening {
            isListening = false
            onLog?("Остановлено прослушивание Hey Muse")
        }
        processingQueue.async { [weak self] in
            guard let self else { return }
            // Do not clobber a newer capture session that already started.
            guard self.activeGeneration == nil || self.activeGeneration == stopGeneration else { return }
            self.activeGeneration = nil
            self.converter = nil
            self.inputFormat = nil
            if let runner = self.runner {
                ww_runner_set_listening(runner, false)
                ww_runner_reset(runner)
            }
        }
    }

    private func processBuffer(_ buffer: AVAudioPCMBuffer, token: Int) {
        guard activeGeneration == token, !hasDetectedWakeWord, let runner else { return }
        setLastAudioBufferUptime(ProcessInfo.processInfo.systemUptime)
        if inputFormat != buffer.format {
            inputFormat = buffer.format
            let conv = AVAudioConverter(from: buffer.format, to: outputFormat)
            if buffer.format.channelCount > 1 {
                conv?.channelMap = [0]
            }
            converter = conv
        }
        guard let converter else { return }

        let ratio = outputFormat.sampleRate / max(1, buffer.format.sampleRate)
        let outCap = max(320, AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64)
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outCap) else { return }

        var fed = false
        var convError: NSError?
        converter.convert(to: converted, error: &convError) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard convError == nil, converted.frameLength > 0, let ch = converted.int16ChannelData else { return }

        if runnerMode == .automatic {
            level.apply(ch[0], count: Int(converted.frameLength))
        }
        let event = ww_runner_feed(runner, ch[0], Int(converted.frameLength))
        if event == WW_EVENT_WAKE {
            hasDetectedWakeWord = true
            ww_runner_set_listening(runner, false)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token, self.shouldListen else { return }
                self.onLog?("Обнаружено «Hey Muse» -> запуск звонка!")
                self.stopCapture()
                self.onWakeWord?()
            }
        }
    }

    private static func copyBuffer(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
            return nil
        }
        copy.frameLength = buffer.frameLength
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        if let src = buffer.floatChannelData, let dst = copy.floatChannelData {
            for ch in 0..<channels {
                dst[ch].update(from: src[ch], count: frames)
            }
            return copy
        }
        if let src = buffer.int16ChannelData, let dst = copy.int16ChannelData {
            for ch in 0..<channels {
                dst[ch].update(from: src[ch], count: frames)
            }
            return copy
        }
        return nil
    }
}
