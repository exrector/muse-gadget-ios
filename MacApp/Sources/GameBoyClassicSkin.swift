import SwiftUI
import Darwin

// MARK: - Skin: Game Boy Classic — Nintendo DMG-01 (1989), proportions from the original front photo

struct GameBoyClassicCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let canvasSize = CGSize(width: 300, height: 472)
    private let bodyW: CGFloat = 268
    private let bodyH: CGFloat = 440

    // DMG palette sampled from the reference photo
    private let shell = Color(red: 0.85, green: 0.84, blue: 0.81)
    private let shellShade = Color(red: 0.76, green: 0.75, blue: 0.72)
    private let bezelGray = Color(red: 0.56, green: 0.56, blue: 0.60)
    private let lcdGreen = Color(red: 0.61, green: 0.74, blue: 0.06)
    private let magenta = Color(red: 0.67, green: 0.20, blue: 0.53)
    private let brandBlue = Color(red: 0.23, green: 0.23, blue: 0.60)
    private let dpadBlack = Color(red: 0.16, green: 0.16, blue: 0.17)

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
            shellBody
            topSwitch
            rightGrip
            displayBezel(time: time)
            brandLine
            dpadCluster
            abButtons
            selectStart
            speakerGrille
            phonesBadge
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    private var shellBody: some View {
        ZStack {
            GameBoyBodyShape(bottomRight: 46)
                .fill(
                    LinearGradient(
                        colors: [shell, shellShade],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            GameBoyBodyShape(bottomRight: 46)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.8), Color.black.opacity(0.25)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        }
        .frame(width: bodyW, height: bodyH)
        .shadow(color: Color.black.opacity(0.28), radius: 6, y: 3)
    }

    private var topSwitch: some View {
        HStack(spacing: 4) {
            Text("◀ OFF·ON ▶")
                .font(.system(size: 5.5, weight: .semibold))
                .foregroundColor(Color.black.opacity(0.35))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.black.opacity(0.08)))
        .offset(x: -40, y: -(bodyH / 2) + 8)
        .allowsHitTesting(false)
    }

    private var rightGrip: some View {
        VStack(spacing: 3) {
            ForEach(0..<10, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.black.opacity(0.15))
                    .frame(width: 4, height: 2)
            }
        }
        .offset(x: bodyW / 2 - 3, y: 60)
        .allowsHitTesting(false)
    }

    /// One grey-purple bezel with the original bottom-right sweep; LCD = the avatar.
    private func displayBezel(time: TimeInterval) -> some View {
        ZStack {
            GameBoyBodyShape(bottomRight: 26)
                .fill(bezelGray)
                .frame(width: 232, height: 200)
                .overlay(
                    GameBoyBodyShape(bottomRight: 26)
                        .stroke(Color.black.opacity(0.35), lineWidth: 1)
                )
                .shadow(color: Color.white.opacity(0.5), radius: 1, y: 1)

            VStack(spacing: 5) {
                bezelLegend
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [lcdGreen, lcdGreen.opacity(0.82)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 168, height: 160)

                    CharmAvatarCenter(
                        state: state,
                        isDropTargeted: isDropTargeted,
                        diameter: 150,
                        iconSize: 36,
                        accentColor: lcdGreen,
                        cornerRadius: 3,
                        showsStatusRing: false
                    )
                }
            }
            .offset(x: 10, y: 4)

            batteryLED(time: time)

            if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .offset(y: 82)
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
                .foregroundColor(Color(white: 0.92))
            bezelStripes
        }
        .frame(width: 200)
    }

    private var bezelStripes: some View {
        VStack(spacing: 2) {
            Rectangle().fill(Color(red: 0.60, green: 0.15, blue: 0.35)).frame(width: 24, height: 1.8)
            Rectangle().fill(Color(red: 0.25, green: 0.25, blue: 0.65)).frame(width: 24, height: 1.8)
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
                .fill(Color(red: 0.72, green: 0.10, blue: 0.10))
                .frame(width: 6, height: 6)
                .opacity(ledOpacity(time: time))
                .shadow(color: Color.red.opacity(state.isOnline ? 0.8 : 0.2), radius: 2.5)
            Text("BATTERY")
                .font(.system(size: 5.5, weight: .semibold))
                .foregroundColor(Color(white: 0.85))
        }
        .offset(x: -96, y: -18)
        .help("Connection status")
    }

    private var brandLine: some View {
        HStack(spacing: 4) {
            Text("Pal Again")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .italic()
            Text("PAL BOY")
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .italic()
            Text("™")
                .font(.system(size: 6, weight: .bold))
                .offset(y: 4)
        }
        .foregroundColor(brandBlue)
        .offset(x: -52, y: 2)
        .allowsHitTesting(false)
    }

    /// Connected cross; each arm is an independent app button with a correct hit area.
    private var dpadCluster: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(dpadBlack)
                .frame(width: 26, height: 84)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(dpadBlack)
                .frame(width: 84, height: 26)
            Circle()
                .fill(Color.black.opacity(0.45))
                .frame(width: 12, height: 12)

            if let a = action("wakeword") { DPadArm(direction: .up, action: a) }
            if let a = action("settings") { DPadArm(direction: .down, action: a) }
            if let a = action("captions") { DPadArm(direction: .left, action: a) }
            if let a = action("chat") { DPadArm(direction: .right, action: a) }
        }
        .offset(x: -64, y: 66)
    }

    private var abButtons: some View {
        ZStack {
            if let a = action("mute") {
                GameBoyRoundButton(label: "B", action: a, isDisabled: false)
                    .offset(x: 30, y: 80)
            }
            if let a = action("call") {
                GameBoyRoundButton(label: "A", action: a, isDisabled: !state.isPaired)
                    .offset(x: 68, y: 62)
            }
        }
    }

    private var selectStart: some View {
        ZStack {
            if let a = action("speaker") {
                GameBoyPillButton(label: "SELECT", action: a)
                    .offset(x: -34, y: 130)
            }
            GameBoyPillButton(
                label: "START",
                icon: state.isVideoHidden ? "video.slash.fill" : "video.fill",
                tint: state.isVideoHidden ? Color(red: 0.85, green: 0.45, blue: 0.10) : nil,
                help: PalL10n.text(state.isVideoHidden ? "mac.menu.show_video" : "mac.menu.hide_video"),
                action: { state.toggleVideoHidden() }
            )
            .offset(x: 4, y: 142)
        }
    }

    private var speakerGrille: some View {
        Canvas { ctx, size in
            for i in 0..<6 {
                let x = CGFloat(i) * 10
                var slot = Path(roundedRect: CGRect(x: x, y: 0, width: 4, height: 42), cornerRadius: 2)
                slot = slot.applying(CGAffineTransform(rotationAngle: -0.35))
                ctx.fill(slot, with: .color(Color.black.opacity(0.45)))
            }
        }
        .frame(width: 70, height: 56)
        .offset(x: 76, y: 170)
        .allowsHitTesting(false)
    }

    private var phonesBadge: some View {
        Text("PHONES")
            .font(.system(size: 5.5, weight: .semibold))
            .foregroundColor(Color.black.opacity(0.30))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.06)))
            .offset(x: -70, y: bodyH / 2 - 12)
            .allowsHitTesting(false)
    }
}

// MARK: - Game Boy procedural hardware

private struct GameBoyBodyShape: Shape {
    var bottomRight: CGFloat = 46

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let tl: CGFloat = 10, tr: CGFloat = 10, bl: CGFloat = 10, br = bottomRight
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
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(armGradient)
                .frame(width: armSize.width, height: armSize.height)
                .overlay(
                    Image(systemName: action.icon)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(action.activeTint ?? Color(white: 0.65))
                )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .offset(armOffset)
        .onHover { hovering = $0 }
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }

    private var armGradient: LinearGradient {
        if let tint = action.activeTint {
            return LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(
            colors: [Color(white: hovering ? 0.30 : 0.22), Color(white: 0.12)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var armSize: CGSize {
        switch direction {
        case .up, .down: return CGSize(width: 26, height: 30)
        case .left, .right: return CGSize(width: 30, height: 26)
        }
    }

    private var armOffset: CGSize {
        switch direction {
        case .up: return CGSize(width: 0, height: -28)
        case .down: return CGSize(width: 0, height: 28)
        case .left: return CGSize(width: -28, height: 0)
        case .right: return CGSize(width: 28, height: 0)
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
            VStack(spacing: 3) {
                Circle()
                    .fill(buttonGradient)
                    .frame(width: 36, height: 36)
                    .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.35), radius: 2, y: 1.5)
                    .overlay(
                        Image(systemName: action.icon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(white: 0.96))
                    )
                Text(label)
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .foregroundColor(Color(red: 0.23, green: 0.23, blue: 0.60))
            }
            .scaleEffect(hovering ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.88))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
        .help(action.help)
        .skinTooltip(action.help)
        .accessibilityLabel(Text(action.help))
    }

    private var buttonGradient: RadialGradient {
        if let tint = action.activeTint {
            return RadialGradient(colors: [tint.opacity(0.95), tint.opacity(0.65)], center: .topLeading, startRadius: 2, endRadius: 26)
        }
        return RadialGradient(
            colors: [Color(red: 0.74, green: 0.25, blue: 0.58), Color(red: 0.55, green: 0.14, blue: 0.42)],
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
                    .frame(width: 34, height: 10)
                    .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 0.7))
                    .overlay(
                        Image(systemName: resolvedIcon)
                            .font(.system(size: 6, weight: .bold))
                            .foregroundColor(Color(white: 0.92))
                    )
                    .shadow(color: Color.black.opacity(0.25), radius: 1, y: 1)
                Text(label)
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundColor(Color(red: 0.23, green: 0.23, blue: 0.60))
            }
            .rotationEffect(.degrees(-20))
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .help(resolvedHelp)
        .skinTooltip(resolvedHelp)
        .accessibilityLabel(Text(resolvedHelp))
    }

    private var pillGradient: LinearGradient {
        if let t = resolvedTint {
            return LinearGradient(colors: [t.opacity(0.9), t.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(colors: [Color(white: 0.62), Color(white: 0.45)], startPoint: .top, endPoint: .bottom)
    }
}