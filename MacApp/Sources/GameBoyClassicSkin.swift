import SwiftUI
import Darwin

// MARK: - Skin: Game Boy Classic — Nintendo DMG-01 (1989)

struct GameBoyClassicCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let canvasSize = CGSize(width: 300, height: 472)
    private let bodyW: CGFloat = 268
    private let bodyH: CGFloat = 440

    private let shellLight = Color(red: 0.80, green: 0.79, blue: 0.76)
    private let shellMid = Color(red: 0.72, green: 0.71, blue: 0.68)
    private let shellDark = Color(red: 0.60, green: 0.59, blue: 0.56)
    private let bezelGray = Color(red: 0.32, green: 0.32, blue: 0.36)
    private let maroon = Color(red: 0.55, green: 0.12, blue: 0.30)

    private func action(_ id: String) -> PalMacDialAction? {
        actions.first(where: { $0.id == id })
    }

    private var needsAnimationLoop: Bool {
        !reduceMotion && (state.isConnectingOrSyncing || state.isInCall)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            gameBoyView(time: t)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private func gameBoyView(time: TimeInterval) -> some View {
        ZStack {
            shell
            topRidges
            displayBezel(time: time)
            brandLine
            dpadCluster
            actionButtons
            startSelectButtons
            speakerGrille
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var shell: some View {
        ZStack {
            GameBoyBodyShape()
                .fill(
                    LinearGradient(
                        colors: [shellLight, shellMid, shellDark],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            GameBoyBodyShape()
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.7), Color.black.opacity(0.3)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.3
                )
        }
        .frame(width: bodyW, height: bodyH)
        .shadow(color: Color.black.opacity(0.30), radius: 6, y: 3)
    }

    private var topRidges: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.black.opacity(0.12))
                    .frame(width: bodyW - 40, height: 2)
            }
        }
        .offset(y: -(bodyH / 2) + 12)
        .allowsHitTesting(false)
    }

    /// One dark bezel holding the legend, the LED and the avatar screen — no nested frames.
    private func displayBezel(time: TimeInterval) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(bezelGray)
                .frame(width: 216, height: 206)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.5), lineWidth: 1.2)
                )
                .shadow(color: Color.white.opacity(0.4), radius: 1, y: 1)

            VStack(spacing: 6) {
                bezelLegend
                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 38,
                    accentColor: Color(red: 0.61, green: 0.74, blue: 0.06),
                    cornerRadius: 4,
                    showsStatusRing: false
                )
            }

            batteryLED(time: time)

            if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .offset(y: 76)
                    .allowsHitTesting(false)
            }
        }
        .offset(y: -108)
    }

    private var bezelLegend: some View {
        HStack(spacing: 6) {
            bezelStripes
            Text("DOT MATRIX WITH STEREO SOUND")
                .font(.system(size: 6.5, weight: .semibold))
                .foregroundColor(Color(white: 0.85))
            bezelStripes
        }
    }

    private var bezelStripes: some View {
        VStack(spacing: 2) {
            Rectangle().fill(maroon).frame(width: 26, height: 2)
            Rectangle().fill(Color(red: 0.20, green: 0.25, blue: 0.60)).frame(width: 26, height: 2)
        }
    }

    private func ledOpacity(time: TimeInterval) -> Double {
        if state.isOnline { return 1 }
        if state.isConnectingOrSyncing {
            return reduceMotion ? 0.7 : 0.35 + 0.65 * abs(Darwin.sin(time * 3))
        }
        return 0.25
    }

    private func batteryLED(time: TimeInterval) -> some View {
        VStack(spacing: 3) {
            Circle()
                .fill(Color(red: 0.85, green: 0.15, blue: 0.15))
                .frame(width: 7, height: 7)
                .opacity(ledOpacity(time: time))
                .shadow(color: Color.red.opacity(state.isOnline ? 0.8 : 0.3), radius: 3)
            Text("BATTERY")
                .font(.system(size: 5.5, weight: .semibold))
                .foregroundColor(Color(white: 0.75))
        }
        .offset(x: -92, y: -6)
        .help("Connection status")
    }

    private var brandLine: some View {
        Text("Pal Again")
            .font(.system(size: 15, weight: .heavy, design: .rounded))
            .italic()
            .foregroundColor(Color(red: 0.20, green: 0.22, blue: 0.55))
            .offset(y: -2)
            .allowsHitTesting(false)
    }

    /// D-pad arms carry the app's own buttons: up Hey Muse, down Settings,
    /// left Captions, right Chat — with the app icons on the arms.
    private var dpadCluster: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(red: 0.13, green: 0.13, blue: 0.14))
                .frame(width: 30, height: 92)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(red: 0.13, green: 0.13, blue: 0.14))
                .frame(width: 92, height: 30)
            Circle()
                .fill(Color.black.opacity(0.35))
                .frame(width: 16, height: 16)

            if let a = action("wakeword") {
                DPadArm(direction: .up, action: a)
            }
            if let a = action("settings") {
                DPadArm(direction: .down, action: a)
            }
            if let a = action("captions") {
                DPadArm(direction: .left, action: a)
            }
            if let a = action("chat") {
                DPadArm(direction: .right, action: a)
            }
        }
        .offset(x: -66, y: 76)
    }

    private var actionButtons: some View {
        ZStack {
            if let a = action("call") {
                GameBoyRoundButton(label: "A", action: a, isDisabled: !state.isPaired)
                    .offset(x: 82, y: 52)
            }
            if let a = action("mute") {
                GameBoyRoundButton(label: "B", action: a, isDisabled: !state.isInCall)
                    .offset(x: 48, y: 76)
            }
        }
    }

    private var startSelectButtons: some View {
        ZStack {
            if let a = action("speaker") {
                GameBoyPillButton(label: "SELECT", action: a)
                    .offset(x: -22, y: 152)
            }
            GameBoyPillButton(
                label: "START",
                icon: state.isVideoHidden ? "video.slash.fill" : "video.fill",
                tint: state.isVideoHidden ? Color(red: 0.85, green: 0.45, blue: 0.10) : nil,
                help: PalL10n.text(state.isVideoHidden ? "mac.menu.show_video" : "mac.menu.hide_video"),
                action: { state.toggleVideoHidden() }
            )
            .offset(x: 26, y: 152)
        }
    }

    private var speakerGrille: some View {
        Canvas { ctx, size in
            for i in 0..<6 {
                let x = CGFloat(i) * 11
                var slot = Path(roundedRect: CGRect(x: x, y: 0, width: 5, height: 44), cornerRadius: 2.5)
                slot = slot.applying(CGAffineTransform(rotationAngle: -0.5))
                ctx.fill(slot, with: .color(Color.black.opacity(0.35)))
            }
        }
        .frame(width: 76, height: 60)
        .offset(x: 82, y: 150)
        .allowsHitTesting(false)
    }
}

// MARK: - Game Boy procedural hardware

private struct GameBoyBodyShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let tl: CGFloat = 14, tr: CGFloat = 14, bl: CGFloat = 14, br: CGFloat = 46
        p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        p.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

private enum DPadDirection { case up, down, left, right }

private struct DPadArm: View {
    let direction: DPadDirection
    let action: PalMacDialAction

    @State private var hovering = false

    var body: some View {
        Button(action: action.action) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(armGradient)
                .frame(width: armSize.width, height: armSize.height)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.black.opacity(0.6), lineWidth: 0.8)
                )
                .overlay(
                    Image(systemName: action.icon)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(action.activeTint ?? action.iconColor ?? Color(white: 0.75))
                )
                .offset(armOffset)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
        .help(action.help)
        .accessibilityLabel(Text(action.help))
    }

    private var armGradient: LinearGradient {
        if let tint = action.activeTint {
            return LinearGradient(colors: [tint.opacity(0.85), tint.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(
            colors: [Color(white: hovering ? 0.26 : 0.20), Color(white: 0.10)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var armSize: CGSize {
        switch direction {
        case .up, .down: return CGSize(width: 28, height: 32)
        case .left, .right: return CGSize(width: 32, height: 28)
        }
    }

    private var armOffset: CGSize {
        switch direction {
        case .up: return CGSize(width: 0, height: -31)
        case .down: return CGSize(width: 0, height: 31)
        case .left: return CGSize(width: -31, height: 0)
        case .right: return CGSize(width: 31, height: 0)
        }
    }
}

private struct GameBoyRoundButton: View {
    let label: String
    let action: PalMacDialAction
    var isDisabled: Bool = false

    @State private var hovering = false

    var body: some View {
        Button(action: action.action) {
            VStack(spacing: 2) {
                ZStack {
                    Circle()
                        .fill(buttonGradient)
                        .frame(width: 34, height: 34)
                        .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.4), radius: 2, y: 1.5)

                    Image(systemName: action.icon)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(white: 0.95))
                }
                Text(label)
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .foregroundColor(Color(red: 0.20, green: 0.22, blue: 0.55))
            }
            .scaleEffect(hovering ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.88))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
        .help(action.help)
        .accessibilityLabel(Text(action.help))
    }

    private var buttonGradient: RadialGradient {
        if let tint = action.activeTint {
            return RadialGradient(colors: [tint.opacity(0.95), tint.opacity(0.65)], center: .topLeading, startRadius: 2, endRadius: 26)
        }
        return RadialGradient(
            colors: [Color(red: 0.66, green: 0.16, blue: 0.36), Color(red: 0.42, green: 0.09, blue: 0.24)],
            center: .topLeading,
            startRadius: 2,
            endRadius: 26
        )
    }
}

private struct GameBoyPillButton: View {
    let label: String
    var icon: String? = nil
    var tint: Color? = nil
    var help: String? = nil
    var action: (() -> Void)? = nil
    var dialAction: PalMacDialAction? = nil

    init(label: String, action: PalMacDialAction) {
        self.label = label
        self.dialAction = action
    }

    init(label: String, icon: String, tint: Color?, help: String, action: @escaping () -> Void) {
        self.label = label
        self.icon = icon
        self.tint = tint
        self.help = help
        self.action = action
    }

    private var resolvedIcon: String { dialAction?.icon ?? icon ?? "circle" }
    private var resolvedTint: Color? { dialAction?.activeTint ?? tint }
    private var resolvedHelp: String { dialAction?.help ?? help ?? label }
    private var resolvedAction: () -> Void { dialAction?.action ?? action ?? {} }

    var body: some View {
        Button(action: resolvedAction) {
            VStack(spacing: 3) {
                Capsule()
                    .fill(pillGradient)
                    .frame(width: 34, height: 12)
                    .overlay(Capsule().stroke(Color.black.opacity(0.5), lineWidth: 0.7))
                    .overlay(
                        Image(systemName: resolvedIcon)
                            .font(.system(size: 6.5, weight: .bold))
                            .foregroundColor(Color(white: 0.92))
                    )
                    .shadow(color: Color.black.opacity(0.3), radius: 1, y: 1)
                Text(label)
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundColor(Color(red: 0.20, green: 0.22, blue: 0.55))
            }
            .rotationEffect(.degrees(-25))
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .help(resolvedHelp)
        .accessibilityLabel(Text(resolvedHelp))
    }

    private var pillGradient: LinearGradient {
        if let t = resolvedTint {
            return LinearGradient(colors: [t.opacity(0.9), t.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(colors: [Color(white: 0.45), Color(white: 0.28)], startPoint: .top, endPoint: .bottom)
    }
}