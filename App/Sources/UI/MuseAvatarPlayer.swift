import AVFoundation
import os
import SwiftUI
import UIKit

/// Keeps the states the app switches between in preloaded players, and switches by showing another
/// layer, so a change of state needs no loading. The video hardware does the work, even on an old
/// phone. iOS allows only so many players at once, so a movement Muse starts by name is loaded when
/// asked for, and the last one stays ready for a repeat. Every file stays on the device either way.
final class MuseAvatarPlayerView: UIView {
    private struct Track {
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
        let layer: AVPlayerLayer
    }

    private var tracks: [String: Track] = [:]
    private var files: [String: URL] = [:]
    private var version: UUID?
    private var current: String?
    private var lastNamedMovement: String?

    var preparedMovements: Set<String> { Set(tracks.keys) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(resume),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        // A call deactivates the audio session on hangup and pauses the looping players. The state
        // name often stays the same afterwards, so show() alone would never restart them.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    required init?(coder: NSCoder) { nil }

    func update(files: [String: URL], name: String, version: UUID) {
        if version != self.version {
            self.version = version
            self.files = files
            removeTracks()
            for state in MuseAvatarState.allCases {
                if let url = files[state.rawValue] { addTrack(state.rawValue, url: url) }
            }
        }
        show(files[name] != nil ? name : MuseAvatarState.idle.rawValue)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for track in tracks.values { track.layer.frame = bounds }
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            tracks.values.forEach { $0.player.pause() }
        } else {
            resume()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        playerObservation?.invalidate()
        tracks.values.forEach { $0.player.pause() }
    }

    private func addTrack(_ key: String, url: URL) {
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let looper = AVPlayerLooper(player: player, templateItem: item)
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspect
        playerLayer.frame = bounds
        playerLayer.isHidden = true
        layer.addSublayer(playerLayer)
        tracks[key] = Track(player: player, looper: looper, layer: playerLayer)
    }

    private func removeTrack(_ key: String) {
        guard let track = tracks.removeValue(forKey: key) else { return }
        track.player.pause()
        track.layer.removeFromSuperlayer()
    }

    private func removeTracks() {
        playerObservation?.invalidate()
        playerObservation = nil
        Array(tracks.keys).forEach(removeTrack)
        current = nil
        lastNamedMovement = nil
    }

    private func prepareNamedMovement(_ name: String) {
        guard tracks[name] == nil, let url = files[name] else { return }
        if let lastNamedMovement { removeTrack(lastNamedMovement) }
        addTrack(name, url: url)
        lastNamedMovement = name
    }

    private func show(_ name: String) {
        guard name != current else {
            if let track = tracks[name], track.player.rate == 0, window != nil {
                track.player.play()
            }
            return
        }
        prepareNamedMovement(name)
        guard let next = tracks[name] else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        next.layer.isHidden = false
        if let current, let previous = tracks[current] {
            previous.layer.isHidden = true
            previous.player.pause()
        }
        CATransaction.commit()
        current = name
        // Only a named one-shot reaction must start from its first frame. Seeking a looping
        // player to zero on every state switch can stall the looper after quick call cycles.
        if MuseAvatarState(rawValue: name) == nil {
            next.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if window != nil { next.player.play() }
        observeCurrentPlayer()
    }

    private var playerObservation: NSKeyValueObservation?

    private func observeCurrentPlayer() {
        playerObservation?.invalidate()
        guard let current, let player = tracks[current]?.player else { return }
        playerObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            guard player.timeControlStatus == .paused else { return }
            DispatchQueue.main.async {
                guard let self, self.window != nil,
                      UIApplication.shared.applicationState == .active,
                      self.current == self.name(of: player) else { return }
                Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "avatar")
                    .info("avatar player paused while on screen, resuming")
                player.play()
            }
        }
    }

    private func name(of player: AVQueuePlayer) -> String? {
        tracks.first(where: { $0.value.player === player })?.key
    }

    @objc private func resume() {
        guard window != nil, let current else { return }
        tracks[current]?.player.play()
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
        Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "avatar")
            .info("audio interruption ended, resuming avatar loop")
        resume()
    }
}

struct MuseAvatarPlayer: UIViewRepresentable {
    let files: [String: URL]
    let name: String
    let version: UUID

    func makeUIView(context: Context) -> MuseAvatarPlayerView {
        let view = MuseAvatarPlayerView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: MuseAvatarPlayerView, context: Context) {
        view.update(files: files, name: name, version: version)
    }
}

// MARK: - Local SDK pixel avatar packs

/// The data-only MSPIX01/MSPIX02 contract from meta/muse-gadget-sdk, protocols/PIXEL_AVATAR.md.
/// Import is an explicit local appearance choice, not the SDK's owner-bound USB installation.
enum MusePixelAvatarAction: UInt16, CaseIterable {
    case idle = 0, listening, thinking, working, speaking, happy, tap, boot, error, off

    var alternate: Self? {
        switch self {
        case .thinking: return .working
        case .working: return .thinking
        case .tap: return .happy
        case .happy: return .tap
        default: return nil
        }
    }
}

struct MusePixelAvatarPack {
    static let maxBytes = 65_536
    enum ParseError: Error { case invalidPack }

    struct Frame {
        let durationMS: Int
        /// Premultiplied RGBA8, suitable for Core Graphics.
        let rgba: Data
    }

    struct Animation {
        let loops: Bool
        let frames: [Frame]
    }

    let id = UUID()
    let width: Int
    let height: Int
    let sourceKey: Data
    let actions: [MusePixelAvatarAction: Animation]

    func resolvedAction(_ requested: MusePixelAvatarAction) -> MusePixelAvatarAction {
        if actions[requested] != nil { return requested }
        if let alternate = requested.alternate, actions[alternate] != nil { return alternate }
        return .idle
    }

    static func parse(_ data: Data) throws -> Self {
        guard (64...maxBytes).contains(data.count) else { throw ParseError.invalidPack }
        // Use zero-based indices even when the caller supplied a Data slice.
        let bytes = [UInt8](data)
        func u16(_ offset: Int) -> Int {
            Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
        }
        let magic = Array(bytes.prefix(8))
        let v1 = magic == Array("MSPIX01\0".utf8)
        let v2 = magic == Array("MSPIX02\0".utf8)
        let width = u16(12), height = u16(14), count = u16(16)
        guard v1 || v2, Int(u32(8)) == bytes.count,
              (16...128).contains(width), (16...128).contains(height),
              u16(18) == 0, u32(20) == 15,
              MuseSTUN.crc32(Data(bytes[0..<60])) == u32(60),
              MuseSTUN.crc32(Data(bytes[64...])) == u32(56) else { throw ParseError.invalidPack }

        let pixels = width * height
        var cursor = 64
        func frame(paletteCount: Int, durationMS: Int, expectedCRC: UInt32?) throws -> Frame {
            guard (1...64).contains(paletteCount) else { throw ParseError.invalidPack }
            let length = 2 * paletteCount + 2 * pixels
            guard length <= bytes.count - cursor else { throw ParseError.invalidPack }
            if let expectedCRC,
               MuseSTUN.crc32(Data(bytes[cursor..<(cursor + length)])) != expectedCRC {
                throw ParseError.invalidPack
            }
            let indices = cursor + 2 * paletteCount
            let alphas = indices + pixels
            var rgba = Data(capacity: pixels * 4)
            var visible = false
            for i in 0..<pixels {
                let index = Int(bytes[indices + i]), alpha = Int(bytes[alphas + i])
                guard index < paletteCount else { throw ParseError.invalidPack }
                visible = visible || alpha > 0
                let color = u16(cursor + index * 2)
                let red = ((color >> 11) & 31) * 255 / 31
                let green = ((color >> 5) & 63) * 255 / 63
                let blue = (color & 31) * 255 / 31
                rgba.append(UInt8((red * alpha + 127) / 255))
                rgba.append(UInt8((green * alpha + 127) / 255))
                rgba.append(UInt8((blue * alpha + 127) / 255))
                rgba.append(UInt8(alpha))
            }
            guard visible else { throw ParseError.invalidPack }
            cursor += length
            return Frame(durationMS: durationMS, rgba: rgba)
        }

        var actions: [MusePixelAvatarAction: Animation] = [:]
        if v1 {
            let still = try frame(paletteCount: count, durationMS: 100, expectedCRC: nil)
            actions[.idle] = Animation(loops: true, frames: [still])
        } else {
            guard (1...10).contains(count) else { throw ParseError.invalidPack }
            var totalFrames = 0
            for _ in 0..<count {
                guard bytes.count - cursor >= 8,
                      let action = MusePixelAvatarAction(rawValue: UInt16(u16(cursor))),
                      actions[action] == nil else { throw ParseError.invalidPack }
                let flags = u16(cursor + 2), frameCount = u16(cursor + 4)
                guard flags == 0 || flags == 1, (1...30).contains(frameCount),
                      u16(cursor + 6) == 0, action != .idle || flags == 1 else { throw ParseError.invalidPack }
                totalFrames += frameCount
                guard totalFrames <= 120 else { throw ParseError.invalidPack }
                cursor += 8
                var frames: [Frame] = []
                var duration = 0
                for _ in 0..<frameCount {
                    guard bytes.count - cursor >= 12 else { throw ParseError.invalidPack }
                    let ms = u16(cursor), palette = u16(cursor + 2)
                    let length = Int(u32(cursor + 4)), crc = u32(cursor + 8)
                    guard (20...5_000).contains(ms), (1...64).contains(palette),
                          length == 2 * palette + 2 * pixels else { throw ParseError.invalidPack }
                    duration += ms
                    guard duration <= 30_000 else { throw ParseError.invalidPack }
                    cursor += 12
                    frames.append(try frame(paletteCount: palette, durationMS: ms, expectedCRC: crc))
                }
                actions[action] = Animation(loops: flags == 1, frames: frames)
            }
        }
        guard cursor == bytes.count, actions[.idle] != nil else { throw ParseError.invalidPack }
        return Self(width: width, height: height, sourceKey: Data(bytes[24..<56]), actions: actions)
    }
}

/// Only advances when the image is visible; one-shot actions hold their last frame.
private final class MusePixelAvatarImageView: UIImageView {
    private var packID: UUID?
    private var action: MusePixelAvatarAction?
    private var frames: [(image: UIImage, durationMS: Int)] = []
    private var loops = false
    private var index = 0
    private var timer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFit
        layer.magnificationFilter = .nearest
        layer.minificationFilter = .nearest
        NotificationCenter.default.addObserver(self, selector: #selector(pause),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    func update(pack: MusePixelAvatarPack, requested: MusePixelAvatarAction) {
        let selected = pack.resolvedAction(requested)
        guard packID != pack.id || action != selected else { return }
        pause()
        packID = pack.id
        action = selected
        index = 0
        if let animation = pack.actions[selected] {
            loops = animation.loops
            frames = animation.frames.compactMap { frame in
                guard let provider = CGDataProvider(data: frame.rgba as CFData),
                      let image = CGImage(width: pack.width, height: pack.height, bitsPerComponent: 8,
                                          bitsPerPixel: 32, bytesPerRow: pack.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                                              .union(.byteOrder32Big),
                                          provider: provider, decode: nil, shouldInterpolate: false,
                                          intent: .defaultIntent) else { return nil }
                return (UIImage(cgImage: image), frame.durationMS)
            }
        } else {
            frames = []
        }
        image = frames.first?.image
        resume()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { pause() } else { resume() }
    }

    @objc private func pause() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func resume() {
        guard timer == nil, window != nil, UIApplication.shared.applicationState == .active,
              frames.count > 1, loops || index < frames.count - 1 else { return }
        let next = Timer(timeInterval: Double(frames[index].durationMS) / 1_000, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.timer = nil
            guard self.window != nil, UIApplication.shared.applicationState == .active else { return }
            self.index = (self.index + 1) % self.frames.count
            self.image = self.frames[self.index].image
            self.resume()
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    deinit {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }
}

struct MusePixelAvatarView: UIViewRepresentable {
    let pack: MusePixelAvatarPack
    let action: MusePixelAvatarAction

    func makeUIView(context: Context) -> UIImageView {
        let view = MusePixelAvatarImageView(frame: .zero)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        (view as? MusePixelAvatarImageView)?.update(pack: pack, requested: action)
    }
}


// One opaque, noninteractive layer, independent of the official avatar renderer.
// The AVPlayer is owned by the model, so a UI layout change never restarts the movie.
struct PalReactionSurface: UIViewRepresentable {
    let player: AVPlayer
    let background: UIColor

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var readyObservation: NSKeyValueObservation?

        func update(player: AVPlayer, background: UIColor) {
            guard videoLayer.player !== player else {
                if videoLayer.isReadyForDisplay { backgroundColor = background }
                return
            }
            readyObservation?.invalidate()
            backgroundColor = .clear
            videoLayer.videoGravity = .resizeAspect
            videoLayer.player = player
            readyObservation = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                DispatchQueue.main.async {
                    guard let self, self.videoLayer.player === player, layer.isReadyForDisplay else { return }
                    self.backgroundColor = background
                }
            }
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.update(player: player, background: background)
    }
    static func dismantleUIView(_ uiView: Surface, coordinator: ()) {
        uiView.videoLayer.player = nil
    }
}
