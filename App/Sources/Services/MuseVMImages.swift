import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import os
import SwiftUI
#if os(iOS)
import UIKit
typealias MusePlatformImage = UIImage
#else
import AppKit
typealias MusePlatformImage = NSImage
#endif

private extension MusePlatformImage {
    func musePNGData() -> Data? {
        #if os(iOS)
        return pngData()
        #else
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
        #endif
    }
}

#if !os(iOS)
struct CommandResult {
    let success: Bool
    let value: [String: Any]
}
#endif

enum MuseImageScaler {
    /// Decodes through ImageIO so a large file never has to fit in memory at full size.
    static func scaled(_ data: Data, maxPixelSize: Int) -> MusePlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary) else { return nil }
        #if os(iOS)
        return UIImage(cgImage: image)
        #else
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        #endif
    }
}

/// The appearance the owner pins in Settings, overriding the system one for the avatar variants
/// and the stage backdrop. System keeps following iOS/macOS.
enum MuseAppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    static let defaultsKey = "PalAgain.appearanceMode"

    static var stored: MuseAppearanceMode {
        MuseAppearanceMode(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .system
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var title: String { PalL10n.text("appearance." + rawValue) }
}

/// The states the app itself plays. Muse may add any other movements, which it starts by name.
enum MuseAvatarState: String, CaseIterable {
    case idle, listening, thinking, speaking

    /// The stored name for what Muse calls an animation, or nil if it cannot be a file name.
    static func animationName(_ value: String) -> String? {
        MuseAvatarAnimationName.canonical(value)
    }
}

/// Turns an animation into a video once, so it plays on the video hardware from then on. WebP has
/// to be decoded in software for every frame of every loop, which an old device cannot do smoothly.
enum MuseAvatarVideoBuilder {
    /// The largest the avatar gets on this device. A file is never enlarged past its own size.
    static var maxPixelSize: Int {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? 1024 : 256
        #else
        1024
        #endif
    }

    enum Failure: Error { case notAnImage, encodingFailed }

    static func build(source url: URL, destination: URL, maxPixelSize: Int = maxPixelSize) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = MuseAvatarAnimationInfo(source: source) else { throw Failure.notAnImage }
        let scale = min(1, Double(maxPixelSize) / Double(max(info.pixelWidth, info.pixelHeight)))
        // H.264 needs even dimensions.
        let width = max(2, Int(Double(info.pixelWidth) * scale) & ~1)
        let height = max(2, Int(Double(info.pixelHeight) * scale) & ~1)

        let temporary = destination.appendingPathExtension("building.mp4")
        try? FileManager.default.removeItem(at: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(500_000, width * height * 5)]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw Failure.encodingFailed }
        writer.startSession(atSourceTime: .zero)

        var time = 0.0
        for (index, delay) in info.delays.enumerated() {
            try autoreleasepool {
                guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(width, height)
                ] as CFDictionary), let pool = adaptor.pixelBufferPool else { throw Failure.encodingFailed }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { throw Failure.encodingFailed }
                draw(frame, into: buffer, width: width, height: height)
                while !input.isReadyForMoreMediaData { usleep(2_000) }
                let presentation = CMTime(seconds: time, preferredTimescale: 600)
                guard adaptor.append(buffer, withPresentationTime: presentation) else { throw Failure.encodingFailed }
            }
            time += delay
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: time, preferredTimescale: 600))
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        guard writer.status == .completed else { throw Failure.encodingFailed }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    private static func draw(_ frame: CGImage, into buffer: CVPixelBuffer, width: Int, height: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        // Video has no transparency, and these files are drawn for a light background.
        context.setFillColor(CGColor(gray: 1.0, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
}

/// What an animation file holds, read without decoding its frames.
struct MuseAvatarAnimationInfo {
    let delays: [TimeInterval]
    let pixelWidth: Int
    let pixelHeight: Int

    var duration: TimeInterval { delays.reduce(0, +) }

    /// Accepts GIF, APNG and animated WebP. Nil when the source holds no image at all.
    init?(source: CGImageSource) {
        let count = CGImageSourceGetCount(source)
        guard count > 0,
              let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = first[kCGImagePropertyPixelWidth] as? Int,
              let height = first[kCGImagePropertyPixelHeight] as? Int else { return nil }
        delays = (0..<count).map { Self.frameDelay(source, at: $0) }
        pixelWidth = width
        pixelHeight = height
    }

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        self.init(source: source)
    }

    /// Reads a video file. Nil when it has no video the device can play.
    init?(videoAt url: URL) {
        let asset = AVURLAsset(url: url)
        guard asset.isPlayable, let track = asset.tracks(withMediaType: .video).first else { return nil }
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration > 0 else { return nil }
        let size = track.naturalSize.applying(track.preferredTransform)
        let frames = max(1, Int((duration * Double(max(track.nominalFrameRate, 1))).rounded()))
        delays = Array(repeating: duration / Double(frames), count: frames)
        pixelWidth = Int(abs(size.width))
        pixelHeight = Int(abs(size.height))
    }

    private static func frameDelay(_ source: CGImageSource, at index: Int) -> TimeInterval {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let keys: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime)
        ]
        for (dictionary, unclamped, clamped) in keys {
            guard let values = properties?[dictionary] as? [CFString: Any] else { continue }
            let delay = (values[unclamped] as? Double) ?? (values[clamped] as? Double) ?? 0
            return delay >= 0.02 ? delay : 0.1
        }
        return 0.1
    }
}

/// Keeps the current Muse avatar on device for Gadget API sync and local display operations.
final class MuseAvatarStore {
    enum Failure: Error {
        case notAnImage
        case saveFailed
    }

    static let maxPixelSize = 1024

    private let directory: URL
    var storageDirectory: URL { directory }
    var hasAvatar: Bool { load() != nil || !videoFiles().isEmpty }
    private var file: URL { directory.appendingPathComponent("avatar.png") }
    private var original: URL { directory.appendingPathComponent("avatar.original") }
    private var gadgetStillCacheFile: URL { directory.appendingPathComponent("gadget-still.json") }

    private struct GadgetClipCache: Codable {
        let path: String
        let revision: String?
        let etag: String?
    }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("agent-avatar", isDirectory: true)
    }

    func load() -> Data? {
        (try? Data(contentsOf: original)) ?? (try? Data(contentsOf: file))
    }

    // Preserve the server bytes. An idle clip's first frame is only a fallback.
    func saveGadgetStill(_ data: Data) throws {
        #if os(iOS)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
              UIImage(data: data) != nil else { throw Failure.notAnImage }
        try write(data, to: original)
        try? FileManager.default.removeItem(at: gadgetStillCacheFile)
        #else
        _ = try save(imageData: data)
        #endif
    }

    /// Decodes and shrinks the image before anything is written, so a bad file leaves the old avatar.
    func save(imageData: Data) throws -> Data {
        guard let png = MuseImageScaler.scaled(imageData, maxPixelSize: Self.maxPixelSize)?.musePNGData() else {
            throw Failure.notAnImage
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: file, options: .atomic)
            try? FileManager.default.removeItem(at: gadgetStillCacheFile)
            try? FileManager.default.removeItem(at: original)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var stored = file
            try? stored.setResourceValues(values)
        } catch {
            throw Failure.saveFailed
        }
        return png
    }

    private func animationFile(_ name: String) -> URL {
        directory.appendingPathComponent("\(name).animation")
    }

    private func videoFile(_ name: String) -> URL {
        directory.appendingPathComponent("\(name).mp4")
    }

    private func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private var storedFiles: [String] {
        // Names hold no dots, which leaves out a video still being built.
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    private func names(withExtension suffix: String) -> [String] {
        storedFiles
            .filter { $0.hasSuffix(suffix) }
            .map { String($0.dropLast(suffix.count)) }
            .filter { !$0.contains(".") }
    }

    var availableAnimations: [String] {
        Set(names(withExtension: ".animation") + names(withExtension: ".mp4")).sorted()
    }

    /// An animation with no video yet, or a video older than a new file. The old video stays until
    /// the new one is ready, so the avatar never goes still in between.
    var animationsToBuild: [String] {
        names(withExtension: ".animation").filter { name in
            guard let video = modified(videoFile(name)) else { return true }
            guard let file = modified(animationFile(name)) else { return false }
            return file > video
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var target = url
            try data.write(to: target, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
        } catch {
            throw Failure.saveFailed
        }
    }

    /// An MP4 is ready to play as it is. Anything else is kept to be turned into a video. The same
    /// file arriving again changes nothing, so it costs no rebuild.
    func saveAnimation(_ data: Data, name: String) throws -> MuseAvatarAnimationInfo {
        if data.count > 8, data[data.startIndex + 4..<data.startIndex + 8] == Data("ftyp".utf8) {
            let trial = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
            defer { try? FileManager.default.removeItem(at: trial) }
            do { try data.write(to: trial) } catch { throw Failure.saveFailed }
            guard let info = MuseAvatarAnimationInfo(videoAt: trial) else { throw Failure.notAnImage }
            try write(data, to: videoFile(name))
            try? FileManager.default.removeItem(at: gadgetClipCacheFile(name))
            try? FileManager.default.removeItem(at: animationFile(name))
            if name == MuseAvatarState.idle.rawValue, !FileManager.default.fileExists(atPath: original.path),
               let poster = Self.firstFrame(ofVideoAt: trial) {
                _ = try? save(imageData: poster)
            }
            return info
        }
        guard let info = MuseAvatarAnimationInfo(data: data) else { throw Failure.notAnImage }
        if (try? Data(contentsOf: animationFile(name))) == data { return info }
        try write(data, to: animationFile(name))
        try? FileManager.default.removeItem(at: gadgetClipCacheFile(name))
        if name == MuseAvatarState.idle.rawValue, !FileManager.default.fileExists(atPath: original.path) {
            _ = try? save(imageData: data)
        }
        return info
    }

    private static func firstFrame(ofVideoAt url: URL) -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        guard let frame = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        #if os(iOS)
        return UIImage(cgImage: frame).pngData()
        #else
        return NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])
        #endif
    }

    /// Builds what `animationsToBuild` lists, reporting as each one finishes. A failure, such as the
    /// app leaving the screen, leaves the file to try again next time.
    func buildMissingVideos(onProgress: (Int) -> Void = { _ in }) {
        // Builds run one at a time, so anything left here was cut off, by a reinstall for example.
        for file in storedFiles where file.hasSuffix(".building.mp4") {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
        for name in animationsToBuild {
            onProgress(animationsToBuild.count)
            do {
                try MuseAvatarVideoBuilder.build(source: animationFile(name), destination: videoFile(name))
                var target = videoFile(name)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try target.setResourceValues(values)
            } catch {
                continue
            }
        }
        onProgress(animationsToBuild.count)
    }

    /// What the VM's list said about a file when it was last fetched, to notice a new version.
    func fingerprint(of name: String) -> String? {
        try? String(contentsOf: directory.appendingPathComponent("\(name).fingerprint"), encoding: .utf8)
    }

    func setFingerprint(_ fingerprint: String, of name: String) {
        try? fingerprint.write(
            to: directory.appendingPathComponent("\(name).fingerprint"),
            atomically: true,
            encoding: .utf8
        )
    }

    func gadgetStillReference() -> MuseAvatarReference? {
        guard FileManager.default.fileExists(atPath: original.path) || FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: gadgetStillCacheFile),
              let cache = try? JSONDecoder().decode(GadgetClipCache.self, from: data) else { return nil }
        return try? MuseAvatarReference(path: cache.path, revision: cache.revision, etag: cache.etag)
    }

    func setGadgetStillReference(_ reference: MuseAvatarReference) {
        guard let data = try? JSONEncoder().encode(GadgetClipCache(
            path: reference.path,
            revision: reference.revision,
            etag: reference.etag
        )) else { return }
        try? write(data, to: gadgetStillCacheFile)
    }

    func gadgetClipReference(of name: String) -> MuseAvatarReference? {
        guard MuseAvatarState.animationName(name) == name,
              availableAnimations.contains(name),
              let data = try? Data(contentsOf: gadgetClipCacheFile(name)),
              let cache = try? JSONDecoder().decode(GadgetClipCache.self, from: data) else { return nil }
        return try? MuseAvatarReference(path: cache.path, revision: cache.revision, etag: cache.etag)
    }

    func setGadgetClipReference(_ reference: MuseAvatarReference, for name: String) {
        guard MuseAvatarState.animationName(name) == name,
              let data = try? JSONEncoder().encode(GadgetClipCache(
                  path: reference.path,
                  revision: reference.revision,
                  etag: reference.etag
              )) else { return }
        try? write(data, to: gadgetClipCacheFile(name))
    }

    func videoFiles() -> [String: URL] {
        var files: [String: URL] = [:]
        for name in names(withExtension: ".mp4") { files[name] = videoFile(name) }
        return files
    }

    func duration(of name: String) -> TimeInterval? {
        MuseAvatarAnimationInfo(videoAt: videoFile(name))?.duration
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func gadgetClipCacheFile(_ name: String) -> URL {
        directory.appendingPathComponent("\(name).gadget.json")
    }
}

/// Backs the commands that show a VM file. The file comes only from the paired VM, never from a
/// URL, so these commands cannot make the device reach anywhere new.
final class MuseVMImageService {
    typealias FileReader = (String, Int, @escaping (Result<Data, Error>) -> Void) -> Void
    typealias GadgetRequester = (MuseGadgetRequest) async throws -> MuseGadgetResponse

    static let maxFileBytes = 32 * 1024 * 1024
    private static let maxGadgetAvatarBytes = 8 * 1024 * 1024
    static let maxDrawnPixelSize = 1600

    /// Set once the runtime exists; the command registry has to be built before it.
    var readVMFile: FileReader?
    var requestGadgetAPI: GadgetRequester?
    /// Asks Muse to set up its avatar, with nothing shown in the chat. Called when the VM has no list.
    var askMuseForAvatar: (() -> Void)?

    // Keep asynchronous work bound to the VM that supplied its paths. A direct VM transfer
    // publishes its own file atomically, independently of simultaneous identity downloads.
    private final class Cache {
        let legacy: MuseAvatarStore
        let light: MuseAvatarStore
        let dark: MuseAvatarStore
        let transfers: MuseAvatarStore

        init(_ base: MuseAvatarStore) {
            legacy = base
            func child(_ name: String) -> MuseAvatarStore {
                MuseAvatarStore(directory: base.storageDirectory.appendingPathComponent(name, isDirectory: true))
            }
            light = child("light")
            dark = child("dark")
            transfers = child("transfers")
        }

        func theme(dark: Bool) -> MuseAvatarStore { dark ? self.dark : light }

        // An identity revision also changes for unrelated edits (e.g. a name).
        // Only a verified new version of this same asset supersedes a VM transfer.
        func recordVersion(_ name: String, in theme: MuseAvatarStore, forNewTransfer: Bool = false) {
            let key = theme.storageDirectory.lastPathComponent + "." + name
            guard forNewTransfer || transfers.fingerprint(of: key) == nil else { return }
            guard let tag = theme.gadgetClipReference(of: name)?.etag else { return }
            transfers.setFingerprint(tag, of: key)
        }

        func prefersServer(_ name: String, in theme: MuseAvatarStore) -> Bool {
            let key = theme.storageDirectory.lastPathComponent + "." + name
            guard let previous = transfers.fingerprint(of: key),
                  let current = theme.gadgetClipReference(of: name)?.etag else { return false }
            return previous != current
        }

        func videos(in theme: MuseAvatarStore) -> [String: URL] {
            var files = legacy.videoFiles()
            let server = theme.videoFiles()
            files.merge(server) { _, new in new }
            for (name, url) in transfers.videoFiles() {
                if server[name] == nil || !prefersServer(name, in: theme) { files[name] = url }
            }
            return files
        }
    }

    private struct CacheIndex: Codable {
        let original: String
        let current: String
    }

    private let root: URL
    private var index: CacheIndex?
    private var indexURL: URL { root.appendingPathComponent("vm-cache.json") }

    private let storeLock = NSLock()
    private var activeCache: Cache
    private var activeDark: Bool
    private let videoQueue = DispatchQueue(label: "MuseGadgetLegacy.avatarVideos", qos: .userInitiated)

    init(store: MuseAvatarStore = MuseAvatarStore()) {
        root = store.storageDirectory
        activeCache = Cache(store)
        activeDark = Self.currentAppearanceIsDark
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode(CacheIndex.self, from: data),
           saved.current.count == 64, saved.current.allSatisfy(\.isHexDigit) {
            index = saved
            activeCache = cacheForVM(saved)
        }
    }

    private func cacheForVM(_ index: CacheIndex) -> Cache {
        let folder = index.current == index.original ? root : root.appendingPathComponent(index.current, isDirectory: true)
        return Cache(MuseAvatarStore(directory: folder))
    }

    func selectVM(nodeID: String, vmID: String) {
        let key = SHA256.hash(data: Data("\(nodeID)\u{0}\(vmID)".utf8)).map { String(format: "%02x", $0) }.joined()
        storeLock.lock()
        defer { storeLock.unlock() }
        guard index?.current != key else { return }
        // Upgrades keep the prior cache in place. Never promote old, unattributed files
        // to direct VM transfers. Later pairings get their own directories.
        let next = CacheIndex(original: index?.original ?? key, current: key)
        if index != nil {
            activeCache = cacheForVM(next)
            Self.post(.museAvatarChanged, nil)
        }
        index = next
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(next).write(to: indexURL, options: .atomic)
    }

    private var cache: Cache {
        storeLock.lock()
        defer { storeLock.unlock() }
        return activeCache
    }

    private var currentActiveDark: Bool {
        storeLock.lock()
        defer { storeLock.unlock() }
        return activeDark
    }

    private var sources: [MuseAvatarStore] {
        let cache = self.cache
        return [cache.transfers, cache.theme(dark: currentActiveDark), cache.legacy]
    }

    /// Switches the active theme avatar cache immediately (0 ms) when cached on disk.
    func setPreferredAppearance(dark: Bool) {
        storeLock.lock()
        let changed = (activeDark != dark)
        activeDark = dark
        storeLock.unlock()
        if changed {
            Self.post(.museAvatarChanged, nil)
        }
    }

    func currentAvatar() -> Data? {
        let cache = self.cache
        let theme = cache.theme(dark: currentActiveDark)
        if cache.prefersServer("idle", in: theme), let still = theme.load() { return still }
        return cache.transfers.load() ?? theme.load() ?? cache.legacy.load()
    }

    /// The relative form the SDK's `display.draw_file` takes, such as `workspace/picture.png`.
    static func isValidVMPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 512, !path.hasPrefix("/"), !path.contains("\\") else { return false }
        guard path.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    func avatarVideoFiles() -> [String: URL] {
        let cache = self.cache
        return cache.videos(in: cache.theme(dark: currentActiveDark))
    }

    /// Runs in the background, once for each new animation.
    func buildAvatarVideos(in targetStore: MuseAvatarStore? = nil) {
        guard let target = targetStore else {
            for source in sources { buildAvatarVideos(in: source) }
            return
        }
        videoQueue.async { [weak self] in
            var last: Int?
            target.buildMissingVideos { remaining in
                guard let self else { return }
                let isCurrent = self.sources.contains { $0 === target }
                if isCurrent {
                    Self.post(.museAvatarPreparing, remaining)
                    if let last, remaining < last { Self.post(.museAvatarChanged, nil) }
                }
                last = remaining
            }
        }
    }

    /// Legacy VM manifest retained as a fallback for older Muse versions without Gadget avatar routes.
    static let manifestPath = "workspace/pal-again/avatars.json"
    private static let syncOffKey = "avatarSyncOff"
    private static let lastAskedKey = "avatarLastAsked"
    /// Muse may be busy or fail, so it is asked again later, but not so often as to be a bother.
    private static let askInterval: TimeInterval = 24 * 3600
    private static let logger = Logger(subsystem: "com.exrector.MuseGadgetLegacy", category: "avatar")

    struct ManifestEntry: Equatable {
        let name: String
        let path: String
        let fingerprint: String
    }

    /// `{"name": "Muse", "animations": {"idle": {"path": "workspace/idle.webp", "bytes": 123}, ...}}`. Anything in
    /// an entry can change, and a change means a new file. Bad entries are left out.
    static func parseManifest(_ data: Data) -> [ManifestEntry]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let animations = root["animations"] as? [String: Any] else { return nil }
        let entries = animations.keys.sorted().compactMap { key -> ManifestEntry? in
            guard let entry = animations[key] as? [String: Any],
                  let name = MuseAvatarState.animationName(key),
                  let path = entry["path"] as? String,
                  isValidVMPath(path),
                  let encoded = try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys),
                  let fingerprint = String(data: encoded, encoding: .utf8) else { return nil }
            return ManifestEntry(name: name, path: path, fingerprint: fingerprint)
        }
        return Array(entries.prefix(32))
    }

    /// Fetches what is new on the VM. Needs no chat message and costs nothing when all is current.
    /// Pass `preferDark` directly from SwiftUI `colorScheme` changes so we do not read a stale
    /// `UIScreen.main.traitCollection.userInterfaceStyle`.
    func syncFromVM(preferDark overridePreferDark: Bool? = nil) {
        guard !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
        let cache = self.cache
        guard let requestGadgetAPI else {
            syncLegacyManifest(in: cache)
            return
        }
        let preferDark = overridePreferDark ?? Self.currentAppearanceIsDark
        setPreferredAppearance(dark: preferDark)
        Self.logger.info("avatar sync preferDark=\(preferDark, privacy: .public) override=\(overridePreferDark != nil, privacy: .public) main=\(Thread.isMainThread, privacy: .public)")
        Task { [weak self] in
            guard let self else { return }
            await self.syncGadgetAvatar(using: requestGadgetAPI, preferDark: preferDark, cache: cache)
        }
    }

    /// The system appearance at call time, read on the main thread by the caller.
    static var currentAppearanceIsDark: Bool {
        switch MuseAppearanceMode.stored {
        case .light: return false
        case .dark: return true
        case .system: break
        }
        // UITraitCollection.current is only populated during UIKit trait propagation; in a plain
        // main-queue block it reads unspecified and used to fetch the light variant, which then
        // stuck through etag caching. The screen's traits are valid at any time on main.
        #if os(iOS)
        let read = { UIScreen.main.traitCollection.userInterfaceStyle == .dark }
        #else
        let read = { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
        #endif
        if Thread.isMainThread { return read() }
        return DispatchQueue.main.sync(execute: read)
    }

    /// The solid backdrop the avatar art was drawn on, sampled from its top-left pixel the way the
    /// SDK's automatic appearance matches the content background. Nil when there is no image.
    static func backgroundColor(from data: Data) -> CGColor? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return backgroundColor(fromCGImage: image)
    }

    static func backgroundColor(fromCGImage image: CGImage) -> CGColor? {
        guard let corner = image.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        // premultipliedFirst + byteOrder32Little lays the bytes out as B, G, R, A.
        return CGColor(
            red: CGFloat(pixel[2]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[0]) / 255, alpha: 1
        )
    }

    /// The backdrop of the loop the stage actually shows. The server's dark still can stay light
    /// while its dark video is drawn on black, so the video wins over the still.
    static func backgroundColor(ofVideoAt url: URL) -> CGColor? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let frame = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        return backgroundColor(fromCGImage: frame)
    }

    private func syncLegacyManifest(in cache: Cache) {
        guard !UserDefaults.standard.bool(forKey: Self.syncOffKey), let readVMFile else { return }
        readVMFile(Self.manifestPath, 256 * 1024) { [weak self] result in
            guard let self, self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
            if case .failure(MuseVMFileError.status(404)) = result {
                self.askForAvatarIfDue()
                return
            }
            guard case .success(let data) = result, let entries = Self.parseManifest(data) else {
                Self.logger.info("Could not read the avatar list on the VM")
                return
            }
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let name = root["name"] as? String {
                MuseAgentName.save(name)
            }
            let pending = entries.filter {
                cache.legacy.fingerprint(of: $0.name) != $0.fingerprint
            }
            Self.logger.info("Avatar list: \(entries.count, privacy: .public) entries, \(pending.count, privacy: .public) new")
            self.download(pending, in: cache)
        }
    }

    private func syncGadgetAvatar(using request: GadgetRequester, preferDark: Bool, cache: Cache) async {
        do {
            let response = try await request(MuseGadgetRequest(method: "GET", path: MuseGadgetRoute.identity))
            guard self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
            guard response.status == 200, response.body.count <= 64 * 1024,
                  let identity = MuseGadgetAvatarIdentity.parse(response.body, preferDark: preferDark) else {
                if [403, 404, 405].contains(response.status) { syncLegacyManifest(in: cache) }
                return
            }
            guard identity.stillPath != nil || !identity.animationPaths.isEmpty else {
                syncLegacyManifest(in: cache)
                return
            }
            await syncAppearance(identity, dark: preferDark, cache: cache, request: request)
            // Warm the other appearance from the same snapshot, never a second identity request.
            if self.cache === cache, !cache.theme(dark: !preferDark).hasAvatar,
               let other = MuseGadgetAvatarIdentity.parse(response.body, preferDark: !preferDark) {
                await syncAppearance(other, dark: !preferDark, cache: cache, request: request)
            }
        } catch {
            Self.logger.info("Gadget avatar identity request failed")
        }
    }

    private func syncAppearance(
        _ identity: MuseGadgetAvatarIdentity, dark: Bool, cache: Cache, request: GadgetRequester
    ) async {
        let targetStore = cache.theme(dark: dark)
        #if DEBUG
        // Restrict diagnostics to standard state names. Paths and identifiers stay private.
        let known = ["idle", "listening", "thinking", "speaking", "call_speaking", "waking",
                     "making_something", "milestone_level_up", "waiting_for_subagents", "connecting"]
        let listed = known.filter { identity.animationPaths[$0] != nil }.joined(separator: ",")
        Self.logger.info("VMstateCheck dark=\(dark, privacy: .public) listed=\(identity.animationPaths.count, privacy: .public) states=\(listed, privacy: .public)")
        #endif
        await syncGadgetAnimations(identity, targetStore: targetStore, cache: cache, request: request)
        if let path = identity.stillPath {
            await syncGadgetStill(path, revision: identity.revision, targetStore: targetStore, cache: cache, request: request)
        }
    }

    private func syncGadgetAnimations(
        _ identity: MuseGadgetAvatarIdentity,
        targetStore: MuseAvatarStore,
        cache: Cache,
        request: GadgetRequester
    ) async {
        var changed = false
        #if DEBUG
        var fetched = 0
        var confirmed = 0
        #endif
        for (name, path) in identity.animationPaths.sorted(by: { $0.key < $1.key }) {
            guard self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
            let cached = targetStore.gadgetClipReference(of: name)
            let headers = cached?.conditionalHeaders(for: path) ?? [:]
            guard let gadgetRequest = try? MuseGadgetRequest(method: "GET", path: path, headers: headers) else { continue }
            do {
                let response = try await request(gadgetRequest)
                guard self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
                if response.status == 304 {
                    #if DEBUG
                    if !headers.isEmpty { confirmed += 1 }
                    #endif
                    if let cached, !headers.isEmpty, cached.revision != identity.revision {
                        let updated = try MuseAvatarReference(path: path, revision: identity.revision, etag: cached.etag)
                        targetStore.setGadgetClipReference(updated, for: name)
                    }
                    continue
                }
                guard response.status == 200,
                      !response.body.isEmpty,
                      response.body.count <= Self.maxGadgetAvatarBytes else { continue }
                do {
                    _ = try targetStore.saveAnimation(response.body, name: name)
                    #if DEBUG
                    fetched += 1
                    #endif
                    if let reference = try? MuseAvatarReference(
                        path: path,
                        revision: identity.revision,
                        etag: response.headers["etag"]
                    ) {
                        targetStore.setGadgetClipReference(reference, for: name)
                        if cache.transfers.availableAnimations.contains(name) {
                            cache.recordVersion(name, in: targetStore)
                        }
                    }
                    changed = true
                } catch {
                    Self.logger.info("Gadget avatar animation was invalid")
                }
            } catch {
                Self.logger.info("Gadget avatar animation request failed")
            }
        }
        #if DEBUG
        let ready = cache.videos(in: targetStore)
        let resolved = identity.animationPaths.keys.filter { ready[$0] != nil }.count
        Self.logger.info("VMstateCheck fetched=\(fetched, privacy: .public) confirmed=\(confirmed, privacy: .public) ready=\(resolved, privacy: .public)")
        #endif
        if changed {
            if targetStore === cache.theme(dark: currentActiveDark) { Self.post(.museAvatarChanged, nil) }
            buildAvatarVideos(in: targetStore)
        }
    }

    private func syncGadgetStill(
        _ path: String,
        revision: String?,
        targetStore: MuseAvatarStore,
        cache: Cache,
        request: GadgetRequester
    ) async {
        let cached = targetStore.gadgetStillReference()
        let headers = cached?.conditionalHeaders(for: path) ?? [:]
        var pendingRetries = 0
        while self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) {
            guard let gadgetRequest = try? MuseGadgetRequest(method: "GET", path: path, headers: headers) else { return }
            do {
                let response = try await request(gadgetRequest)
                guard self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
                if response.status == 304 {
                    guard let cached, cached.path == path, cached.etag != nil, !headers.isEmpty else {
                        Self.logger.info("Gadget avatar returned an unexpected not-modified response")
                        return
                    }
                    if let updated = try? MuseAvatarReference(path: path, revision: revision, etag: cached.etag) {
                        targetStore.setGadgetStillReference(updated)
                    }
                    return
                }
                if response.status == 202, pendingRetries < 3 {
                    pendingRetries += 1
                    let delay = MuseAvatarReference.retryDelay(response.headers["retry-after"])
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    continue
                }
                guard response.status == 200,
                      !response.body.isEmpty,
                      response.body.count <= Self.maxGadgetAvatarBytes else {
                    Self.logger.info("Gadget avatar image unavailable, HTTP \(response.status, privacy: .public)")
                    return
                }
                do {
                    try targetStore.saveGadgetStill(response.body)
                    if let updated = try? MuseAvatarReference(
                        path: path,
                        revision: revision,
                        etag: response.headers["etag"]
                    ) {
                        targetStore.setGadgetStillReference(updated)
                    }
                    if targetStore === cache.theme(dark: currentActiveDark) { Self.post(.museAvatarChanged, nil) }
                } catch {
                    Self.logger.info("Gadget avatar image was invalid")
                }
                return
            } catch {
                Self.logger.info("Gadget avatar image request failed")
                return
            }
        }
    }

    /// Nobody should have to know that an avatar has to be asked for. The first gadget to find no
    /// list asks Muse, and every other one then fetches what Muse lists.
    private func askForAvatarIfDue() {
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: Self.lastAskedKey) as? Date
        guard last.map({ Date().timeIntervalSince($0) >= Self.askInterval }) ?? true else { return }
        defaults.set(Date(), forKey: Self.lastAskedKey)
        Self.logger.info("No avatar list on the VM, asking Muse")
        askMuseForAvatar?()
    }

    private func download(_ remaining: [ManifestEntry], in cache: Cache) {
        guard let entry = remaining.first else {
            buildAvatarVideos(in: cache.legacy)
            return
        }
        let rest = Array(remaining.dropFirst())
        guard let readVMFile else { return }
        readVMFile(entry.path, Self.maxFileBytes) { [weak self] result in
            guard let self, self.cache === cache, !UserDefaults.standard.bool(forKey: Self.syncOffKey) else { return }
            if case .success(let data) = result, (try? cache.legacy.saveAnimation(data, name: entry.name)) != nil {
                cache.legacy.setFingerprint(entry.fingerprint, of: entry.name)
                Self.post(.museAvatarChanged, nil)
            }
            self.download(rest, in: cache)
        }
    }

    func playAvatar(name: String, completion: @escaping (CommandResult) -> Void) {
        let files = avatarVideoFiles()
        let ready = files.keys.sorted()
        guard let key = MuseAvatarState.animationName(name),
              files[key] != nil || sources.contains(where: { $0.availableAnimations.contains(key) }) else {
            completion(CommandResult(success: false, value: ["error": "unknown_animation", "available": ready]))
            return
        }
        guard let file = files[key], let duration = MuseAvatarAnimationInfo(videoAt: file)?.duration else {
            // Stored, but its video is still being built.
            completion(CommandResult(success: false, value: ["error": "not_ready", "available": ready]))
            return
        }
        Self.post(.museAvatarPlay, MuseAvatarPlayRequest(name: key, duration: duration))
        completion(CommandResult(success: true, value: ["playing": key, "duration_ms": Int(duration * 1000)]))
    }

    func installAvatar(path: String, state: String? = nil, completion: @escaping (CommandResult) -> Void) {
        let cache = self.cache
        let store = cache.transfers
        if let state {
            guard let name = MuseAvatarState.animationName(state) else {
                completion(CommandResult(success: false, value: ["error": "invalid_state"]))
                return
            }
            read(path: path, completion: completion) { [weak self] data in
                guard let self, self.cache === cache else {
                    completion(CommandResult(success: false, value: ["error": "not_connected"]))
                    return
                }
                do {
                    let info = try store.saveAnimation(data, name: name)
                    cache.recordVersion(name, in: cache.light, forNewTransfer: true)
                    cache.recordVersion(name, in: cache.dark, forNewTransfer: true)
                    UserDefaults.standard.removeObject(forKey: Self.syncOffKey)
                    Self.post(.museAvatarChanged, nil)
                    self.buildAvatarVideos(in: store)
                    completion(CommandResult(success: true, value: [
                        "installed": true,
                        "state": name,
                        "frames": info.delays.count,
                        "width": info.pixelWidth,
                        "height": info.pixelHeight,
                        "duration_ms": Int(info.duration * 1000),
                        "ready": store.videoFiles()[name] != nil
                    ]))
                } catch MuseAvatarStore.Failure.notAnImage {
                    completion(CommandResult(success: false, value: ["error": "not_an_image"]))
                } catch {
                    completion(CommandResult(success: false, value: ["error": "save_failed"]))
                }
            }
            return
        }
        read(path: path, completion: completion) { [weak self] data in
            guard let self, self.cache === cache else {
                completion(CommandResult(success: false, value: ["error": "not_connected"]))
                return
            }
            do {
                let png = try store.save(imageData: data)
                UserDefaults.standard.removeObject(forKey: Self.syncOffKey)
                Self.post(.museAvatarChanged, png)
                let size = MusePlatformImage(data: png)?.size ?? .zero
                completion(CommandResult(success: true, value: [
                    "installed": true,
                    "width": Int(size.width),
                    "height": Int(size.height),
                    "byte_count": png.count
                ]))
            } catch MuseAvatarStore.Failure.notAnImage {
                completion(CommandResult(success: false, value: ["error": "not_an_image"]))
            } catch {
                completion(CommandResult(success: false, value: ["error": "save_failed"]))
            }
        }
    }

    func clearAvatar() {
        // Otherwise the list on the VM would bring it straight back.
        UserDefaults.standard.set(true, forKey: Self.syncOffKey)
        cache.legacy.clear()
        Self.post(.museAvatarChanged, nil)
    }

    func draw(path: String, completion: @escaping (CommandResult) -> Void) {
        read(path: path, completion: completion) { data in
            guard let image = MuseImageScaler.scaled(data, maxPixelSize: Self.maxDrawnPixelSize) else {
                completion(CommandResult(success: false, value: ["error": "not_an_image"]))
                return
            }
            Self.post(.museDrawnImageChanged, image)
            completion(CommandResult(success: true, value: [
                "drawn": true,
                "width": Int(image.size.width),
                "height": Int(image.size.height)
            ]))
        }
    }

    func clearDrawnImage() {
        Self.post(.museDrawnImageChanged, nil)
    }

    private func read(
        path: String,
        completion: @escaping (CommandResult) -> Void,
        then use: @escaping (Data) -> Void
    ) {
        guard Self.isValidVMPath(path) else {
            completion(CommandResult(success: false, value: ["error": "invalid_path"]))
            return
        }
        guard let readVMFile else {
            completion(CommandResult(success: false, value: ["error": "not_connected"]))
            return
        }
        readVMFile(path, Self.maxFileBytes) { result in
            switch result {
            case .success(let data):
                use(data)
            case .failure(MuseVMFileError.tooLarge):
                completion(CommandResult(success: false, value: ["error": "file_too_large"]))
            case .failure(MuseVMFileError.status(let status)):
                completion(CommandResult(success: false, value: ["error": "file_unavailable", "http_status": status]))
            case .failure:
                completion(CommandResult(success: false, value: ["error": "read_failed"]))
            }
        }
    }

    private static func post(_ name: Notification.Name, _ object: Any?) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: name, object: object)
        }
    }
}

struct MuseAvatarPlayRequest {
    let name: String
    let duration: TimeInterval
}

extension Notification.Name {
    static let museAvatarPlay = Notification.Name("MuseGadgetLegacy.avatarPlay")
    static let museAvatarBackgroundChanged = Notification.Name("MuseGadgetLegacy.avatarBackground")
    static let museAvatarPreparing = Notification.Name("MuseGadgetLegacy.avatarPreparing")
    static let museAvatarChanged = Notification.Name("MuseGadgetLegacy.avatarChanged")
    static let museDrawnImageChanged = Notification.Name("MuseGadgetLegacy.drawnImageChanged")
}

/// A deliberately narrow user-visible part of the VM filesystem. The daemon accepts home-relative
/// paths, but Pal Again never exposes that whole namespace to the UI.
final class MuseDocumentStore {
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pal Again Documents", isDirectory: true)
    }

    func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ))?.filter { !$0.hasDirectoryPath }.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left > right
        } ?? []
    }

    func save(_ data: Data, named name: String) throws -> URL {
        guard data.count <= MuseDocumentPath.maxBytes,
              let remote = MuseDocumentPath.remotePath(name),
              let localName = MuseDocumentPath.localName(for: remote) else {
            throw MuseRuntimeError.payloadTooLarge
        }
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        let destination = directory.appendingPathComponent(localName, isDirectory: false)
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return destination
    }

    func remove(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
