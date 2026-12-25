import SwiftUI

// MARK: - Skin 12: Ancient Dial — Stargate SG-1 Dial Home Device (DHD)

struct AncientDialCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hoveredKeyIndex: Int?
    @State private var pressedKeyIndex: Int?
    @State private var dialLockCount = 0
    @State private var manualLitKeys: Set<Int> = []
    @State private var isDialingSequence = false
    @State private var pulseTimerTick: Int = 0

    // Outer casing diameter = 316pt inside 344x344 canvas (leaves room for shadows)
    private let canvasSize: CGFloat = 344
    private let outerDiameter: CGFloat = 316

    // Two concentric rings of 19 keys each = 38 canonical Stargate DHD keys
    private let ringKeyCount = 19
    private let innerRingR0: CGFloat = 86
    private let innerRingR1: CGFloat = 113
    private let outerRingR0: CGFloat = 119
    private let outerRingR1: CGFloat = 148

    // Map 6 real app functions onto prominent outer-ring & inner-ring keys (indices 0..<38)
    // Outer ring = 0..<19 (index 0 at top 12 o'clock), Inner ring = 19..<38
    private enum DHDFunctionKind {
        case settings
        case mic
        case chat
        case call
        case camera
        case power
    }

    private var functionSlotMap: [Int: DHDFunctionKind] {
        [
            0: .call,       // 12 o'clock top outer key
            1: .mic,        // ~12:40 outer key
            2: .camera,     // ~1:15 outer key
            18: .chat,      // ~11:20 outer key
            17: .settings,  // ~10:45 outer key
            19: .power      // 12 o'clock inner key (directly above central crystal)
        ]
    }

    private var needsAnimationLoop: Bool {
        guard !reduceMotion else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isDialingSequence || isDropTargeted
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            contentView(time: time)
        }
        .frame(width: canvasSize, height: canvasSize)
        .onAppear {
            if state.isOnline {
                triggerDialSequence(targetLocks: 7)
            }
        }
        .onChange(of: state.isOnline) { online in
            if online {
                triggerDialSequence(targetLocks: 7)
            } else {
                fadeOutLitKeys()
            }
        }
        .onChange(of: state.isInCall) { inCall in
            if inCall {
                triggerDialSequence(targetLocks: 7)
            }
        }
    }

    @ViewBuilder
    private func contentView(time: TimeInterval) -> some View {
        let speakingBoost = state.avatarState == .speaking ? (0.45 + 0.55 * state.speakerLevel) : 0.0
        let thinkingActive = state.avatarState == .thinking || state.isConnectingOrSyncing
        let listeningActive = state.avatarState == .listening

        ZStack {
            // 1. Stone-Bronze Ancient Artifact Pedestal Base
            DHDArtifactBaseView(
                outerDiameter: outerDiameter,
                crystalCollarDiameter: PalMacLayout.avatarDiameter + 14
            )
            .shadow(color: .black.opacity(0.20), radius: 3, y: 1.5)

            // 2. 38 Wedge-Shaped Constellation Keys (19 Outer + 19 Inner)
            ForEach(0..<38, id: \.self) { globalIdx in
                let isOuter = globalIdx < ringKeyCount
                let localIdx = isOuter ? globalIdx : (globalIdx - ringKeyCount)
                let rIn = isOuter ? outerRingR0 : innerRingR0
                let rOut = isOuter ? outerRingR1 : innerRingR1
                // Stagger inner ring by half a key step like authentic DHD masonry
                let step = 360.0 / Double(ringKeyCount)
                let angleOffset = isOuter ? 0.0 : step * 0.5
                let midDeg = -90.0 + step * Double(localIdx) + angleOffset
                let gapDeg = isOuter ? 2.1 : 2.7
                let funcKind = functionSlotMap[globalIdx]

                let litLevel = keyIllumination(
                    globalIdx: globalIdx,
                    localIdx: localIdx,
                    isOuter: isOuter,
                    time: time,
                    thinkingActive: thinkingActive,
                    listeningActive: listeningActive
                )

                DHDWedgeKeyView(
                    globalIndex: globalIdx,
                    startAngle: .degrees(midDeg - step * 0.5 + gapDeg * 0.5),
                    endAngle: .degrees(midDeg + step * 0.5 - gapDeg * 0.5),
                    midAngleDegrees: midDeg,
                    innerRadius: rIn,
                    outerRadius: rOut,
                    canvasSize: canvasSize,
                    isHovering: hoveredKeyIndex == globalIdx,
                    isPressed: pressedKeyIndex == globalIdx,
                    illumination: litLevel,
                    functionOverlay: descriptor(for: funcKind),
                    onTrigger: {
                        handleKeyPress(globalIdx: globalIdx, funcKind: funcKind)
                    }
                )
                .palToolTip(helpText(for: funcKind))
            }

            // 3. Recessed Bronze Socket Collar around Central Red Crystal
            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            Color(red: 0.54, green: 0.42, blue: 0.24),
                            Color(red: 0.22, green: 0.17, blue: 0.11),
                            Color(red: 0.62, green: 0.48, blue: 0.28),
                            Color(red: 0.16, green: 0.13, blue: 0.09),
                            Color(red: 0.54, green: 0.42, blue: 0.24),
                        ],
                        center: .center
                    ),
                    lineWidth: 5.5
                )
                .frame(width: PalMacLayout.avatarDiameter + 11, height: PalMacLayout.avatarDiameter + 11)
                .shadow(color: .black.opacity(0.65), radius: 3, y: 1.5)
                .allowsHitTesting(false)

            // 4. Central Red Crystal Dome housing Muse Avatar (156pt invariant)
            ZStack {
                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 40,
                    accentColor: Color(red: 0.96, green: 0.32, blue: 0.14)
                )

                // Translucent Faceted Red Crystal Overlay (edge ruby tint, clear center for video/avatar clarity)
                DHDRedCrystalOverlay(
                    glowIntensity: speakingBoost + (state.isOnline ? 0.18 : 0.05) + (isDropTargeted ? 0.4 : 0),
                    isInCall: state.isInCall,
                    pulsePhase: reduceMotion ? 0 : Darwin.sin(time * 2.6) * 0.5 + 0.5
                )
                .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(Color(red: 1.0, green: 0.88, blue: 0.72))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.12, green: 0.06, blue: 0.04).opacity(0.82))
                        )
                        .overlay(
                            Capsule().stroke(Color(red: 0.92, green: 0.42, blue: 0.18).opacity(0.55), lineWidth: 0.8)
                        )
                        .offset(y: 48)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: canvasSize, height: canvasSize)
        .continuousHoverCompat(
            onMove: { pt in
                hoveredKeyIndex = hitTestKey(at: pt)
            },
            onEnded: {
                hoveredKeyIndex = nil
            }
        )
    }

    fileprivate struct KeyDescriptor {
        let icon: String
        let help: String
        let tint: Color
        let isActive: Bool
        let isDisabled: Bool
    }

    private func descriptor(for kind: DHDFunctionKind?) -> KeyDescriptor? {
        guard let kind else { return nil }
        let amber = Color(red: 1.0, green: 0.62, blue: 0.16)
        let crimson = Color(red: 0.98, green: 0.28, blue: 0.22)
        let emerald = Color(red: 0.24, green: 0.86, blue: 0.46)
        switch kind {
        case .settings:
            return KeyDescriptor(
                icon: "gearshape.fill",
                help: PalL10n.text("mac.action.settings"),
                tint: amber,
                isActive: false,
                isDisabled: false
            )
        case .mic:
            return KeyDescriptor(
                icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                help: state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"),
                tint: state.isMuted ? crimson : amber,
                isActive: state.isInCall && !state.isMuted,
                isDisabled: !state.isInCall
            )
        case .chat:
            return KeyDescriptor(
                icon: "keyboard",
                help: state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat"),
                tint: amber,
                isActive: state.isChatOpen,
                isDisabled: !state.isPaired
            )
        case .call:
            return KeyDescriptor(
                icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                help: state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"),
                tint: state.isInCall ? crimson : emerald,
                isActive: state.isInCall,
                isDisabled: !state.isPaired
            )
        case .camera:
            let videoOn = state.isInCall ? !state.isVideoHidden : state.videoCallsWithAvatar
            return KeyDescriptor(
                icon: videoOn ? "video.fill" : "video.slash.fill",
                help: state.isInCall
                    ? (state.isVideoHidden ? PalL10n.text("mac.menu.show_video") : PalL10n.text("mac.menu.hide_video"))
                    : PalL10n.text("mac.settings.video_calls"),
                tint: videoOn ? amber : crimson,
                isActive: videoOn,
                isDisabled: state.isInCall && !state.voiceCall.isVideoCall
            )
        case .power:
            return KeyDescriptor(
                icon: "power",
                help: PalL10n.text("mac.action.hide_to_edge"),
                tint: Color(red: 1.0, green: 0.44, blue: 0.16),
                isActive: state.isOnline,
                isDisabled: false
            )
        }
    }

    private func hitTestKey(at pt: CGPoint) -> Int? {
        let dx = pt.x - canvasSize * 0.5
        let dy = pt.y - canvasSize * 0.5
        let r = hypot(dx, dy)
        let isOuter: Bool
        if r >= outerRingR0 && r <= outerRingR1 {
            isOuter = true
        } else if r >= innerRingR0 && r <= innerRingR1 {
            isOuter = false
        } else {
            return nil
        }
        let step = 360.0 / Double(ringKeyCount)
        let angleOffset = isOuter ? 0.0 : step * 0.5
        let deg = atan2(Double(dy), Double(dx)) * 180.0 / .pi
        var shifted = (deg - (-90.0 - step * 0.5 + angleOffset)).truncatingRemainder(dividingBy: 360.0)
        if shifted < 0 { shifted += 360.0 }
        let localIdx = Int(shifted / step) % ringKeyCount
        return isOuter ? localIdx : (ringKeyCount + localIdx)
    }

    private func keyIllumination(
        globalIdx: Int,
        localIdx: Int,
        isOuter: Bool,
        time: TimeInterval,
        thinkingActive: Bool,
        listeningActive: Bool
    ) -> Double {
        var level = state.isOnline ? 0.16 : 0.03
        if manualLitKeys.contains(globalIdx) {
            level = max(level, 0.92)
        }
        // Dialing address sequence locks 7 spaced chevrons around the dial
        let chevronSlots = [0, 3, 6, 9, 12, 15, 22]
        if let pos = chevronSlots.firstIndex(of: globalIdx), pos < dialLockCount {
            level = max(level, 0.85)
        }
        if isDialingSequence {
            let sweepIdx = Int(time * 12.0) % ringKeyCount
            if localIdx == sweepIdx {
                level = max(level, 0.78)
            }
        }
        if thinkingActive && !reduceMotion {
            let sweep = (time * 9.0).truncatingRemainder(dividingBy: Double(ringKeyCount))
            let dist = min(abs(Double(localIdx) - sweep), Double(ringKeyCount) - abs(Double(localIdx) - sweep))
            if dist < 2.2 {
                level = max(level, 0.92 * (1.0 - dist / 2.2))
            }
        }
        if listeningActive {
            let bandWave = 0.5 + 0.5 * Darwin.sin(Double(localIdx) * 0.95 + (isOuter ? 0 : 1.4))
            let reactive = state.micLevel * (0.45 + 0.55 * bandWave)
            level = max(level, min(0.95, 0.25 + reactive * 0.85))
        }
        if state.avatarState == .speaking {
            let pulse = 0.28 + 0.52 * state.speakerLevel
            level = max(level, pulse)
        }
        if hoveredKeyIndex == globalIdx {
            level = max(level, 0.88)
        }
        return min(1.0, level)
    }

    /// Системная подсказка (нативный macOS tooltip) для функциональной клавиши диска.
    private func helpText(for kind: DHDFunctionKind?) -> String {
        switch kind {
        case .settings: return PalL10n.text("mac.action.settings")
        case .mic: return state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute")
        case .chat: return state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat")
        case .call: return state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call")
        case .camera: return PalL10n.text(state.isVideoHidden ? "mac.menu.show_video" : "mac.menu.hide_video")
        case .power: return PalL10n.text("mac.action.hide_to_edge")
        case .none: return ""
        }
    }

    private func handleKeyPress(globalIdx: Int, funcKind: DHDFunctionKind?) {
        pressedKeyIndex = globalIdx
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            if pressedKeyIndex == globalIdx { pressedKeyIndex = nil }
        }

        if let funcKind {
            switch funcKind {
            case .settings: actions.first(where: { $0.id == "settings" })?.action()
            case .mic: if state.isInCall { state.toggleMute() }
            case .chat:
                if state.isPaired {
                    state.toggleChatWindow()
                }
            case .call: if state.isPaired { state.toggleCall() }
            case .camera:
                if state.isInCall {
                    if state.voiceCall.isVideoCall { state.toggleVideoHidden() }
                } else {
                    state.videoCallsWithAvatar.toggle()
                }
            case .power:
                actions.first(where: { $0.id == "settings" }) != nil ? () : ()
                // Power key minimizes/toggles gadget cleanly to edge dock
                if let hideAction = findHideTap() {
                    hideAction()
                } else {
                    state.reconnectRuntime()
                }
            }
        } else {
            // Decorative constellation key: toggle chevron lock feedback
            if manualLitKeys.contains(globalIdx) {
                manualLitKeys.remove(globalIdx)
            } else {
                manualLitKeys.insert(globalIdx)
                if manualLitKeys.count > 7, let first = manualLitKeys.first(where: { $0 != globalIdx }) {
                    manualLitKeys.remove(first)
                }
            }
        }
    }

    @Environment(\.palMacAvatarTap) private var avatarTapEnv
    private func findHideTap() -> (() -> Void)? { avatarTapEnv }

    private func triggerDialSequence(targetLocks: Int) {
        if reduceMotion {
            dialLockCount = targetLocks
            isDialingSequence = false
            return
        }
        isDialingSequence = true
        dialLockCount = 0
        for step in 1...targetLocks {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.16) {
                withAnimation(.easeOut(duration: 0.2)) {
                    dialLockCount = step
                }
                if step == targetLocks {
                    isDialingSequence = false
                }
            }
        }
    }

    private func fadeOutLitKeys() {
        isDialingSequence = false
        for step in stride(from: dialLockCount, through: 0, by: -1) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(dialLockCount - step) * 0.08) {
                withAnimation(.easeOut(duration: 0.2)) {
                    dialLockCount = step
                }
            }
        }
        manualLitKeys.removeAll()
    }
}

// MARK: - Ancient Dial Procedural Hardware & Constellation Glyphs

private struct DHDArtifactBaseView: View {
    let outerDiameter: CGFloat
    let crystalCollarDiameter: CGFloat

    var body: some View {
        ZStack {
            // Sloped dark basalt & aged bronze pedestal
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.25, green: 0.21, blue: 0.16),
                            Color(red: 0.17, green: 0.145, blue: 0.115),
                            Color(red: 0.10, green: 0.085, blue: 0.070),
                        ],
                        center: UnitPoint(x: 0.34, y: 0.28),
                        startRadius: 40,
                        endRadius: outerDiameter * 0.54
                    )
                )
                .frame(width: outerDiameter, height: outerDiameter)

            // Procedural weathered mineral texture, carved bronze channels & radial masonry seams
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let rOuter = size.width * 0.5

                // Subtle aged bronze radial patina
                for i in 0..<180 {
                    let seed = Double(i) * 1.6180339
                    let r = (0.30 + 0.68 * ((seed * 17.3).truncatingRemainder(dividingBy: 1.0))) * rOuter
                    let a = (seed * 41.7).truncatingRemainder(dividingBy: 2.0 * .pi)
                    let pt = CGPoint(x: c.x + CGFloat(Darwin.cos(a)) * r, y: c.y + CGFloat(Darwin.sin(a)) * r)
                    let d = 1.2 + ((seed * 7.1).truncatingRemainder(dividingBy: 1.0)) * 2.2
                    let isLight = i % 3 == 0
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: pt.x - d * 0.5, y: pt.y - d * 0.5, width: d, height: d)),
                        with: .color(isLight ? Color(red: 0.45, green: 0.36, blue: 0.22).opacity(0.10) : Color.black.opacity(0.16))
                    )
                }

                // Concentric recessed dark channels separating outer rim, outer ring, inner ring, and crystal collar
                for ringR in [rOuter - 8, 116.0, 84.0] as [CGFloat] {
                    ctx.stroke(
                        Path(ellipseIn: CGRect(x: c.x - ringR, y: c.y - ringR, width: ringR * 2, height: ringR * 2)),
                        with: .color(Color.black.opacity(0.65)),
                        lineWidth: 2.6
                    )
                    ctx.stroke(
                        Path(ellipseIn: CGRect(x: c.x - ringR + 1, y: c.y - ringR + 1, width: (ringR - 1) * 2, height: (ringR - 1) * 2)),
                        with: .color(Color(red: 0.58, green: 0.44, blue: 0.25).opacity(0.28)),
                        lineWidth: 0.9
                    )
                }

                // 19 radial carved divider ribs in outer & inner key beds
                for i in 0..<19 {
                    let aOuter = (-90.0 + (360.0 / 19.0) * (Double(i) - 0.5)) * .pi / 180.0
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + Darwin.cos(aOuter) * 117, y: c.y + Darwin.sin(aOuter) * 117))
                    p.addLine(to: CGPoint(x: c.x + Darwin.cos(aOuter) * 149, y: c.y + Darwin.sin(aOuter) * 149))
                    ctx.stroke(p, with: .color(Color.black.opacity(0.55)), lineWidth: 1.4)

                    let aInner = (-90.0 + (360.0 / 19.0) * Double(i)) * .pi / 180.0
                    var p2 = Path()
                    p2.move(to: CGPoint(x: c.x + Darwin.cos(aInner) * 84, y: c.y + Darwin.sin(aInner) * 84))
                    p2.addLine(to: CGPoint(x: c.x + Darwin.cos(aInner) * 115, y: c.y + Darwin.sin(aInner) * 115))
                    ctx.stroke(p2, with: .color(Color.black.opacity(0.55)), lineWidth: 1.4)
                }
            }
            .frame(width: outerDiameter, height: outerDiameter)
            .clipShape(Circle())
            .allowsHitTesting(false)

            // Outer chamfered bronze rim bevel (top-left lit)
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.62, green: 0.50, blue: 0.32).opacity(0.70),
                            Color(red: 0.25, green: 0.20, blue: 0.14).opacity(0.45),
                            Color.black.opacity(0.82),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 3.0
                )
                .frame(width: outerDiameter, height: outerDiameter)
                .allowsHitTesting(false)
        }
    }
}

private struct DHDWedgeKeyView: View {
    let globalIndex: Int
    let startAngle: Angle
    let endAngle: Angle
    let midAngleDegrees: Double
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let canvasSize: CGFloat
    let isHovering: Bool
    let isPressed: Bool
    let illumination: Double
    let functionOverlay: AncientDialCharmView.KeyDescriptor?
    let onTrigger: () -> Void

    var body: some View {
        let shape = RoundedRingArcSegment(
            startAngle: startAngle,
            endAngle: endAngle,
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            cornerRadius: 3.2
        )
        let midR = (innerRadius + outerRadius) * 0.5
        let rad = midAngleDegrees * .pi / 180.0
        let pos = CGSize(width: Darwin.cos(rad) * midR, height: Darwin.sin(rad) * midR)
        let isDisabled = functionOverlay?.isDisabled ?? false

        Button(action: onTrigger) {
            ZStack {
                // Dark recessed socket shadow
                shape
                    .fill(Color.black.opacity(0.75))
                    .offset(y: 0.8)

                // Raised beveled translucent-bronze / resin DHD keycap
                shape
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(
                                    red: 0.30 + 0.42 * illumination,
                                    green: 0.24 + 0.24 * illumination,
                                    blue: 0.17 + 0.05 * illumination
                                ),
                                Color(
                                    red: 0.18 + 0.36 * illumination,
                                    green: 0.14 + 0.18 * illumination,
                                    blue: 0.10 + 0.03 * illumination
                                ),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        shape
                            .fill(
                                RadialGradient(
                                    colors: [
                                        (functionOverlay?.tint ?? Color(red: 1.0, green: 0.62, blue: 0.18)).opacity(0.45 * illumination),
                                        Color.clear,
                                    ],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: 22
                                )
                            )
                    )
                    .overlay(
                        shape
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.72, green: 0.58, blue: 0.36).opacity(isHovering ? 0.90 : 0.48),
                                        Color.black.opacity(0.70),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: isHovering ? 1.15 : 0.85
                            )
                    )
                    .scaleEffect(isPressed ? 0.96 : 1.0)
                    .shadow(
                        color: (functionOverlay?.tint ?? Color(red: 1.0, green: 0.54, blue: 0.12))
                            .opacity(illumination > 0.35 ? illumination * 0.55 : 0.0),
                        radius: 4
                    )

                // Either authentic constellation glyph or functional SF Symbol (with glyph watermark)
                if let fn = functionOverlay {
                    ZStack {
                        DHDConstellationGlyph(index: globalIndex, lit: illumination)
                            .frame(width: 15, height: 15)
                            .opacity(isHovering || fn.isActive ? 0.20 : 0.55)

                        Image(systemName: fn.icon)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(
                                isDisabled
                                    ? Color.white.opacity(0.28)
                                    : (fn.isActive || isHovering ? fn.tint : Color(red: 0.95, green: 0.82, blue: 0.58).opacity(0.88))
                            )
                            .shadow(color: fn.isActive ? fn.tint.opacity(0.75) : .black.opacity(0.6), radius: 2)
                    }
                    .offset(pos)
                } else {
                    DHDConstellationGlyph(index: globalIndex, lit: illumination)
                        .frame(width: 16, height: 16)
                        .rotationEffect(.degrees(midAngleDegrees + 90))
                        .offset(pos)
                }
            }
            .frame(width: canvasSize, height: canvasSize)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .palToolTip(functionOverlay?.help ?? "Glyph \(globalIndex + 1)")
    }
}

/// Procedural Stargate constellation glyphs (star nodes + constellation vectors),
/// modeled on the 38 Earth/Milky Way DHD constellation symbols including Tau'ri Point of Origin.
private struct DHDConstellationGlyph: View {
    let index: Int
    let lit: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height

            // Deterministic 4-6 star nodes per glyph index (index 0 = Tau'ri pyramid + sun)
            var nodes: [CGPoint] = []
            var edges: [(Int, Int)] = []

            if index == 0 {
                nodes = [
                    CGPoint(x: w * 0.50, y: h * 0.22),
                    CGPoint(x: w * 0.20, y: h * 0.82),
                    CGPoint(x: w * 0.50, y: h * 0.38),
                    CGPoint(x: w * 0.80, y: h * 0.82),
                ]
                edges = [(1, 2), (2, 3)]
            } else {
                let count = 4 + (index % 3)
                for i in 0..<count {
                    let s1 = Darwin.sin(Double(index * 31 + i * 17) * 1.13)
                    let s2 = Darwin.cos(Double(index * 47 + i * 29) * 0.87)
                    let x = w * (0.20 + 0.60 * ((s1 * 0.5) + 0.5))
                    let y = h * (0.18 + 0.64 * ((s2 * 0.5) + 0.5))
                    nodes.append(CGPoint(x: x, y: y))
                }
                for i in 0..<(count - 1) {
                    edges.append((i, i + 1))
                }
                if index % 4 == 0 && count >= 4 {
                    edges.append((0, count - 1))
                }
            }

            var lines = Path()
            for (a, b) in edges {
                lines.move(to: nodes[a])
                lines.addLine(to: nodes[b])
            }
            let glyphColor = Color(
                red: 0.96,
                green: 0.78 - 0.12 * lit,
                blue: 0.44 - 0.15 * lit
            ).opacity(0.45 + 0.52 * lit)

            ctx.stroke(lines, with: .color(glyphColor), style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round))

            for (i, pt) in nodes.enumerated() {
                let r: CGFloat = (index == 0 && i == 0) ? 2.1 : 1.35
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)), with: .color(glyphColor))
            }
        }
        .allowsHitTesting(false)
    }
}

private struct DHDRedCrystalOverlay: View {
    let glowIntensity: Double
    let isInCall: Bool
    let pulsePhase: Double

    var body: some View {
        ZStack {
            // Subtle peripheral ruby crystal tint (keeps central Muse avatar completely legible)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.clear,
                            Color(red: 0.85, green: 0.12, blue: 0.08).opacity(0.10 + 0.14 * glowIntensity),
                            Color(red: 0.65, green: 0.06, blue: 0.04).opacity(0.42 + 0.22 * glowIntensity),
                        ],
                        center: .center,
                        startRadius: 34,
                        endRadius: 78
                    )
                )

            // Faceted crystal refraction geometry lines around rim
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let rInner = size.width * 0.34
                let rOuter = size.width * 0.49
                var facetPath = Path()
                for i in 0..<12 {
                    let a1 = Double(i) * (.pi / 6.0)
                    let a2 = a1 + (.pi / 12.0)
                    facetPath.move(to: CGPoint(x: c.x + Darwin.cos(a1) * rOuter, y: c.y + Darwin.sin(a1) * rOuter))
                    facetPath.addLine(to: CGPoint(x: c.x + Darwin.cos(a2) * rInner, y: c.y + Darwin.sin(a2) * rInner))
                    facetPath.addLine(to: CGPoint(x: c.x + Darwin.cos(a1 + .pi / 6.0) * rOuter, y: c.y + Darwin.sin(a1 + .pi / 6.0) * rOuter))
                }
                ctx.stroke(
                    facetPath,
                    with: .color(Color(red: 1.0, green: 0.55, blue: 0.42).opacity(0.16 + 0.18 * glowIntensity)),
                    lineWidth: 0.75
                )
            }

            // Convex optical dome specular crescent (top-left)
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.26),
                            Color(red: 1.0, green: 0.68, blue: 0.58).opacity(0.08),
                            Color.clear,
                            Color.black.opacity(0.24),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Thin ruby caustic rim glint
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 1.0, green: 0.54, blue: 0.44).opacity(0.65 + 0.25 * glowIntensity),
                            Color(red: 0.90, green: 0.14, blue: 0.10).opacity(0.25),
                            Color(red: 1.0, green: 0.45, blue: 0.32).opacity(0.45),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isInCall ? 2.0 + 0.8 * pulsePhase : 1.4
                )
        }
    }
}
