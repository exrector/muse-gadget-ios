import SwiftUI

// MARK: - Skin: Macintosh 1984 — beige all-in-one CRT compact

struct Macintosh1984CharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let canvasSize = CGSize(width: 300, height: 352)
    private let bodyW: CGFloat = 268
    private let bodyH: CGFloat = 332

    private let beigeLight = Color(red: 0.94, green: 0.90, blue: 0.82)
    private let beigeMid = Color(red: 0.87, green: 0.82, blue: 0.72)
    private let beigeDark = Color(red: 0.74, green: 0.68, blue: 0.57)
    private let bezel = Color(red: 0.80, green: 0.74, blue: 0.63)

    private func action(_ id: String) -> PalMacDialAction? {
        actions.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            chassis
            ventSlits
            VStack(spacing: 8) {
                screen
                floppyBay
                keyboardWell
            }
            .padding(.top, 26)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var chassis: some View {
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
            .shadow(color: Color.black.opacity(0.30), radius: 6, y: 3)
    }

    private var ventSlits: some View {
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
    }

    /// One recessed bezel; the avatar itself is the screen, no extra frames or rings.
    private var screen: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(bezel)
                .frame(width: 176, height: 176)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.35), lineWidth: 1.2)
                )
                .shadow(color: Color.white.opacity(0.55), radius: 1, y: 1)

            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: PalMacLayout.avatarDiameter,
                iconSize: 38,
                accentColor: Color(red: 0.42, green: 0.52, blue: 0.34),
                cornerRadius: 8,
                showsStatusRing: false
            )

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), Color.clear, Color.white.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 156, height: 156)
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
    }

    private var floppyBay: some View {
        HStack(spacing: 10) {
            // Power LED: green online, amber while connecting
            Circle()
                .fill(state.isOnline ? Color(red: 0.25, green: 0.80, blue: 0.35) : Color(red: 0.95, green: 0.70, blue: 0.15))
                .frame(width: 6, height: 6)
                .opacity(state.isOnline || state.isConnectingOrSyncing ? 1 : 0.35)
                .shadow(color: (state.isOnline ? Color.green : Color.orange).opacity(0.8), radius: 3)
                .help("Connection status")

            Spacer(minLength: 6)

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
                        .opacity(state.isConnectingOrSyncing ? 1 : 0),
                    alignment: .center
                )
                .help("Floppy drive")

            if let cc = action("captions") {
                MacintoshEjectKey(action: cc)
            }
        }
        .frame(width: 216)
    }

    /// The app's own buttons (standardActions) dressed as beige keycaps.
    private var keyboardWell: some View {
        HStack(spacing: 6) {
            ForEach(["call", "mute", "speaker", "wakeword", "chat", "settings"], id: \.self) { id in
                if let a = action(id) {
                    MacintoshKeycap(
                        action: a,
                        isDisabled: (id == "call" && !state.isPaired) || (id == "mute" && !state.isInCall)
                    )
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.10))
        )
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
                            .stroke(
                                action.activeTint ?? Color.black.opacity(0.35),
                                lineWidth: action.activeTint != nil ? 1.4 : 0.8
                            )
                    )
                    .shadow(color: Color.black.opacity(0.35), radius: 1.5, y: 1.5)

                Image(systemName: action.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(
                        isDisabled ? Color.black.opacity(0.25)
                            : (action.activeTint ?? action.iconColor ?? Color(red: 0.25, green: 0.22, blue: 0.18))
                    )
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
        .help(action.help)
        .accessibilityLabel(Text(action.help))
    }
}

private struct MacintoshEjectKey: View {
    let action: PalMacDialAction

    var body: some View {
        Button(action: action.action) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(red: 0.88, green: 0.84, blue: 0.75))
                .frame(width: 24, height: 14)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .stroke(
                            action.activeTint ?? Color.black.opacity(0.4),
                            lineWidth: action.activeTint != nil ? 1.2 : 0.7
                        )
                )
                .overlay(
                    Image(systemName: action.icon)
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(action.activeTint ?? Color.black.opacity(0.55))
                )
                .shadow(color: Color.black.opacity(0.3), radius: 1, y: 1)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.88))
        .help(action.help)
        .accessibilityLabel(Text(action.help))
    }
}