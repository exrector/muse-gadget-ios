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

    private func action(_ id: String) -> PalMacDialAction? {
        actions.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            shell
            holdSwitch
            VStack(spacing: 14) {
                screen
                clickWheel
            }
            .padding(.top, 20)
            headphoneJack
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var shell: some View {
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
            .shadow(color: Color.black.opacity(0.30), radius: 6, y: 3)
    }

    private var holdSwitch: some View {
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
    }

    /// One display bezel; the avatar is the screen content, no extra ring.
    private var screen: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(white: 0.16))
                .frame(width: 176, height: 176)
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
                cornerRadius: 6,
                showsStatusRing: false
            )

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.12), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .center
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
                    .offset(y: 66)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Click Wheel carrying the app's own buttons: hub = call, sectors = settings /
    /// speaker / Hey Muse / mute, with the app icons engraved on the wheel.
    private var clickWheel: some View {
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
                .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)

            if let a = action("settings") {
                ClickWheelSector(start: .degrees(225), end: .degrees(315), action: a, labelOffset: CGSize(width: 0, height: -(wheelSize / 2 - 16)))
            }
            if let a = action("speaker") {
                ClickWheelSector(start: .degrees(315), end: .degrees(45), action: a, labelOffset: CGSize(width: wheelSize / 2 - 16, height: 0))
            }
            if let a = action("wakeword") {
                ClickWheelSector(start: .degrees(45), end: .degrees(135), action: a, labelOffset: CGSize(width: 0, height: wheelSize / 2 - 16))
            }
            if let a = action("mute") {
                ClickWheelSector(start: .degrees(135), end: .degrees(225), action: a, labelOffset: CGSize(width: -(wheelSize / 2 - 16), height: 0))
            }

            if let a = action("call") {
                Button(action: a.action) {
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
                                    a.activeTint ?? Color.black.opacity(0.20),
                                    lineWidth: a.activeTint != nil ? 1.6 : 1
                                )
                            )
                            .shadow(color: Color.black.opacity(0.20), radius: 2, y: 1)

                        Image(systemName: a.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(!state.isPaired ? Color(white: 0.65) : (a.iconColor ?? wheelLabel))
                    }
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
                .disabled(!state.isPaired)
                .help(a.help)
                .accessibilityLabel(Text(a.help))
            }
        }
        .frame(width: wheelSize, height: wheelSize)
    }

    private var headphoneJack: some View {
        Circle()
            .fill(Color(white: 0.30))
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 0.8))
            .offset(y: bodyH / 2 - 8)
            .help("Headphones")
    }
}

// MARK: - Click Wheel sector control

private struct ClickWheelSector: View {
    let start: Angle
    let end: Angle
    let action: PalMacDialAction
    let labelOffset: CGSize

    @State private var hovering = false

    var body: some View {
        Button(action: action.action) {
            ZStack {
                ClickWheelSectorShape(start: start, end: end)
                    .fill(
                        action.activeTint.map { $0.opacity(hovering ? 0.34 : 0.24) }
                            ?? Color.black.opacity(hovering ? 0.10 : 0.0)
                    )
                ClickWheelSectorShape(start: start, end: end)
                    .stroke(action.activeTint?.opacity(0.65) ?? Color.clear, lineWidth: 1)

                Image(systemName: action.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(action.activeTint ?? action.iconColor ?? Color(red: 0.55, green: 0.56, blue: 0.58))
                    .offset(labelOffset)
                    .allowsHitTesting(false)
            }
            .contentShape(ClickWheelSectorShape(start: start, end: end))
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.97))
        .onHover { hovering = $0 }
        .help(action.help)
        .accessibilityLabel(Text(action.help))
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