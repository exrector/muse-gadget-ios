import SwiftUI

// MARK: - Skin: iPod Classic — white body, steel rim, Click Wheel

struct IPodClassicCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let canvasSize = CGSize(width: 256, height: 432)
    private let bodyW: CGFloat = 232
    private let bodyH: CGFloat = 408
    private let wheelSize: CGFloat = 172
    private let hubSize: CGFloat = 58

    private let wheelLabel = Color(red: 0.55, green: 0.56, blue: 0.58)

    var body: some View {
        ZStack {
            // Polished white shell with the classic stainless rim
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.99), Color(white: 0.93), Color(white: 0.86)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: bodyW, height: bodyH)
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(white: 0.95), Color(white: 0.55), Color(white: 0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 2.2
                        )
                )
                .shadow(color: .black.opacity(0.30), radius: 6, y: 3)

            // Hold switch on the top edge
            Capsule()
                .fill(Color(white: 0.80))
                .frame(width: 34, height: 6)
                .overlay(Capsule().stroke(Color.black.opacity(0.25), lineWidth: 0.6))
                .overlay(
                    Capsule()
                        .fill(Color(red: 0.85, green: 0.30, blue: 0.20))
                        .frame(width: 10, height: 4)
                        .offset(x: -10),
                    alignment: .center
                )
                .offset(y: -(bodyH / 2) + 8)
                .help("Hold")

            VStack(spacing: 14) {
                // Display bay: the square live avatar behind dark glass
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(white: 0.16))
                        .frame(width: 186, height: 186)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.55), lineWidth: 1.4)
                        )

                    CharmAvatarCenter(
                        state: state,
                        isDropTargeted: isDropTargeted,
                        diameter: PalMacLayout.avatarDiameter,
                        iconSize: 38,
                        accentColor: Color(red: 0.35, green: 0.55, blue: 0.95),
                        cornerRadius: 6
                    )

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.12), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .center
                            )
                        )
                        .frame(width: 176, height: 176)
                        .allowsHitTesting(false)

                    if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                        Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.72)))
                            .offset(y: 66)
                            .allowsHitTesting(false)
                    }
                }

                // Click Wheel: four sectors + center hub carry the Pal Again controls
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.97), Color(white: 0.88)],
                                center: .center,
                                startRadius: 20,
                                endRadius: wheelSize / 2
                            )
                        )
                        .frame(width: wheelSize, height: wheelSize)
                        .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 1))
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)

                    ClickWheelSector(
                        start: .degrees(225), end: .degrees(315),
                        tint: Color(white: 0.45), isActive: false,
                        help: PalL10n.text("mac.action.settings"),
                        action: { actions.first(where: { $0.id == "settings" })?.action() }
                    )
                    ClickWheelSector(
                        start: .degrees(315), end: .degrees(45),
                        tint: Color(red: 0.85, green: 0.45, blue: 0.10), isActive: state.isSpeakerMuted,
                        help: state.isSpeakerMuted ? PalL10n.text("mac.menu.unmute_speaker") : PalL10n.text("mac.menu.mute_speaker"),
                        action: { state.toggleSpeakerMute() }
                    )
                    ClickWheelSector(
                        start: .degrees(45), end: .degrees(135),
                        tint: Color(red: 0.20, green: 0.45, blue: 0.85), isActive: state.wakeWordEnabled,
                        help: state.wakeWordEnabled ? PalL10n.text("mac.action.hey_muse_off") : PalL10n.text("mac.action.hey_muse_on"),
                        action: { state.wakeWordEnabled.toggle() }
                    )
                    ClickWheelSector(
                        start: .degrees(135), end: .degrees(225),
                        tint: Color(red: 0.75, green: 0.15, blue: 0.15), isActive: state.isMuted,
                        help: state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"),
                        action: { state.toggleMute() }
                    )

                    // Engraved wheel legends
                    Text("MENU")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(wheelLabel)
                        .offset(y: -(wheelSize / 2 - 16))
                        .allowsHitTesting(false)
                    Image(systemName: "forward.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(state.isSpeakerMuted ? Color(red: 0.85, green: 0.45, blue: 0.10) : wheelLabel)
                        .offset(x: wheelSize / 2 - 16)
                        .allowsHitTesting(false)
                    Image(systemName: "playpause.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(state.wakeWordEnabled ? Color(red: 0.20, green: 0.45, blue: 0.85) : wheelLabel)
                        .offset(y: wheelSize / 2 - 16)
                        .allowsHitTesting(false)
                    Image(systemName: "backward.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(state.isMuted ? Color(red: 0.75, green: 0.15, blue: 0.15) : wheelLabel)
                        .offset(x: -(wheelSize / 2 - 16))
                        .allowsHitTesting(false)

                    // Center hub: call / hang up
                    Button(action: { state.toggleCall() }) {
                        ZStack {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [Color(white: 0.99), Color(white: 0.88)],
                                        center: .topLeading,
                                        startRadius: 4,
                                        endRadius: hubSize
                                    )
                                )
                                .frame(width: hubSize, height: hubSize)
                                .overlay(
                                    Circle().stroke(
                                        state.isInCall ? Color(red: 0.75, green: 0.15, blue: 0.15) : Color.black.opacity(0.20),
                                        lineWidth: state.isInCall ? 1.6 : 1
                                    )
                                )
                                .shadow(color: .black.opacity(0.20), radius: 2, y: 1)

                            Image(systemName: state.isInCall ? "phone.down.fill" : "phone.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(
                                    !state.isPaired ? Color(white: 0.65)
                                        : (state.isInCall ? Color(red: 0.75, green: 0.15, blue: 0.15) : Color(red: 0.20, green: 0.55, blue: 0.25))
                                )
                        }
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
                    .disabled(!state.isPaired)
                    .help(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"))
                    .accessibilityLabel(Text(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call")))
                }
                .frame(width: wheelSize, height: wheelSize)
            }
            .padding(.top, 20)

            // Headphone jack on the bottom edge
            Circle()
                .fill(Color(white: 0.30))
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 0.8))
                .offset(y: bodyH / 2 - 8)
                .help("Headphones")
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }
}

// MARK: - Click Wheel sector control

private struct ClickWheelSector: View {
    let start: Angle
    let end: Angle
    let tint: Color
    let isActive: Bool
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ClickWheelSectorShape(start: start, end: end)
                .fill(
                    isActive ? tint.opacity(0.30)
                        : (hovering ? Color.black.opacity(0.10) : Color.clear)
                )
                .overlay(
                    ClickWheelSectorShape(start: start, end: end)
                        .stroke(isActive ? tint.opacity(0.65) : Color.clear, lineWidth: 1)
                )
                .contentShape(ClickWheelSectorShape(start: start, end: end))
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.97))
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

private struct ClickWheelSectorShape: Shape {
    let start: Angle
    let end: Angle

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.36
        var p = Path()
        p.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
        p.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        p.closeSubpath()
        return p
    }
}