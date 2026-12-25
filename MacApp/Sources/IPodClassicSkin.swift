import SwiftUI

// MARK: - Skin: iPod Classic — white body, steel rim, landscape glass, original Click Wheel legends

struct IPodClassicCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private let canvasSize = CGSize(width: 256, height: 432)
    private let bodyW: CGFloat = 232
    private let bodyH: CGFloat = 408
    private let wheelSize: CGFloat = 150
    private let hubSize: CGFloat = 52

    private let engraving = Color(red: 0.62, green: 0.63, blue: 0.65)

    private func action(_ id: String) -> PalMacDialAction? {
        actions.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            shell
            topEdge
            VStack(spacing: 22) {
                screen
                clickWheel
                auxButtons
            }
            .padding(.top, 26)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    /// The two functions the wheel has no room for: captions and chat, as small engraved keys.
    private var auxButtons: some View {
        HStack(spacing: 64) {
            if let a = action("captions") {
                IPodAuxButton(action: a)
            }
            if let a = action("chat") {
                IPodAuxButton(action: a)
            }
        }
    }

    private var shell: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(white: 0.99), Color(white: 0.94), Color(white: 0.88)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: bodyW, height: bodyH)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color(white: 0.95), Color(white: 0.55), Color(white: 0.85)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2.0
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 6, y: 3)
    }

    /// Original top edge: headphone jack left, hold switch right.
    private var topEdge: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.30))
                .frame(width: 7, height: 7)
                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 0.7))
                .offset(x: -70, y: -(bodyH / 2) + 7)
                .help("Headphones")

            Capsule()
                .fill(Color(white: 0.82))
                .frame(width: 30, height: 5)
                .overlay(Capsule().stroke(Color.black.opacity(0.25), lineWidth: 0.6))
                .overlay(
                    Capsule()
                        .fill(Color(red: 0.85, green: 0.30, blue: 0.20))
                        .frame(width: 9, height: 3)
                        .offset(x: -9),
                    alignment: .center
                )
                .offset(x: 62, y: -(bodyH / 2) + 7)
                .help("Hold")
        }
    }

    /// Landscape black glass like the original; the square avatar lives inside it.
    private var screen: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(white: 0.07))
                .frame(width: 196, height: 150)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.6), lineWidth: 1.2)
                )

            CharmAvatarCenter(
                state: state,
                isDropTargeted: isDropTargeted,
                diameter: 132,
                iconSize: 34,
                accentColor: Color(red: 0.35, green: 0.55, blue: 0.95),
                cornerRadius: 2,
                showsStatusRing: false
            )

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .center
                    )
                )
                .frame(width: 192, height: 146)
                .allowsHitTesting(false)

            if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .offset(y: 56)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Click Wheel in the original form, but the sector glyphs are the app's own icons
    /// (settings / speaker / Hey Muse / mute, hub = call), engraved grey and tinted when active.
    private var clickWheel: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.94))
                .frame(width: wheelSize, height: wheelSize)
                .overlay(Circle().stroke(Color.black.opacity(0.22), lineWidth: 0.8))
                .shadow(color: Color.black.opacity(0.12), radius: 2, y: 1)

            if let a = action("settings") {
                ClickWheelSector(start: .degrees(225), end: .degrees(315), action: a) {
                    Image(systemName: a.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(a.activeTint ?? engraving)
                }
                .offset(y: -(wheelSize / 2 - 15))
            }
            if let a = action("speaker") {
                ClickWheelSector(start: .degrees(315), end: .degrees(45), action: a) {
                    Image(systemName: a.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(a.activeTint ?? engraving)
                }
                .offset(x: wheelSize / 2 - 15)
            }
            if let a = action("wakeword") {
                ClickWheelSector(start: .degrees(45), end: .degrees(135), action: a) {
                    Image(systemName: a.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(a.activeTint ?? engraving)
                }
                .offset(y: wheelSize / 2 - 15)
            }
            if let a = action("mute") {
                ClickWheelSector(start: .degrees(135), end: .degrees(225), action: a) {
                    Image(systemName: a.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(a.activeTint ?? engraving)
                }
                .offset(x: -(wheelSize / 2 - 15))
            }

            if let a = action("call") {
                Button(action: a.action) {
                    ZStack {
                        Circle()
                            .fill(Color(white: 0.94))
                            .frame(width: hubSize, height: hubSize)
                            .overlay(
                                Circle().stroke(
                                    a.activeTint ?? Color.black.opacity(0.22),
                                    lineWidth: a.activeTint != nil ? 1.4 : 0.8
                                )
                            )
                        Image(systemName: a.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(!state.isPaired ? Color(white: 0.70) : (a.activeTint ?? a.iconColor ?? engraving))
                    }
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
                .disabled(!state.isPaired)
                .help(a.help)
                .skinTooltip(a.help)
                .accessibilityLabel(Text(a.help))
            }
        }
        .frame(width: wheelSize, height: wheelSize)
    }
}

// MARK: - Click Wheel sector control

private struct IPodAuxButton: View {
    let action: PalMacDialAction

    var body: some View {
        Button(action: action.action) {
            Circle()
                .fill(Color(white: 0.94))
                .frame(width: 24, height: 24)
                .overlay(
                    Circle().stroke(
                        action.activeTint ?? Color.black.opacity(0.22),
                        lineWidth: action.activeTint != nil ? 1.2 : 0.7
                    )
                )
                .overlay(
                    Image(systemName: action.icon)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(action.activeTint ?? engravingGray)
                )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }

    private var engravingGray: Color { Color(red: 0.62, green: 0.63, blue: 0.65) }
}

private struct ClickWheelSector<Legend: View>: View {
    let start: Angle
    let end: Angle
    let action: PalMacDialAction
    @ViewBuilder let legend: () -> Legend

    @State private var hovering = false

    var body: some View {
        Button(action: action.action) {
            ZStack {
                legend()
                    .allowsHitTesting(false)
            }
            .frame(width: 44, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.94))
        .onHover { hovering = $0 }
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }
}