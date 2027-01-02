import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import Vision

/// Нативное удаление фона для аватара Muse в статике (macOS 14+ Vision Foreground Instance Mask + Metal CIContext).
/// Для коротких видео-петель (idle/listening/thinking/speaking) маска каждого момента времени
/// вычисляется один раз на первом проходе и кэшируется — далее работает на GPU почти с нулевой нагрузкой на CPU.
enum MacAvatarBackgroundRemover {
    private static let ciContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.useSoftwareRenderer: false])
        }
        return CIContext(options: [.useSoftwareRenderer: false])
    }()

    /// Вырезает фон у статичного `NSImage` (fallback `face.jpg` / `avatar.png`).
    static func removeBackground(from image: NSImage) -> NSImage {
        guard #available(macOS 14.0, *),
              let tiff = image.tiffRepresentation,
              let ciInput = CIImage(data: tiff) else {
            return image
        }
        guard let mask = foregroundMask(for: ciInput),
              let cgOut = composite(source: ciInput, mask: mask) else {
            return image
        }
        return NSImage(cgImage: cgOut, size: image.size)
    }

    @available(macOS 14.0, *)
    static func foregroundMask(for ciImage: CIImage) -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return nil }
            let maskBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
            return CIImage(cvPixelBuffer: maskBuffer)
        } catch {
            return nil
        }
    }

    static func composite(source: CIImage, mask: CIImage) -> CGImage? {
        let filter = CIFilter.blendWithMask()
        filter.inputImage = source
        filter.backgroundImage = CIImage.empty()
        filter.maskImage = mask
        guard let output = filter.outputImage else { return nil }
        return ciContext.createCGImage(output, from: source.extent)
    }
}

/// AppKit-версия видеоплеера состояний аватара Muse: предзагружает петли (`idle`, `listening`,
/// `thinking`, `speaking`) и одноразовые движения в отдельные `AVQueuePlayer`.
/// При `removeBackground == true` (macOS 14+) вырезает фон аватара на лету с кэшированием масок
/// и рисует прозрачные BGRA-кадры напрямую в `CALayer`.
final class MacAvatarPlayerView: NSView {
    private final class Track {
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
        let layer: AVPlayerLayer
        private var output: AVPlayerItemVideoOutput?
        private weak var outputItem: AVPlayerItem?
        var maskCache: [Int: CIImage] = [:]

        init(player: AVQueuePlayer, looper: AVPlayerLooper, layer: AVPlayerLayer) {
            self.player = player
            self.looper = looper
            self.layer = layer
        }

        // AVPlayerLooper queues replicas, not the original template item.
        // Each item owns its own video output; never attach one output to two items.
        func videoOutput(for item: AVPlayerItem) -> AVPlayerItemVideoOutput {
            if outputItem === item, let output { return output }
            detachVideoOutput()
            let next = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
            ])
            item.add(next)
            output = next
            outputItem = item
            return next
        }

        func detachVideoOutput() {
            if let item = outputItem, let output, item.outputs.contains(where: { $0 === output }) {
                item.remove(output)
            }
            output = nil
            outputItem = nil
        }
    }

    private var tracks: [String: Track] = [:]
    private var files: [String: URL] = [:]
    private var version: UUID?
    private var current: String?
    private var lastNamedMovement: String?
    private var removeBackground = false

    private let cutoutLayer = CALayer()
    private var renderTimer: Timer?
    private let renderQueue = DispatchQueue(label: "PalMacAgain.avatarCutout", qos: .userInteractive)
    private var isRenderingFrame = false
    private var renderEpoch = MacAvatarRenderEpoch()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor

        cutoutLayer.contentsGravity = .resizeAspectFill
        cutoutLayer.masksToBounds = true
        cutoutLayer.backgroundColor = NSColor.clear.cgColor
        cutoutLayer.isHidden = true
        layer?.addSublayer(cutoutLayer)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(resume),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    func update(files: [String: URL], name: String, version: UUID, removeBackground: Bool) {
        let bgModeChanged = (self.removeBackground != removeBackground)
        self.removeBackground = removeBackground

        if version != self.version {
            self.version = version
            self.files = files
            removeTracks()
            for state in MuseAvatarState.allCases {
                if let url = files[state.rawValue] { addTrack(state.rawValue, url: url) }
            }
        }

        let target = files[name] != nil ? name : MuseAvatarState.idle.rawValue
        if target != current || bgModeChanged {
            show(target, force: bgModeChanged)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for track in tracks.values { track.layer.frame = bounds }
        cutoutLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        renderEpoch.invalidate()
        if window == nil {
            stopRenderTimer()
            tracks.values.forEach { $0.player.pause(); $0.detachVideoOutput() }
        } else {
            resume()
        }
    }

    deinit {
        stopRenderTimer()
        NotificationCenter.default.removeObserver(self)
        tracks.values.forEach { $0.player.pause() }
    }

    private func addTrack(_ key: String, url: URL) {
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let looper = AVPlayerLooper(player: player, templateItem: item)
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = bounds
        playerLayer.backgroundColor = NSColor.clear.cgColor
        playerLayer.isHidden = true
        layer?.insertSublayer(playerLayer, below: cutoutLayer)

        tracks[key] = Track(player: player, looper: looper, layer: playerLayer)
    }

    private func removeTrack(_ key: String) {
        guard let track = tracks.removeValue(forKey: key) else { return }
        track.player.pause()
        track.detachVideoOutput()
        track.layer.removeFromSuperlayer()
    }

    private func removeTracks() {
        renderEpoch.invalidate()
        stopRenderTimer()
        Array(tracks.keys).forEach(removeTrack)
        current = nil
        lastNamedMovement = nil
        cutoutLayer.contents = nil
    }

    private func prepareNamedMovement(_ name: String) {
        guard tracks[name] == nil, let url = files[name] else { return }
        if let lastNamedMovement { removeTrack(lastNamedMovement) }
        addTrack(name, url: url)
        lastNamedMovement = name
    }

    private var useCutoutPipeline: Bool {
        if #available(macOS 14.0, *) {
            return removeBackground
        }
        return false
    }

    private func show(_ name: String, force: Bool = false) {
        guard force || name != current else { return }
        prepareNamedMovement(name)
        guard let next = tracks[name] else { return }

        renderEpoch.invalidate()
        let cutout = useCutoutPipeline
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let current, current != name, let previous = tracks[current] {
            previous.layer.isHidden = true
            previous.player.pause()
            previous.detachVideoOutput()
        }
        if !cutout { next.detachVideoOutput() }
        // Keep the original video visible until this selection has a valid mask.
        next.layer.isHidden = false
        cutoutLayer.contents = nil
        cutoutLayer.isHidden = true
        CATransaction.commit()

        let switchedTrack = (current != name)
        current = name
        if switchedTrack && MuseAvatarState(rawValue: name) == nil {
            next.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if window != nil {
            next.player.play()
            if cutout {
                startRenderTimer()
            } else {
                stopRenderTimer()
            }
        }
    }

    private func startRenderTimer() {
        guard renderTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            self?.tickCutoutFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        renderTimer = timer
    }

    private func stopRenderTimer() {
        renderTimer?.invalidate()
        renderTimer = nil
    }

    private func tickCutoutFrame() {
        guard #available(macOS 14.0, *),
              useCutoutPipeline,
              !isRenderingFrame,
              let current,
              let track = tracks[current],
              let activeItem = track.player.currentItem else {
            return
        }

        let output = track.videoOutput(for: activeItem)

        let itemTime = activeItem.currentTime()
        guard itemTime.isValid, itemTime.isNumeric,
              itemTime.seconds.isFinite, itemTime.seconds >= 0, itemTime.seconds < Double(Int.max / 24),
              output.hasNewPixelBuffer(forItemTime: itemTime),
              let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) else {
            return
        }

        // Квантуем время по 12 кадров/с для кэширования масок короткой петли (3-5 сек -> ~48 масок)
        let bucket = max(0, Int((itemTime.seconds * 12.0).rounded()))
        isRenderingFrame = true
        let ticket = renderEpoch.value

        // Strongly retain the selected track until the completion clears the in-flight flag.
        renderQueue.async { [weak self, track] in
            guard let self else { return }
            let source = CIImage(cvPixelBuffer: pixelBuffer)
            let mask: CIImage?
            if let cached = track.maskCache[bucket] {
                mask = cached
            } else if let computed = MacAvatarBackgroundRemover.foregroundMask(for: source) {
                // Ограничим кэш, чтобы не разрастался на очень длинных роликах
                if track.maskCache.count < 160 {
                    track.maskCache[bucket] = computed
                }
                mask = computed
            } else {
                mask = nil
            }

            let cgImage: CGImage?
            if let mask {
                cgImage = MacAvatarBackgroundRemover.composite(source: source, mask: mask)
            } else {
                cgImage = nil
            }

            DispatchQueue.main.async {
                self.isRenderingFrame = false
                guard self.window != nil, self.useCutoutPipeline, self.current == current,
                      self.renderEpoch.accepts(ticket), self.tracks[current] === track else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.cutoutLayer.contents = cgImage
                self.cutoutLayer.isHidden = cgImage == nil
                track.layer.isHidden = cgImage != nil
                CATransaction.commit()
            }
        }
    }

    @objc private func resume() {
        guard window != nil, let current else { return }
        tracks[current]?.player.play()
        if useCutoutPipeline {
            startRenderTimer()
        }
    }
}

struct MacAvatarPlayer: NSViewRepresentable {
    let files: [String: URL]
    let name: String
    let version: UUID
    var removeBackground: Bool = false

    func makeNSView(context: Context) -> MacAvatarPlayerView {
        let view = MacAvatarPlayerView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: MacAvatarPlayerView, context: Context) {
        view.update(files: files, name: name, version: version, removeBackground: removeBackground)
    }
}
