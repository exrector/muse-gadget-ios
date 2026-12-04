import AVFoundation
import Combine
import Foundation
import UIKit

enum MuseWakeWordPolicy {
    static func shouldListen(
        enabled: Bool,
        foreground: Bool,
        runtimeReady: Bool,
        voiceCallsEnabled: Bool,
        callActive: Bool,
        audioInterrupted: Bool = false
    ) -> Bool {
        enabled && foreground && runtimeReady && voiceCallsEnabled && !callActive && !audioInterrupted
    }
}

final class MuseWakeWordService: ObservableObject {
    @Published private(set) var status = PalL10n.text("Hey Muse выключен")
    var onWakeWord: (() -> Void)?

    private let engine = AVAudioEngine()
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
    private var runtimeReady = false
    private var voiceCallsEnabled = false
    private var callActive = false
    private var foreground = UIApplication.shared.applicationState == .active
    private var audioInterrupted = false
    private var preparingRunner = false
    private var requestingPermission = false
    private var hasDetectedWakeWord = false
    private var captureSessionActive = false
    private var observers: [NSObjectProtocol] = []

    init() {
        processingQueue.setSpecific(key: processingQueueKey, value: 1)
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
            self?.refresh()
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
        ) { [weak self] _ in
            guard let self, self.shouldListen, self.engine.isRunning else { return }
            self.stopCapture()
            self.refresh()
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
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

    func configure(enabled: Bool, runtimeReady: Bool, voiceCallsEnabled: Bool, callActive: Bool) {
        self.enabled = enabled
        self.runtimeReady = runtimeReady
        self.voiceCallsEnabled = voiceCallsEnabled
        self.callActive = callActive
        refresh()
    }

    private var shouldListen: Bool {
        MuseWakeWordPolicy.shouldListen(
            enabled: enabled,
            foreground: foreground,
            runtimeReady: runtimeReady,
            voiceCallsEnabled: voiceCallsEnabled,
            callActive: callActive,
            audioInterrupted: audioInterrupted
        )
    }

    private func refresh() {
        guard shouldListen else {
            stopCapture()
            status = enabled ? PalL10n.text("Hey Muse приостановлен") : PalL10n.text("Hey Muse выключен")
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
                self.runner = ww_runner_create(nil)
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
                    self.status = PalL10n.text("Не удалось загрузить модель Hey Muse")
                    return
                }
                self.startCapture()
            }
        }
    }

    private func startCapture() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
            captureSessionActive = true
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0,
                  let converter = AVAudioConverter(from: format, to: outputFormat) else {
                throw MuseWakeWordAudioError.inputUnavailable
            }
            inputFormat = format
            self.converter = converter
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
                self?.process(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            status = PalL10n.text("Hey Muse слушает локально")
        } catch {
            stopCapture()
            status = PalL10n.text("Не удалось запустить Hey Muse")
        }
    }

    private func process(_ input: AVAudioPCMBuffer) {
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
            guard let self, let runner = self.runner, !self.hasDetectedWakeWord else { return }
            let event = pcm.withUnsafeBufferPointer { buffer in
                ww_runner_feed(runner, buffer.baseAddress, buffer.count)
            }
            guard event == WW_EVENT_WAKE else { return }
            self.hasDetectedWakeWord = true
            DispatchQueue.main.async {
                guard self.shouldListen else { return }
                self.callActive = true
                self.refresh()
                self.onWakeWord?()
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
        converter = nil
        inputFormat = nil
        if captureSessionActive {
            captureSessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        processingQueue.async { [weak self] in
            guard let self, let runner = self.runner else { return }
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
            audioInterrupted = true
            stopCapture()
            status = PalL10n.text("Hey Muse приостановлен аудиопрерыванием")
        case .ended:
            audioInterrupted = false
            refresh()
        @unknown default:
            break
        }
    }
}

private enum MuseWakeWordAudioError: Error {
    case inputUnavailable
}
