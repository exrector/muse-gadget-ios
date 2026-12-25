import AVFoundation
import Combine
import Foundation
import OSLog
import UIKit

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

private func museWakeWordScoreHook(_ context: UnsafeMutableRawPointer?, _ probability: Float) {
    guard let context else { return }
    Unmanaged<MuseWakeWordService>.fromOpaque(context).takeUnretainedValue().receiveScore(probability)
}

final class MuseWakeWordService: ObservableObject {
    @Published private(set) var status = PalL10n.text("Hey Muse выключен")
    @Published private(set) var isListening = false
    var onWakeWord: (() -> Void)?
    var onDiagnostic: ((String) -> Void)?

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
    private var voiceCallsEnabled = false
    private var callActive = false
    private var mainScreenVisible = true
    private var foreground = UIApplication.shared.applicationState == .active
    private var audioInterrupted = false
    private var preparingRunner = false
    private var requestingPermission = false
    private var hasDetectedWakeWord = false
    private var captureSessionActive = false
    private var observers: [NSObjectProtocol] = []
    private var diagnosticPeakScore: Float = 0
    private var diagnosticPeakPCM: Int16 = 0
    private var lastDiagnosticAt = Date.distantPast
    private var retryWorkItem: DispatchWorkItem?
    private var retryCount = 0
    private var captureGeneration: UInt64 = 0
    private let bufferTimeLock = NSLock()
    private var lastAudioBufferUptime: TimeInterval = 0
    private var watchdogTimer: Timer?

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
            guard let self, self.shouldListen, self.engine.isRunning else { return }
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
                   microphoneMuted: Bool = false) {
        let wasCallActive = self.callActive
        self.enabled = enabled
        self.microphoneMuted = microphoneMuted
        self.runtimeReady = runtimeReady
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
            runtimeReady: runtimeReady,
            voiceCallsEnabled: voiceCallsEnabled,
            callActive: callActive,
            mainScreenVisible: mainScreenVisible,
            audioInterrupted: audioInterrupted,
            microphoneMuted: microphoneMuted
        )
    }

    private func refresh() {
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
            input.installTap(onBus: 0, bufferSize: 1_024, format: nil) { [weak self] buffer, _ in
                self?.process(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            isListening = true
            retryCount = 0
            retryWorkItem?.cancel()
            setLastAudioBufferUptime(ProcessInfo.processInfo.systemUptime)
            startWatchdog()
            captureGeneration &+= 1
            let generation = captureGeneration
            processingQueue.async { [weak self] in
                guard let self, self.captureGeneration == generation, let runner = self.runner else { return }
                self.hasDetectedWakeWord = false
                ww_runner_reset(runner)
                ww_runner_set_listening(runner, true)
            }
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

    private func process(_ input: AVAudioPCMBuffer) {
        setLastAudioBufferUptime(ProcessInfo.processInfo.systemUptime)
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
            guard let self, let runner = self.runner, !self.hasDetectedWakeWord else { return }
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
            guard event == WW_EVENT_WAKE else { return }
            self.hasDetectedWakeWord = true
            let sr = Int(inputFormat.sampleRate)
            let score = self.diagnosticPeakScore
            DispatchQueue.main.async {
                guard self.shouldListen else { return }
                self.onDiagnostic?(String(format: "detected[sr=%d,score=%.3f]", sr, score))
                self.callActive = true
                self.refresh()
                self.onWakeWord?()
            }
        }
    }

    fileprivate func receiveScore(_ probability: Float) {
        diagnosticPeakScore = max(diagnosticPeakScore, probability)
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

    private func stopCapture() {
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
        captureGeneration &+= 1
        let generation = captureGeneration
        processingQueue.async { [weak self] in
            guard let self, self.captureGeneration == generation, let runner = self.runner else { return }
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
            guard !callActive else { return }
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
