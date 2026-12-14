import SwiftUI

// MARK: - Skin 15: Companion Ball — Pokémon Collectible Replica (6 Variants)

struct CompanionBallCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isOpen = false
    @State private var activationFlash: Double = 0.0
    @State private var pulseState = false

    private let canvasSize = CGSize(width: 296, height: 332)
    private let closedDiameter: CGFloat = 172

    private var variant: CompanionBallVariant { state.companionBallVariant }

    private var needsAnimationLoop: Bool {
        guard !reduceMotion else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isDropTargeted
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ballContent(time: t)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onAppear {
            if !state.companionBallAutoClose || state.isInCall {
                isOpen = true
            }
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    pulseState = true
                }
            }
        }
        .onChange(of: state.isInCall) { inCall in
            if inCall {
                openBallWithFlash()
            } else if state.companionBallAutoClose {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.80)) {
                    isOpen = false
                }
            }
        }
        .onChange(of: state.companionBallAutoClose) { autoClose in
            if !autoClose && !isOpen {
                openBallWithFlash()
            }
        }
    }

    @ViewBuilder
    private func ballContent(time: TimeInterval) -> some View {
        let openAmt: CGFloat = isOpen ? 1.0 : 0.0
        let shellSeparation: CGFloat = openAmt * 50.0
        let audioLevel = state.avatarState == .speaking ? state.speakerLevel : state.micLevel

        ZStack {
            // 1. Dark Interior Mechanical Bay + Central 156pt Muse Avatar (revealed when open)
            if isOpen {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.09), Color(white: 0.03)],
                                center: .center,
                                startRadius: 48,
                                endRadius: 96
                            )
                        )
                        .frame(width: PalMacLayout.avatarDiameter + 18, height: PalMacLayout.avatarDiameter + 18)
                        .overlay(
                            Circle()
                                .stroke(
                                    variant.coreGlowTint.opacity(0.45 + 0.50 * audioLevel),
                                    lineWidth: 2.2 + 2.5 * audioLevel
                                )
                                .shadow(color: variant.coreGlowTint.opacity(0.65), radius: 7)
                        )
                        .shadow(color: .black.opacity(0.40), radius: 12, y: 6)

                    CharmAvatarCenter(
                        state: state,
                        isDropTargeted: isDropTargeted,
                        diameter: PalMacLayout.avatarDiameter,
                        iconSize: 40,
                        accentColor: variant.coreGlowTint
                    )

                    if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                        Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.50))))
                            .overlay(Capsule().stroke(variant.coreGlowTint.opacity(0.55), lineWidth: 0.7))
                            .offset(y: 47)
                            .allowsHitTesting(false)
                    }
                }
                .transition(.scale(scale: 0.68).combined(with: .opacity))
            }

            // 2. Bottom White Ceramic Hemisphere (slides downward when opened)
            BallLowerHemisphere(variant: variant, diameter: closedDiameter)
                .offset(y: shellSeparation)
                .rotation3DEffect(
                    .degrees(Double(openAmt) * -18.0),
                    axis: (x: 1, y: 0, z: 0),
                    perspective: 0.55
                )
                .shadow(color: .black.opacity(0.30), radius: 10, y: 6)
                .allowsHitTesting(!isOpen)

            // 3. Top Painted Die-Cast Hemisphere (slides upward when opened)
            BallUpperHemisphere(variant: variant, diameter: closedDiameter)
                .offset(y: -shellSeparation)
                .rotation3DEffect(
                    .degrees(Double(openAmt) * 20.0),
                    axis: (x: 1, y: 0, z: 0),
                    perspective: 0.55
                )
                .shadow(color: .black.opacity(0.28), radius: 9, y: 4)
                .allowsHitTesting(!isOpen)

            // 4. Equatorial Band & Central Latch Button (visible in closed mode; becomes top/bottom latch in open mode)
            if !isOpen {
                // Matte black recessed equatorial band with curved 3D shading
                BallEquatorialBand(variant: variant, diameter: closedDiameter)
                    .allowsHitTesting(false)

                // Central Latch Button (tap to open!)
                BallCenterLatchButton(
                    variant: variant,
                    isPulsing: (state.isConnectingOrSyncing || state.isInCall) && !reduceMotion ? pulseState : false,
                    isOnline: state.isOnline,
                    action: {
                        openBallWithFlash()
                    }
                )
                .help(PalL10n.text("mac.ball.open"))
            } else {
                // Radial Functional Controls flanking left & right equatorial arcs when open
                let allButtons = buildOpenButtons()
                ForEach(Array(allButtons.enumerated()), id: \.element.id) { index, item in
                    // Split cleanly onto left & right arcs so top & bottom shells stay unobstructed
                    let leftSide = index < (allButtons.count + 1) / 2
                    let sideIdx = leftSide ? index : (index - (allButtons.count + 1) / 2)
                    let sideCount = leftSide ? ((allButtons.count + 1) / 2) : (allButtons.count / 2)
                    let deg = leftSide
                        ? PalMacLayout.quadrantButtonAngle(index: sideIdx, count: sideCount, startDegrees: 145, endDegrees: 215)
                        : PalMacLayout.quadrantButtonAngle(index: sideIdx, count: sideCount, startDegrees: -35, endDegrees: 35)
                    let rad = deg * .pi / 180.0
                    let r: CGFloat = 104

                    BallSideOrbButton(
                        icon: item.icon,
                        iconColor: item.iconColor,
                        activeTint: item.activeTint,
                        action: item.action
                    )
                    .offset(x: cos(rad) * r, y: sin(rad) * r)
                    .help(item.help)
                }

                // Compact close latch pill tucked cleanly on the upper shell rim
                Button {
                    withAnimation(.spring(response: 0.44, dampingFraction: 0.80)) {
                        isOpen = false
                    }
                } label: {
                    Capsule()
                        .fill(Color(white: 0.14).opacity(0.88))
                        .frame(width: 36, height: 14)
                        .overlay(
                            Image(systemName: "chevron.compact.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white.opacity(0.85))
                        )
                        .overlay(
                            Capsule().stroke(Color.white.opacity(0.32), lineWidth: 0.7)
                        )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
                .offset(y: -shellSeparation - closedDiameter * 0.5 + 14)
                .help(PalL10n.text("mac.ball.close"))
            }

            // 5. Activation Light Flash Burst
            if activationFlash > 0.01 {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(activationFlash * 0.90),
                                variant.coreGlowTint.opacity(activationFlash * 0.65),
                                Color.clear,
                            ],
                            center: .center,
                            startRadius: 4,
                            endRadius: 110
                        )
                    )
                    .frame(width: 220, height: 220)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func buildOpenButtons() -> [PalMacDialAction] {
        var list = actions
        list.append(
            PalMacDialAction(
                id: "ball_variant",
                icon: "paintpalette.fill",
                help: variant.title,
                iconColor: variant.coreGlowTint,
                activeTint: variant.coreGlowTint,
                action: {
                    let all = CompanionBallVariant.allCases
                    if let idx = all.firstIndex(of: variant) {
                        state.companionBallVariant = all[(idx + 1) % all.count]
                    }
                }
            )
        )
        return list
    }

    private func openBallWithFlash() {
        withAnimation(.spring(response: 0.48, dampingFraction: 0.74)) {
            isOpen = true
        }
        guard !reduceMotion else { return }
        activationFlash = 1.0
        withAnimation(.easeOut(duration: 0.42)) {
            activationFlash = 0.0
        }
    }
}

// MARK: - Hemisphere Shapes & Variant Liveries

private struct UpperHalfCircleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) * 0.5
        p.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.closeSubpath()
        return p
    }
}

private struct LowerHalfCircleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) * 0.5
        p.addArc(center: c, radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }
}

private struct BallUpperHemisphere: View {
    let variant: CompanionBallVariant
    let diameter: CGFloat

    var body: some View {
        let half = UpperHalfCircleShape()
        ZStack {
            half
                .fill(
                    RadialGradient(
                        colors: [variant.topHighlight, variant.topMid, variant.topShadow],
                        center: UnitPoint(x: 0.34, y: 0.24),
                        startRadius: 8,
                        endRadius: diameter * 0.54
                    )
                )

            // Distinctive variant markings clipped to upper dome
            variantMarkings
                .clipShape(half)

            // Glossy automotive-lacquer specular crescent
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.46), Color.white.opacity(0.06), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: diameter * 0.54, height: diameter * 0.24)
                .rotationEffect(.degrees(-22))
                .offset(x: -diameter * 0.14, y: -diameter * 0.24)
                .clipShape(half)
                .allowsHitTesting(false)

            half
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.42), Color.black.opacity(0.40)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder
    private var variantMarkings: some View {
        switch variant {
        case .classic, .premier:
            EmptyView()
        case .great:
            // Two angled crimson shoulder fins
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.88, green: 0.14, blue: 0.16))
                    .frame(width: 24, height: 64)
                    .rotationEffect(.degrees(-32))
                    .offset(x: -44, y: -38)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.88, green: 0.14, blue: 0.16))
                    .frame(width: 24, height: 64)
                    .rotationEffect(.degrees(32))
                    .offset(x: 44, y: -38)
            }
        case .ultra:
            // Bold golden-yellow H-band arch
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.96, green: 0.80, blue: 0.18))
                    .frame(width: 20, height: 84)
                    .offset(x: -44, y: -38)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.96, green: 0.80, blue: 0.18))
                    .frame(width: 20, height: 84)
                    .offset(x: 44, y: -38)
                Rectangle()
                    .fill(Color(red: 0.96, green: 0.80, blue: 0.18))
                    .frame(width: 108, height: 14)
                    .offset(y: -52)
            }
        case .luxury:
            // Gold and crimson horizontal luxury trim bands
            VStack(spacing: 3) {
                Rectangle().fill(Color(red: 0.92, green: 0.76, blue: 0.30)).frame(height: 5)
                Rectangle().fill(Color(red: 0.80, green: 0.14, blue: 0.16)).frame(height: 6)
            }
            .offset(y: -26)
        case .master:
            // Twin raised magenta shoulder domes + white 'M' emblem
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 1.0, green: 0.42, blue: 0.72), Color(red: 0.74, green: 0.14, blue: 0.46)],
                            center: UnitPoint(x: 0.35, y: 0.3),
                            startRadius: 2,
                            endRadius: 22
                        )
                    )
                    .frame(width: 38, height: 32)
                    .rotationEffect(.degrees(-25))
                    .offset(x: -46, y: -40)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 1.0, green: 0.42, blue: 0.72), Color(red: 0.74, green: 0.14, blue: 0.46)],
                            center: UnitPoint(x: 0.35, y: 0.3),
                            startRadius: 2,
                            endRadius: 22
                        )
                    )
                    .frame(width: 38, height: 32)
                    .rotationEffect(.degrees(25))
                    .offset(x: 46, y: -40)
                Text("M")
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundColor(.white.opacity(0.95))
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
                    .offset(y: -44)
            }
        }
    }
}

private struct BallLowerHemisphere: View {
    let variant: CompanionBallVariant
    let diameter: CGFloat

    var body: some View {
        let half = LowerHalfCircleShape()
        half
            .fill(
                RadialGradient(
                    colors: [variant.bottomHighlight, variant.bottomMid, variant.bottomShadow],
                    center: UnitPoint(x: 0.36, y: 0.48),
                    startRadius: 8,
                    endRadius: diameter * 0.56
                )
            )
            .overlay(
                Group {
                    if variant == .luxury {
                        VStack(spacing: 3) {
                            Rectangle().fill(Color(red: 0.80, green: 0.14, blue: 0.16)).frame(height: 5)
                            Rectangle().fill(Color(red: 0.92, green: 0.76, blue: 0.30)).frame(height: 5)
                        }
                        .offset(y: 26)
                    }
                }
                .clipShape(half)
            )
            .overlay(
                half
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.50), Color.black.opacity(0.28)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
            )
            .frame(width: diameter, height: diameter)
    }
}

private struct BallEquatorialBand: View {
    let variant: CompanionBallVariant
    let diameter: CGFloat

    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [
                        variant.bandColor.opacity(0.92),
                        variant.bandColor,
                        Color.black.opacity(0.95),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: diameter, height: 15)
            .clipShape(Circle().size(width: diameter, height: diameter).offset(y: -(diameter * 0.5 - 7.5)))
            .overlay(
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 1)
                    .offset(y: -6)
            )
            .frame(width: diameter, height: 15)
    }
}

private struct BallCenterLatchButton: View {
    let variant: CompanionBallVariant
    let isPulsing: Bool
    let isOnline: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                // Dark outer socket
                Circle()
                    .fill(Color(white: 0.06))
                    .frame(width: 48, height: 48)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1.5)

                // Machined silver/gold latch collar
                Circle()
                    .fill(
                        AngularGradient(colors: variant.buttonCollarColors, center: .center)
                    )
                    .frame(width: 41, height: 41)
                    .overlay(
                        Circle().stroke(Color.black.opacity(0.55), lineWidth: 1.0)
                    )

                // Inner recessed groove
                Circle()
                    .fill(Color(white: 0.14))
                    .frame(width: 30, height: 30)

                // Domed translucent white LED button
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white,
                                hovering || isPulsing ? variant.coreGlowTint.opacity(0.65) : Color(white: 0.86),
                                Color(white: 0.70),
                            ],
                            center: UnitPoint(x: 0.36, y: 0.32),
                            startRadius: 2,
                            endRadius: 15
                        )
                    )
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isOnline ? Color.green.opacity(0.55) : Color.black.opacity(0.25),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(
                        color: (isPulsing ? variant.coreGlowTint : Color.white).opacity(isPulsing || hovering ? 0.80 : 0.20),
                        radius: isPulsing ? 8 : 3
                    )
            }
            .scaleEffect(hovering ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .onHover { hovering = $0 }
    }
}

private struct BallSideOrbButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: hovering ? 0.24 : 0.16), Color(white: 0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 27, height: 27)
                    .overlay(
                        Circle()
                            .fill(activeTint?.opacity(hovering ? 0.28 : 0.16) ?? Color.clear)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                (activeTint ?? Color.white).opacity(hovering ? 0.85 : 0.40),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(iconColor ?? .white.opacity(hovering ? 0.98 : 0.84))
            }
            .scaleEffect(hovering ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}
