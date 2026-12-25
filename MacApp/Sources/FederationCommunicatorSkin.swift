import SwiftUI

// MARK: - Skin 17: Federation Communicator — Star Trek TOS (1966–1969)

struct FederationCommunicatorCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.palMacAvatarTap) private var onHideToEdge

    @State private var isLidOpen = false
    @State private var showMoireInIdle = true
    @State private var showQuickChat = false

    // Body = 216x274 anchored in lower half of 256x448 canvas so flipped brass lid fits cleanly above
    private let canvasSize = CGSize(width: 256, height: 448)
    private let bodyW: CGFloat = 216
    private let bodyH: CGFloat = 276
    private let lidH: CGFloat = 152

    private var needsAnimationLoop: Bool {
        guard !reduceMotion && isLidOpen else { return false }
        return state.isOnline || state.isInCall || state.isConnectingOrSyncing || isDropTargeted
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            communicatorView(time: t)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onAppear {
            if state.isInCall {
                openLid(playChirp: false)
            }
        }
        .onChange(of: state.isInCall) { inCall in
            if inCall && state.communicatorAutoOpenOnCall && !isLidOpen {
                openLid(playChirp: true)
            }
        }
    }

    @ViewBuilder
    private func communicatorView(time: TimeInterval) -> some View {
        let lidAngle: Double = isLidOpen ? -168.0 : 0.0
        let bodyCenterY: CGFloat = 68.0
        let hingeTopY: CGFloat = bodyCenterY - bodyH * 0.5 + 10.0

        ZStack {
            // 1. Main Black Haircell-Textured Kydex Chassis (lower section)
            ZStack {
                CommunicatorKydexBody(width: bodyW, height: bodyH)
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)

                // Brushed Silver Aluminum Midplate inside Upper Bay + Lower Control Well
                VStack(spacing: 6) {
                    // Upper Bay: Machined Moire Bezel + 156pt Muse Avatar / Moire Spinner
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.78), Color(white: 0.54), Color(white: 0.66)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: bodyW - 22, height: 170)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.black.opacity(0.65), lineWidth: 1.2)
                            )

                        // Machined aluminum grooved bezel ring around central 156pt aperture
                        Circle()
                            .fill(Color(white: 0.07))
                            .frame(width: PalMacLayout.avatarDiameter + 10, height: PalMacLayout.avatarDiameter + 10)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        AngularGradient(
                                            colors: [Color(white: 0.85), Color(white: 0.32), Color(white: 0.78), Color(white: 0.28), Color(white: 0.85)],
                                            center: .center
                                        ),
                                        lineWidth: 3.5
                                    )
                            )

                        // Muse Avatar (crossfades smoothly with Moire optical spinner in idle!)
                        let showAvatarNow = state.isInCall || isDropTargeted || !showMoireInIdle || isHovered
                        CharmAvatarCenter(
                            state: state,
                            isDropTargeted: isDropTargeted,
                            diameter: PalMacLayout.avatarDiameter,
                            iconSize: 38,
                            accentColor: Color(red: 0.92, green: 0.74, blue: 0.26)
                        )
                        .opacity(showAvatarNow ? 1.0 : 0.18)

                        // Edmund Scientific Rotating Moire Pattern Disc
                        CommunicatorMoireSpinner(
                            time: time,
                            reduceMotion: reduceMotion,
                            activeStrength: showAvatarNow ? 0.14 : 0.92
                        )
                        .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                        .clipShape(Circle())
                        .allowsHitTesting(false)

                        if isLidOpen && (isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing) {
                            Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.black.opacity(0.72)))
                                .overlay(Capsule().stroke(Color(red: 0.92, green: 0.74, blue: 0.26).opacity(0.55), lineWidth: 0.7))
                                .offset(y: 48)
                                .allowsHitTesting(false)
                        }
                    }

                    // Lower Control Panel: 3 Faceted Jewels + Brass Mic Mesh + Tactile Control Studs
                    VStack(spacing: 7) {
                        // 3 Swarovski-Style Faceted Jewel Indicator Lights
                        HStack(spacing: 14) {
                            FacetedJewelLED(
                                color: Color(red: 0.96, green: 0.22, blue: 0.28),
                                isLit: state.isOnline || state.isConnectingOrSyncing,
                                intensity: state.isOnline ? 0.95 : 0.55,
                                diameter: 11
                            )
                            .palToolTip("Connection status")

                            FacetedJewelLED(
                                color: Color(red: 1.0, green: 0.74, blue: 0.16),
                                isLit: state.avatarState == .listening || (state.isInCall && !state.isMuted),
                                intensity: 0.65 + 0.35 * state.micLevel,
                                diameter: 11
                            )
                            .palToolTip("Microphone activity")

                            FacetedJewelLED(
                                color: Color(red: 0.24, green: 0.78, blue: 1.0),
                                isLit: state.isInCall,
                                intensity: state.avatarState == .speaking ? (0.7 + 0.3 * state.speakerLevel) : 0.85,
                                diameter: 11
                            )
                            .palToolTip("Call status")
                        }

                        // Lower Control Studs flanking Coronet-Windsor Brass Mic Grille
                        HStack(spacing: 8) {
                            CommunicatorStudButton(
                                icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                                tint: state.isInCall ? Color.red : Color(red: 0.22, green: 0.86, blue: 0.48),
                                isActive: state.isInCall,
                                isDisabled: !state.isPaired,
                                help: state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"),
                                action: {
                                    if !isLidOpen { openLid(playChirp: true) }
                                    state.toggleCall()
                                }
                            )
                            .palToolTip(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"))

                            CommunicatorStudButton(
                                icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                                tint: state.isMuted ? Color.red : Color(red: 0.96, green: 0.78, blue: 0.26),
                                isActive: state.isInCall && !state.isMuted,
                                isDisabled: !state.isInCall,
                                help: state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"),
                                action: { state.toggleMute() }
                            )
                            .palToolTip(state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"))

                            // Coronet-Windsor Brass Mic Mesh Grille (tap to toggle Moire/Avatar!)
                            Button {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    showMoireInIdle.toggle()
                                }
                            } label: {
                                CommunicatorBrassMicGrille()
                                    .frame(width: 44, height: 22)
                            }
                            .buttonStyle(TactileButtonStyle(pressedScale: 0.95))
                            .palToolTip("Toggle Moiré / Avatar view")

                            CommunicatorStudButton(
                                icon: "keyboard",
                                tint: Color(red: 0.96, green: 0.78, blue: 0.26),
                                isActive: state.isChatOpen,
                                isDisabled: !state.isPaired,
                                help: state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat"),
                                action: {
                                    state.toggleChatWindow()
                                }
                            )
                            .palToolTip(state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat"))

                            CommunicatorStudButton(
                                icon: "gearshape.fill",
                                tint: Color(white: 0.85),
                                isActive: false,
                                isDisabled: false,
                                help: PalL10n.text("mac.action.settings"),
                                action: { actions.first(where: { $0.id == "settings" })?.action() }
                            )
                            .palToolTip(PalL10n.text("mac.action.settings"))
                        }
                    }
                    .padding(.bottom, 6)
                }
                .padding(.top, 12)
                .frame(width: bodyW, height: bodyH)
            }
            .offset(y: bodyCenterY)

            // 2. Hinged Perforated Brass Flip-Open Grille Lid (occludes upper bay when closed!)
            ZStack {
                CommunicatorPerforatedBrassLid(
                    width: bodyW - 14,
                    height: lidH,
                    isOpen: isLidOpen
                )
                .shadow(
                    color: .black.opacity(isLidOpen ? 0.34 : 0.45),
                    radius: isLidOpen ? 8 : 5,
                    y: isLidOpen ? -4 : 4
                )
            }
            .frame(width: bodyW - 14, height: lidH)
            .rotation3DEffect(
                .degrees(lidAngle),
                axis: (x: 1, y: 0, z: 0),
                anchor: .top,
                perspective: 0.45
            )
            .offset(y: hingeTopY + lidH * 0.5)
            .onTapGesture {
                toggleLid()
            }
            .palToolTip(isLidOpen ? PalL10n.text("mac.comm.close_lid") : PalL10n.text("mac.comm.open_lid"))

            // 3. Machined Brass Barrel Hinge Pins along the top seam of the body
            HStack(spacing: 112) {
                CommunicatorBrassHingePin()
                CommunicatorBrassHingePin()
            }
            .offset(y: hingeTopY)
            .allowsHitTesting(false)

            // 4. Compact Flip-Latch Tab at top edge for quick open/close even when open
            Button(action: toggleLid) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.90, green: 0.73, blue: 0.30), Color(red: 0.62, green: 0.46, blue: 0.14)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 44, height: 11)
                    .overlay(
                        Image(systemName: isLidOpen ? "chevron.down" : "chevron.up")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundColor(.black.opacity(0.75))
                    )
                    .overlay(Capsule().stroke(Color.black.opacity(0.55), lineWidth: 0.8))
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
            .palToolTip(isLidOpen ? PalL10n.text("mac.comm.close_lid") : PalL10n.text("mac.comm.open_lid"))
            .offset(y: hingeTopY)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func toggleLid() {
        if isLidOpen {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                isLidOpen = false
            }
        } else {
            openLid(playChirp: true)
        }
    }

    private func openLid(playChirp: Bool) {
        withAnimation(.spring(response: 0.48, dampingFraction: 0.72)) {
            isLidOpen = true
        }
        if playChirp && state.communicatorSoundsEnabled {
            RetroAudioSynth.shared.playCommunicatorChirp()
        }
    }
}

// MARK: - Communicator Procedural Hardware Subviews

private struct CommunicatorKydexBody: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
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

            // Haircell pebbled Kydex micro-texture
            Canvas { ctx, size in
                for i in 0..<420 {
                    let s = Double(i) * 1.6180339
                    let x = ((s * 73.1).truncatingRemainder(dividingBy: 1.0)) * size.width
                    let y = ((s * 39.7).truncatingRemainder(dividingBy: 1.0)) * size.height
                    let d: CGFloat = 1.4
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                        with: .color(i % 2 == 0 ? Color.white.opacity(0.035) : Color.black.opacity(0.22))
                    )
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .allowsHitTesting(false)

            // Brushed steel midplate seam along outer rim
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(white: 0.65).opacity(0.75),
                            Color(white: 0.25).opacity(0.45),
                            Color(white: 0.55).opacity(0.60),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.6
                )
                .frame(width: width, height: height)
        }
    }
}

private struct CommunicatorPerforatedBrassLid: View {
    let width: CGFloat
    let height: CGFloat
    let isOpen: Bool

    var body: some View {
        ZStack {
            // Even-odd perforated gold/brass grille plate with real see-through mesh holes!
            Canvas { ctx, size in
                var meshPath = Path()
                meshPath.addRoundedRect(
                    in: CGRect(origin: .zero, size: size),
                    cornerSize: CGSize(width: 16, height: 16)
                )

                // Grid of diamond/hex perforations inside the brass rim
                let marginX: CGFloat = 14
                let marginY: CGFloat = 14
                let cols = 11
                let rows = 9
                let stepX = (size.width - marginX * 2) / CGFloat(cols)
                let stepY = (size.height - marginY * 2) / CGFloat(rows)
                let holeR = min(stepX, stepY) * 0.34

                for r in 0..<rows {
                    for c in 0..<cols {
                        let stagger: CGFloat = (r % 2 == 1) ? stepX * 0.5 : 0
                        let cx = marginX + CGFloat(c) * stepX + stepX * 0.5 + (c < cols - 1 ? stagger * 0.5 : 0)
                        let cy = marginY + CGFloat(r) * stepY + stepY * 0.5
                        if cx + holeR < size.width - 10 {
                            var diamond = Path()
                            diamond.move(to: CGPoint(x: cx, y: cy - holeR))
                            diamond.addLine(to: CGPoint(x: cx + holeR, y: cy))
                            diamond.addLine(to: CGPoint(x: cx, y: cy + holeR))
                            diamond.addLine(to: CGPoint(x: cx - holeR, y: cy))
                            diamond.closeSubpath()
                            meshPath.addPath(diamond)
                        }
                    }
                }

                ctx.fill(
                    meshPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.90, green: 0.74, blue: 0.32),
                            Color(red: 0.76, green: 0.58, blue: 0.20),
                            Color(red: 0.54, green: 0.39, blue: 0.12),
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    ),
                    style: FillStyle(eoFill: true)
                )

                // Metallic outer lip bevel
                let outerRect = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1), cornerRadius: 16)
                ctx.stroke(
                    outerRect,
                    with: .linearGradient(
                        Gradient(colors: [Color(red: 1.0, green: 0.92, blue: 0.64).opacity(0.85), Color.black.opacity(0.55)]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    ),
                    lineWidth: 2.0
                )
            }
            .frame(width: width, height: height)
        }
    }
}

private struct CommunicatorBrassHingePin: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.94, green: 0.78, blue: 0.36),
                        Color(red: 0.66, green: 0.48, blue: 0.16),
                        Color(red: 0.88, green: 0.70, blue: 0.28),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: 24, height: 8)
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(Color.black.opacity(0.60), lineWidth: 0.8)
            )
    }
}

private struct CommunicatorMoireSpinner: View {
    let time: TimeInterval
    let reduceMotion: Bool
    let activeStrength: Double

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width * 0.49
            let rotA = reduceMotion ? 0.0 : time * 0.55
            let rotB = reduceMotion ? 0.35 : -time * 0.72

            // Layer 1: Radial & concentric dark-on-gold optical interference lines
            let spokes = 32
            for i in 0..<spokes {
                let a = (Double(i) / Double(spokes)) * 2.0 * .pi + rotA
                var p = Path()
                p.move(to: c)
                p.addLine(to: CGPoint(x: c.x + Darwin.cos(a) * r, y: c.y + Darwin.sin(a) * r))
                ctx.stroke(p, with: .color(Color(red: 0.95, green: 0.76, blue: 0.24).opacity(0.55 * activeStrength)), lineWidth: 1.5)
            }

            // Layer 2: Counter-rotating eccentric spiral/spoke interference grid
            let centerB = CGPoint(x: c.x + Darwin.cos(rotB) * 5.0, y: c.y + Darwin.sin(rotB) * 5.0)
            for i in 0..<spokes {
                let a = (Double(i) / Double(spokes)) * 2.0 * .pi + rotB
                var p = Path()
                p.move(to: centerB)
                p.addLine(to: CGPoint(x: centerB.x + Darwin.cos(a) * r, y: centerB.y + Darwin.sin(a) * r))
                ctx.stroke(p, with: .color(Color.black.opacity(0.70 * activeStrength)), lineWidth: 1.3)
            }

            // Concentric Moire rings
            for k in 1...6 {
                let ringR = r * (CGFloat(k) / 6.5)
                ctx.stroke(
                    Path(ellipseIn: CGRect(x: c.x - ringR, y: c.y - ringR, width: ringR * 2, height: ringR * 2)),
                    with: .color(Color(red: 0.96, green: 0.80, blue: 0.34).opacity(0.35 * activeStrength)),
                    lineWidth: 0.9
                )
            }
        }
    }
}

private struct CommunicatorBrassMicGrille: View {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(
                Path(roundedRect: rect, cornerRadius: 4),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.74, green: 0.56, blue: 0.20), Color(red: 0.46, green: 0.33, blue: 0.10)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )
            // Fine Coronet-Windsor mesh dots
            for r in 0..<4 {
                for c in 0..<9 {
                    let x = 4.5 + CGFloat(c) * 4.4
                    let y = 4.0 + CGFloat(r) * 4.4
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.9, height: 1.9)), with: .color(Color.black.opacity(0.75)))
                }
            }
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(Color.black.opacity(0.65)), lineWidth: 1.0)
        }
    }
}

private struct CommunicatorStudButton: View {
    let icon: String
    let tint: Color
    let isActive: Bool
    let isDisabled: Bool
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: hovering ? 0.88 : 0.74), Color(white: 0.32)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .stroke(isActive ? tint : Color.black.opacity(0.65), lineWidth: isActive ? 1.4 : 0.9)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)

                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(isDisabled ? Color.black.opacity(0.30) : (isActive ? tint : Color(white: 0.14)))
            }
            .scaleEffect(hovering ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
    }
}
