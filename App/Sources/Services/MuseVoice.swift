import Accelerate
import AVFoundation
import Foundation

/// Splits a streamed NDJSON body into JSON objects. Lines that are not objects are skipped, and a
/// line that grows past the limit is dropped instead of buffering without end.
struct MuseNDJSONLines {
    private var buffer = Data()
    private var discardingLine = false
    private let maxLine: Int

    init(maxLine: Int = 1024 * 1024) {
        self.maxLine = max(0, maxLine)
    }

    mutating func feed(_ data: Data) -> [[String: Any]] {
        var records: [[String: Any]] = []
        var cursor = data.startIndex
        while cursor < data.endIndex {
            let newline = data[cursor...].firstIndex(of: 0x0A)
            let end = newline ?? data.endIndex
            if !discardingLine {
                if end - cursor <= maxLine - buffer.count {
                    buffer.append(contentsOf: data[cursor..<end])
                    if newline != nil,
                       let object = try? JSONSerialization.jsonObject(with: buffer) as? [String: Any] {
                        records.append(object)
                    }
                } else {
                    // Do not parse the suffix of an oversized record as a new JSON event.
                    discardingLine = true
                    buffer.removeAll()
                }
            }
            guard let newline else { break }
            buffer.removeAll()
            discardingLine = false
            cursor = data.index(after: newline)
        }
        return records
    }
}

/// Transcript semantics of the SDK's dictation-field stream. Final events commit a segment,
/// not the whole turn; the stream must close successfully after the request is half-closed.
/// Independent of the chat timeline and microphone capture: never sends a chat message.
struct MuseDictationTranscript {
    private let maxBytes: Int
    private var committed = ""
    private var partial = ""
    private var full = false
    private(set) var hasError = false
    private(set) var isFinished = false
    private(set) var isFinal = false

    init(maxBytes: Int = 16 * 1024) {
        self.maxBytes = max(0, maxBytes)
    }

    var text: String {
        bounded(join(committed, partial))
    }

    mutating func receive(_ event: [String: Any]) {
        guard !isFinished else { return }
        switch event["type"] as? String {
        case "partial":
            if !full, let text = event["text"] as? String {
                partial = bounded(text)
            }
        case "final":
            guard !full else { return }
            let next = join(committed, event["text"] as? String ?? "")
            committed = bounded(next)
            partial = ""
            full = next.utf8.count >= maxBytes
        case "error":
            hasError = true
        default:
            break
        }
    }

    mutating func finish(status: Int?, requestEnded: Bool, transportSucceeded: Bool) {
        guard !isFinished else { return }
        isFinished = true
        isFinal = requestEnded && transportSucceeded && !hasError
            && status.map { (200..<300).contains($0) } == true
    }

    private func join(_ left: String, _ right: String) -> String {
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return left + " " + right
    }

    /// Keep complete Swift Characters, including multi-scalar emoji and combining marks.
    private func bounded(_ value: String) -> String {
        guard value.utf8.count > maxBytes else { return value }
        var result = ""
        var remaining = maxBytes
        for character in value {
            let size = String(character).utf8.count
            guard size <= remaining else { break }
            result.append(character)
            remaining -= size
        }
        return result
    }
}

/// The audio format and event shapes of the SDK's dictation and realtime voice routes:
/// PCM16 little-endian, mono, 24 kHz, sent as 960-sample `input_audio_buffer.append` lines.
enum MuseVoiceEvents {
    static let sampleRate = 24_000
    static let frameSamples = 960
    static let frameBytes = frameSamples * 2
    private static let maxDeltaBytes = sampleRate * 2 * 4

    /// The PCM in a reply audio event, or nil for any other event or a malformed one.
    static func audio(from event: [String: Any]) -> Data? {
        let encoded: String?
        switch event["type"] as? String {
        case "continuous_audio_video.delta":
            guard let audio = event["audio_delta"] as? [String: Any] else { return nil }
            if let format = audio["format"] as? [String: Any] {
                let type = format["type"] as? String ?? ""
                guard type.isEmpty || type == "audio/pcm",
                      (format["rate"] as? Int) == sampleRate else { return nil }
            }
            guard (audio["num_channels"] as? Int ?? 1) == 1 else { return nil }
            encoded = audio["audio_frames"] as? String
        case "response.output_audio.delta", "response.audio.delta":
            encoded = event["delta"] as? String
        default:
            return nil
        }
        guard let encoded, let pcm = Data(base64Encoded: encoded),
              pcm.count % 2 == 0, pcm.count <= maxDeltaBytes else { return nil }
        return pcm
    }

    static func appendLine(_ pcm: Data) -> Data {
        let event: [String: Any] = [
            "type": "input_audio_buffer.append",
            "audio": pcm.base64EncodedString(),
            "send_timestamp_ms": Int(Date().timeIntervalSince1970 * 1000)
        ]
        var line = (try? JSONSerialization.data(withJSONObject: event)) ?? Data()
        line.append(0x0A)
        return line
    }

    static func line(_ event: [String: Any]) -> Data {
        var line = (try? JSONSerialization.data(withJSONObject: event)) ?? Data()
        line.append(0x0A)
        return line
    }
}

enum MuseVoiceTime {
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func rfc3339(_ date: Date) -> String { formatter.string(from: date) }
}

/// Converts any PCM buffer to mono PCM16 at `sampleRate` (24 kHz for realtime voice, 48 kHz for media calls).
final class MuseVoiceResampler {
    let output: AVAudioFormat
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    init(sampleRate: Double = Double(MuseVoiceEvents.sampleRate)) {
        self.output = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: true
        )!
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> Data {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return Data() }
        // Fast path: hardware already runs at target sample rate (e.g. 48 kHz Float32 -> 48 kHz Int16).
        // Uses Accelerate/vDSP SIMD clipping + scaling + Int16 conversion with zero AVAudioConverter.
        if abs(buffer.format.sampleRate - output.sampleRate) < 1.0,
           buffer.format.commonFormat == .pcmFormatFloat32,
           let floatChannel = buffer.floatChannelData?[0] {
            var scaled = [Float](repeating: 0, count: frames)
            var minVal: Float = -1.0
            var maxVal: Float = 1.0
            var scale: Float = 32_767.0
            vDSP_vclip(floatChannel, 1, &minVal, &maxVal, &scaled, 1, vDSP_Length(frames))
            vDSP_vsmul(scaled, 1, &scale, &scaled, 1, vDSP_Length(frames))
            var data = Data(count: frames * 2)
            data.withUnsafeMutableBytes { raw in
                guard let dst = raw.bindMemory(to: Int16.self).baseAddress else { return }
                vDSP_vfix16(scaled, 1, dst, 1, vDSP_Length(frames))
            }
            return data
        }
        if inputFormat != buffer.format {
            inputFormat = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: output)
            if let converter, buffer.format.channelCount > 2 {
                converter.channelMap = [0]
            }
        }
        guard let converter else { return Data() }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(frames) * ratio) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return Data() }
        var supplied = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, converted.frameLength > 0, let samples = converted.int16ChannelData else { return Data() }
        return Data(bytes: samples[0], count: Int(converted.frameLength) * 2)
    }
}

/// Speaks text with the iOS synthesizer into 24 kHz PCM16, for device checks of the voice routes.
enum MuseSpeechPCM {
    static func render(_ text: String, with synthesizer: AVSpeechSynthesizer, completion: @escaping (Data) -> Void) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        let resampler = MuseVoiceResampler()
        var pcm = Data()
        var finished = false
        synthesizer.write(utterance) { buffer in
            guard !finished else { return }
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else {
                finished = true
                DispatchQueue.main.async { completion(pcm) }
                return
            }
            pcm.append(resampler.convert(buffer))
        }
    }
}
