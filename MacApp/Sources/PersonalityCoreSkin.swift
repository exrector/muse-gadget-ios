import SwiftUI

// MARK: - Skin 13: Personality Core — Portal 2 Wheatley Inspired Companion

struct PersonalityCoreCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var gazeOffset: CGSize = .zero
    @State private var hoveredSegment: Int?
    @State private var startupOpenProgress: CGFloat = 0.0
    @State private var manualShutterClosed = false

    private let canvasSize = CGSize(width: 326, height: 312)
    private let sphereDiameter: CGFloat = 246
    private let gimbalDiameter: CGFloat = 174

    private var isLensOpen: Bool {
        if manualShutterClosed { return false }
        return state.isOnline || state.isInCall || state.isConnectingOrSyncing || isHovered || isDropTargeted
    }

    private var needsAnimationLoop: Bool {
        guard !reduceMotion else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isHovered || isDropTargeted
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            coreBody(time: t)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onAppear {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.78)) {
                startupOpenProgress = isLensOpen ? 1.0 : 0.15
            }
        }
        .onChange(of: isLensOpen) { open in
            withAnimation(.spring(response: 0.55, dampingFraction: 0.80)) {
                startupOpenProgress = open ? 1.0 : 0.0
            }
        }
    }

    @ViewBuilder
    private func coreBody(time: TimeInterval) -> some View {
        let breathOffset: CGSize = reduceMotion ? .zero : CGSize(
            width: sin(time * 0.85) * 1.1,
            height: cos(time * 1.1) * 1.2
        )
        let activeGaze = CGSize(
            width: gazeOffset.width + breathOffset.width,
            height: gazeOffset.height + breathOffset.height
        )
        let ringRotation = (state.avatarState == .thinking || state.isConnectingOrSyncing) && !reduceMotion
            ? time * 26.0
            : (reduceMotion ? 0 : sin(time * 0.5) * 4.0)
        let audioLevel = state.avatarState == .speaking ? state.speakerLevel : state.micLevel
        let lidOpenFactor = max(
            0.0,
            min(
                1.0,
                Double(startupOpenProgress)
                    + (state.avatarState == .listening ? 0.08 : 0.0)
                    - (state.avatarState == .speaking ? audioLevel * 0.10 : 0.0)
            )
        )

        ZStack {
            // 1. Top & Bottom / Side Mechanical Rail Grip Handles (Wheatley signature ears)
            CoreRailHandles(sphereDiameter: sphereDiameter)
                .shadow(color: .black.opacity(0.32), radius: 8, y: 4)

            // 2. Dark Graphite Internal Mechanical Chassis Sphere
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.16, green: 0.18, blue: 0.20),
                            Color(red: 0.09, green: 0.10, blue: 0.12),
                            Color(red: 0.05, green: 0.055, blue: 0.065),
                        ],
                        center: UnitPoint(x: 0.35, y: 0.28),
                        startRadius: 20,
                        endRadius: sphereDiameter * 0.55
                    )
                )
                .frame(width: sphereDiameter - 4, height: sphereDiameter - 4)
                .shadow(color: .black.opacity(0.38), radius: 14, y: 7)
                .shadow(color: .black.opacity(0.16), radius: 3, y: 1.5)

            // 3. Curved Milky-White Ceramic Outer Armor Plates (4 segments with technological seams)
            ForEach(0..<4, id: \.self) { plateIdx in
                let startDeg = -84.0 + Double(plateIdx) * 90.0
                let endDeg = startDeg + 78.0
                let microShift: CGSize = reduceMotion ? .zero : CGSize(
                    width: cos((startDeg + 39.0) * .pi / 180.0) * (isHovered ? 1.8 : 0.4),
                    height: sin((startDeg + 39.0) * .pi / 180.0) * (isHovered ? 1.8 : 0.4)
                )
                CoreCeramicPlate(
                    startAngle: .degrees(startDeg),
                    endAngle: .degrees(endDeg),
                    innerRadius: gimbalDiameter * 0.5 + 3.5,
                    outerRadius: sphereDiameter * 0.5,
                    plateIndex: plateIdx
                )
                .frame(width: sphereDiameter + 6, height: sphereDiameter + 6)
                .offset(microShift)
                .animation(.easeOut(duration: 0.28), value: isHovered)
            }

            // 4. Recessed Gimbal Cavity & Rotating Internal Mechanical Rings
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.05), Color(white: 0.13)],
                            center: .center,
                            startRadius: 55,
                            endRadius: gimbalDiameter * 0.5
                        )
                    )
                    .frame(width: gimbalDiameter, height: gimbalDiameter)
                    .overlay(
                        Circle()
                            .stroke(Color.black.opacity(0.75), lineWidth: 2.5)
                    )

                // Counter-rotating mechanical gimbal ring with precision ticks
                CoreGimbalRing(
                    diameter: gimbalDiameter - 8,
                    rotation: ringRotation,
                    accentBlue: apertureBlue(audioLevel: audioLevel)
                )
                .allowsHitTesting(false)

                // Blue Aperture Optic Glow Ring (reacts to mic & voice)
                Circle()
                    .strokeBorder(
                        Color(red: 0.12, green: 0.68, blue: 1.0)
                            .opacity(isLensOpen ? (0.45 + 0.50 * audioLevel) : 0.12),
                        lineWidth: isLensOpen ? (2.2 + 2.0 * audioLevel) : 1.0
                    )
                    .frame(width: PalMacLayout.avatarDiameter + 8, height: PalMacLayout.avatarDiameter + 8)
                    .shadow(
                        color: Color(red: 0.15, green: 0.72, blue: 1.0).opacity(isLensOpen ? 0.55 + 0.35 * audioLevel : 0),
                        radius: 6 + 4 * audioLevel
                    )
                    .allowsHitTesting(false)
            }
            .offset(x: activeGaze.width * 0.45, y: activeGaze.height * 0.45)

            // 5. Central Optical Lens with Muse Avatar (156pt invariant) + Mechanical Eyelids
            ZStack {
                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 40,
                    accentColor: Color(red: 0.15, green: 0.72, blue: 1.0)
                )

                // Mechanical upper & lower eyelids / iris shutters
                CoreMechanicalEyelids(
                    openProgress: lidOpenFactor,
                    diameter: PalMacLayout.avatarDiameter
                )
                .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                .clipShape(Circle())
                .allowsHitTesting(false)

                // Deep multi-layer optical glass lens glare & edge curvature
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.clear,
                                Color.clear,
                                Color(red: 0.08, green: 0.48, blue: 0.78).opacity(0.14),
                                Color.black.opacity(0.32),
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
                                    colors: [Color.white.opacity(0.24), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 96, height: 42)
                            .rotationEffect(.degrees(-24))
                            .offset(x: -18, y: -44)
                            .clipShape(Circle())
                    )
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                    .allowsHitTesting(false)

                if !isLensOpen {
                    Button {
                        manualShutterClosed = false
                    } label: {
                        Image(systemName: "eye.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(red: 0.30, green: 0.80, blue: 1.0))
                            .padding(8)
                            .background(Circle().fill(Color.black.opacity(0.60)))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help("Open optical shutter")
                }

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.55))))
                        .overlay(Capsule().stroke(Color(red: 0.20, green: 0.75, blue: 1.0).opacity(0.45), lineWidth: 0.7))
                        .offset(y: 48)
                        .allowsHitTesting(false)
                }
            }
            .offset(x: activeGaze.width, y: activeGaze.height)

            // 6. Curved Ceramic Hull Segments around the optical lens (Aperture Science panels)
            let coreButtons = buildCoreButtons()
            let segCount = max(1, coreButtons.count)
            let stepDeg = 360.0 / Double(segCount)
            let gapDeg: Double = 6.5
            let halfSpan = max(12.0, (stepDeg - gapDeg) * 0.5)
            ForEach(Array(coreButtons.enumerated()), id: \.element.id) { index, btn in
                let midDeg = -90.0 + stepDeg * Double(index)
                CoreCeramicSegmentButton(
                    startAngle: midDeg - halfSpan,
                    endAngle: midDeg + halfSpan,
                    midAngle: midDeg,
                    innerRadius: PalMacLayout.avatarDiameter * 0.5 + 9,
                    outerRadius: sphereDiameter * 0.5 - 3,
                    canvasSize: sphereDiameter,
                    icon: btn.icon,
                    iconColor: btn.iconColor,
                    activeTint: btn.activeTint,
                    hovering: hoveredSegment == index,
                    action: btn.action
                )
                .help(btn.help)
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .continuousHoverCompat(
            onMove: { pt in
                let cx = canvasSize.width * 0.5
                let cy = canvasSize.height * 0.5
                let dxPx = pt.x - cx
                let dyPx = pt.y - cy
                let r = hypot(dxPx, dyPx)
                let innerR = PalMacLayout.avatarDiameter * 0.5 + 7
                let outerR = sphereDiameter * 0.5 + 2
                let segCount = max(1, buildCoreButtons().count)
                if r >= innerR && r <= outerR {
                    let step = 360.0 / Double(segCount)
                    let deg = atan2(Double(dyPx), Double(dxPx)) * 180.0 / .pi
                    var shifted = (deg - (-90.0 - step * 0.5)).truncatingRemainder(dividingBy: 360.0)
                    if shifted < 0 { shifted += 360.0 }
                    let idx = Int(shifted / step) % segCount
                    if hoveredSegment != idx { hoveredSegment = idx }
                } else if hoveredSegment != nil {
                    hoveredSegment = nil
                }

                guard !reduceMotion else { return }
                let dx = dxPx / cx
                let dy = dyPx / cy
                withAnimation(.easeOut(duration: 0.18)) {
                    gazeOffset = CGSize(
                        width: max(-4.5, min(4.5, dx * 4.5)),
                        height: max(-4.5, min(4.5, dy * 4.5))
                    )
                }
            },
            onEnded: {
                hoveredSegment = nil
                withAnimation(.easeOut(duration: 0.30)) {
                    gazeOffset = .zero
                }
            }
        )
    }

    private func buildCoreButtons() -> [PalMacDialAction] {
        var list = actions
        list.append(
            PalMacDialAction(
                id: "shutter",
                icon: manualShutterClosed ? "eye.slash.fill" : "eye.fill",
                help: manualShutterClosed ? "Open lens" : "Close lens",
                iconColor: manualShutterClosed ? Color.orange : Color(red: 0.20, green: 0.75, blue: 1.0),
                activeTint: Color(red: 0.20, green: 0.75, blue: 1.0),
                action: {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                        manualShutterClosed.toggle()
                    }
                }
            )
        )
        return list
    }

    private func apertureBlue(audioLevel: Double) -> Color {
        Color(
            red: 0.14 + 0.18 * audioLevel,
            green: 0.70 + 0.22 * audioLevel,
            blue: 1.0
        )
    }
}

private struct CoreRailHandles: View {
    let sphereDiameter: CGFloat

    var body: some View {
        ZStack {
            // Left and right dark metallic industrial handle arcs
            ForEach([-1.0, 1.0], id: \.self) { side in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(white: 0.34),
                                Color(white: 0.20),
                                Color(white: 0.12),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 26, height: 96)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.32), Color.black.opacity(0.70)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.1
                            )
                    )
                    .overlay(
                        VStack(spacing: 62) {
                            MachinedHexBolt(diameter: 6.5, isDark: true)
                            MachinedHexBolt(diameter: 6.5, isDark: true)
                        }
                    )
                    .offset(x: CGFloat(side) * (sphereDiameter * 0.5 + 8))
            }
        }
        .allowsHitTesting(false)
    }
}

private struct CoreCeramicPlate: View {
    let startAngle: Angle
    let endAngle: Angle
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let plateIndex: Int

    var body: some View {
        let shape = RoundedRingArcSegment(
            startAngle: startAngle,
            endAngle: endAngle,
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            cornerRadius: 9
        )

        ZStack {
            shape
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.96, green: 0.965, blue: 0.955),
                            Color(red: 0.87, green: 0.88, blue: 0.87),
                            Color(red: 0.74, green: 0.76, blue: 0.76),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    shape
                        .stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.90), Color.black.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                )
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1.5)

            // Subtle Aperture Science orange/amber technical caution marker on bottom-left plate
            if plateIndex == 1 {
                let midRad = ((startAngle.radians + endAngle.radians) * 0.5) + 0.14
                let r = (innerRadius + outerRadius) * 0.5
                HStack(spacing: 2) {
                    Rectangle().fill(Color(red: 0.95, green: 0.52, blue: 0.10)).frame(width: 10, height: 2.5)
                    Rectangle().fill(Color(white: 0.35)).frame(width: 5, height: 2.5)
                }
                .rotationEffect(.radians(midRad + .pi / 2))
                .offset(x: cos(midRad) * r, y: sin(midRad) * r)
                .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct CoreGimbalRing: View {
    let diameter: CGFloat
    let rotation: Double
    let accentBlue: Color

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            Color(white: 0.42),
                            Color(white: 0.16),
                            Color(white: 0.36),
                            Color(white: 0.12),
                            Color(white: 0.42),
                        ],
                        center: .center
                    ),
                    lineWidth: 6.5
                )
                .frame(width: diameter, height: diameter)

            ForEach(0..<12, id: \.self) { i in
                Rectangle()
                    .fill(i % 3 == 0 ? accentBlue.opacity(0.75) : Color.white.opacity(0.28))
                    .frame(width: i % 3 == 0 ? 2.0 : 1.0, height: 4.5)
                    .offset(y: -(diameter * 0.5 - 3.2))
                    .rotationEffect(.degrees(Double(i) * 30.0 + rotation))
            }
        }
    }
}

private struct CoreMechanicalEyelids: View {
    let openProgress: Double
    let diameter: CGFloat

    var body: some View {
        let clamped = max(0.0, min(1.0, openProgress))
        // When clamped == 1.0, lids retract completely above/below the 156pt lens; when 0.0 they meet at center!
        let travel = diameter * 0.54 * clamped

        return ZStack {
            // Upper curved shutter blade
            VStack(spacing: 0) {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.24), Color(white: 0.14)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: diameter * 0.52)
                    .overlay(
                        Rectangle()
                            .fill(Color(red: 0.90, green: 0.91, blue: 0.90))
                            .frame(height: 5)
                            .overlay(Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1), alignment: .top),
                        alignment: .bottom
                    )
                Spacer(minLength: 0)
            }
            .offset(y: -travel)

            // Lower curved shutter blade
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.16), Color(white: 0.26)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: diameter * 0.52)
                    .overlay(
                        Rectangle()
                            .fill(Color(red: 0.88, green: 0.89, blue: 0.88))
                            .frame(height: 5)
                            .overlay(Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1), alignment: .bottom),
                        alignment: .top
                    )
            }
            .offset(y: travel)
        }
    }
}

private struct CoreCeramicSegmentButton: View {
    let startAngle: Double
    let endAngle: Double
    let midAngle: Double
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let canvasSize: CGFloat
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let hovering: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRingArcSegment(
            startAngle: .degrees(startAngle),
            endAngle: .degrees(endAngle),
            innerRadius: innerRadius,
            outerRadius: outerRadius,
            cornerRadius: 7.5
        )
        let rad = midAngle * .pi / 180.0
        let midR = (innerRadius + outerRadius) * 0.5

        Button(action: action) {
            ZStack {
                shape
                    .fill(
                        LinearGradient(
                            colors: [
                                hovering ? Color(red: 0.99, green: 0.99, blue: 0.98) : Color(red: 0.94, green: 0.94, blue: 0.93),
                                hovering ? Color(red: 0.87, green: 0.88, blue: 0.87) : Color(red: 0.81, green: 0.82, blue: 0.81),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        shape.fill(activeTint?.opacity(hovering ? 0.22 : 0.12) ?? Color.clear)
                    )
                    .overlay(
                        shape.stroke(
                            LinearGradient(
                                colors: [
                                    (activeTint ?? Color.white).opacity(hovering ? 0.85 : 0.65),
                                    Color.black.opacity(0.28),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: hovering ? 1.25 : 0.9
                        )
                    )
                    .shadow(color: .black.opacity(hovering ? 0.28 : 0.18), radius: hovering ? 4 : 2.5, y: 1.5)

                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(iconColor ?? Color(white: hovering ? 0.12 : 0.24))
                    .offset(x: cos(rad) * midR, y: sin(rad) * midR)
            }
            .frame(width: canvasSize, height: canvasSize)
            .contentShape(shape)
            .scaleEffect(hovering ? 1.022 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.76), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
    }
}
