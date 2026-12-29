import SwiftUI

// MARK: - Shared Helpers for Extra Skins

private struct SkinStatusPill: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    var offsetY: CGFloat = 48

    var body: some View {
        let errorText = state.transientCallError
        let approvalText = (state.needsApproval && state.isInCall) ? PalL10n.text("call.needs_approval") : nil
        if errorText != nil || approvalText != nil || isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
            Text(errorText ?? approvalText ?? (isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge))
                .font(.caption2.weight(.medium))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(
                            errorText != nil ? Color.red.opacity(0.68)
                                : (approvalText != nil ? Color.orange.opacity(0.76) : Color.black.opacity(0.46))
                        ))
                )
                .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.6))
                .offset(y: offsetY)
                .allowsHitTesting(false)
        }
    }
}

private func radialAngleDegrees(index: Int, count: Int) -> Double {
    PalMacLayout.quadrantButtonAngle(index: index, count: count)
}

private func radialOffset(degrees: Double, radius: CGFloat) -> CGSize {
    let rad = degrees * .pi / 180.0
    return CGSize(width: CGFloat(Darwin.cos(rad)) * radius, height: CGFloat(Darwin.sin(rad)) * radius)
}

private func assistantRingColor(state: PalMacState, isDropTargeted: Bool, idleColor: Color) -> Color {
    if isDropTargeted { return .white }
    if state.isOnline { return Color(red: 0.18, green: 0.84, blue: 0.44) }
    if state.isConnectingOrSyncing { return Color.white.opacity(0.80) }
    return idleColor
}

// MARK: - Skin 4: Ceramic — White Ceramic (Apple Watch Edition)

struct CeramicCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let outerDiameter: CGFloat = 232
    private let buttonRingRadius: CGFloat = 97

    var body: some View {
        let count = max(1, actions.count)
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: Color(white: 0.76)
        )

        ZStack {
            // Monolithic milky-white ceramic body
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.99, green: 0.99, blue: 0.98),
                            Color(red: 0.945, green: 0.942, blue: 0.930),
                            Color(red: 0.875, green: 0.870, blue: 0.855)
                        ],
                        center: UnitPoint(x: 0.32, y: 0.24),
                        startRadius: 16,
                        endRadius: outerDiameter * 0.56
                    )
                )
                .frame(width: outerDiameter, height: outerDiameter)
                // Delicate ceramic surface sheen
                .overlay(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.68),
                                    Color.white.opacity(0.08),
                                    Color.clear,
                                    Color.black.opacity(0.05)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                )
                // Soft rounded outer shoulder highlight
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.95),
                                    Color(white: 0.82).opacity(0.65),
                                    Color(white: 0.68).opacity(0.55),
                                    Color.white.opacity(0.75)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 2.2
                        )
                        .allowsHitTesting(false)
                )
                // Thin brushed silver outer rim
                .overlay(
                    Circle()
                        .stroke(
                            AngularGradient(
                                colors: [
                                    Color(white: 0.88),
                                    Color(white: 0.64),
                                    Color(white: 0.94),
                                    Color(white: 0.68),
                                    Color(white: 0.88)
                                ],
                                center: .center
                            ),
                            lineWidth: 1.0
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.08), radius: 3, y: 1.5)

            // Recessed circular buttons in the ceramic bezel
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = radialAngleDegrees(index: index, count: count)
                let off = radialOffset(degrees: deg, radius: buttonRingRadius)
                CeramicRecessedButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(off)
            }

            // Inner display well + slightly domed glass over fixed 156pt avatar
            Circle()
                .fill(Color(white: 0.10))
                .frame(width: PalMacLayout.avatarDiameter + 4, height: PalMacLayout.avatarDiameter + 4)
                .overlay(
                    Circle()
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color.black.opacity(0.22),
                                    Color.white.opacity(0.85)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.4
                        )
                )

            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: PalMacLayout.avatarDiameter,
                iconSize: 42,
                accentColor: ringColor
            )
            // Slightly domed crystal reflection
            .overlay(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.20),
                                Color.white.opacity(0.04),
                                Color.clear,
                                Color.black.opacity(0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        state.isInCall || isDropTargeted ? ringColor.opacity(0.85) : Color.white.opacity(0.32),
                        lineWidth: state.isInCall || isDropTargeted ? 1.5 : 0.9
                    )
                    .allowsHitTesting(false)
            )

            SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
        }
    }
}

private struct CeramicRecessedButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                // Soft concave ceramic recess
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.85, green: 0.845, blue: 0.832),
                                Color(red: 0.96, green: 0.958, blue: 0.948)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 26, height: 26)
                    // Inner recessed shadow (top-left dark, bottom-right highlight)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(hovering ? 0.22 : 0.16),
                                        Color.clear,
                                        Color.white.opacity(0.85)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.4
                            )
                    )
                    .overlay(
                        Circle()
                            .fill(activeTint?.opacity(0.18) ?? Color.clear)
                    )

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(
                        iconColor ?? Color(white: hovering ? 0.14 : 0.28)
                    )
            }
            .scaleEffect(hovering ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}

// MARK: - Skin 5: Eclipse — Jet Black Glossy Monolith

struct EclipseCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let outerDiameter: CGFloat = 232
    private let buttonRingRadius: CGFloat = 97

    var body: some View {
        let count = max(1, actions.count)
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: Color.white.opacity(0.18)
        )

        ZStack {
            // Unified Jet Black glossy monolith
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(white: 0.11),
                            Color(white: 0.045),
                            Color(white: 0.015)
                        ],
                        center: UnitPoint(x: 0.34, y: 0.24),
                        startRadius: 10,
                        endRadius: outerDiameter * 0.56
                    )
                )
                .frame(width: outerDiameter, height: outerDiameter)
                // Soft asymmetric specular reflection across the curved black glass
                .overlay(
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.16),
                                    Color.white.opacity(0.03),
                                    Color.clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: outerDiameter * 0.78, height: outerDiameter * 0.44)
                        .rotationEffect(.degrees(-22))
                        .offset(x: -16, y: -48)
                        .clipShape(Circle())
                        .allowsHitTesting(false)
                )
                // Subtle bottom-right ambient bounce on glossy edge
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.28),
                                    Color.white.opacity(0.05),
                                    Color.black.opacity(0.85),
                                    Color.white.opacity(0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.16), radius: 3, y: 1.5)

            // Seamless central display blending directly into the Jet Black monolith
            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: PalMacLayout.avatarDiameter,
                iconSize: 42,
                accentColor: ringColor
            )
            // Soft seamless edge vignette so display merges into black glass
            .overlay(
                Circle()
                    .strokeBorder(
                        state.isInCall || isDropTargeted
                            ? ringColor.opacity(0.75)
                            : Color.black.opacity(0.55),
                        lineWidth: state.isInCall || isDropTargeted ? 1.4 : 2.0
                    )
                    .allowsHitTesting(false)
            )
            // Unified asymmetric glass highlight continuing over the display
            .overlay(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.11),
                                Color.clear,
                                Color.clear,
                                Color.white.opacity(0.03)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .allowsHitTesting(false)
            )

            // Stealth glossy buttons that blend into the monolith and reveal crisp borders on hover
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = radialAngleDegrees(index: index, count: count)
                let off = radialOffset(degrees: deg, radius: buttonRingRadius)
                EclipseStealthButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    gadgetHovered: isHovered,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(off)
            }

            SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
        }
    }
}

private struct EclipseStealthButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let gadgetHovered: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        activeTint?.opacity(hovering ? 0.34 : 0.24)
                            ?? Color.white.opacity(hovering ? 0.11 : 0.025)
                    )
                    .frame(width: 26, height: 26)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                activeTint?.opacity(hovering ? 0.85 : 0.55)
                                    ?? Color.white.opacity(hovering ? 0.48 : (gadgetHovered ? 0.16 : 0.09)),
                                lineWidth: hovering ? 1.0 : 0.65
                            )
                    )

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(
                        iconColor ?? Color.white.opacity(hovering ? 0.98 : 0.78)
                    )
            }
            .scaleEffect(hovering ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}

// MARK: - Skin 6: Unibody — Anodized Aluminum (Silver / Space Black / Starlight)

enum UnibodyFinish {
    case silver
    case spaceBlack
    case starlight

    var bodyColors: [Color] {
        switch self {
        case .silver:
            return [
                Color(red: 0.90, green: 0.91, blue: 0.925),
                Color(red: 0.82, green: 0.835, blue: 0.855),
                Color(red: 0.74, green: 0.755, blue: 0.78)
            ]
        case .spaceBlack:
            return [
                Color(red: 0.22, green: 0.225, blue: 0.24),
                Color(red: 0.14, green: 0.145, blue: 0.155),
                Color(red: 0.095, green: 0.098, blue: 0.108)
            ]
        case .starlight:
            return [
                Color(red: 0.925, green: 0.905, blue: 0.865),
                Color(red: 0.855, green: 0.83, blue: 0.785),
                Color(red: 0.78, green: 0.75, blue: 0.705)
            ]
        }
    }

    var chamferColors: [Color] {
        switch self {
        case .silver:
            return [
                Color.white,
                Color(white: 0.70),
                Color.white.opacity(0.95),
                Color(white: 0.62),
                Color.white
            ]
        case .spaceBlack:
            return [
                Color(white: 0.52),
                Color(white: 0.16),
                Color(white: 0.46),
                Color(white: 0.12),
                Color(white: 0.52)
            ]
        case .starlight:
            return [
                Color(red: 1.0, green: 0.985, blue: 0.95),
                Color(red: 0.73, green: 0.695, blue: 0.64),
                Color(red: 0.98, green: 0.96, blue: 0.92),
                Color(red: 0.66, green: 0.625, blue: 0.57),
                Color(red: 1.0, green: 0.985, blue: 0.95)
            ]
        }
    }

    var iconColor: Color {
        switch self {
        case .silver: return Color(white: 0.20)
        case .spaceBlack: return Color(white: 0.88)
        case .starlight: return Color(red: 0.24, green: 0.22, blue: 0.19)
        }
    }

    var buttonFill: Color {
        switch self {
        case .silver: return Color(white: 0.79)
        case .spaceBlack: return Color(white: 0.12)
        case .starlight: return Color(red: 0.825, green: 0.80, blue: 0.755)
        }
    }

    var isDark: Bool {
        self == .spaceBlack
    }
}

struct UnibodyCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool
    let finish: UnibodyFinish

    private let outerDiameter: CGFloat = 232
    private let buttonRingRadius: CGFloat = 97

    var body: some View {
        let count = max(1, actions.count)
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: finish.isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.22)
        )

        ZStack {
            // Solid CNC-milled anodized aluminum body
            Circle()
                .fill(
                    LinearGradient(
                        colors: finish.bodyColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: outerDiameter, height: outerDiameter)
                // Subtle anodized micro-sheen
                .overlay(
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(finish.isDark ? 0.10 : 0.26),
                                    Color.clear,
                                    Color.black.opacity(finish.isDark ? 0.22 : 0.08)
                                ],
                                center: UnitPoint(x: 0.30, y: 0.24),
                                startRadius: 12,
                                endRadius: outerDiameter * 0.55
                            )
                        )
                        .allowsHitTesting(false)
                )
                // Diamond-cut polished chamfer along the outer rim
                .overlay(
                    Circle()
                        .strokeBorder(
                            AngularGradient(colors: finish.chamferColors, center: .center),
                            lineWidth: 2.6
                        )
                        .allowsHitTesting(false)
                )
                // Crisp outer edge hairline
                .overlay(
                    Circle()
                        .stroke(
                            Color.black.opacity(finish.isDark ? 0.55 : 0.18),
                            lineWidth: 0.6
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.10), radius: 3, y: 1.5)

            // Flush Touch ID-style circular buttons
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = radialAngleDegrees(index: index, count: count)
                let off = radialOffset(degrees: deg, radius: buttonRingRadius)
                UnibodyTouchIDButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    finish: finish,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(off)
            }

            // Thin black glass bezel around the central display
            Circle()
                .fill(Color(white: 0.05))
                .frame(width: PalMacLayout.avatarDiameter + 7, height: PalMacLayout.avatarDiameter + 7)
                .overlay(
                    Circle()
                        .stroke(
                            AngularGradient(colors: finish.chamferColors, center: .center),
                            lineWidth: 1.0
                        )
                )

            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: PalMacLayout.avatarDiameter,
                iconSize: 42,
                accentColor: ringColor
            )
            .overlay(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.16),
                                Color.clear,
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                Circle()
                    .strokeBorder(
                        state.isInCall || isDropTargeted ? ringColor.opacity(0.85) : Color.white.opacity(0.16),
                        lineWidth: state.isInCall || isDropTargeted ? 1.5 : 0.7
                    )
                    .allowsHitTesting(false)
            )

            SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
        }
    }
}

private struct UnibodyTouchIDButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let finish: UnibodyFinish
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        activeTint?.opacity(finish.isDark ? 0.30 : 0.20)
                            ?? finish.buttonFill
                    )
                    .frame(width: 26, height: 26)
                    // Machined Touch ID metallic ring
                    .overlay(
                        Circle()
                            .strokeBorder(
                                AngularGradient(colors: finish.chamferColors, center: .center),
                                lineWidth: hovering ? 1.5 : 1.15
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                Color.black.opacity(finish.isDark ? 0.45 : 0.14),
                                lineWidth: 0.5
                            )
                            .padding(1.2)
                    )

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(iconColor ?? finish.iconColor.opacity(hovering ? 1.0 : 0.84))
            }
            .scaleEffect(hovering ? 1.05 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.93))
        .onHover { hovering = $0 }
    }
}

// MARK: - Skin 7: Petal — Glass Petals (Liquid Glass)

struct PetalCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @State private var hoveredPetal: Int?

    var body: some View {
        let count = max(1, actions.count)
        let step = 360.0 / Double(count)
        // Larger gap between petals so they read as distinct organic glass petals
        let gapDeg = count <= 4 ? 24.0 : 14.0
        // At rest petals sit closer to display; on hover they gently bloom outward
        let innerR: CGFloat = isHovered ? 86.0 : 81.5
        let outerR: CGFloat = isHovered ? 115.0 : 107.5
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: Color.white.opacity(0.45)
        )

        ZStack {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let centerDeg = -90.0 + step * Double(index)
                let startDeg = centerDeg - step / 2.0 + gapDeg / 2.0
                let endDeg = centerDeg + step / 2.0 - gapDeg / 2.0
                GlassPetalButton(
                    startAngle: .degrees(startDeg),
                    endAngle: .degrees(endDeg),
                    innerRadius: innerR,
                    outerRadius: outerR,
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    hovering: hoveredPetal == index,
                    action: item.action
                )
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.74), value: isHovered)

            // Central glass display (fixed 156pt avatar)
            ZStack {
                Circle()
                    .fill(Color.clear)
                    .frame(width: PalMacLayout.avatarDiameter + 4, height: PalMacLayout.avatarDiameter + 4)
                    .nativeLiquidGlass(in: Circle())

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 42,
                    accentColor: ringColor
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.62),
                                    Color.white.opacity(0.14),
                                    Color.white.opacity(0.32)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                        .allowsHitTesting(false)
                )
                .overlay(
                    Circle()
                        .strokeBorder(ringColor.opacity(state.isInCall || isDropTargeted ? 0.85 : 0.0), lineWidth: 1.6)
                        .allowsHitTesting(false)
                )

                SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
            }
        }
        .frame(width: 244, height: 244)
        .ringSegmentHover(
            size: 244,
            innerRadius: innerR - 2,
            outerRadius: outerR + 6,
            count: count,
            hoveredIndex: $hoveredPetal,
            tooltips: actions.map(\.help)
        )
    }
}

private struct GlassPetalButton: View {
    let startAngle: Angle
    let endAngle: Angle
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let hovering: Bool
    let action: () -> Void

    private var midRadians: Double {
        (startAngle.radians + endAngle.radians) / 2.0
    }

    var body: some View {
        let lift: CGFloat = hovering ? 3.5 : 0.0
        let shape = RoundedRingArcSegment(
            startAngle: startAngle,
            endAngle: endAngle,
            innerRadius: innerRadius + lift * 0.5,
            outerRadius: outerRadius + lift,
            cornerRadius: 11.5
        )
        let midR = (innerRadius + outerRadius) / 2.0 + lift * 0.75

        Button(action: action) {
            ZStack {
                shape
                    .fill(Color.clear)
                    .nativeLiquidGlass(
                        in: shape,
                        tint: activeTint?.opacity(hovering ? 0.24 : 0.16)
                    )
                    // Domed petal specular surface
                    .overlay(
                        shape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.34 : 0.22),
                                        Color.white.opacity(0.03),
                                        Color.black.opacity(0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    // Delicate refractive rim
                    .overlay(
                        shape
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.75 : 0.52),
                                        Color.white.opacity(0.14),
                                        Color.white.opacity(0.28)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: hovering ? 1.1 : 0.8
                            )
                    )
                    .shadow(color: .black.opacity(hovering ? 0.22 : 0.14), radius: hovering ? 7 : 4.5, y: hovering ? 4 : 2.5)

                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(iconColor ?? .primary.opacity(hovering ? 0.96 : 0.80))
                    .offset(x: Darwin.cos(midRadians) * midR, y: Darwin.sin(midRadians) * midR)
            }
            .frame(width: 244, height: 244)
            .contentShape(shape)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
        .animation(.spring(response: 0.24, dampingFraction: 0.74), value: hovering)
    }
}

// MARK: - Skin 8: Aperture — iPhone Pro Camera Lens Diaphragm

struct ApertureCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @State private var diaphragmBreath = false

    private let outerDiameter: CGFloat = 234
    private let buttonRingRadius: CGFloat = 101

    private var isAssistantActive: Bool {
        state.isInCall || state.isConnectingOrSyncing || isDropTargeted
    }

    var body: some View {
        let count = max(1, actions.count)
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: Color(white: 0.58)
        )
        // Inner diaphragm ring smoothly expands when assistant is active
        let innerIrisDiameter: CGFloat = PalMacLayout.avatarDiameter + (isAssistantActive ? (diaphragmBreath ? 16 : 12) : 6)

        ZStack {
            // Outer graphite-metal lens barrel
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(white: 0.24),
                            Color(white: 0.13),
                            Color(white: 0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: outerDiameter, height: outerDiameter)
                // Machined outer titanium-graphite edge
                .overlay(
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [
                                    Color(white: 0.54),
                                    Color(white: 0.18),
                                    Color(white: 0.48),
                                    Color(white: 0.15),
                                    Color(white: 0.54)
                                ],
                                center: .center
                            ),
                            lineWidth: 2.0
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1.5)

            // Stepped concentric optical rings at different depths
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(white: 0.06), Color(white: 0.11)],
                        center: .center,
                        startRadius: 72,
                        endRadius: 94
                    )
                )
                .frame(width: 186, height: 186)
                .overlay(
                    Circle()
                        .stroke(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.28),
                                    Color.black.opacity(0.65),
                                    Color.white.opacity(0.14)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                )
                .allowsHitTesting(false)

            // Secondary recessed optical baffle ring
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                .frame(width: 176, height: 176)
                .allowsHitTesting(false)

            // Animated inner diaphragm ring (expands when assistant is active)
            ZStack {
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [
                                ringColor.opacity(isAssistantActive ? 0.78 : 0.26),
                                Color.white.opacity(isAssistantActive ? 0.42 : 0.10),
                                ringColor.opacity(isAssistantActive ? 0.78 : 0.26)
                            ],
                            center: .center
                        ),
                        lineWidth: isAssistantActive ? 1.8 : 1.0
                    )
                    .frame(width: innerIrisDiameter, height: innerIrisDiameter)

                // Subtle camera diaphragm blade marks (9 blades)
                ForEach(0..<9, id: \.self) { i in
                    Rectangle()
                        .fill(Color.white.opacity(isAssistantActive ? 0.34 : 0.14))
                        .frame(width: 0.75, height: isAssistantActive ? 5.5 : 3.5)
                        .offset(y: -(innerIrisDiameter * 0.5))
                        .rotationEffect(.degrees(Double(i) * 40.0 + (isAssistantActive ? 14.0 : 0.0)))
                }
            }
            .animation(.easeInOut(duration: 0.55), value: isAssistantActive)
            .animation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true), value: diaphragmBreath)
            .allowsHitTesting(false)

            // Small recessed buttons integrated into the outer functional bezel
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = radialAngleDegrees(index: index, count: count)
                let off = radialOffset(degrees: deg, radius: buttonRingRadius)
                ApertureBezelButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(off)
            }

            // Optical glass central display (fixed 156pt avatar)
            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: PalMacLayout.avatarDiameter,
                iconSize: 42,
                accentColor: ringColor
            )
            // Subtle optical lens anti-reflective coating sheen
            .overlay(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.55, green: 0.72, blue: 0.96).opacity(0.11),
                                Color.clear,
                                Color(red: 0.88, green: 0.72, blue: 0.55).opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                Circle()
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9)
                    .allowsHitTesting(false)
            )

            SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
        }
        .onAppear { diaphragmBreath = true }
    }
}

private struct ApertureBezelButton: View {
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
                        activeTint?.opacity(hovering ? 0.36 : 0.24)
                            ?? Color(white: hovering ? 0.22 : 0.12)
                    )
                    .frame(width: 23, height: 23)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.black.opacity(0.55),
                                        Color.white.opacity(hovering ? 0.42 : 0.22)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                    )

                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(iconColor ?? Color.white.opacity(hovering ? 0.96 : 0.78))
            }
            .scaleEffect(hovering ? 1.07 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}

// MARK: - Skin 9: Floating — Weightless Spatial Glass (Apple Vision Pro)

struct FloatingCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let buttonRingRadius: CGFloat = 100

    var body: some View {
        let count = max(1, actions.count)
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: Color.white.opacity(0.55)
        )

        ZStack {
            // Central display with ultra-thin transparent spatial glass border — no case
            ZStack {
                Circle()
                    .fill(Color.clear)
                    .frame(width: PalMacLayout.avatarDiameter + 3, height: PalMacLayout.avatarDiameter + 3)
                    .nativeLiquidGlass(in: Circle())

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 42,
                    accentColor: ringColor
                )
                // Ultra-thin refractive glass border
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.75),
                                    Color.white.opacity(0.18),
                                    Color.white.opacity(0.42)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                        .allowsHitTesting(false)
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            ringColor.opacity(state.isInCall || isDropTargeted ? 0.85 : 0.0),
                            lineWidth: 1.6
                        )
                        .allowsHitTesting(false)
                )

                SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
            }
            .scaleEffect(isHovered ? 1.015 : 1.0)
            .animation(.spring(response: 0.30, dampingFraction: 0.78), value: isHovered)

            // Freely floating individual circular glass buttons with no unifying body
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = radialAngleDegrees(index: index, count: count)
                let radius = buttonRingRadius + (isHovered ? 2.5 : 0.0)
                let off = radialOffset(degrees: deg, radius: radius)
                FloatingGlassOrbButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(off)
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.76), value: isHovered)
        }
    }
}

private struct FloatingGlassOrbButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.clear)
                    .frame(width: 30, height: 30)
                    .nativeLiquidGlass(
                        in: Circle(),
                        tint: activeTint?.opacity(hovering ? 0.24 : 0.16)
                    )
                    // Delicate top-left spatial specular highlight
                    .overlay(
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.34 : 0.22),
                                        Color.clear,
                                        Color.black.opacity(0.06)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    // Crisp spatial rim highlight
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.85 : 0.60),
                                        Color.white.opacity(0.16),
                                        Color.white.opacity(0.36)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: hovering ? 1.15 : 0.85
                            )
                    )
                    .shadow(
                        color: .black.opacity(hovering ? 0.24 : 0.14),
                        radius: hovering ? 9 : 5,
                        y: hovering ? 5 : 2.5
                    )

                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(iconColor ?? .primary.opacity(hovering ? 0.98 : 0.82))
            }
            .scaleEffect(hovering ? 1.14 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.70), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}

// MARK: - Skin 10: Floating Square — Weightless Spatial Glass Tile

struct FloatingSquareCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let tileCornerRadius: CGFloat = 26
    private let edgeDistance: CGFloat = 98

    private func squareButtonOffset(index: Int, count: Int, hoverBoost: CGFloat) -> CGSize {
        let d = edgeDistance + hoverBoost
        let topCount = (count + 1) / 2
        let rightCount = max(0, count - topCount)
        if index < topCount {
            let spread: CGFloat = topCount > 1 ? 40 : 0
            let t = CGFloat(index) - CGFloat(topCount - 1) * 0.5
            return CGSize(width: t * spread, height: -d)
        } else {
            let rIdx = index - topCount
            let spread: CGFloat = rightCount > 1 ? 40 : 0
            let t = CGFloat(rIdx) - CGFloat(rightCount - 1) * 0.5
            return CGSize(width: d, height: t * spread)
        }
    }

    var body: some View {
        let count = max(1, actions.count)
        let ringColor = assistantRingColor(
            state: state,
            isDropTargeted: isDropTargeted,
            idleColor: Color.white.opacity(0.55)
        )
        let innerShape = RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
        let outerShape = RoundedRectangle(cornerRadius: tileCornerRadius + 1.5, style: .continuous)

        ZStack {
            // Central rounded-square display with ultra-thin transparent spatial glass border — no case
            ZStack {
                outerShape
                    .fill(Color.clear)
                    .frame(width: PalMacLayout.avatarDiameter + 3, height: PalMacLayout.avatarDiameter + 3)
                    .nativeLiquidGlass(in: outerShape)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 42,
                    accentColor: ringColor,
                    cornerRadius: tileCornerRadius
                )
                .overlay(
                    innerShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.75),
                                    Color.white.opacity(0.18),
                                    Color.white.opacity(0.42)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                        .allowsHitTesting(false)
                )
                .overlay(
                    innerShape
                        .strokeBorder(
                            ringColor.opacity(state.isInCall || isDropTargeted ? 0.85 : 0.0),
                            lineWidth: 1.6
                        )
                        .allowsHitTesting(false)
                )

                SkinStatusPill(state: state, isHovered: isHovered, isDropTargeted: isDropTargeted)
            }
            .scaleEffect(isHovered ? 1.015 : 1.0)
            .animation(.spring(response: 0.30, dampingFraction: 0.78), value: isHovered)

            // Freely floating rounded-square glass buttons aligned neatly along the top & right edges
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let off = squareButtonOffset(index: index, count: count, hoverBoost: isHovered ? 2.5 : 0.0)
                FloatingSquareGlassButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(off)
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.76), value: isHovered)
        }
    }
}

private struct FloatingSquareGlassButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            ZStack {
                shape
                    .fill(Color.clear)
                    .frame(width: 30, height: 30)
                    .nativeLiquidGlass(
                        in: shape,
                        tint: activeTint?.opacity(hovering ? 0.24 : 0.16)
                    )
                    .overlay(
                        shape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.34 : 0.22),
                                        Color.clear,
                                        Color.black.opacity(0.06)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.85 : 0.60),
                                        Color.white.opacity(0.16),
                                        Color.white.opacity(0.36)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: hovering ? 1.15 : 0.85
                            )
                    )
                    .shadow(
                        color: .black.opacity(hovering ? 0.16 : 0.08),
                        radius: hovering ? 5 : 3,
                        y: hovering ? 3 : 1.5
                    )

                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(iconColor ?? .primary.opacity(hovering ? 0.98 : 0.82))
            }
            .scaleEffect(hovering ? 1.14 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.70), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}
