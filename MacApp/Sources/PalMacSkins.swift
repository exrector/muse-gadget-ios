import SwiftUI

enum PalMacSkin: String, CaseIterable, Identifiable {
    case circuitGlass = "circuit_glass"
    case segmentedGlass = "segmented_glass"
    case stopwatch = "stopwatch"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .circuitGlass: return "Transparent Edition"
        case .segmentedGlass: return "Liquid Glass"
        case .stopwatch: return "Apple Watch"
        }
    }

    var icon: String {
        switch self {
        case .circuitGlass: return "circle.dashed.inset.filled"
        case .segmentedGlass: return "circle.grid.cross"
        case .stopwatch: return "applewatch"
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

// MARK: - Shared Tactile & Glass Helpers

private struct TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .brightness(configuration.isPressed ? -0.04 : 0.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private extension View {
    @ViewBuilder
    func nativeLiquidGlass<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.fill(tint ?? Color.clear))
        }
    }
}

// MARK: - Skin 1: Transparent Edition — Smoked Glass

private struct CircuitGlassDialView: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    let onOpenSettings: () -> Void
    let onHide: () -> Void

    @State private var activityPulse = false

    private var statusRingColor: Color {
        if isDropTargeted { return .white }
        if state.isInCall {
            switch state.avatarState {
            case .speaking: return Color(red: 0.95, green: 0.62, blue: 0.24)
            case .listening: return Color(red: 0.34, green: 0.78, blue: 0.96)
            case .thinking: return Color(red: 0.72, green: 0.66, blue: 0.96)
            case .idle: return Color.white.opacity(0.65)
            }
        }
        if state.isConnectingOrSyncing { return Color.white.opacity(0.75) }
        if !state.isPaired { return Color.orange.opacity(0.75) }
        return Color.white.opacity(0.35)
    }

    var body: some View {
        ZStack {
            // Outer smoked glass bezel adapting to desktop wallpaper
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 228, height: 228)
                .overlay(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.black.opacity(0.28),
                                    Color.black.opacity(0.42)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    // Delicate multi-layered internal structure barely visible under smoked glass
                    SmokedGlassInternalCanvas()
                        .frame(width: 222, height: 222)
                        .clipShape(Circle())
                )
                .overlay(
                    // Soft optical reflection across the smoked bezel
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.22),
                                    Color.white.opacity(0.03),
                                    Color.white.opacity(0.10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 34
                        )
                        .frame(width: 226, height: 226)
                )
                .overlay(
                    // Natural inner-edge bezel darkening
                    Circle()
                        .stroke(Color.black.opacity(0.42), lineWidth: 5)
                        .blur(radius: 3.5)
                        .frame(width: 160, height: 160)
                )
                .overlay(
                    // Thin precision outer glass bevel highlight
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.48), Color.white.opacity(0.10), Color.white.opacity(0.20)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                )
                .shadow(color: .black.opacity(0.26), radius: 14, y: 7)
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)

            // Central display with thin, refined glass rim
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
                    .frame(width: 154, height: 154)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 152,
                    iconSize: 40,
                    accentColor: statusRingColor
                )

                // Subtle top specular reflection over glass
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.clear, Color.clear],
                            startPoint: .topLeading,
                            endPoint: .center
                        )
                    )
                    .frame(width: 154, height: 154)
                    .allowsHitTesting(false)

                // Delicate animated inner status ring (connection / voice activity)
                Circle()
                    .strokeBorder(
                        statusRingColor.opacity(
                            isDropTargeted ? 0.95 : (state.isInCall ? (activityPulse ? 0.85 : 0.45) : 0.42)
                        ),
                        lineWidth: isDropTargeted ? 2.2 : (state.isInCall ? 1.5 : 1.0)
                    )
                    .frame(width: 155, height: 155)
                    .animation(.easeInOut(duration: 1.2), value: activityPulse)
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.white.opacity(0.95))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.42))))
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.6))
                        .offset(y: 46)
                }
            }

            // 4 circular glass buttons embedded directly in the smoked bezel (radius 95)
            SmokedBezelButton(
                icon: "gearshape",
                activeTint: nil,
                action: onOpenSettings
            )
            .offset(x: -82, y: -47.5)
            .help("Настройки и Bluetooth")

            SmokedBezelButton(
                icon: state.isMuted ? "mic.slash" : "mic",
                activeTint: state.isMuted ? Color.orange : nil,
                action: { state.toggleMute() }
            )
            .offset(x: 82, y: -47.5)
            .help(state.isMuted ? "Включить микрофон" : "Выключить микрофон")

            SmokedBezelButton(
                icon: state.isInCall ? "phone.down.fill" : "phone",
                activeTint: state.isInCall ? Color.red : nil,
                action: state.toggleCall
            )
            .offset(x: 82, y: 47.5)
            .help(state.isInCall ? "Завершить разговор" : "Начать разговор")

            SmokedBezelButton(
                icon: "eye.slash",
                activeTint: nil,
                action: onHide
            )
            .offset(y: 95)
            .help("Свернуть к краю экрана")
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) {
                activityPulse = true
            }
        }
    }
}

private struct SmokedBezelButton: View {
    let icon: String
    let activeTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Circle()
                            .fill(
                                activeTint.map { $0.opacity(hovering ? 0.85 : 0.72) }
                                    ?? Color.white.opacity(hovering ? 0.16 : 0.08)
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(hovering ? 0.55 : 0.34),
                                        Color.white.opacity(0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.85
                            )
                    )
                    .frame(width: 26, height: 26)
                    .shadow(color: Color.black.opacity(0.24), radius: 3, y: 1)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(activeTint != nil ? 0.98 : (hovering ? 0.96 : 0.80)))
            }
            .scaleEffect(hovering ? 1.07 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.91))
        .onHover { hovering = $0 }
    }
}

/// Деликатная многослойная внутренняя структура под дымчатым стеклом без киберпанка.
private struct SmokedGlassInternalCanvas: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let rOuter = size.width / 2 - 3

            // Thin concentric machined rings
            for (idx, dr) in [6.0, 12.5, 19.0, 26.5, 32.0].enumerated() {
                let r = rOuter - dr
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                let alpha = idx == 2 ? 0.11 : 0.06
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha)), lineWidth: 0.65)
            }

            // Subtle radial micro-architecture & internal structural ribs
            for i in 0..<24 {
                let angle = Double(i) * (2.0 * .pi / 24.0)
                let major = i % 3 == 0
                let r1 = rOuter - 31
                let r2 = rOuter - (major ? 7 : 15)
                var rib = Path()
                rib.move(to: CGPoint(x: c.x + cos(angle) * r1, y: c.y + sin(angle) * r1))
                rib.addLine(to: CGPoint(x: c.x + cos(angle) * r2, y: c.y + sin(angle) * r2))
                ctx.stroke(rib, with: .color(Color.white.opacity(major ? 0.09 : 0.045)), lineWidth: 0.65)

                if major {
                    // Barely visible micro-component silhouette beneath glass
                    let compR = rOuter - 19
                    let px = c.x + cos(angle + 0.13) * compR
                    let py = c.y + sin(angle + 0.13) * compR
                    let rect = CGRect(x: px - 4.5, y: py - 2.5, width: 9, height: 5)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(Color.black.opacity(0.24)))
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(Color.white.opacity(0.08)), lineWidth: 0.5)
                }
            }
        }
    }
}

// MARK: - Skin 2: Liquid Glass — Segmented Ring (macOS 26 aesthetic)

private struct SegmentedLiquidGlassView: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    let onOpenSettings: () -> Void
    let onHide: () -> Void

    private var ringAccent: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return Color.green }
        if state.isConnectingOrSyncing { return Color.white.opacity(0.75) }
        return Color.white.opacity(0.45)
    }

    var body: some View {
        ZStack {
            // 4 rounded Liquid Glass arc segments with uniform minimal gaps (6°)
            // Top (-132° ... -48°): Settings
            LiquidGlassSegmentButton(
                startAngle: -132,
                endAngle: -48,
                midAngle: -90,
                icon: "gearshape",
                activeTint: nil,
                action: onOpenSettings
            )
            .help("Настройки и Bluetooth")

            // Right (-42° ... +42°): Live Call — monochrome when idle, accent only when active
            LiquidGlassSegmentButton(
                startAngle: -42,
                endAngle: 42,
                midAngle: 0,
                icon: state.isInCall ? "phone.down.fill" : "phone",
                activeTint: state.isInCall ? Color.red : nil,
                action: state.toggleCall
            )
            .help(state.isInCall ? "Завершить разговор" : "Начать разговор")

            // Bottom (48° ... 132°): Microphone Mute — accent only when muted
            LiquidGlassSegmentButton(
                startAngle: 48,
                endAngle: 132,
                midAngle: 90,
                icon: state.isMuted ? "mic.slash.fill" : "mic",
                activeTint: state.isMuted ? Color.orange : nil,
                action: { state.toggleMute() }
            )
            .help(state.isMuted ? "Включить микрофон" : "Выключить микрофон")

            // Left (138° ... 222°): Minimize to edge
            LiquidGlassSegmentButton(
                startAngle: 138,
                endAngle: 222,
                midAngle: 180,
                icon: "eye.slash",
                activeTint: nil,
                action: onHide
            )
            .help("Свернуть к краю экрана")

            // Central screen with thin glass rim and subtle inner highlight
            ZStack {
                Circle()
                    .fill(.clear)
                    .frame(width: 152, height: 152)
                    .nativeLiquidGlass(in: Circle())
                    .shadow(color: Color.black.opacity(0.16), radius: 10, y: 5)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 148,
                    iconSize: 40,
                    accentColor: ringAccent
                )

                // Subtle inner top glass highlight
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.18), Color.clear, Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .frame(width: 150, height: 150)
                    .allowsHitTesting(false)

                // Thin glass edge rim
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.65), Color.white.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isDropTargeted ? 2.2 : 1.1
                    )
                    .frame(width: 152, height: 152)
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.42))))
                        .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.6))
                        .offset(y: 45)
                }
            }
        }
    }
}

private struct LiquidGlassSegmentButton: View {
    let startAngle: Double
    let endAngle: Double
    let midAngle: Double
    let icon: String
    let activeTint: Color?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        let shape = RoundedRingArcSegment(
            startAngle: .degrees(startAngle),
            endAngle: .degrees(endAngle),
            innerRadius: 81,
            outerRadius: 112,
            cornerRadius: 7
        )
        let rad = midAngle * .pi / 180.0
        let iconRadius = 96.5

        return Button(action: action) {
            ZStack {
                shape
                    .fill(.clear)
                    .nativeLiquidGlass(in: shape, tint: activeTint?.opacity(hovering ? 0.80 : 0.72))
                    .overlay(
                        shape.fill(
                            activeTint == nil
                                ? Color.white.opacity(hovering ? 0.16 : 0.06)
                                : Color.clear
                        )
                    )
                    .overlay(
                        shape.stroke(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(hovering ? 0.75 : 0.52),
                                    Color.white.opacity(0.12),
                                    Color.white.opacity(0.24)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.95
                        )
                    )
                    .shadow(color: Color.black.opacity(0.14), radius: 5, y: 2.5)

                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(activeTint != nil ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.96 : 0.82)))
                    .offset(x: cos(rad) * iconRadius, y: sin(rad) * iconRadius)
            }
            .frame(width: 240, height: 240)
            .contentShape(shape)
            .scaleEffect(hovering ? 1.025 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.76), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
        .onHover { hovering = $0 }
    }
}

/// Сегмент кольца с плавно скруглёнными углами для эстетики Apple Liquid Glass.
private struct RoundedRingArcSegment: Shape {
    let startAngle: Angle
    let endAngle: Angle
    let innerRadius: CGFloat
    let outerRadius: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let rOut = outerRadius
        let rIn = innerRadius
        let cr = min(cornerRadius, (rOut - rIn) * 0.42)

        let a1 = CGFloat(startAngle.radians)
        let a2 = CGFloat(endAngle.radians)
        let dOut = cr / max(1, rOut)
        let dIn = cr / max(1, rIn)

        func pt(_ r: CGFloat, _ a: CGFloat) -> CGPoint {
            CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
        }

        var p = Path()
        // Outer arc from a1+dOut to a2-dOut
        p.move(to: pt(rOut - cr, a1))
        p.addQuadCurve(to: pt(rOut, a1 + dOut), control: pt(rOut, a1))
        p.addArc(center: c, radius: rOut, startAngle: .radians(Double(a1 + dOut)), endAngle: .radians(Double(a2 - dOut)), clockwise: false)
        // Outer-end rounded corner -> radial line inward
        p.addQuadCurve(to: pt(rOut - cr, a2), control: pt(rOut, a2))
        p.addLine(to: pt(rIn + cr, a2))
        // Inner-end rounded corner -> inner arc back
        p.addQuadCurve(to: pt(rIn, a2 - dIn), control: pt(rIn, a2))
        p.addArc(center: c, radius: rIn, startAngle: .radians(Double(a2 - dIn)), endAngle: .radians(Double(a1 + dIn)), clockwise: true)
        // Inner-start rounded corner -> close back to start
        p.addQuadCurve(to: pt(rIn + cr, a1), control: pt(rIn, a1))
        p.closeSubpath()
        return p
    }
}

// MARK: - Skin 3: Apple Watch — Minimalist Titanium & Glass Case

private struct StopwatchCharmView: View {
    @ObservedObject var state: PalMacState
    let isHovered: Bool
    let isDropTargeted: Bool
    let onOpenSettings: () -> Void

    private var activeRimColor: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return Color.green.opacity(0.85) }
        if state.isConnectingOrSyncing { return Color.white.opacity(0.70) }
        return Color.white.opacity(0.32)
    }

    var body: some View {
        ZStack {
            // Top Digital Crown in brushed titanium / graphite
            WatchCrownButton(
                isInCall: state.isInCall,
                isMuted: state.isMuted,
                action: {
                    if state.isInCall { state.toggleMute() } else { onOpenSettings() }
                }
            )
            .offset(y: -99)
            .help(state.isInCall ? (state.isMuted ? "Включить микрофон" : "Выключить микрофон") : "Настройки и Bluetooth")

            // Integrated left titanium side button (Settings) — monochrome material palette
            WatchSideButton(
                icon: "gearshape",
                activeTint: nil,
                rotation: -40,
                action: onOpenSettings
            )
            .offset(x: -66, y: -74)
            .help("Настройки и Bluetooth")

            // Integrated right titanium side button (Call) — monochrome idle, subtle red when active
            WatchSideButton(
                icon: state.isInCall ? "phone.down.fill" : "phone",
                activeTint: state.isInCall ? Color.red : nil,
                rotation: 40,
                action: state.toggleCall
            )
            .offset(x: 66, y: -74)
            .help(state.isInCall ? "Завершить разговор" : "Начать разговор")

            // Slim titanium case + slightly domed crystal glass over central display
            ZStack {
                // Soft contact & ambient shadow for floating feel over desktop
                Circle()
                    .fill(Color.black.opacity(0.001))
                    .frame(width: 192, height: 192)
                    .shadow(color: Color.black.opacity(0.28), radius: 14, y: 8)
                    .shadow(color: Color.black.opacity(0.14), radius: 3, y: 2)

                // Dark translucent glass backdrop
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 180, height: 180)
                    .overlay(Circle().fill(Color.black.opacity(0.18)))

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 178,
                    iconSize: 44,
                    accentColor: activeRimColor
                )

                // Subtle domed sapphire crystal effect (soft curvature gradient + top arc highlight)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(0.06),
                                Color.clear,
                                Color.black.opacity(0.18)
                            ],
                            center: .center,
                            startRadius: 36,
                            endRadius: 90
                        )
                    )
                    .frame(width: 180, height: 180)
                    .allowsHitTesting(false)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.white.opacity(0.03), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .frame(width: 176, height: 176)
                    .allowsHitTesting(false)

                // Thin polished titanium rim (6pt) with fine specular bevel
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                Color(white: 0.72),
                                Color(white: 0.34),
                                Color(white: 0.20),
                                Color(white: 0.56),
                                Color(white: 0.24),
                                Color(white: 0.72)
                            ]),
                            center: .center,
                            angle: .degrees(-45)
                        ),
                        lineWidth: 6.5
                    )
                    .frame(width: 192, height: 192)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.68), Color.white.opacity(0.10), Color.white.opacity(0.26)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.85
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(activeRimColor.opacity(state.isInCall || isDropTargeted ? 0.85 : 0.30), lineWidth: 0.9)
                            .padding(6.2)
                    )
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? "Отправить в Muse" : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.45))))
                        .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.6))
                        .offset(y: 52)
                }
            }
            .frame(width: 192, height: 192)
        }
        .offset(y: 8)
    }
}

private struct WatchCrownButton: View {
    let isInCall: Bool
    let isMuted: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.62), Color(white: 0.28), Color(white: 0.48)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 28, height: 14)
                    .overlay(
                        HStack(spacing: 2.6) {
                            ForEach(0..<7, id: \.self) { _ in
                                Capsule()
                                    .fill(Color.black.opacity(0.36))
                                    .frame(width: 1.0, height: 8.5)
                                    .overlay(
                                        Capsule()
                                            .fill(Color.white.opacity(0.26))
                                            .frame(width: 0.5, height: 8.5)
                                            .offset(x: 0.6)
                                    )
                            }
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Color.white.opacity(hovering ? 0.62 : 0.36), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.24), radius: 3, y: 1.5)

                if isInCall {
                    Image(systemName: isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundColor(isMuted ? .orange : .white)
                        .padding(3)
                        .background(Circle().fill(Color(white: 0.14).opacity(0.88)))
                        .offset(y: -1)
                }
            }
            .scaleEffect(hovering ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .onHover { hovering = $0 }
    }
}

private struct WatchSideButton: View {
    let icon: String
    let activeTint: Color?
    let rotation: Double
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        activeTint.map {
                            LinearGradient(colors: [$0.opacity(0.92), $0.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                        } ?? LinearGradient(
                            colors: [Color(white: hovering ? 0.56 : 0.48), Color(white: hovering ? 0.28 : 0.22)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 30, height: 19)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.white.opacity(hovering ? 0.62 : 0.38), lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.24), radius: 3, y: 1.5)

                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                    .offset(y: -2)
            }
            .scaleEffect(hovering ? 1.06 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92))
        .rotationEffect(.degrees(rotation))
        .onHover { hovering = $0 }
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
