import AppKit
import AVFoundation
import Foundation

enum PalWakeWordSensitivity: String, CaseIterable, Identifiable {
    case low
    case `default`
    case high

    var id: String { rawValue }

    var cValue: ww_sensitivity_t {
        switch self {
        case .low: return WW_SENSITIVITY_LOW
        case .default: return WW_SENSITIVITY_DEFAULT
        case .high: return WW_SENSITIVITY_HIGH
        }
    }

    var title: String {
        switch self {
        case .low: return PalL10n.text("mac.wakeword.sensitivity.low")
        case .default: return PalL10n.text("mac.wakeword.sensitivity.default")
        case .high: return PalL10n.text("mac.wakeword.sensitivity.high")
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
    private var sensitivity: PalWakeWordSensitivity = .default
    private var retryCount = 0
    private var retryWorkItem: DispatchWorkItem?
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
        if sensitivityChanged {
            stopCapture()
            let oldRunner = self.runner
            self.runner = nil
            if let oldRunner {
                processingQueue.async { ww_runner_destroy(oldRunner) }
            }
        }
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
        processingQueue.async { [weak self] in
            guard let self else { return }
            if self.runner == nil {
                var config = ww_config_t(
                    model: nil,
                    model_len: 0,
                    sample_rate_hz: 16_000,
                    sensitivity: self.sensitivity.cValue,
                    vad: WW_VAD_ENERGY
                )
                self.runner = withUnsafePointer(to: &config) { ww_runner_create($0) }
            }
            let ready = self.runner.map { ww_runner_ok($0) } ?? false
            if ready, let runner = self.runner {
                self.hasDetectedWakeWord = false
                ww_runner_reset(runner)
                ww_runner_set_listening(runner, true)
            }
            DispatchQueue.main.async {
                self.preparingRunner = false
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

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let copy = Self.copyBuffer(buffer) else { return }
            self?.processingQueue.async {
                self?.processBuffer(copy)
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

    private func stopCapture() {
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
            self.converter = nil
            self.inputFormat = nil
            if let runner = self.runner {
                ww_runner_set_listening(runner, false)
                ww_runner_reset(runner)
            }
        }
    }

    private func processBuffer(_ buffer: AVAudioPCMBuffer) {
        guard !hasDetectedWakeWord, let runner else { return }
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

        let event = ww_runner_feed(runner, ch[0], Int(converted.frameLength))
        if event == WW_EVENT_WAKE {
            hasDetectedWakeWord = true
            ww_runner_set_listening(runner, false)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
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
