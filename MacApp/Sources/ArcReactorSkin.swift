import SwiftUI

// MARK: - Skin 14: Arc Reactor — Iron Man (2008) Mark I "Proof That Tony Stark Has a Heart"

struct ArcReactorCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var startupPower: Double = 0.0
    @State private var hoveredModuleIndex: Int?

    private let canvasSize: CGFloat = 314
    private let outerDiameter: CGFloat = 286
    private let coilInnerR: CGFloat = 90
    private let coilOuterR: CGFloat = 132

    private var needsAnimationLoop: Bool {
        guard !reduceMotion else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isDropTargeted
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            reactorBody(time: t)
        }
        .frame(width: canvasSize, height: canvasSize)
        .onAppear {
            withAnimation(.easeOut(duration: 0.9)) {
                startupPower = state.isOnline || state.isInCall ? 1.0 : 0.25
            }
        }
        .onChange(of: state.isOnline) { online in
            withAnimation(.easeInOut(duration: 0.75)) {
                startupPower = online ? 1.0 : 0.22
            }
        }
    }

    @ViewBuilder
    private func reactorBody(time: TimeInterval) -> some View {
        let basePower = state.isOnline || state.isInCall ? startupPower : 0.14
        let isThinking = state.avatarState == .thinking || state.isConnectingOrSyncing
        let isListening = state.avatarState == .listening
        let isSpeaking = state.avatarState == .speaking

        ZStack {
            // 1. Recessed Graphite Reactor Cavity + Outer Brushed Steel Ring
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(white: 0.08),
                            Color(white: 0.14),
                            Color(white: 0.07),
                        ],
                        center: .center,
                        startRadius: 72,
                        endRadius: outerDiameter * 0.5
                    )
                )
                .frame(width: outerDiameter, height: outerDiameter)
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)

            // Outer brushed stainless steel bevel ring + etched Pepper Potts inscription
            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            Color(white: 0.78),
                            Color(white: 0.36),
                            Color(white: 0.70),
                            Color(white: 0.26),
                            Color(white: 0.82),
                            Color(white: 0.38),
                            Color(white: 0.78),
                        ],
                        center: .center,
                        angle: .degrees(-35)
                    ),
                    lineWidth: 11
                )
                .frame(width: outerDiameter, height: outerDiameter)
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.55), Color.black.opacity(0.65)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                )
                .overlay(
                    ArcEngravedInscription(
                        text: "PROOF THAT TONY STARK HAS A HEART",
                        radius: outerDiameter * 0.5 - 5.5
                    )
                    .allowsHitTesting(false)
                )

            // 2. 10 Translucent Light Diffuser Windows + 10 Copper Wire Coil Modules
            ForEach(0..<10, id: \.self) { idx in
                let step = 36.0
                let midDeg = -90.0 + Double(idx) * step
                let windowMidDeg = midDeg + step * 0.5
                let energy = moduleEnergy(
                    index: idx,
                    basePower: basePower,
                    time: time,
                    isListening: isListening,
                    isThinking: isThinking,
                    isSpeaking: isSpeaking
                )

                // Frosted Palladium White-Blue Light Diffuser Segment between Coils
                ArcDiffuserWindow(
                    startAngle: .degrees(windowMidDeg - 13.5),
                    endAngle: .degrees(windowMidDeg + 13.5),
                    innerRadius: coilInnerR - 3,
                    outerRadius: coilOuterR - 2,
                    energy: energy
                )
                .frame(width: canvasSize, height: canvasSize)
                .allowsHitTesting(false)

                // Radial Copper Coil Module (and integrated functional controls on first N modules)
                let actionItem = idx < actions.count ? actions[idx] : nil
                ArcCopperCoilModule(
                    midAngleDegrees: midDeg,
                    innerRadius: coilInnerR,
                    outerRadius: coilOuterR,
                    canvasSize: canvasSize,
                    energy: energy,
                    actionItem: actionItem,
                    isHovering: hoveredModuleIndex == idx
                )
            }

            // 3. Inner Bolted Steel Containment Ring with 10 Socket-Head Hex Bolts
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                Color(white: 0.72),
                                Color(white: 0.30),
                                Color(white: 0.68),
                                Color(white: 0.24),
                                Color(white: 0.72),
                            ],
                            center: .center
                        ),
                        lineWidth: 11.5
                    )
                    .frame(width: PalMacLayout.avatarDiameter + 25, height: PalMacLayout.avatarDiameter + 25)
                    .shadow(color: .black.opacity(0.65), radius: 3, y: 1.5)

                ForEach(0..<10, id: \.self) { i in
                    let deg = -90.0 + Double(i) * 36.0 + 18.0
                    let rad = deg * .pi / 180.0
                    let r = PalMacLayout.avatarDiameter * 0.5 + 6.8
                    MachinedHexBolt(diameter: 6.2)
                        .offset(x: Darwin.cos(rad) * r, y: Darwin.sin(rad) * r)
                }
            }
            .allowsHitTesting(false)

            // 4. Inner Palladium Light Ring surrounding Central Optical Display
            let innerGlow = isThinking && !reduceMotion
                ? 0.45 + 0.55 * (0.5 + 0.5 * Darwin.sin(time * 5.2))
                : basePower * (isSpeaking ? (0.65 + 0.35 * state.speakerLevel) : 0.85)

            Circle()
                .stroke(
                    Color(red: 0.74, green: 0.93, blue: 1.0).opacity(innerGlow),
                    lineWidth: 3.2
                )
                .frame(width: PalMacLayout.avatarDiameter + 5, height: PalMacLayout.avatarDiameter + 5)
                .shadow(color: Color(red: 0.45, green: 0.85, blue: 1.0).opacity(innerGlow * 0.7), radius: 7)
                .allowsHitTesting(false)

            // 5. Central Optical Lens Housing Muse Avatar (156pt invariant)
            ZStack {
                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 40,
                    accentColor: Color(red: 0.55, green: 0.88, blue: 1.0)
                )

                // Optical lens curvature + subtle cyan-white peripheral refraction
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.clear,
                                Color.clear,
                                Color(red: 0.62, green: 0.90, blue: 1.0).opacity(0.10 + 0.08 * innerGlow),
                                Color.black.opacity(0.24),
                            ],
                            center: .center,
                            startRadius: 42,
                            endRadius: PalMacLayout.avatarDiameter * 0.5
                        )
                    )
                    .overlay(
                        Ellipse()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 92, height: 38)
                            .rotationEffect(.degrees(-24))
                            .offset(x: -18, y: -44)
                            .clipShape(Circle())
                    )
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(Color(red: 0.90, green: 0.97, blue: 1.0))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color(white: 0.08).opacity(0.84)))
                        .overlay(Capsule().stroke(Color(red: 0.55, green: 0.88, blue: 1.0).opacity(0.45), lineWidth: 0.7))
                        .offset(y: 48)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: canvasSize, height: canvasSize)
        .continuousHoverCompat(
            onMove: { pt in
                hoveredModuleIndex = hitTestCoil(at: pt)
            },
            onEnded: {
                hoveredModuleIndex = nil
            }
        )
    }

    private func hitTestCoil(at pt: CGPoint) -> Int? {
        let dx = pt.x - canvasSize * 0.5
        let dy = pt.y - canvasSize * 0.5
        let r = hypot(dx, dy)
        guard r >= coilInnerR - 4 && r <= coilOuterR + 4 else { return nil }
        let deg = atan2(Double(dy), Double(dx)) * 180.0 / .pi
        var shifted = (deg - (-90.0 - 18.0)).truncatingRemainder(dividingBy: 360.0)
        if shifted < 0 { shifted += 360.0 }
        return Int(shifted / 36.0) % 10
    }

    private func moduleEnergy(
        index: Int,
        basePower: Double,
        time: TimeInterval,
        isListening: Bool,
        isThinking: Bool,
        isSpeaking: Bool
    ) -> Double {
        var e = basePower * 0.52
        if isListening {
            let harmonic = 0.5 + 0.5 * Darwin.sin(Double(index) * 1.3 + time * 4.5)
            e = max(e, 0.30 + state.micLevel * (0.45 + 0.55 * harmonic))
        }
        if isThinking && !reduceMotion {
            let wave = 0.5 + 0.5 * Darwin.sin(time * 4.8 - Double(index) * 0.62)
            e = max(e, 0.25 + 0.70 * wave)
        }
        if isSpeaking {
            let harmonic = 0.6 + 0.4 * Darwin.cos(Double(index) * 1.1 + time * 5.0)
            e = max(e, 0.38 + state.speakerLevel * 0.62 * harmonic)
        }
        if hoveredModuleIndex == index {
            e = max(e, 0.90)
        }
        return min(1.0, e)
    }
}

private struct ArcDiffuserWindow: View {
    let startAngle: Angle
    let endAngle: Angle
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let energy: Double

    var body: some View {
        let shape = RoundedRingArcSegment(
            startAngle: startAngle,
            endAngle: endAngle,
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            cornerRadius: 3
        )
        shape
            .fill(
                RadialGradient(
                    colors: [
                        Color(red: 0.88, green: 0.97, blue: 1.0).opacity(0.18 + 0.78 * energy),
                        Color(red: 0.42, green: 0.82, blue: 0.98).opacity(0.14 + 0.65 * energy),
                        Color(red: 0.14, green: 0.42, blue: 0.64).opacity(0.22 + 0.35 * energy),
                    ],
                    center: .center,
                    startRadius: innerRadius * 0.85,
                    endRadius: outerRadius * 1.02
                )
            )
            .overlay(
                shape.stroke(Color.black.opacity(0.65), lineWidth: 0.8)
            )
            .shadow(
                color: Color(red: 0.55, green: 0.90, blue: 1.0).opacity(energy > 0.35 ? energy * 0.45 : 0),
                radius: 5
            )
    }
}

private struct ArcCopperCoilModule: View {
    let midAngleDegrees: Double
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let canvasSize: CGFloat
    let energy: Double
    let actionItem: PalMacDialAction?
    let isHovering: Bool

    var body: some View {
        let midR = (innerRadius + outerRadius) * 0.5
        let rad = midAngleDegrees * .pi / 180.0
        let pos = CGSize(width: Darwin.cos(rad) * midR, height: Darwin.sin(rad) * midR)
        let moduleW: CGFloat = 20.5
        let moduleH: CGFloat = outerRadius - innerRadius - 2

        let coilGraphic = ZStack {
            // Gunmetal electromagnetic bracket saddle
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.30), Color(white: 0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: moduleW, height: moduleH)
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(isHovering && actionItem != nil ? 0.55 : 0.20),
                            lineWidth: 0.8
                        )
                )
                .shadow(color: .black.opacity(0.55), radius: 2.5, y: 1.5)

            // 8 Individually shaded copper wire windings
            Canvas { ctx, size in
                let turns = 8
                let padX: CGFloat = 2.2
                let padY: CGFloat = 4.0
                let usableH = size.height - padY * 2
                let stepH = usableH / CGFloat(turns)

                for i in 0..<turns {
                    let y = padY + CGFloat(i) * stepH
                    let wireRect = CGRect(x: padX, y: y + 0.4, width: size.width - padX * 2, height: max(2.2, stepH - 1.1))
                    let wirePath = Path(roundedRect: wireRect, cornerRadius: 1.0)
                    ctx.fill(
                        wirePath,
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(red: 0.52, green: 0.22, blue: 0.08),
                                Color(red: 0.88, green: 0.52, blue: 0.25),
                                Color(red: 0.96, green: 0.72, blue: 0.44),
                                Color(red: 0.58, green: 0.26, blue: 0.10),
                            ]),
                            startPoint: CGPoint(x: wireRect.minX, y: wireRect.midY),
                            endPoint: CGPoint(x: wireRect.maxX, y: wireRect.midY)
                        )
                    )
                }

                // Steel retaining strap across middle of copper coil
                let strapRect = CGRect(x: size.width * 0.35, y: 1.5, width: size.width * 0.30, height: size.height - 3.0)
                ctx.fill(
                    Path(roundedRect: strapRect, cornerRadius: 1.2),
                    with: .linearGradient(
                        Gradient(colors: [Color(white: 0.62), Color(white: 0.28)]),
                        startPoint: CGPoint(x: strapRect.minX, y: strapRect.minY),
                        endPoint: CGPoint(x: strapRect.maxX, y: strapRect.maxY)
                    )
                )
            }
            .frame(width: moduleW, height: moduleH)

            // Integrated functional indicator — subtle socket at rest, clear SF Symbol on hover/active
            if let item = actionItem {
                ZStack {
                    Circle()
                        .fill(
                            Color(white: 0.10).opacity(isHovering || item.activeTint != nil ? 0.86 : 0.42)
                        )
                        .frame(width: 17, height: 17)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    (item.activeTint ?? Color(red: 0.58, green: 0.90, blue: 1.0))
                                        .opacity(isHovering ? 0.90 : (item.activeTint != nil ? 0.65 : 0.22)),
                                    lineWidth: 0.9
                                )
                        )

                    Image(systemName: item.icon)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(
                            item.iconColor
                                ?? Color(red: 0.82, green: 0.95, blue: 1.0)
                        )
                        .opacity(isHovering || item.activeTint != nil ? 1.0 : 0.35)
                }
                .rotationEffect(.degrees(-(midAngleDegrees + 90)))
            }
        }
        .rotationEffect(.degrees(midAngleDegrees + 90))

        if let item = actionItem {
            Button(action: item.action) {
                coilGraphic
                    .scaleEffect(isHovering ? 1.06 : 1.0)
                    .animation(.easeOut(duration: 0.14), value: isHovering)
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.94))
            .palToolTip(item.help)
            .offset(pos)
        } else {
            coilGraphic
                .offset(pos)
                .allowsHitTesting(false)
        }
    }
}

private struct ArcEngravedInscription: View {
    let text: String
    let radius: CGFloat

    var body: some View {
        let chars = Array(text)
        let totalSpanDeg = 160.0
        let startDeg = -90.0 - totalSpanDeg * 0.5

        ZStack {
            ForEach(Array(chars.enumerated()), id: \.offset) { idx, ch in
                let t = chars.count > 1 ? Double(idx) / Double(chars.count - 1) : 0.5
                let deg = startDeg + totalSpanDeg * t
                Text(String(ch))
                    .font(.system(size: 5.8, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.black.opacity(0.62))
                    .offset(y: -radius)
                    .rotationEffect(.degrees(deg + 90))
            }
        }
    }
}
