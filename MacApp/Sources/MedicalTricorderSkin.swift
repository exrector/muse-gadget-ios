import AppKit
import SwiftUI

// MARK: - Skin 18: Medical Tricorder — Star Trek TOS (Dr. McCoy) + Detachable Scanner

struct MedicalTricorderCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.palMacAvatarTap) private var onHideToEdge

    @State private var topHoodOpen = true
    @State private var lowerDoorOpen = false
    @State private var showQuickChat = false
    @State private var startupLightsCount = 0

    private let canvasSize = CGSize(width: 266, height: 448)
    private let bodyW: CGFloat = 228

    private var needsAnimationLoop: Bool {
        guard !reduceMotion else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isDropTargeted
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            tricorderBody(time: t)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onAppear {
            triggerStartupSequence()
        }
    }

    @ViewBuilder
    private func tricorderBody(time: TimeInterval) -> some View {
        let isThinking = state.avatarState == .thinking || state.isConnectingOrSyncing
        let isListening = state.avatarState == .listening
        let isSpeaking = state.avatarState == .speaking

        ZStack {
            // Main Vertical 3-Section Tricorder Chassis
            VStack(spacing: 4) {
                // SECTION 1: Top Flip-Up Hood & Vintage Convex Electronic Display
                ZStack {
                    TricorderSectionShell(width: bodyW, height: 184, cornerRadius: 16)

                    VStack(spacing: 5) {
                        // Top hood latch strip + hinge pins
                        HStack {
                            MachinedHexBolt(diameter: 6)
                            Spacer()
                            Button {
                                withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                                    topHoodOpen.toggle()
                                }
                            } label: {
                                Capsule()
                                    .fill(Color(white: 0.65))
                                    .frame(width: 34, height: 6)
                                    .overlay(Capsule().stroke(Color.black.opacity(0.6), lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                            .help(topHoodOpen ? "Close upper hood" : "Open upper hood")
                            Spacer()
                            MachinedHexBolt(diameter: 6)
                        }
                        .padding(.horizontal, 12)

                        if topHoodOpen {
                            // Vintage Convex Display Housing (156pt Muse Avatar + diagnostic scan sweep)
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(white: 0.05))
                                    .frame(width: 170, height: 162)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(
                                                LinearGradient(
                                                    colors: [Color(white: 0.78), Color(white: 0.25)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: 2.0
                                            )
                                    )

                                CharmAvatarCenter(
                                    state: state,
                                    isDropTargeted: isDropTargeted,
                                    diameter: PalMacLayout.avatarDiameter,
                                    iconSize: 38,
                                    accentColor: Color(red: 0.24, green: 0.80, blue: 0.96)
                                )

                                // Diagnostic Sweep Overlay during thinking / processing
                                if isThinking && !reduceMotion {
                                    let sweepY = CGFloat(sin(time * 3.8)) * 66.0
                                    Rectangle()
                                        .fill(
                                            LinearGradient(
                                                colors: [.clear, Color.cyan.opacity(0.65), .clear],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: PalMacLayout.avatarDiameter - 8, height: 2.5)
                                        .offset(y: sweepY)
                                        .clipShape(Circle())
                                        .allowsHitTesting(false)
                                }

                                // Convex vintage protective glass glare
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.20), Color.clear, Color.black.opacity(0.24)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                                    .allowsHitTesting(false)

                                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                                        .font(.caption2.weight(.medium))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.black.opacity(0.72)))
                                        .overlay(Capsule().stroke(Color.cyan.opacity(0.45), lineWidth: 0.7))
                                        .offset(y: 48)
                                        .allowsHitTesting(false)
                                }
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        } else {
                            // Closed textured Kydex hood lid
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(white: 0.12))
                                .frame(width: bodyW - 24, height: 34)
                                .overlay(
                                    Text("MEDICAL TRICORDER · STANDBY")
                                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(white: 0.60))
                                )
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(width: bodyW, height: topHoodOpen ? 186 : 56)

                // SECTION 2: Middle Diagnostic Control Plate & Scanner Dock Cradle
                ZStack {
                    TricorderSectionShell(width: bodyW, height: 132, cornerRadius: 12)

                    HStack(spacing: 8) {
                        // Left & Center: Brushed Silver Aluminum Control Panel + Real Telemetry
                        VStack(alignment: .leading, spacing: 6) {
                            // 3 Faceted Jewel Indicators + Real Connection Badges
                            HStack(spacing: 8) {
                                FacetedJewelLED(
                                    color: Color(red: 0.24, green: 0.88, blue: 0.46),
                                    isLit: startupLightsCount >= 1 && state.isOnline,
                                    intensity: 0.95,
                                    diameter: 10
                                )
                                .help("Muse VM Link")

                                FacetedJewelLED(
                                    color: Color(red: 0.22, green: 0.78, blue: 1.0),
                                    isLit: startupLightsCount >= 2 && (isListening || (state.isInCall && !state.isMuted)),
                                    intensity: 0.60 + 0.40 * state.micLevel,
                                    diameter: 10
                                )
                                .help("Microphone Signal")

                                FacetedJewelLED(
                                    color: Color(red: 1.0, green: 0.56, blue: 0.18),
                                    isLit: startupLightsCount >= 3 && (isSpeaking || state.isInCall),
                                    intensity: 0.65 + 0.35 * state.speakerLevel,
                                    diameter: 10
                                )
                                .help("Voice Output")

                                Spacer()

                                Text(state.isOnline ? "LINK OK" : "OFFLINE")
                                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(state.isOnline ? Color(red: 0.24, green: 0.92, blue: 0.52) : Color.orange)
                            }

                            // Real Technical Telemetry Bars (Input / Output Audio + Permissions)
                            VStack(alignment: .leading, spacing: 3.5) {
                                telemetryMeterBar(label: "IN ", level: state.isMuted ? 0 : state.micLevel, color: .cyan)
                                telemetryMeterBar(label: "OUT", level: state.isSpeakerMuted ? 0 : state.speakerLevel, color: .orange)
                                HStack(spacing: 6) {
                                    Text("MIC:\(state.micPermission == .granted ? "OK" : "--")")
                                    Text("CAM:\(state.cameraPermission == .granted ? "OK" : "--")")
                                    Text("Q:\(state.runtime.outboundBacklog)")
                                }
                                .font(.system(size: 7, weight: .semibold, design: .monospaced))
                                .foregroundColor(Color(white: 0.74))
                            }
                            .padding(5)
                            .background(Color.black.opacity(0.60))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.14), lineWidth: 0.7))

                            // Tactile Watch-Crown / Metallic Control Buttons
                            HStack(spacing: 6) {
                                TricorderCrownButton(
                                    icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                                    tint: state.isInCall ? .red : .green,
                                    isActive: state.isInCall,
                                    isDisabled: !state.isPaired,
                                    action: { state.toggleCall() }
                                )
                                .help(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"))

                                TricorderCrownButton(
                                    icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                                    tint: state.isMuted ? .red : .cyan,
                                    isActive: state.isInCall && !state.isMuted,
                                    isDisabled: !state.isInCall,
                                    action: { state.toggleMute() }
                                )
                                .help(state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"))

                                TricorderCrownButton(
                                    icon: state.isSpeakerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                    tint: state.isSpeakerMuted ? .red : .orange,
                                    isActive: state.isInCall && !state.isSpeakerMuted,
                                    isDisabled: !state.isInCall,
                                    action: { state.toggleSpeakerMute() }
                                )
                                .help(state.isSpeakerMuted ? PalL10n.text("mac.menu.unmute_speaker") : PalL10n.text("mac.menu.mute_speaker"))

                                TricorderCrownButton(
                                    icon: "bubble.left.fill",
                                    tint: .cyan,
                                    isActive: showQuickChat,
                                    isDisabled: !state.isPaired,
                                    action: {
                                        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                                            showQuickChat.toggle()
                                        }
                                    }
                                )
                                .help(PalL10n.text("mac.chat.title"))

                                TricorderCrownButton(
                                    icon: "gearshape.fill",
                                    tint: .white,
                                    isActive: false,
                                    isDisabled: false,
                                    action: { actions.first(where: { $0.id == "settings" })?.action() }
                                )
                                .help(PalL10n.text("mac.action.settings"))
                            }
                        }

                        // Right: Docked Cylindrical Hand Scanner Cradle (tap to detach into separate floating window!)
                        VStack(spacing: 4) {
                            Text("SCAN")
                                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(white: 0.66))

                            Button {
                                toggleDetachScanner()
                            } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.black.opacity(0.68))
                                        .frame(width: 40, height: 92)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .stroke(Color(white: 0.42), lineWidth: 0.9)
                                        )

                                    if !state.tricorderScannerDetached {
                                        TricorderCylindricalScannerGraphic(
                                            isActive: state.isInCall || isListening,
                                            audioLevel: isSpeaking ? state.speakerLevel : state.micLevel,
                                            time: time,
                                            reduceMotion: reduceMotion
                                        )
                                        .scaleEffect(0.68)
                                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                                    } else {
                                        VStack(spacing: 4) {
                                            Image(systemName: "arrow.uturn.backward.circle")
                                                .font(.system(size: 13))
                                                .foregroundColor(.cyan.opacity(0.85))
                                            Text("DOCK")
                                                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                                                .foregroundColor(.cyan.opacity(0.85))
                                        }
                                    }
                                }
                            }
                            .buttonStyle(TactileButtonStyle(pressedScale: 0.94))
                            .help(state.tricorderScannerDetached ? PalL10n.text("mac.tricorder.dock") : PalL10n.text("mac.tricorder.detach"))
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(width: bodyW, height: 132)

                // SECTION 3: Bottom Hinged Compartment Door (History, Audio/Settings, Hide-Main-Body)
                ZStack {
                    TricorderSectionShell(width: bodyW, height: lowerDoorOpen ? 102 : 34, cornerRadius: 14)

                    VStack(spacing: 4) {
                        Button {
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                                lowerDoorOpen.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Rectangle().fill(Color(white: 0.55)).frame(width: 24, height: 2)
                                Text(lowerDoorOpen ? "COMPARTMENT ▲" : "COMPARTMENT ▼")
                                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(white: 0.78))
                                Rectangle().fill(Color(white: 0.55)).frame(width: 24, height: 2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)

                        if lowerDoorOpen {
                            VStack(alignment: .leading, spacing: 5) {
                                if let lastMsg = state.recentChatMessages.last {
                                    Text("LOG: \(lastMsg.text)")
                                        .font(.system(size: 8, design: .monospaced))
                                        .foregroundColor(Color.cyan.opacity(0.90))
                                        .lineLimit(2)
                                } else {
                                    Text("PHASE: \(state.statusBadge)")
                                        .font(.system(size: 8, design: .monospaced))
                                        .foregroundColor(Color(white: 0.72))
                                }

                                HStack(spacing: 6) {
                                    compactPillButton(state.tricorderSoundsEnabled ? "SFX:ON" : "SFX:OFF") {
                                        state.tricorderSoundsEnabled.toggle()
                                    }
                                    compactPillButton("SCANNER ONLY") {
                                        state.tricorderScannerDetached = true
                                        state.tricorderMainBodyHidden = true
                                    }
                                    compactPillButton("EDGE") {
                                        onHideToEdge?()
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                .frame(width: bodyW, height: lowerDoorOpen ? 102 : 34)
            }
            .shadow(color: .black.opacity(0.42), radius: 13, y: 7)
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)

            if showQuickChat {
                InlineGadgetChatPanel(
                    state: state,
                    accentColor: Color.cyan,
                    onClose: { withAnimation(.easeOut(duration: 0.18)) { showQuickChat = false } }
                )
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func telemetryMeterBar(label: String, level: Double, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundColor(Color(white: 0.72))
            HStack(spacing: 1.5) {
                ForEach(0..<10, id: \.self) { seg in
                    let lit = Double(seg) / 10.0 < level
                    Rectangle()
                        .fill(lit ? color : Color(white: 0.22))
                        .frame(width: 8, height: 5)
                }
            }
        }
    }

    private func compactPillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.88))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color(white: 0.20))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.24), lineWidth: 0.7))
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.94))
    }

    private func toggleDetachScanner() {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.75)) {
            state.tricorderScannerDetached.toggle()
        }
        if state.tricorderSoundsEnabled {
            RetroAudioSynth.shared.playTricorderWarble()
        }
    }

    private func triggerStartupSequence() {
        startupLightsCount = 0
        for step in 1...3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.14) {
                startupLightsCount = step
            }
        }
    }
}

// MARK: - Detachable Handheld Medical Scanner Window View (Shared PalMacState)

struct MedicalScannerFloatingView: View {
    @ObservedObject var state: PalMacState
    let onDockBack: () -> Void
    let onToggleMainBody: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var needsAnimationLoop: Bool {
        guard !reduceMotion else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isHovered
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let audioLevel = state.avatarState == .speaking ? state.speakerLevel : state.micLevel

            VStack(spacing: 6) {
                // Cylindrical Handheld Medical Scanner
                ZStack {
                    TricorderCylindricalScannerGraphic(
                        isActive: state.isInCall || state.isOnline,
                        audioLevel: audioLevel,
                        time: t,
                        reduceMotion: reduceMotion
                    )
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 5)

                    // Integrated Voice Control Overlay Buttons on Grip Sleeve
                    VStack(spacing: 6) {
                        Spacer(minLength: 38)

                        // Start / End Call Button
                        Button {
                            if state.tricorderSoundsEnabled {
                                RetroAudioSynth.shared.playTricorderWarble()
                            }
                            state.toggleCall()
                        } label: {
                            Image(systemName: state.isInCall ? "phone.down.fill" : "phone.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(state.isInCall ? .red : .green)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color(white: 0.16)))
                                .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.8))
                        }
                        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
                        .disabled(!state.isPaired)
                        .help(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"))

                        // Mic Mute Button
                        Button {
                            state.toggleMute()
                        } label: {
                            Image(systemName: state.isMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(state.isMuted ? .red : .cyan)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color(white: 0.16)))
                                .overlay(Circle().stroke(Color.white.opacity(0.30), lineWidth: 0.8))
                        }
                        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
                        .disabled(!state.isInCall)
                        .help(state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"))

                        Spacer(minLength: 4)
                    }
                }

                // Compact Dock / Show-Main Pill under Scanner
                HStack(spacing: 4) {
                    Button(action: onToggleMainBody) {
                        Image(systemName: state.tricorderMainBodyHidden ? "rectangle.badge.plus" : "rectangle.badge.minus")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.white.opacity(0.90))
                            .frame(width: 22, height: 18)
                            .background(Capsule().fill(Color(white: 0.16).opacity(0.92)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.7))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help(state.tricorderMainBodyHidden ? "Show Tricorder" : "Hide Tricorder")

                    Button(action: onDockBack) {
                        Image(systemName: "arrow.down.left.and.arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.cyan)
                            .frame(width: 22, height: 18)
                            .background(Capsule().fill(Color(white: 0.16).opacity(0.92)))
                            .overlay(Capsule().stroke(Color.cyan.opacity(0.45), lineWidth: 0.7))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help(PalL10n.text("mac.tricorder.dock"))
                }
            }
            .frame(width: 108, height: 168)
            .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Tricorder & Scanner Hardware Subviews

private struct TricorderSectionShell: View {
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.16, green: 0.17, blue: 0.19),
                            Color(red: 0.09, green: 0.095, blue: 0.11),
                            Color(red: 0.05, green: 0.055, blue: 0.065),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: width, height: height)

            // Brushed aluminum horizontal structural ribs & Kydex bevel
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(white: 0.74).opacity(0.80),
                            Color(white: 0.28).opacity(0.45),
                            Color(white: 0.62).opacity(0.65),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )
                .frame(width: width, height: height)
        }
    }
}

private struct TricorderCrownButton: View {
    let icon: String
    let tint: Color
    let isActive: Bool
    let isDisabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: hovering ? 0.85 : 0.70), Color(white: 0.30)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle()
                            .stroke(isActive ? tint : Color.black.opacity(0.65), lineWidth: isActive ? 1.3 : 0.8)
                    )

                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(isDisabled ? Color.black.opacity(0.30) : (isActive ? tint : Color(white: 0.14)))
            }
            .scaleEffect(hovering ? 1.07 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
    }
}

private struct TricorderCylindricalScannerGraphic: View {
    let isActive: Bool
    let audioLevel: Double
    let time: TimeInterval
    let reduceMotion: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Rotating / Pulsing Top Optical Spinner Dome
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(white: 0.88),
                                Color(white: 0.45),
                                Color(white: 0.22),
                            ],
                            center: UnitPoint(x: 0.35, y: 0.30),
                            startRadius: 2,
                            endRadius: 22
                        )
                    )
                    .frame(width: 38, height: 38)
                    .overlay(
                        Circle().stroke(Color.black.opacity(0.60), lineWidth: 1.0)
                    )

                // Spinning segmented red/white/cyan optical rotor
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let r = size.width * 0.40
                    let rot = (isActive && !reduceMotion) ? time * 190.0 : 0.0
                    for i in 0..<6 {
                        let a1 = Double(i) * 60.0 + rot
                        let a2 = a1 + 30.0
                        var slice = Path()
                        slice.move(to: c)
                        slice.addArc(center: c, radius: r, startAngle: .degrees(a1), endAngle: .degrees(a2), clockwise: false)
                        slice.closeSubpath()
                        let color: Color = (i % 2 == 0)
                            ? Color(red: 0.96, green: 0.24, blue: 0.24).opacity(isActive ? (0.55 + 0.45 * audioLevel) : 0.35)
                            : Color.cyan.opacity(isActive ? (0.45 + 0.55 * audioLevel) : 0.20)
                        ctx.fill(slice, with: .color(color))
                    }
                }
                .frame(width: 32, height: 32)
            }
            .zIndex(2)

            // Brushed Metal Upper Neck & Collar
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.84), Color(white: 0.44), Color(white: 0.66), Color(white: 0.26)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 42, height: 18)
                .overlay(Rectangle().stroke(Color.black.opacity(0.55), lineWidth: 0.8))
                .offset(y: -4)

            // Matte Black Ribbed Cylindrical Grip Body
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.24), Color(white: 0.12), Color(white: 0.06)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 40, height: 76)
                .overlay(
                    VStack(spacing: 5) {
                        ForEach(0..<10, id: \.self) { _ in
                            Rectangle()
                                .fill(Color.black.opacity(0.45))
                                .frame(height: 1.4)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(white: 0.42), lineWidth: 0.9)
                )
                .offset(y: -6)
        }
        .frame(width: 46, height: 126)
    }
}
