// The depacketizer is ported from the Muse Gadget SDK, branch anantn/linux-video-calls (commit
// 77c7e27), linux/src/musegadget/rtc/rtp.py. Copyright (c) Meta Platforms, Inc. and affiliates.
// Licensed under the Apache License, Version 2.0.

import AVFoundation
import CoreMedia
#if os(iOS)
import UIKit
#else
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
#endif
import VideoToolbox

/// Orders slightly out-of-order UDP RTP packets by 16-bit sequence number before depacketization,
/// eliminating false frame drops caused by normal Wi-Fi packet reordering.
final class MuseRTPReorderBuffer {
    private let maxWindow: UInt16
    private var expectedSequence: UInt16?
    private var buffered: [UInt16: MuseRTPPacket] = [:]

    init(maxWindow: UInt16 = 24) {
        self.maxWindow = max(2, min(maxWindow, 256))
    }

    func reset() {
        expectedSequence = nil
        buffered.removeAll()
    }

    func push(_ packet: MuseRTPPacket) -> [MuseRTPPacket] {
        guard var expected = expectedSequence else {
            expectedSequence = packet.sequence &+ 1
            return [packet]
        }
        let diff = packet.sequence &- expected
        if diff == 0 {
            var out = [packet]
            expected &+= 1
            while let next = buffered.removeValue(forKey: expected) {
                out.append(next)
                expected &+= 1
            }
            expectedSequence = expected
            return out
        }
        if diff >= 0x8000 {
            // Duplicate or packet older than our already emitted cursor.
            return []
        }
        if diff < maxWindow {
            if buffered[packet.sequence] == nil {
                buffered[packet.sequence] = packet
            }
            return []
        }
        // Gap exceeded window (real loss or stream restart): flush buffered packets in sequence order.
        let ordered = buffered.values.sorted { ($0.sequence &- expected) < ($1.sequence &- expected) }
        buffered.removeAll()
        var out = ordered
        out.append(packet)
        expectedSequence = packet.sequence &+ 1
        return out
    }
}

/// Pre-packaged H.264 access unit built off the main thread so UI rendering only enqueues the sample.
struct MuseVideoPreparedUnit {
    let sps: Data?
    let pps: Data?
    let blockBuffer: CMBlockBuffer?
    let byteCount: Int
    let isKeyframe: Bool
    let rtpTimestamp: UInt32

    static func prepare(nals: [Data], rtpTimestamp: UInt32) -> MuseVideoPreparedUnit {
        var sps: Data?
        var pps: Data?
        var isKeyframe = false
        var totalBytes = 0
        var pictureNALs: [Data] = []
        pictureNALs.reserveCapacity(nals.count)

        for nal in nals {
            guard let first = nal.first else { continue }
            let kind = first & 0x1F
            switch kind {
            case 7: sps = nal
            case 8: pps = nal
            case 9: break  // access unit delimiter
            default:
                if kind == 5 { isKeyframe = true }
                pictureNALs.append(nal)
                totalBytes += 4 + nal.count
            }
        }

        var blockBuffer: CMBlockBuffer?
        if totalBytes > 0 {
            var created: CMBlockBuffer?
            if CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: totalBytes,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: totalBytes,
                flags: 0,
                blockBufferOut: &created
            ) == noErr, let created, CMBlockBufferAssureBlockMemory(created) == noErr {
                var offset = 0
                var ok = true
                for nal in pictureNALs {
                    var lenBE = UInt32(nal.count).bigEndian
                    let headerStatus = withUnsafeBytes(of: &lenBE) { raw in
                        CMBlockBufferReplaceDataBytes(
                            with: raw.baseAddress!,
                            blockBuffer: created,
                            offsetIntoDestination: offset,
                            dataLength: 4
                        )
                    }
                    offset += 4
                    let bodyStatus = nal.withUnsafeBytes { raw -> OSStatus in
                        guard let base = raw.baseAddress else { return noErr }
                        return CMBlockBufferReplaceDataBytes(
                            with: base,
                            blockBuffer: created,
                            offsetIntoDestination: offset,
                            dataLength: nal.count
                        )
                    }
                    offset += nal.count
                    if headerStatus != noErr || bodyStatus != noErr {
                        ok = false
                        break
                    }
                }
                if ok { blockBuffer = created }
            }
        }

        return MuseVideoPreparedUnit(
            sps: sps,
            pps: pps,
            blockBuffer: blockBuffer,
            byteCount: totalBytes,
            isKeyframe: isKeyframe,
            rtpTimestamp: rtpTimestamp
        )
    }
}

/// Reassembles RTP H.264 (RFC 6184) into access units; drops a unit on loss or overflow and
/// waits for the next keyframe, as the SDK's H264Depacketizer.
final class MuseH264Depacketizer {
    private static let maxUnitBytes = 2 * 1024 * 1024
    private static let maxUnitNALs = 256

    private var nals: [Data] = []
    private var bytes = 0
    private var fragment: Data?
    private var expectedSequence: UInt16?
    private var broken = false
    private(set) var needsKeyframe = true

    /// The NAL units of a finished access unit, without start codes, or nil.
    func push(_ packet: MuseRTPPacket) -> [Data]? {
        if let expected = expectedSequence, packet.sequence != expected { drop() }
        expectedSequence = packet.sequence &+ 1
        if !broken {
            consume(packet.payload)
            if bytes > Self.maxUnitBytes || nals.count > Self.maxUnitNALs { drop() }
        }
        guard packet.marker else { return nil }
        if fragment != nil { drop() }  // a fragmented NAL left unfinished at the marker
        let unit = nals
        let wasBroken = broken
        nals = []
        bytes = 0
        fragment = nil
        broken = false
        guard !wasBroken, !unit.isEmpty else { return nil }
        if unit.contains(where: { $0.first.map { $0 & 0x1F == 5 } ?? false }) { needsKeyframe = false }
        return needsKeyframe ? nil : unit
    }

    private func drop() {
        nals = []
        bytes = 0
        fragment = nil
        broken = true
        needsKeyframe = true
    }

    private func consume(_ payload: Data) {
        let count = payload.count
        guard count > 0 else { return }
        let base = payload.startIndex
        let first = payload[base]
        bytes += count
        let kind = first & 0x1F
        if (1...23).contains(kind) {
            nals.append(payload)
        } else if kind == 24 {  // STAP-A
            var offset = 1
            while offset + 2 <= count {
                let size = Int(payload[base + offset]) << 8 | Int(payload[base + offset + 1])
                offset += 2
                if size > 0, offset + size <= count {
                    nals.append(payload[(base + offset)..<(base + offset + size)])
                }
                offset += size
            }
        } else if kind == 28, count >= 2 {  // FU-A; the fragment itself may be empty
            let b1 = payload[base + 1]
            let start = b1 & 0x80 != 0
            let end = b1 & 0x40 != 0
            if start { fragment = Data([(first & 0xE0) | (b1 & 0x1F)]) }
            guard fragment != nil else {
                drop()  // a fragment without its start
                return
            }
            if count > 2 {
                fragment?.append(payload[(base + 2)..<(base + count)])
            }
            if end, let whole = fragment {
                nals.append(whole)
                fragment = nil
            }
        }
    }
}

/// Shows Muse's H.264 video with the system's hardware decoder: access units become
/// length-prefixed sample buffers for an AVSampleBufferDisplayLayer. Main thread only.
///
/// Each frame is shown at its RTP time (90 kHz) on a clock that runs `delay` behind the first
/// frame, as a player such as mpv or ffplay (the SDK's video outputs) paces by timestamps. That
/// smooths uneven delivery, and with the same 600 ms that replies' audio waits before playing,
/// Muse's lips stay with its voice instead of running ahead of it.
/// Where Muse's avatar is in its video, so a window of another shape can frame the avatar itself.
/// Muse renders every avatar on white, so whatever is not near-white is the avatar.
enum MuseSubjectFraming {
    /// The normalized box of the luma samples darker than `threshold`, or nil for a blank frame.
    static func bounds(luma: UnsafePointer<UInt8>, width: Int, height: Int, rowBytes: Int,
                       threshold: UInt8 = 225, step: Int = 4) -> CGRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        var y = 0
        while y < height {
            let row = luma + y * rowBytes
            var x = 0
            while x < width {
                if row[x] < threshold {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
                x += step
            }
            y += step
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        return CGRect(x: CGFloat(minX) / w, y: CGFloat(minY) / h,
                      width: CGFloat(min(maxX + step, width) - minX) / w,
                      height: CGFloat(min(maxY + step, height) - minY) / h)
    }

    /// The video layer's frame inside `bounds` that shows the avatar (`subject`, normalized within a
    /// `video`-sized picture) whole and centred, with `margin` of the window on each side. A small
    /// avatar is enlarged at most to fill the window with the picture, so it never turns into a blur.
    static func layerFrame(bounds: CGSize, video: CGSize, subject: CGRect, margin: CGFloat = 0.03) -> CGRect {
        guard bounds.width > 0, bounds.height > 0, video.width > 0, video.height > 0,
              subject.width > 0, subject.height > 0 else { return CGRect(origin: .zero, size: bounds) }
        let room = 1 - 2 * margin
        let fitSubject = min(bounds.width * room / (subject.width * video.width),
                             bounds.height * room / (subject.height * video.height))
        let fillPicture = max(bounds.width / video.width, bounds.height / video.height)
        let scale = min(fitSubject, fillPicture * 1.5)
        let size = CGSize(width: video.width * scale, height: video.height * scale)
        let centre = CGPoint(x: (subject.midX) * size.width, y: (subject.midY) * size.height)
        return CGRect(x: bounds.width / 2 - centre.x, y: bounds.height / 2 - centre.y,
                      width: size.width, height: size.height)
    }
}

#if os(iOS)
protocol MuseCallPiP: AnyObject {
    func invalidate()
}
#endif

final class MuseVideoRenderer {
    private let lock = NSLock()
    private var _pictureInPictureActive = false
    /// Owns the Picture in Picture coordinator for this call's renderer, so a SwiftUI view
    /// rebuild can never deallocate the PiP controller and kill the floating window.
    #if os(iOS)
    var pipCoordinator: MuseCallPiP?

    func endPictureInPicture() {
        let current = pipCoordinator
        pipCoordinator = nil
        current?.invalidate()
        pictureInPictureActive = false
    }
    #endif
    var pictureInPictureActive: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _pictureInPictureActive
        }
        set {
            lock.lock()
            _pictureInPictureActive = newValue
            lock.unlock()
        }
    }
    /// The avatar's box in the picture (normalized), grown with each keyframe looked at, so a
    /// gesture or a lean is never cut off. Called on the main queue.
    var onSubject: ((CGRect) -> Void)?
    private var subject: CGRect?
    private var keyframesLooked = 0
    private var keyframesSeen = 0
    private var decoder: VTDecompressionSession?
    private var decoderFormat: CMVideoFormatDescription?
    static let delay: TimeInterval = 0.6
    private var timebase: CMTimebase?
    private var lastRaw: UInt32?
    private var wraps: Int64 = 0
    let layer = AVSampleBufferDisplayLayer()
    /// Asked when the picture needs a fresh keyframe: the layer failed or no format is known yet.
    var onNeedsKeyframe: (() -> Void)?
    /// The picture's size from the stream's parameter sets, once known.
    var onSize: ((CGSize) -> Void)?
    private var _framesShown = 0
    var framesShown: Int {
        lock.lock()
        defer { lock.unlock() }
        return _framesShown
    }
    private var awaitingKeyframeAfterFlush = false
    private var format: CMVideoFormatDescription?
    private var sps: Data?
    private var pps: Data?
    #if os(macOS)
    let cutoutLayer: CALayer = {
        let l = CALayer()
        l.contentsGravity = .resizeAspect
        l.backgroundColor = NSColor.clear.cgColor
        l.isHidden = true
        return l
    }()
    var removeCallBackground: Bool = false {
        didSet {
            guard removeCallBackground != oldValue else { return }
            let enabled = removeCallBackground
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.layer.isHidden = enabled
                self.cutoutLayer.isHidden = !enabled
                if !enabled {
                    self.cutoutLayer.contents = nil
                }
                CATransaction.commit()
            }
        }
    }
    private var callDecoder: VTDecompressionSession?
    private var callDecoderFormat: CMVideoFormatDescription?
    private let cutoutQueue = DispatchQueue(label: "PalMacAgain.callCutout", qos: .userInteractive)
    private let cutoutLock = NSLock()
    private var cutoutBusy = false
    private var lastCutoutMask: CIImage?
    private var lastCutoutMaskTime: CFTimeInterval = 0
    private static let cutoutCIContext: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.useSoftwareRenderer: false])
        }
        return CIContext(options: [.useSoftwareRenderer: false])
    }()
    #endif

    init() {
        layer.videoGravity = .resizeAspect
    }

    func reset() {
        #if os(iOS)
        // Detach AVKit before removing the last frame, outside the renderer lock.
        endPictureInPicture()
        #endif
        lock.lock()
        defer { lock.unlock() }
        layer.flushAndRemoveImage()
        layer.controlTimebase = nil
        timebase = nil
        lastRaw = nil
        wraps = 0
        format = nil
        sps = nil
        pps = nil
        _framesShown = 0
        awaitingKeyframeAfterFlush = false
        subject = nil
        keyframesLooked = 0
        keyframesSeen = 0
        if let decoder { VTDecompressionSessionInvalidate(decoder) }
        decoder = nil
        decoderFormat = nil
        #if os(macOS)
        if let callDecoder { VTDecompressionSessionInvalidate(callDecoder) }
        callDecoder = nil
        callDecoderFormat = nil
        cutoutLock.lock()
        cutoutBusy = false
        lastCutoutMask = nil
        lastCutoutMaskTime = 0
        cutoutLock.unlock()
        DispatchQueue.main.async { [weak self] in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self?.cutoutLayer.contents = nil
            CATransaction.commit()
        }
        #endif
    }

    /// Clears stale queued video frames and resets presentation timing on foreground return
    /// without wiping the last shown image. Drops P-frames until the requested keyframe arrives.
    func flushAfterBackground() {
        lock.lock()
        defer { lock.unlock() }
        layer.flush()
        layer.controlTimebase = nil
        timebase = nil
        awaitingKeyframeAfterFlush = true
    }

    func enqueue(_ nals: [Data], rtpTimestamp: UInt32) {
        enqueue(MuseVideoPreparedUnit.prepare(nals: nals, rtpTimestamp: rtpTimestamp))
    }

    /// Thread-safe: can be called directly from `media.queue` without hopping to `DispatchQueue.main`.
    func enqueue(_ unit: MuseVideoPreparedUnit) {
        lock.lock()
        if awaitingKeyframeAfterFlush {
            guard unit.isKeyframe else {
                lock.unlock()
                return
            }
            awaitingKeyframeAfterFlush = false
        }
        let time = presentationTime(unit.rtpTimestamp)
        var needsKeyframe = false
        if layer.status == .failed {
            layer.flush()
            needsKeyframe = true
        }
        if let newSPS = unit.sps, newSPS != sps {
            sps = newSPS
            format = nil
        }
        if let newPPS = unit.pps, newPPS != pps {
            pps = newPPS
            format = nil
        }
        var reportedSize: CGSize?
        if format == nil, let sps, let pps {
            format = Self.makeFormat(sps: sps, pps: pps)
            if let format {
                let size = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: true, useCleanAperture: true)
                if size.width > 0, size.height > 0 { reportedSize = size }
            }
        }
        guard let format else {
            lock.unlock()
            onNeedsKeyframe?()
            return
        }
        guard let block = unit.blockBuffer, unit.byteCount > 0,
              let sample = Self.makeSample(block: block, byteCount: unit.byteCount, format: format, time: time) else {
            lock.unlock()
            if needsKeyframe { onNeedsKeyframe?() }
            return
        }
        layer.enqueue(sample)
        _framesShown += 1
        let isKeyframe = unit.isKeyframe
        let activeFormat = format
        lock.unlock()

        if needsKeyframe { onNeedsKeyframe?() }
        if let reportedSize {
            if Thread.isMainThread {
                onSize?(reportedSize)
            } else {
                DispatchQueue.main.async { [weak self] in self?.onSize?(reportedSize) }
            }
        }
        if isKeyframe {
            DispatchQueue.main.async { [weak self] in
                self?.lookForSubject(sample, format: activeFormat)
            }
        }
        #if os(macOS) && arch(arm64)
        if removeCallBackground {
            decodeForCallCutout(sample, format: activeFormat)
        }
        #endif
    }

    #if os(macOS) && arch(arm64)
    private func decodeForCallCutout(_ sample: CMSampleBuffer, format: CMVideoFormatDescription) {
        guard #available(macOS 14.0, *) else { return }
        cutoutLock.lock()
        let busy = cutoutBusy
        cutoutLock.unlock()
        if busy { return }

        lock.lock()
        if callDecoder == nil || callDecoderFormat.map({ !CMFormatDescriptionEqual($0, otherFormatDescription: format) }) ?? true {
            if let callDecoder { VTDecompressionSessionInvalidate(callDecoder) }
            callDecoder = nil
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA
            ]
            var session: VTDecompressionSession?
            if VTDecompressionSessionCreate(
                allocator: kCFAllocatorDefault,
                formatDescription: format,
                decoderSpecification: nil,
                imageBufferAttributes: attributes as CFDictionary,
                outputCallback: nil,
                decompressionSessionOut: &session
            ) == noErr, let session {
                callDecoder = session
                callDecoderFormat = format
            }
        }
        let activeSession = callDecoder
        lock.unlock()

        guard let activeSession else { return }
        VTDecompressionSessionDecodeFrame(
            activeSession,
            sampleBuffer: sample,
            flags: [._EnableAsynchronousDecompression],
            infoFlagsOut: nil
        ) { [weak self] status, _, imageBuffer, _, _ in
            guard let self, status == noErr, let imageBuffer else { return }
            self.cutoutLock.lock()
            if self.cutoutBusy {
                self.cutoutLock.unlock()
                return
            }
            self.cutoutBusy = true
            self.cutoutLock.unlock()

            self.cutoutQueue.async { [weak self] in
                guard let self else { return }
                defer {
                    self.cutoutLock.lock()
                    self.cutoutBusy = false
                    self.cutoutLock.unlock()
                }
                guard self.removeCallBackground else { return }
                let source = CIImage(cvPixelBuffer: imageBuffer)
                let now = CACurrentMediaTime()

                self.cutoutLock.lock()
                var mask = self.lastCutoutMask
                let needsFreshMask = (mask == nil) || (now - self.lastCutoutMaskTime >= 0.065)
                self.cutoutLock.unlock()

                if needsFreshMask {
                    let request = VNGenerateForegroundInstanceMaskRequest()
                    let handler = VNImageRequestHandler(ciImage: source, options: [:])
                    if (try? handler.perform([request])) != nil,
                       let obs = request.results?.first,
                       let maskBuf = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
                        mask = CIImage(cvPixelBuffer: maskBuf)
                        self.cutoutLock.lock()
                        self.lastCutoutMask = mask
                        self.lastCutoutMaskTime = now
                        self.cutoutLock.unlock()
                    }
                }

                guard let activeMask = mask else { return }
                let filter = CIFilter.blendWithMask()
                filter.inputImage = source
                filter.backgroundImage = CIImage.empty()
                filter.maskImage = activeMask
                guard let out = filter.outputImage,
                      let cgImage = Self.cutoutCIContext.createCGImage(out, from: source.extent) else {
                    return
                }

                DispatchQueue.main.async { [weak self] in
                    guard let self, self.removeCallBackground else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.cutoutLayer.contents = cgImage
                    CATransaction.commit()
                }
            }
        }
    }
    #endif

    /// Decodes at most the initial keyframe(s) until the avatar's bounds are found once, then shuts
    /// down the secondary decoder so mid-call gestures never jump the crop or waste CPU/VPU.
    private func lookForSubject(_ sample: CMSampleBuffer, format: CMVideoFormatDescription) {
        keyframesSeen += 1
        guard subject == nil, keyframesLooked < 2 else { return }
        keyframesLooked += 1
        if decoder == nil || decoderFormat.map({ !CMFormatDescriptionEqual($0, otherFormatDescription: format) }) ?? true {
            if let decoder { VTDecompressionSessionInvalidate(decoder) }
            decoder = nil
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
            var session: VTDecompressionSession?
            guard VTDecompressionSessionCreate(
                allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
                imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &session
            ) == noErr, let session else { return }
            decoder = session
            decoderFormat = format
        }
        guard let decoder else { return }
        VTDecompressionSessionDecodeFrame(
            decoder, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil
        ) { [weak self] status, _, image, _, _ in
            guard status == noErr, let image else { return }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return }
            let found = MuseSubjectFraming.bounds(
                luma: base.assumingMemoryBound(to: UInt8.self),
                width: CVPixelBufferGetWidthOfPlane(image, 0), height: CVPixelBufferGetHeightOfPlane(image, 0),
                rowBytes: CVPixelBufferGetBytesPerRowOfPlane(image, 0)
            )
            guard let found else { return }
            DispatchQueue.main.async {
                guard let self, self.subject == nil else { return }
                self.subject = found
                if let activeDecoder = self.decoder {
                    VTDecompressionSessionInvalidate(activeDecoder)
                    self.decoder = nil
                    self.decoderFormat = nil
                }
                self.onSubject?(found)
            }
        }
    }

    private static func makeFormat(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        var description: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { spsBytes in
            pps.withUnsafeBytes { ppsBytes -> OSStatus in
                let pointers = [spsBytes.bindMemory(to: UInt8.self).baseAddress!, ppsBytes.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &description
                )
            }
        }
        return status == noErr ? description : nil
    }

    /// AVCC: each NAL unit after a 4-byte big-endian length, shown as soon as it decodes.
    /// The frame's time on the layer's clock, starting or restarting that clock when needed.
    private func presentationTime(_ raw: UInt32) -> CMTime {
        if let lastRaw, raw < lastRaw, lastRaw - raw > 0x8000_0000 { wraps += 1 }
        lastRaw = raw
        let time = CMTime(value: wraps << 32 | Int64(raw), timescale: 90_000)
        let target = CMTimeSubtract(time, CMTime(seconds: Self.delay, preferredTimescale: 90_000))
        if let timebase {
            // Far behind or far ahead of the clock (a stall, a restart): line up again.
            let lag = CMTimeGetSeconds(CMTimebaseGetTime(timebase)) - CMTimeGetSeconds(time)
            if lag > 1 || lag < -3 { CMTimebaseSetTime(timebase, time: target) }
        } else {
            var created: CMTimebase?
            if CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(),
                                               timebaseOut: &created) == noErr, let created {
                CMTimebaseSetTime(created, time: target)
                CMTimebaseSetRate(created, rate: 1)
                layer.controlTimebase = created
                timebase = created
            }
        }
        return time
    }

    private static func makeSample(block: CMBlockBuffer, byteCount: Int, format: CMVideoFormatDescription, time: CMTime) -> CMSampleBuffer? {
        var sample: CMSampleBuffer?
        var size = byteCount
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sample
        ) == noErr, let sample else { return nil }
        return sample
    }
}

#if os(iOS)
/// Hosts the renderer's layer in SwiftUI.
final class MuseVideoLayerView: UIView {
    /// When both are known, the avatar inside the picture is framed to the view, not the picture.
    var subject: CGRect? { didSet { if subject != oldValue { setNeedsLayout() } } }
    var videoSize: CGSize? { didSet { if videoSize != oldValue { setNeedsLayout() } } }

    var renderer: MuseVideoRenderer? {
        didSet {
            oldValue?.layer.removeFromSuperlayer()
            if let renderer { layer.addSublayer(renderer.layer) }
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let subject, let videoSize {
            renderer?.layer.videoGravity = .resizeAspect
            renderer?.layer.frame = MuseSubjectFraming.layerFrame(bounds: bounds.size, video: videoSize, subject: subject, margin: 0.08)
        } else {
            renderer?.layer.frame = bounds
        }
        CATransaction.commit()
    }
}
#else
/// AppKit-хост для `MuseVideoRenderer.layer` (и `cutoutLayer` при прозрачном фоне) во время видеозвонка.
final class MuseVideoLayerView: NSView {
    var subject: CGRect? { didSet { if subject != oldValue { needsLayout = true } } }
    var videoSize: CGSize? { didSet { if videoSize != oldValue { needsLayout = true } } }
    var customCornerRadius: CGFloat? { didSet { if customCornerRadius != oldValue { needsLayout = true } } }
    var removeBackground: Bool = false {
        didSet {
            if removeBackground != oldValue {
                renderer?.removeCallBackground = removeBackground
                needsLayout = true
            }
        }
    }

    var renderer: MuseVideoRenderer? {
        didSet {
            oldValue?.layer.removeFromSuperlayer()
            oldValue?.cutoutLayer.removeFromSuperlayer()
            wantsLayer = true
            if let renderer {
                renderer.removeCallBackground = removeBackground
                layer?.addSublayer(renderer.layer)
                layer?.addSublayer(renderer.cutoutLayer)
            }
            needsLayout = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = min(bounds.width, bounds.height)
        layer?.cornerRadius = customCornerRadius ?? (side * 0.5)
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = removeBackground ? NSColor.clear.cgColor : NSColor.white.cgColor
        renderer?.layer.videoGravity = .resizeAspect
        renderer?.layer.isHidden = removeBackground
        renderer?.cutoutLayer.isHidden = !removeBackground

        let targetFrame: CGRect
        if let videoSize, videoSize.width > 0, videoSize.height > 0 {
            let aspect = videoSize.width / videoSize.height
            if let subject, subject.width > 0.05, subject.height > 0.05 {
                // Вписываем ширину персонажа в безопасную зону круга (76% диаметра),
                // чтобы уши/голова любого аватара не заходили за дугу окружности.
                let desiredWidth = (side * 0.76) / subject.width
                let minWidth = aspect < 1.0 ? side * 0.76 : side
                let maxWidth = side * 1.45
                let targetWidth = min(maxWidth, max(minWidth, desiredWidth))
                let targetHeight = targetWidth / aspect
                let x = bounds.width * 0.5 - subject.midX * targetWidth

                // Оптический центр лица/головы (от макушки вниз ~0.55 ширины головы или ~0.38 высоты).
                let headSpan = min(subject.height * 0.38, subject.width * 0.55)
                let focusFromTop = (subject.minY + headSpan) * targetHeight
                // В AppKit координаты Y идут снизу вверх: ставим focusFromTop в центр круга,
                // и гарантируем верхний отступ над макушкой (>= 10% диаметра).
                let focusFromBottom = targetHeight - focusFromTop
                var y = bounds.height * 0.5 - focusFromBottom
                let crownFromBottom = targetHeight - subject.minY * targetHeight
                let maxYForCrown = (bounds.height - side * 0.10) - crownFromBottom
                y = min(y, maxYForCrown)
                targetFrame = CGRect(x: x, y: y, width: targetWidth, height: targetHeight)
            } else {
                let targetWidth = aspect < 1.0 ? side * 0.85 : side
                let targetHeight = targetWidth / aspect
                targetFrame = CGRect(
                    x: (bounds.width - targetWidth) * 0.5,
                    y: (bounds.height - targetHeight) * 0.5,
                    width: targetWidth,
                    height: targetHeight
                )
            }
        } else {
            targetFrame = bounds
        }
        renderer?.layer.frame = targetFrame
        renderer?.cutoutLayer.frame = targetFrame
        CATransaction.commit()
    }
}
#endif
