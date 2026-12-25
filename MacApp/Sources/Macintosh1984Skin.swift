import SwiftUI

// MARK: - Skin: Macintosh 1984 — beige compact, layout from the original front photo

struct Macintosh1984CharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let canvasSize = CGSize(width: 300, height: 352)
    private let bodyW: CGFloat = 268
    private let bodyH: CGFloat = 332

    // Beige sampled from the reference photo
    private let beigeLight = Color(red: 0.87, green: 0.80, blue: 0.68)
    private let beigeMid = Color(red: 0.82, green: 0.74, blue: 0.60)
    private let beigeDark = Color(red: 0.70, green: 0.61, blue: 0.47)
    private let recess = Color(red: 0.28, green: 0.24, blue: 0.18)

    private func action(_ id: String) -> PalMacDialAction? {
        actions.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            chassis
            sideVents
            crtRecess
            floppyBay
            appleBadge
            driveLED
            keyboardBand
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var chassis: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [beigeLight, beigeMid, beigeDark],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: bodyW, height: bodyH)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.65), Color.black.opacity(0.30)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.3
                    )
            )
            .shadow(color: Color.black.opacity(0.30), radius: 6, y: 3)
    }

    /// Original vents live on the side, not the top.
    private var sideVents: some View {
        VStack(spacing: 3) {
            ForEach(0..<7, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.black.opacity(0.28))
                    .frame(width: 3, height: 10)
            }
        }
        .offset(x: -(bodyW / 2) + 6, y: 96)
        .allowsHitTesting(false)
    }

    /// Single dark recessed CRT band; the avatar is the Finder screen inside it.
    private var crtRecess: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [recess, recess.opacity(0.85)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 196, height: 196)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.45), lineWidth: 1.2)
                )
                .shadow(color: Color.white.opacity(0.45), radius: 1, y: 1)

            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: PalMacLayout.avatarDiameter,
                iconSize: 38,
                accentColor: Color(red: 0.55, green: 0.62, blue: 0.70),
                cornerRadius: 6,
                showsStatusRing: false
            )

            if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .offset(y: 70)
                    .allowsHitTesting(false)
            }
        }
        .offset(y: -52)
    }

    /// Floppy plate right below the screen; the eject key is the captions button.
    private var floppyBay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(beigeMid)
                .frame(width: 128, height: 16)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .stroke(Color.black.opacity(0.25), lineWidth: 0.7)
                )

            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.black.opacity(0.72))
                .frame(width: 104, height: 4)

            RoundedRectangle(cornerRadius: 1)
                .fill(Color(red: 0.70, green: 0.20, blue: 0.15))
                .frame(width: 14, height: 2)
                .offset(x: 34)
                .opacity(state.isConnectingOrSyncing ? 1 : 0.35)

            if let cc = action("captions") {
                MacintoshEjectKey(action: cc)
                    .offset(x: 52, y: 14)
            }
        }
        .offset(x: 44, y: 62)
    }

    private var appleBadge: some View {
        Image(systemName: "apple.logo")
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(
                LinearGradient(
                    colors: [
                        Color(red: 0.35, green: 0.65, blue: 0.30),
                        Color(red: 0.95, green: 0.75, blue: 0.20),
                        Color(red: 0.85, green: 0.35, blue: 0.20),
                        Color(red: 0.60, green: 0.30, blue: 0.55),
                        Color(red: 0.25, green: 0.45, blue: 0.75)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .offset(x: -78, y: 74)
            .allowsHitTesting(false)
    }

    private var driveLED: some View {
        Circle()
            .fill(state.isOnline ? Color(red: 0.25, green: 0.75, blue: 0.30) : Color(red: 0.90, green: 0.65, blue: 0.15))
            .frame(width: 5, height: 5)
            .opacity(state.isOnline || state.isConnectingOrSyncing ? 1 : 0.35)
            .shadow(color: (state.isOnline ? Color.green : Color.orange).opacity(0.7), radius: 2.5)
            .offset(x: -40, y: 62)
            .help("Connection status")
    }

    /// Recessed keyboard band: the app's own buttons as beige keycaps plus a speaker thumbwheel.
    private var keyboardBand: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.black.opacity(0.14))
                .frame(width: 244, height: 44)

            HStack(spacing: 7) {
                if let a = action("speaker") {
                    MacintoshThumbwheel(action: a)
                }
                ForEach(["call", "mute", "wakeword", "chat", "settings"], id: \.self) { id in
                    if let a = action(id) {
                        MacintoshKeycap(action: a, isDisabled: id == "call" && !state.isPaired)
                    }
                }
            }
        }
        .offset(y: 122)
    }
}

// MARK: - Macintosh procedural hardware

private struct MacintoshKeycap: View {
    let action: PalMacDialAction
    let isDisabled: Bool

    @State private var hovering = false

    var body: some View {
        Button(action: action.action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: hovering
                                ? [Color(red: 0.92, green: 0.86, blue: 0.74), Color(red: 0.78, green: 0.70, blue: 0.56)]
                                : [Color(red: 0.87, green: 0.80, blue: 0.68), Color(red: 0.72, green: 0.64, blue: 0.50)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 34, height: 26)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(
                                action.activeTint ?? Color.black.opacity(0.35),
                                lineWidth: action.activeTint != nil ? 1.3 : 0.8
                            )
                    )
                    .shadow(color: Color.black.opacity(0.35), radius: 1.2, y: 1.2)

                Image(systemName: action.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(
                        isDisabled ? Color.black.opacity(0.25)
                            : (action.activeTint ?? action.iconColor ?? Color(red: 0.25, green: 0.21, blue: 0.16))
                    )
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }
}

private struct MacintoshEjectKey: View {
    let action: PalMacDialAction

    var body: some View {
        Button(action: action.action) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color(red: 0.80, green: 0.72, blue: 0.58))
                .frame(width: 16, height: 9)
                .overlay(
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .stroke(
                            action.activeTint ?? Color.black.opacity(0.4),
                            lineWidth: action.activeTint != nil ? 1.1 : 0.6
                        )
                )
                .overlay(
                    Image(systemName: action.icon)
                        .font(.system(size: 5.5, weight: .bold))
                        .foregroundColor(action.activeTint ?? Color.black.opacity(0.55))
                )
                .shadow(color: Color.black.opacity(0.3), radius: 0.8, y: 0.8)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.88))
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }
}

private struct MacintoshThumbwheel: View {
    let action: PalMacDialAction

    var body: some View {
        Button(action: action.action) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 0.85, green: 0.78, blue: 0.65), Color(red: 0.62, green: 0.54, blue: 0.41)],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 14
                        )
                    )
                    .frame(width: 20, height: 20)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 0.8))
                    .shadow(color: Color.black.opacity(0.3), radius: 1.2, y: 1)

                Capsule()
                    .fill(action.activeTint ?? Color.black.opacity(0.55))
                    .frame(width: 2, height: 7)
                    .offset(y: -4)
                    .rotationEffect(.degrees(action.activeTint != nil ? 120 : 0))
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }
}