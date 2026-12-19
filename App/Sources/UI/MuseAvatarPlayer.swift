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
