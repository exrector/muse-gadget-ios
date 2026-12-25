import AppKit
import AVFoundation
import SwiftUI

// MARK: - Shared Skin Models & Preferences

struct GadgetChatEntry: Identifiable, Equatable {
    let id: String
    let role: String
    let text: String
    let timestamp: Date

    var isUser: Bool { role == "user" }
}

enum CompanionBallVariant: String, CaseIterable, Identifiable {
    case classic
    case great
    case ultra
    case premier
    case luxury
    case master

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Poké Ball"
        case .great: return "Great Ball"
        case .ultra: return "Ultra Ball"
        case .premier: return "Premier Ball"
        case .luxury: return "Luxury Ball"
        case .master: return "Master Ball"
        }
    }

    var topHighlight: Color {
        switch self {
        case .classic: return Color(red: 0.95, green: 0.20, blue: 0.18)
        case .great: return Color(red: 0.18, green: 0.50, blue: 0.92)
        case .ultra: return Color(red: 0.22, green: 0.23, blue: 0.26)
        case .premier: return Color(red: 0.98, green: 0.98, blue: 0.99)
        case .luxury: return Color(red: 0.16, green: 0.16, blue: 0.18)
        case .master: return Color(red: 0.54, green: 0.24, blue: 0.78)
        }
    }

    var topMid: Color {
        switch self {
        case .classic: return Color(red: 0.82, green: 0.09, blue: 0.10)
        case .great: return Color(red: 0.09, green: 0.34, blue: 0.76)
        case .ultra: return Color(red: 0.12, green: 0.13, blue: 0.15)
        case .premier: return Color(red: 0.91, green: 0.92, blue: 0.94)
        case .luxury: return Color(red: 0.07, green: 0.07, blue: 0.09)
        case .master: return Color(red: 0.38, green: 0.14, blue: 0.58)
        }
    }

    var topShadow: Color {
        switch self {
        case .classic: return Color(red: 0.52, green: 0.04, blue: 0.05)
        case .great: return Color(red: 0.05, green: 0.19, blue: 0.48)
        case .ultra: return Color(red: 0.06, green: 0.06, blue: 0.08)
        case .premier: return Color(red: 0.78, green: 0.80, blue: 0.84)
        case .luxury: return Color(red: 0.03, green: 0.03, blue: 0.04)
        case .master: return Color(red: 0.22, green: 0.07, blue: 0.36)
        }
    }

    var bottomHighlight: Color {
        switch self {
        case .luxury: return Color(red: 0.14, green: 0.14, blue: 0.16)
        default: return Color(red: 0.98, green: 0.985, blue: 0.99)
        }
    }

    var bottomMid: Color {
        switch self {
        case .luxury: return Color(red: 0.07, green: 0.07, blue: 0.085)
        default: return Color(red: 0.90, green: 0.91, blue: 0.93)
        }
    }

    var bottomShadow: Color {
        switch self {
        case .luxury: return Color(red: 0.03, green: 0.03, blue: 0.04)
        default: return Color(red: 0.73, green: 0.75, blue: 0.79)
        }
    }

    var bandColor: Color {
        switch self {
        case .premier: return Color(red: 0.84, green: 0.12, blue: 0.14)
        case .luxury: return Color(red: 0.12, green: 0.12, blue: 0.14)
        default: return Color(red: 0.08, green: 0.09, blue: 0.11)
        }
    }

    var buttonCollarColors: [Color] {
        switch self {
        case .luxury:
            return [
                Color(red: 0.95, green: 0.80, blue: 0.38),
                Color(red: 0.68, green: 0.48, blue: 0.14),
                Color(red: 0.98, green: 0.86, blue: 0.48),
                Color(red: 0.56, green: 0.38, blue: 0.10),
                Color(red: 0.95, green: 0.80, blue: 0.38),
            ]
        case .premier:
            return [
                Color(red: 0.92, green: 0.24, blue: 0.22),
                Color(red: 0.65, green: 0.10, blue: 0.10),
                Color(red: 0.95, green: 0.32, blue: 0.28),
                Color(red: 0.60, green: 0.08, blue: 0.08),
                Color(red: 0.92, green: 0.24, blue: 0.22),
            ]
        default:
            return [
                Color(white: 0.88),
                Color(white: 0.45),
                Color(white: 0.94),
                Color(white: 0.38),
                Color(white: 0.88),
            ]
        }
    }

    var coreGlowTint: Color {
        switch self {
        case .classic: return Color(red: 0.30, green: 0.85, blue: 1.0)
        case .great: return Color(red: 0.26, green: 0.68, blue: 1.0)
        case .ultra: return Color(red: 1.0, green: 0.82, blue: 0.24)
        case .premier: return Color(red: 1.0, green: 0.35, blue: 0.32)
        case .luxury: return Color(red: 1.0, green: 0.78, blue: 0.30)
        case .master: return Color(red: 0.88, green: 0.42, blue: 1.0)
        }
    }
}

enum WastelandCRTPalette: String, CaseIterable, Identifiable {
    case green
    case amber
    case white

    var id: String { rawValue }

    var title: String {
        switch self {
        case .green: return "Phosphor Green"
        case .amber: return "Amber"
        case .white: return "Monochrome White"
        }
    }

    var phosphor: Color {
        switch self {
        case .green: return Color(red: 0.20, green: 1.0, blue: 0.42)
        case .amber: return Color(red: 1.0, green: 0.71, blue: 0.22)
        case .white: return Color(red: 0.88, green: 0.95, blue: 0.92)
        }
    }

    var dimPhosphor: Color {
        switch self {
        case .green: return Color(red: 0.09, green: 0.52, blue: 0.22)
        case .amber: return Color(red: 0.58, green: 0.38, blue: 0.10)
        case .white: return Color(red: 0.50, green: 0.56, blue: 0.54)
        }
    }

    var backgroundTint: Color {
        switch self {
        case .green: return Color(red: 0.02, green: 0.09, blue: 0.04)
        case .amber: return Color(red: 0.09, green: 0.05, blue: 0.01)
        case .white: return Color(red: 0.05, green: 0.06, blue: 0.06)
        }
    }

    var shaderRGB: SIMD3<Float> {
        switch self {
        case .green: return SIMD3<Float>(0.22, 1.0, 0.44)
        case .amber: return SIMD3<Float>(1.0, 0.72, 0.22)
        case .white: return SIMD3<Float>(0.88, 0.95, 0.91)
        }
    }
}

enum WastelandTab: Int, CaseIterable, Identifiable {
    case status = 0
    case comms = 1
    case data = 2
    case audio = 3
    case system = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .status: return "STATUS"
        case .comms: return "COMMS"
        case .data: return "DATA"
        case .audio: return "AUDIO"
        case .system: return "SYSTEM"
        }
    }
}

// MARK: - Retro Synthesized Sound Engine (No External Assets)

final class RetroAudioSynth {
    static let shared = RetroAudioSynth()

    private let queue = DispatchQueue(label: "PalMacAgain.retroAudioSynth")
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var lastTriggerTime: TimeInterval = 0

    private init() {}

    /// Star Trek TOS Communicator dual-tone chirp on flip-open / call activation.
    func playCommunicatorChirp() {
        playToneSequence([
            (freqStart: 1760, freqEnd: 2320, duration: 0.065, gain: 0.10),
            (freqStart: 0, freqEnd: 0, duration: 0.028, gain: 0.0),
            (freqStart: 1920, freqEnd: 2560, duration: 0.080, gain: 0.11),
            (freqStart: 0, freqEnd: 0, duration: 0.024, gain: 0.0),
            (freqStart: 2240, freqEnd: 2680, duration: 0.070, gain: 0.09),
        ])
    }

    /// Star Trek TOS Medical Tricorder scanner warble.
    func playTricorderWarble() {
        playToneSequence([
            (freqStart: 1180, freqEnd: 1520, duration: 0.075, gain: 0.08),
            (freqStart: 1520, freqEnd: 1240, duration: 0.075, gain: 0.08),
            (freqStart: 1240, freqEnd: 1620, duration: 0.085, gain: 0.08),
            (freqStart: 1620, freqEnd: 1320, duration: 0.070, gain: 0.06),
        ])
    }

    /// Subtle mechanical click / dial lock tone.
    func playDialLockTone(pitchIndex: Int = 0) {
        let base = 520.0 + Double(pitchIndex % 7) * 58.0
        playToneSequence([
            (freqStart: base, freqEnd: base * 1.18, duration: 0.055, gain: 0.07),
        ])
    }

    private func playToneSequence(_ segments: [(freqStart: Double, freqEnd: Double, duration: Double, gain: Double)]) {
        queue.async { [weak self] in
            guard let self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - self.lastTriggerTime > 0.12 else { return }
            self.lastTriggerTime = now

            let sampleRate = 44100.0
            let totalFrames = segments.reduce(0) { $0 + Int($1.duration * sampleRate) }
            guard totalFrames > 0,
                  let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames)) else {
                return
            }
            buffer.frameLength = AVAudioFrameCount(totalFrames)
            guard let channel = buffer.floatChannelData?[0] else { return }

            var offset = 0
            var phase = 0.0
            for seg in segments {
                let count = Int(seg.duration * sampleRate)
                guard count > 0 else { continue }
                for i in 0..<count {
                    let t = Double(i) / Double(count)
                    let freq = seg.freqStart + (seg.freqEnd - seg.freqStart) * t
                    // Smooth attack/release envelope to prevent clicks
                    let envIn = min(1.0, Double(i) / (0.006 * sampleRate))
                    let envOut = min(1.0, Double(count - 1 - i) / (0.008 * sampleRate))
                    let env = envIn * envOut
                    if freq > 0 {
                        phase += 2.0 * Double.pi * freq / sampleRate
                        let fundamental = Darwin.sin(phase)
                        let harmonic = 0.20 * Darwin.sin(phase * 2.0)
                        channel[offset + i] = Float((fundamental + harmonic) * seg.gain * env)
                    } else {
                        channel[offset + i] = 0
                    }
                }
                offset += count
            }

            do {
                if self.engine == nil || self.player == nil {
                    let eng = AVAudioEngine()
                    let p = AVAudioPlayerNode()
                    eng.attach(p)
                    eng.connect(p, to: eng.mainMixerNode, format: format)
                    try eng.start()
                    self.engine = eng
                    self.player = p
                } else if self.engine?.isRunning == false {
                    try self.engine?.start()
                }
                guard let player = self.player else { return }
                player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
                if !player.isPlaying {
                    player.play()
                }
            } catch {
                // Non-critical synthesized UI audio: ignore hardware unavailability cleanly
            }
        }
    }
}

// MARK: - Scroll Wheel Capture for Rotary Dial Controls

struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollWheelView {
        let view = ScrollWheelView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollWheelView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollWheelView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var accumulator: CGFloat = 0

        override func scrollWheel(with event: NSEvent) {
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                ? event.scrollingDeltaY
                : event.scrollingDeltaX
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 18.0 : 0.8
            accumulator += delta
            if abs(accumulator) >= threshold {
                let step: CGFloat = accumulator > 0 ? -1 : 1
                accumulator = 0
                onScroll?(step)
            }
        }
    }
}

// MARK: - Continuous Hover Compatibility (macOS 12+)

extension View {
    @ViewBuilder
    func continuousHoverCompat(
        onMove: @escaping (CGPoint) -> Void,
        onEnded: @escaping () -> Void
    ) -> some View {
        if #available(macOS 13.0, *) {
            self.onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    onMove(pt)
                case .ended:
                    onEnded()
                }
            }
        } else {
            self.onHover { hovering in
                if !hovering { onEnded() }
            }
        }
    }
}

// MARK: - CRT Effect Modifier (Metal on macOS 14+, Procedural Fallback on macOS 12–13)

struct WastelandCRTModifier: ViewModifier {
    let palette: WastelandCRTPalette
    let monochromeMix: Double
    let powerAmount: Double
    let time: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.layerEffect(
                ShaderLibrary.wastelandCRTEffect(
                    .float2(226, 166),
                    .float(reduceMotion ? 0.0 : Float(time)),
                    .float3(palette.shaderRGB.x, palette.shaderRGB.y, palette.shaderRGB.z),
                    .float(Float(monochromeMix)),
                    .float(Float(powerAmount)),
                    .float(reduceMotion ? 0.0 : 0.022)
                ),
                maxSampleOffset: CGSize(width: 8, height: 8)
            )
        } else {
            content
                .saturation(1.0 - monochromeMix)
                .colorMultiply(monochromeMix > 0.5 ? palette.phosphor : .white)
                .overlay(
                    Canvas { ctx, size in
                        var y: CGFloat = 0
                        while y < size.height {
                            ctx.fill(
                                Path(CGRect(x: 0, y: y, width: size.width, height: 1.0)),
                                with: .color(Color.black.opacity(0.24))
                            )
                            y += 3.0
                        }
                    }
                    .allowsHitTesting(false)
                )
                .scaleEffect(x: 1.0, y: max(0.015, powerAmount))
                .opacity(powerAmount > 0.02 ? 1.0 : 0.0)
        }
    }
}

// MARK: - Shared Photorealistic Hardware Primitives

struct FacetedJewelLED: View {
    let color: Color
    let isLit: Bool
    var intensity: Double = 1.0
    var diameter: CGFloat = 14

    var body: some View {
        ZStack {
            // Outer machined metal bezel
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.72), Color(white: 0.25)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: diameter + 4, height: diameter + 4)
                .shadow(color: .black.opacity(0.55), radius: 1.5, y: 1)

            // Dark jewel well
            Circle()
                .fill(Color(white: 0.08))
                .frame(width: diameter + 0.8, height: diameter + 0.8)

            // Faceted jewel body
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            isLit ? Color.white.opacity(0.85 * intensity) : color.opacity(0.32),
                            isLit ? color.opacity(0.95) : color.opacity(0.20),
                            color.opacity(isLit ? 0.55 : 0.12),
                        ],
                        center: UnitPoint(x: 0.38, y: 0.32),
                        startRadius: 0.5,
                        endRadius: diameter * 0.52
                    )
                )
                .frame(width: diameter, height: diameter)
                .overlay(
                    // Geometric crystal facet star
                    Canvas { ctx, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        let r = size.width * 0.45
                        var p = Path()
                        for i in 0..<6 {
                            let a = Double(i) * .pi / 3.0
                            p.move(to: c)
                            p.addLine(to: CGPoint(x: c.x + Darwin.cos(a) * r, y: c.y + Darwin.sin(a) * r))
                        }
                        ctx.stroke(p, with: .color(Color.white.opacity(isLit ? 0.42 : 0.14)), lineWidth: 0.55)
                        let innerR = r * 0.52
                        var poly = Path()
                        for i in 0..<6 {
                            let a = Double(i) * .pi / 3.0
                            let pt = CGPoint(x: c.x + Darwin.cos(a) * innerR, y: c.y + Darwin.sin(a) * innerR)
                            if i == 0 { poly.move(to: pt) } else { poly.addLine(to: pt) }
                        }
                        poly.closeSubpath()
                        ctx.stroke(poly, with: .color(Color.white.opacity(isLit ? 0.55 : 0.18)), lineWidth: 0.6)
                    }
                    .allowsHitTesting(false)
                )
                // Top-left crisp specular reflection dot
                .overlay(
                    Circle()
                        .fill(Color.white.opacity(0.75))
                        .frame(width: diameter * 0.24, height: diameter * 0.24)
                        .offset(x: -diameter * 0.18, y: -diameter * 0.18)
                        .allowsHitTesting(false)
                )
                .shadow(color: isLit ? color.opacity(0.72 * intensity) : .clear, radius: isLit ? 6 : 0)
        }
    }
}

struct MachinedHexBolt: View {
    var diameter: CGFloat = 8
    var isDark: Bool = false

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [Color(white: 0.34), Color(white: 0.14)]
                            : [Color(white: 0.78), Color(white: 0.38)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: diameter, height: diameter)
                .overlay(
                    Circle()
                        .stroke(Color.black.opacity(0.60), lineWidth: 0.6)
                )
            // Recessed hex socket
            RegularPolygonShape(sides: 6)
                .fill(Color.black.opacity(0.68))
                .frame(width: diameter * 0.50, height: diameter * 0.50)
        }
    }
}

struct RegularPolygonShape: Shape {
    let sides: Int

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) * 0.5
        var p = Path()
        for i in 0..<sides {
            let a = (Double(i) / Double(sides)) * 2.0 * .pi - .pi / 2.0
            let pt = CGPoint(x: c.x + Darwin.cos(a) * r, y: c.y + Darwin.sin(a) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - Inline Quick Chat Popover for Hardware Skins

struct InlineGadgetChatPanel: View {
    @ObservedObject var state: PalMacState
    let accentColor: Color
    let onClose: () -> Void

    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(state.isOnline ? Color.green : Color.yellow)
                    .frame(width: 6, height: 6)
                Text(PalL10n.text("mac.chat.title"))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.92))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.68))
                }
                .buttonStyle(.plain)
                .palToolTip(PalL10n.text("mac.action.close_chat"))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if state.recentChatMessages.isEmpty {
                            Text(PalL10n.text("mac.chat.empty"))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.55))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(state.recentChatMessages.suffix(12)) { msg in
                                HStack(alignment: .top, spacing: 4) {
                                    Text(msg.isUser ? "YOU>" : "MUSE>")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundColor(msg.isUser ? accentColor : Color.cyan)
                                    Text(msg.text)
                                        .font(.system(size: 10))
                                        .foregroundColor(.white.opacity(0.90))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .id(msg.id)
                            }
                        }
                    }
                }
                .frame(height: 82)
                .onChange(of: state.recentChatMessages.count) { _ in
                    if let last = state.recentChatMessages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            HStack(spacing: 5) {
                TextField(PalL10n.text("mac.chat.placeholder"), text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .focused($fieldFocused)
                    .onSubmit(send)

                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.isOnline ? .white.opacity(0.30) : accentColor)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.isOnline)
                .palToolTip(PalL10n.text("mac.chat.send"))
            }
        }
        .padding(10)
        .frame(width: 224)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.08).opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.55), lineWidth: 1.0)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .onAppear {
            state.allowsKeyboardInput = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                NSApp.activate(ignoringOtherApps: true)
                fieldFocused = true
            }
        }
        .onDisappear {
            state.allowsKeyboardInput = false
        }
    }

    private func send() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, state.isOnline else { return }
        draft = ""
        state.sendQuickChat(trimmed)
    }
}
