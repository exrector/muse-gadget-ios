import SwiftUI

enum PalMacSkin: String, CaseIterable, Identifiable {
    case circuitGlass = "circuit_glass"
    case segmentedGlass = "segmented_glass"
    case stopwatch = "stopwatch"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .circuitGlass: return "Плата под стеклом"
        case .segmentedGlass: return "Сегменты Liquid Glass"
        case .stopwatch: return "Классический хронометр"
        }
    }

    var icon: String {
        switch self {
        case .circuitGlass: return "cpu"
        case .segmentedGlass: return "circle.grid.cross"
        case .stopwatch: return "stopwatch"
        }
    }
}

struct CharmSkinHostView: View {
    @ObservedObject var state: PalMacState
    let onOpenSettings: () -> Void
    let onToggleMenuBar: () -> Void
    let onHide: () -> Void
    let onQuit: () -> Void

    @State private var isHovered = false
    @State private var isDropTargeted = false

    var body: some View {
        Group {
            switch state.selectedSkin {
            case .circuitGlass:
                CircuitGlassDialView(
                    state: state,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted,
                    onOpenSettings: onOpenSettings,
                    onHide: onHide
                )
            case .segmentedGlass:
                SegmentedLiquidGlassView(
                    state: state,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted,
                    onOpenSettings: onOpenSettings,
                    onHide: onHide
                )
            case .stopwatch:
                StopwatchCharmView(
                    state: state,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted,
                    onOpenSettings: onOpenSettings
                )
            }
        }
        .frame(width: 256, height: 266)
        .scaleEffect(
            x: 1 - 0.86 * state.genieProgress,
            y: 1 - 0.90 * state.genieProgress,
            anchor: state.genieAnchor
        )
        .rotation3DEffect(
            .degrees(Double(state.genieProgress) * 32),
            axis: (state.edgeDockEdge == .top || state.edgeDockEdge == .bottom) ? (x: 1, y: 0, z: 0) : (x: 0, y: 1, z: 0),
            perspective: 0.45
        )
        .blur(radius: state.genieProgress * 3.0)
        .opacity(Double(1 - state.genieProgress * 0.82))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) { isHovered = hovering }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            state.acceptDroppedProviders(providers)
        }
        .contextMenu {
            Button(state.isInCall ? "Завершить звонок" : "Начать звонок") {
                state.toggleCall()
            }
            if state.isInCall {
                Button(state.isMuted ? "Включить микрофон" : "Выключить микрофон") {
                    state.toggleMute()
                }
                Button(state.isSpeakerMuted ? "Включить динамик" : "Выключить динамик") {
                    state.toggleSpeakerMute()
                }
                if state.voiceCall.isVideoCall {
                    Button(state.isVideoHidden ? "Показать видео" : "Скрыть видео (только аудио)") {
                        state.toggleVideoHidden()
                    }
                }
            }
            if let lastFile = state.lastSavedDownloadURL {
                Divider()
                Button("Показать в Загрузках: \(lastFile.lastPathComponent)") {
                    state.openLastSavedDownload()
                }
            }
            Menu("Скин (оформление)") {
                ForEach(PalMacSkin.allCases) { skin in
                    Button {
                        state.selectedSkin = skin
                    } label: {
                        if state.selectedSkin == skin {
                            Label(skin.title, systemImage: "checkmark")
                        } else {
                            Label(skin.title, systemImage: skin.icon)
                        }
                    }
                }
            }
            Divider()
            Toggle("Поверх всех окон", isOn: $state.isAlwaysOnTop)
            Button(state.showMenuBarIcon ? "Скрыть иконку из строки меню" : "Показать иконку в строке меню", action: onToggleMenuBar)
            Button("Настройки и Bluetooth…", action: onOpenSettings)
            Divider()
            Button("Скрыть", action: onHide)
            Button("Выйти из Pal Mac Again", action: onQuit)
        }
    }
}

// MARK: - Skin 1: Circuit Board under Apple Liquid Glass (Precision Knurled Dial)

private struct CircuitGlassDialView: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    let onOpenSettings: () -> Void
    let onHide: () -> Void

    private let accent = Color(red: 0.00, green: 0.72, blue: 0.80)

    private var ringColor: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return .green }
        if case .advertising = state.pairingState { return .orange }
        if case .connected = state.pairingState { return .blue }
        if state.isPaired { return accent }
        return .orange
    }

    var body: some View {
        ZStack {
            // Outer knurled metallic ring
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 230, height: 230)
                .overlay(
                    Circle()
                        .fill(Color.black.opacity(0.45))
                )
                .overlay(
                    ForEach(0..<90, id: \.self) { tick in
                        Rectangle()
                            .fill(Color.white.opacity(tick % 5 == 0 ? 0.42 : 0.18))
                            .frame(width: 1, height: 4.5)
                            .offset(y: -112.5)
                            .rotationEffect(.degrees(Double(tick) * 4.0))
                    }
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.60), Color.white.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.4
                        )
                )
                .shadow(color: .black.opacity(0.32), radius: 14, y: 7)

            // Procedural PCB / Microchip layer visible under frosted glass ring
            CircuitBoardRingCanvas()
                .frame(width: 218, height: 218)
                .clipShape(Circle())
                .opacity(0.88)

            // Liquid Glass crystal cover over the PCB ring
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.34), Color.white.opacity(0.06), Color.white.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 28
                )
                .frame(width: 218, height: 218)

            // Inner translucent glass screen
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
                    .frame(width: 158, height: 158)
                    .overlay(
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [ringColor.opacity(0.20), Color.black.opacity(0.22)],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: 80
                                )
                            )
                    )

                // 24 precision dial dots
                ForEach(0..<24, id: \.self) { dot in
                    let major = dot % 6 == 0
                    Circle()
                        .fill(Color.white.opacity(major ? 0.72 : 0.30))
                        .frame(width: major ? 3.5 : 1.8, height: major ? 3.5 : 1.8)
                        .offset(y: -70)
                        .rotationEffect(.degrees(Double(dot) * 15.0))
                }

                // Specular diagonal glass reflection
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.26), Color.clear, Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 158, height: 158)

                Circle()
                    .strokeBorder(ringColor.opacity(isDropTargeted ? 0.98 : 0.82), lineWidth: isDropTargeted ? 3.0 : 1.8)
                    .frame(width: 158, height: 158)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 154,
                    iconSize: 42,
                    accentColor: ringColor
                )

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color.black.opacity(0.52))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.7))
                        .offset(y: 44)
                }
            }

            // 4 integrated glass bezel buttons around the PCB ring (radius 94)
            dialButton(icon: "gearshape.fill", tint: .white, active: false, action: onOpenSettings)
                .offset(x: -81, y: -47)
                .help("Настройки и Bluetooth")

            dialButton(
                icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                tint: state.isMuted ? .orange : .white,
                active: state.isMuted,
                action: { state.toggleMute() }
            )
            .offset(x: 81, y: -47)
            .help(state.isMuted ? "Включить микрофон" : "Выключить микрофон")

            dialButton(
                icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                tint: state.isInCall ? .red : Color(red: 0.20, green: 0.88, blue: 0.60),
                active: state.isInCall,
                action: state.toggleCall
            )
            .offset(x: 81, y: 47)
            .help(state.isInCall ? "Завершить разговор" : "Начать разговор")

            dialButton(icon: "power", tint: .white.opacity(0.85), active: false, action: onHide)
                .offset(y: 94)
                .help("Скрыть окно")
        }
    }

    private func dialButton(icon: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 24, height: 24)
                .overlay(
                    Circle()
                        .fill(active ? tint.opacity(0.28) : Color.black.opacity(0.35))
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.9)
                )
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(tint)
                )
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
    }
}

private struct CircuitBoardRingCanvas: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let rOuter = size.width / 2 - 4

            // Dark PCB base
            ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.12).opacity(0.85)))

            // Concentric copper/silver PCB traces
            for radius in stride(from: rOuter - 8, through: rOuter - 24, by: -6) {
                let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.14)), lineWidth: 0.8)
            }

            // Radial traces, micro-chips & solder pads
            for i in 0..<18 {
                let angle = Double(i) * (2.0 * .pi / 18.0)
                let r1 = rOuter - 25
                let r2 = rOuter - (i % 2 == 0 ? 7 : 13)
                var trace = Path()
                trace.move(to: CGPoint(x: c.x + cos(angle) * r1, y: c.y + sin(angle) * r1))
                trace.addLine(to: CGPoint(x: c.x + cos(angle) * r2, y: c.y + sin(angle) * r2))
                ctx.stroke(trace, with: .color(Color.cyan.opacity(i % 3 == 0 ? 0.35 : 0.16)), lineWidth: 1.0)

                // Solder via pad
                let padCenter = CGPoint(x: c.x + cos(angle) * r2, y: c.y + sin(angle) * r2)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: padCenter.x - 2, y: padCenter.y - 2, width: 4, height: 4)),
                    with: .color(Color.white.opacity(0.35))
                )

                // Micro-IC blocks every 3rd sector
                if i % 3 == 0 {
                    let chipR = rOuter - 15
                    let chipCenter = CGPoint(x: c.x + cos(angle + 0.16) * chipR, y: c.y + sin(angle + 0.16) * chipR)
                    let chipRect = CGRect(x: chipCenter.x - 5, y: chipCenter.y - 3.5, width: 10, height: 7)
                    ctx.fill(Path(roundedRect: chipRect, cornerRadius: 1.5), with: .color(Color(white: 0.22)))
                    ctx.stroke(Path(roundedRect: chipRect, cornerRadius: 1.5), with: .color(Color.white.opacity(0.28)), lineWidth: 0.6)
                }
            }
        }
    }
}

// MARK: - Skin 2: Segmented Apple Liquid Glass

private struct SegmentedLiquidGlassView: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    let onOpenSettings: () -> Void
    let onHide: () -> Void

    private let accent = Color(red: 0.00, green: 0.68, blue: 0.76)
    private let callOrange = Color(red: 0.96, green: 0.46, blue: 0.08)

    private var ringColor: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return .green }
        if case .advertising = state.pairingState { return .orange }
        if state.isPaired { return accent }
        return .orange
    }

    var body: some View {
        ZStack {
            // 4 Liquid Glass arc segments around the center
            // Top (-128° ... -52°): Settings
            segmentButton(
                startAngle: -128,
                endAngle: -52,
                midAngle: -90,
                icon: "gearshape.fill",
                tint: .clear,
                iconColor: .primary,
                action: onOpenSettings
            )
            .help("Настройки и Bluetooth")

            // Right (-38° ... +38°): Live Call (accent orange -> red in call)
            segmentButton(
                startAngle: -38,
                endAngle: 38,
                midAngle: 0,
                icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                tint: state.isInCall ? .red : callOrange,
                iconColor: .white,
                action: state.toggleCall
            )
            .help(state.isInCall ? "Завершить разговор" : "Начать разговор")

            // Bottom (52° ... 128°): Microphone Mute
            segmentButton(
                startAngle: 52,
                endAngle: 128,
                midAngle: 90,
                icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                tint: state.isMuted ? .orange : .clear,
                iconColor: state.isMuted ? .white : .primary,
                action: { state.toggleMute() }
            )
            .help(state.isMuted ? "Включить микрофон" : "Выключить микрофон")

            // Left (142° ... 218°): Hide / Menu
            segmentButton(
                startAngle: 142,
                endAngle: 218,
                midAngle: 180,
                icon: "eye.slash",
                tint: .clear,
                iconColor: .primary,
                action: onHide
            )
            .help("Скрыть шар")

            // Center translucent Liquid Glass sphere
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
                    .frame(width: 152, height: 152)
                    .overlay(
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [ringColor.opacity(0.22), Color.black.opacity(0.12)],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: 76
                                )
                            )
                    )
                    .overlay(
                        // Liquid Glass top specular gloss
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.40), Color.white.opacity(0.05), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.75), ringColor.opacity(0.75)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: isDropTargeted ? 3.2 : 2.0
                            )
                    )
                    .shadow(color: .black.opacity(0.20), radius: 10, y: 5)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 150,
                    iconSize: 40,
                    accentColor: Color.orange
                )

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color.black.opacity(0.45))
                        .clipShape(Capsule())
                        .offset(y: 44)
                }
            }
        }
    }

    private func segmentButton(
        startAngle: Double,
        endAngle: Double,
        midAngle: Double,
        icon: String,
        tint: Color,
        iconColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RingArcSegment(
            startAngle: .degrees(startAngle),
            endAngle: .degrees(endAngle),
            innerRadius: 82,
            outerRadius: 114
        )
        let rad = midAngle * .pi / 180.0
        let iconRadius = 98.0
        return Button(action: action) {
            ZStack {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(tint == .clear ? Color.white.opacity(0.14) : tint.opacity(0.84)))
                    .overlay(
                        shape.stroke(
                            LinearGradient(
                                colors: [Color.white.opacity(0.75), Color.white.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.1
                        )
                    )
                    .shadow(color: (tint == .clear ? Color.black : tint).opacity(0.22), radius: 6, y: 3)

                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(iconColor)
                    .offset(x: cos(rad) * iconRadius, y: sin(rad) * iconRadius)
            }
            .frame(width: 240, height: 240)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

private struct RingArcSegment: Shape {
    let startAngle: Angle
    let endAngle: Angle
    let innerRadius: CGFloat
    let outerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.addArc(center: center, radius: outerRadius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        p.addArc(center: center, radius: innerRadius, startAngle: endAngle, endAngle: startAngle, clockwise: true)
        p.closeSubpath()
        return p
    }
}

// MARK: - Skin 3: Classic Metallic Stopwatch

private struct StopwatchCharmView: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    let onOpenSettings: () -> Void

    private let accent = Color(red: 0.00, green: 0.64, blue: 0.72)
    private let stopwatchYellow = Color(red: 0.98, green: 0.76, blue: 0.14)
    private let stopwatchBlue = Color(red: 0.12, green: 0.56, blue: 0.98)

    private var ringColor: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return .green }
        if case .advertising = state.pairingState { return .orange }
        if case .connected = state.pairingState { return .blue }
        if state.isPaired { return accent }
        return .orange
    }

    var body: some View {
        ZStack {
            // Top crown
            Button {
                if state.isInCall { state.toggleMute() } else { onOpenSettings() }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.42), Color(white: 0.16), Color(white: 0.28)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 32, height: 18)
                        .overlay(
                            HStack(spacing: 3) {
                                ForEach(0..<7, id: \.self) { _ in
                                    Capsule()
                                        .fill(Color.black.opacity(0.45))
                                        .frame(width: 1.4, height: 11)
                                        .overlay(
                                            Capsule()
                                                .fill(Color.white.opacity(0.22))
                                                .frame(width: 0.7, height: 11)
                                                .offset(x: 0.7)
                                        )
                                }
                            }
                            .offset(y: -1)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.white.opacity(0.45), lineWidth: 0.9)
                        )
                    if state.isInCall {
                        Image(systemName: state.isMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(state.isMuted ? .orange : .white)
                            .padding(3)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                            .offset(y: -2)
                    }
                }
            }
            .buttonStyle(.plain)
            .offset(y: -104)

            // Blue Settings pusher
            Button(action: onOpenSettings) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [stopwatchBlue, stopwatchBlue.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 32, height: 24)
                    .overlay(Image(systemName: "gearshape.fill").font(.system(size: 10.5, weight: .semibold)).foregroundColor(.white).offset(y: -3))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.55), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .rotationEffect(.degrees(-42))
            .offset(x: -70, y: -77)

            // Yellow Call pusher
            Button(action: state.toggleCall) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: state.isInCall ? [Color.red, Color.red.opacity(0.78)] : [stopwatchYellow, stopwatchYellow.opacity(0.80)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 32, height: 24)
                    .overlay(
                        Image(systemName: state.isInCall ? "phone.down.fill" : "phone.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(state.isInCall ? .white : Color.black.opacity(0.82))
                            .offset(y: -3)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.60), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .rotationEffect(.degrees(42))
            .offset(x: 70, y: -77)

            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.42)
                    .frame(width: 178, height: 178)
                    .overlay(
                        Circle().fill(RadialGradient(colors: [ringColor.opacity(0.16), Color.black.opacity(0.08)], center: .center, startRadius: 8, endRadius: 88))
                    )

                Circle()
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
                    .frame(width: 164, height: 164)

                Circle()
                    .strokeBorder(ringColor.opacity(isDropTargeted ? 0.98 : 0.85), lineWidth: isDropTargeted ? 3.2 : 2.0)
                    .frame(width: 176, height: 176)

                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16), Color(white: 0.28)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 10
                    )
                    .frame(width: 196, height: 196)
                    .overlay(
                        Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.10)], startPoint: .top, endPoint: .bottom), lineWidth: 1.0)
                    )
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 0.8).padding(9.5))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 6)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 174,
                    iconSize: 46,
                    accentColor: Color.orange
                )

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.48))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.8))
                        .offset(y: 54)
                }
            }
            .frame(width: 196, height: 196)
        }
        .offset(y: 8)
    }
}

/// Центральная область циферблата: живой видео-аватар Muse (`MacAvatarPlayer` для `idle`/
/// `listening`/`thinking`/`speaking` и одноразовых движений), статичный аватар или логотип
/// программы (`cognitiveMark`), а также плавная анимация подключения / синхронизации.
struct CharmAvatarCenter: View {
    @ObservedObject var state: PalMacState
    let isDropTargeted: Bool
    let diameter: CGFloat
    let iconSize: CGFloat
    let accentColor: Color

    @State private var spinAngle: Double = 0
    @State private var pulseScale: CGFloat = 1.0

    private var stateGlowColor: Color {
        switch state.avatarState {
        case .listening: return Color.cyan
        case .speaking: return Color.orange
        case .thinking: return Color.purple
        case .idle: return accentColor
        }
    }

    var body: some View {
        ZStack {
            if isDropTargeted {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: iconSize, weight: .light))
                    .foregroundColor(.white.opacity(0.95))
                    .shadow(color: accentColor.opacity(0.45), radius: 7, y: 1)
            } else if state.isInCall && state.isCallVideoVisible {
                MacVideoCallView(
                    renderer: state.voiceCall.video,
                    subject: state.voiceCall.videoSubject,
                    videoSize: state.voiceCall.videoSize
                )
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .strokeBorder(stateGlowColor.opacity(0.75), lineWidth: 2.0)
                        .scaleEffect(pulseScale)
                )
            } else if !state.avatarFiles.isEmpty {
                MacAvatarPlayer(
                    files: state.avatarFiles,
                    name: state.avatarAnimationName,
                    version: state.avatarVersion
                )
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.18), Color.clear, Color.black.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    Circle()
                        .strokeBorder(stateGlowColor.opacity(state.avatarState == .idle ? 0.25 : 0.72), lineWidth: state.avatarState == .idle ? 1.0 : 2.2)
                        .scaleEffect(state.avatarState == .idle ? 1.0 : pulseScale)
                )
            } else if let avatar = state.avatarImage {
                Image(nsImage: avatar)
                    .resizable()
                    .scaledToFill()
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.22), Color.clear, Color.black.opacity(0.18)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(stateGlowColor.opacity(state.avatarState == .idle ? 0.24 : 0.72), lineWidth: state.avatarState == .idle ? 1.0 : 2.2)
                    )
            } else {
                Image("PalLogo")
                    .resizable()
                    .scaledToFill()
                    .frame(width: diameter, height: diameter)
                    .clipShape(Circle())
                    .shadow(color: accentColor.opacity(0.35), radius: 8, y: 1)
            }

            if state.isConnectingOrSyncing {
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [accentColor.opacity(0.0), accentColor.opacity(0.95)]),
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 3.0, lineCap: .round)
                    )
                    .frame(width: diameter - 4, height: diameter - 4)
                    .rotationEffect(.degrees(spinAngle))
                    .onAppear {
                        spinAngle = 0
                        withAnimation(.linear(duration: 1.05).repeatForever(autoreverses: false)) {
                            spinAngle = 360
                        }
                    }
                    .onDisappear {
                        spinAngle = 0
                    }
            }
        }
        .frame(width: diameter, height: diameter)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulseScale = 1.025
            }
        }
    }
}

/// AppKit-представление видеопотока аватара во время видеозвонка.
struct MacVideoCallView: NSViewRepresentable {
    let renderer: MuseVideoRenderer
    let subject: CGRect?
    let videoSize: CGSize?

    func makeNSView(context: Context) -> MuseVideoLayerView {
        let view = MuseVideoLayerView()
        view.renderer = renderer
        view.subject = subject
        view.videoSize = videoSize
        return view
    }

    func updateNSView(_ view: MuseVideoLayerView, context: Context) {
        if view.renderer !== renderer { view.renderer = renderer }
        view.subject = subject
        view.videoSize = videoSize
    }
}
