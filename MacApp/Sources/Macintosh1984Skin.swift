import SwiftUI

// MARK: - Skin: Macintosh 1984 — beige all-in-one CRT compact

struct Macintosh1984CharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let canvasSize = CGSize(width: 300, height: 352)
    private let bodyW: CGFloat = 268
    private let bodyH: CGFloat = 332

    private let beigeLight = Color(red: 0.94, green: 0.90, blue: 0.82)
    private let beigeMid = Color(red: 0.87, green: 0.82, blue: 0.72)
    private let beigeDark = Color(red: 0.74, green: 0.68, blue: 0.57)
    private let bezel = Color(red: 0.80, green: 0.74, blue: 0.63)

    var body: some View {
        ZStack {
            // Beige chassis with the original compact's soft corners and front seam
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [beigeLight, beigeMid, beigeDark],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: bodyW, height: bodyH)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.75), Color.black.opacity(0.28)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.4
                        )
                )
                .shadow(color: .black.opacity(0.30), radius: 6, y: 3)

            // Ventilation slits across the top band
            Canvas { ctx, size in
                for i in 0..<24 {
                    let x = 26 + CGFloat(i) * 9.2
                    ctx.fill(
                        Path(roundedRect: CGRect(x: x, y: 8, width: 3.4, height: 12), cornerRadius: 1.6),
                        with: .color(Color.black.opacity(0.22))
                    )
                }
            }
            .frame(width: bodyW, height: 26)
            .offset(y: -(bodyH / 2) + 16)
            .allowsHitTesting(false)

            VStack(spacing: 8) {
                // Recessed CRT bezel with the square live avatar as the screen
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(bezel)
                        .frame(width: 196, height: 196)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.35), lineWidth: 1.2)
                        )
                        .shadow(color: Color.white.opacity(0.55), radius: 1, y: 1)

                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(red: 0.10, green: 0.10, blue: 0.11))
                        .frame(width: 176, height: 176)

                    CharmAvatarCenter(
                        state: state,
                        isDropTargeted: isDropTargeted,
                        diameter: PalMacLayout.avatarDiameter,
                        iconSize: 38,
                        accentColor: Color(red: 0.42, green: 0.52, blue: 0.34),
                        cornerRadius: 8
                    )

                    // CRT glass sheen
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.10), Color.clear, Color.white.opacity(0.04)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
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
                            .offset(y: 62)
                            .allowsHitTesting(false)
                    }
                }

                // Floppy bay: slot + activity LED + eject key (captions), brightness knob (speaker)
                HStack(spacing: 10) {
                    MacintoshKnobButton(
                        isActive: state.isSpeakerMuted,
                        tint: Color(red: 0.85, green: 0.45, blue: 0.10),
                        help: state.isSpeakerMuted ? PalL10n.text("mac.menu.unmute_speaker") : PalL10n.text("mac.menu.mute_speaker"),
                        action: { state.toggleSpeakerMute() }
                    )

                    Spacer(minLength: 6)

                    // Power LED: green online, amber while connecting
                    Circle()
                        .fill(state.isOnline ? Color(red: 0.25, green: 0.80, blue: 0.35) : Color(red: 0.95, green: 0.70, blue: 0.15))
                        .frame(width: 6, height: 6)
                        .opacity(state.isOnline || state.isConnectingOrSyncing ? 1 : 0.35)
                        .shadow(color: (state.isOnline ? Color.green : Color.orange).opacity(0.8), radius: 3)
                        .help("Connection status")

                    // Floppy slot with sync activity slit
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.black.opacity(0.55))
                        .frame(width: 96, height: 5)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2)
                                .stroke(Color.white.opacity(0.35), lineWidth: 0.6)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color(red: 0.35, green: 0.85, blue: 0.40))
                                .frame(width: 10, height: 2)
                                .opacity(state.isConnectingOrSyncing ? 1 : 0)
                                .offset(x: 38),
                            alignment: .center
                        )
                        .help("Floppy drive")

                    MacintoshEjectKey(
                        isActive: state.callCaptionsEnabled,
                        help: PalL10n.text(state.callCaptionsEnabled ? "cc.disable" : "cc.enable"),
                        action: { state.callCaptionsEnabled.toggle() }
                    )
                }
                .frame(width: 216)

                // Recessed keyboard well: the six Pal Again functions as beige keycaps
                HStack(spacing: 6) {
                    MacintoshKeycap(
                        icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                        tint: state.isInCall ? Color(red: 0.75, green: 0.15, blue: 0.15) : Color(red: 0.20, green: 0.55, blue: 0.25),
                        isActive: state.isInCall,
                        isDisabled: !state.isPaired,
                        help: state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"),
                        action: { state.toggleCall() }
                    )
                    MacintoshKeycap(
                        icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                        tint: Color(red: 0.75, green: 0.15, blue: 0.15),
                        isActive: state.isMuted,
                        isDisabled: !state.isInCall,
                        help: state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"),
                        action: { state.toggleMute() }
                    )
                    MacintoshKeycap(
                        icon: "waveform",
                        tint: Color(red: 0.20, green: 0.45, blue: 0.85),
                        isActive: state.wakeWordEnabled,
                        isDisabled: false,
                        help: state.wakeWordEnabled ? PalL10n.text("mac.action.hey_muse_off") : PalL10n.text("mac.action.hey_muse_on"),
                        action: { state.wakeWordEnabled.toggle() }
                    )
                    MacintoshKeycap(
                        icon: "keyboard",
                        tint: Color(red: 0.20, green: 0.45, blue: 0.85),
                        isActive: state.isChatOpen,
                        isDisabled: !state.isPaired,
                        help: state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat"),
                        action: { state.toggleChatWindow() }
                    )
                    MacintoshKeycap(
                        icon: "gearshape.fill",
                        tint: Color(white: 0.30),
                        isActive: false,
                        isDisabled: false,
                        help: PalL10n.text("mac.action.settings"),
                        action: { actions.first(where: { $0.id == "settings" })?.action() }
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.10))
                )
            }
            .padding(.top, 26)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }
}

// MARK: - Macintosh procedural hardware

private struct MacintoshKeycap: View {
    let icon: String
    let tint: Color
    let isActive: Bool
    let isDisabled: Bool
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: hovering
                                ? [Color(red: 0.97, green: 0.94, blue: 0.87), Color(red: 0.84, green: 0.79, blue: 0.69)]
                                : [Color(red: 0.93, green: 0.89, blue: 0.81), Color(red: 0.78, green: 0.72, blue: 0.62)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 36, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(isActive ? tint : Color.black.opacity(0.35), lineWidth: isActive ? 1.4 : 0.8)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1.5)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isDisabled ? Color.black.opacity(0.25) : (isActive ? tint : Color(red: 0.25, green: 0.22, blue: 0.18)))
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

private struct MacintoshEjectKey: View {
    let isActive: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(red: 0.88, green: 0.84, blue: 0.75))
                .frame(width: 22, height: 12)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .stroke(isActive ? Color(red: 0.20, green: 0.45, blue: 0.85) : Color.black.opacity(0.4), lineWidth: isActive ? 1.2 : 0.7)
                )
                .overlay(
                    Image(systemName: "eject.fill")
                        .font(.system(size: 6, weight: .bold))
                        .foregroundColor(Color.black.opacity(0.55))
                )
                .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.88))
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

private struct MacintoshKnobButton: View {
    let isActive: Bool
    let tint: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 0.92, green: 0.88, blue: 0.79), Color(red: 0.70, green: 0.64, blue: 0.54)],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 16
                        )
                    )
                    .frame(width: 18, height: 18)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)

                // Knob pointer: rotated when the speaker is muted
                Capsule()
                    .fill(isActive ? tint : Color.black.opacity(0.55))
                    .frame(width: 2, height: 7)
                    .offset(y: -4)
                    .rotationEffect(.degrees(isActive ? 120 : 0))
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .help(help)
        .accessibilityLabel(Text(help))
    }
}