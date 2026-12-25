import SwiftUI

// MARK: - Skin 16: Wasteland Terminal — Fallout 3 Pip-Boy 3000

struct WastelandTerminalCharmView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.palMacAvatarTap) private var onHideToEdge

    @State private var selectedTab: WastelandTab = .status
    @State private var dialAngleDegrees: Double = 0
    @State private var crtPower: Double = 0.02
    @State private var crtOn = true
    @State private var bootLinesShown = 0
    @State private var chatDraft = ""
    @FocusState private var chatFieldFocused: Bool

    private let canvasSize = CGSize(width: 404, height: 296)

    private var palette: WastelandCRTPalette { state.wastelandPalette }

    private var needsAnimationLoop: Bool {
        guard !reduceMotion && crtOn else { return false }
        return state.isInCall || state.isConnectingOrSyncing || isDropTargeted || crtPower < 0.99
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationLoop)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            chassisView(time: t)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .onAppear {
            withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.42)) {
                crtPower = 1.0
            }
            triggerBootSequence()
        }
        .onChange(of: state.runtimeState) { _ in
            triggerBootSequence()
        }
    }

    @ViewBuilder
    private func chassisView(time: TimeInterval) -> some View {
        let monochromeMix: Double = (state.isInCall && state.isCallVideoVisible && state.wastelandColorVideo) ? 0.0 : 1.0
        let audioLevel = state.avatarState == .speaking ? state.speakerLevel : state.micLevel

        ZStack {
            // 1. Asymmetric Rugged Olive-Grey Pip-Boy 3000 Housing
            PipBoyChassisBody(
                isOnline: state.isOnline,
                isInCall: state.isInCall,
                audioLevel: audioLevel,
                crtOn: crtOn,
                palette: palette,
                time: time,
                reduceMotion: reduceMotion
            )
            .frame(width: 382, height: 266)
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)

            // 2. Main Layout Grid inside Chassis: Left Hardware Column + Center CRT + Right Dial/Switches
            HStack(spacing: 8) {
                // Left Hardware Column: Vacuum Tube, Geiger/Signal Meter, Quick Buttons
                VStack(spacing: 8) {
                    // Glowing Vacuum Tube Dome
                    PipBoyVacuumTube(
                        lit: crtOn && (state.isOnline || state.isInCall),
                        intensity: state.isInCall ? 0.65 + 0.35 * audioLevel : (state.isOnline ? 0.55 : 0.12)
                    )

                    // Analog Geiger / Signal Activity Needle Gauge
                    PipBoyAnalogMeter(
                        needleFraction: meterNeedle(time: time, audioLevel: audioLevel),
                        palette: palette
                    )

                    Spacer(minLength: 2)

                    // Physical Left Chassis Push Buttons (Settings & Minimize)
                    PipBoyPhysicalPushButton(
                        icon: "gearshape.fill",
                        label: "CFG",
                        isActive: false,
                        accent: palette.phosphor,
                        action: { actions.first(where: { $0.id == "settings" })?.action() }
                    )
                    .palToolTip(PalL10n.text("mac.action.settings"))

                    PipBoyPhysicalPushButton(
                        icon: "minus.rectangle.fill",
                        label: "MIN",
                        isActive: false,
                        accent: palette.phosphor,
                        action: { onHideToEdge?() }
                    )
                    .palToolTip(PalL10n.text("mac.action.hide_to_edge"))
                }
                .frame(width: 46)
                .padding(.vertical, 12)

                // Center Recessed CRT Monitor + Bottom Mechanical Tab Buttons
                VStack(spacing: 7) {
                    // Recessed CRT Screen Bezel
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(white: 0.05))
                            .frame(width: 238, height: 178)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [Color.black.opacity(0.85), Color(white: 0.38).opacity(0.45)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 2.5
                                    )
                            )

                        // CRT Screen Surface (procedural scanlines overlay so AppKit NSViewRepresentable avatar renders cleanly)
                        ZStack {
                            palette.backgroundTint

                            if crtOn {
                                crtScreenContent(time: time, audioLevel: audioLevel)
                                    .frame(width: 226, height: 166)
                                    .clipped()
                                    .scaleEffect(x: 1.0, y: max(0.02, crtPower))
                                    .opacity(Double(crtPower))
                            } else {
                                Color.black
                            }

                            // Non-destructive CRT phosphor scanlines & subtle vignette overlay
                            if crtOn {
                                Canvas { ctx, size in
                                    var y: CGFloat = 0
                                    while y < size.height {
                                        ctx.fill(
                                            Path(CGRect(x: 0, y: y, width: size.width, height: 1.0)),
                                            with: .color(Color.black.opacity(0.16))
                                        )
                                        y += 3.0
                                    }
                                    if !reduceMotion {
                                        let barY = CGFloat((time * 42.0).truncatingRemainder(dividingBy: Double(size.height + 28))) - 14
                                        ctx.fill(
                                            Path(CGRect(x: 0, y: barY, width: size.width, height: 12)),
                                            with: .color(palette.phosphor.opacity(0.07))
                                        )
                                    }
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: 226, height: 166)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        // Convex CRT Glass Reflection & Corner Vignette Overlay
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.14),
                                        Color.white.opacity(0.02),
                                        Color.clear,
                                        Color.black.opacity(0.28),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 226, height: 166)
                            .allowsHitTesting(false)
                    }

                    // 5 Mechanical Bottom Tab Buttons (STATUS, COMMS, DATA, AUDIO, SYSTEM)
                    HStack(spacing: 4) {
                        ForEach(WastelandTab.allCases) { tab in
                            PipBoyTabButton(
                                title: tab.title,
                                isSelected: selectedTab == tab,
                                phosphor: palette.phosphor,
                                action: {
                                    selectTab(tab)
                                }
                            )
                        }
                    }
                    .frame(width: 236)
                }

                // Right Hardware Column: Ribbed Scroll Wheel + Call & Mic Toggle Switches
                VStack(spacing: 9) {
                    // CRT Power Toggle Button
                    PipBoyPhysicalPushButton(
                        icon: "power",
                        label: "CRT",
                        isActive: crtOn,
                        accent: crtOn ? palette.phosphor : .orange,
                        action: toggleCRTPower
                    )
                    .palToolTip("Toggle CRT display")

                    // Ribbed Rotary Scroll Wheel (supports real trackpad/mouse wheel!)
                    PipBoyScrollWheel(
                        angleDegrees: dialAngleDegrees,
                        onStep: { delta in
                            let step = delta > 0 ? 1 : -1
                            let nextRaw = (selectedTab.rawValue + step + WastelandTab.allCases.count) % WastelandTab.allCases.count
                            if let nextTab = WastelandTab(rawValue: nextRaw) {
                                selectTab(nextTab, wheelStep: step)
                            }
                        }
                    )
                    .palToolTip("Scroll wheel: switch tabs")

                    // Physical Call Switch
                    PipBoyPhysicalPushButton(
                        icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                        label: state.isInCall ? "END" : "CALL",
                        isActive: state.isInCall,
                        accent: state.isInCall ? Color.red : palette.phosphor,
                        isDisabled: !state.isPaired,
                        action: { state.toggleCall() }
                    )
                    .palToolTip(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"))

                    // Physical Mic Mute Switch
                    PipBoyPhysicalPushButton(
                        icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                        label: "MIC",
                        isActive: state.isInCall && !state.isMuted,
                        accent: state.isMuted ? Color.red : palette.phosphor,
                        isDisabled: !state.isInCall,
                        action: { state.toggleMute() }
                    )
                    .palToolTip(state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"))
                }
                .frame(width: 48)
                .padding(.vertical, 10)
            }
            .padding(.horizontal, 16)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
    }

    @ViewBuilder
    private func crtScreenContent(time: TimeInterval, audioLevel: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Top Terminal Header Bar
            HStack(spacing: 4) {
                Text("ROBCO PIP-OS v3.0")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                Spacer()
                Text(selectedTab.title)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 4)
                    .background(palette.phosphor.opacity(0.22))
                Text(state.isOnline ? "LINK:OK" : "NO LINK")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
            }
            .foregroundColor(palette.phosphor)
            .padding(.horizontal, 6)
            .padding(.top, 4)

            Rectangle()
                .fill(palette.phosphor.opacity(0.65))
                .frame(height: 1)
                .padding(.horizontal, 6)

            // Tab Content
            switch selectedTab {
            case .status:
                statusTabView
            case .comms:
                commsTabView(time: time, audioLevel: audioLevel)
            case .data:
                dataTabView
            case .audio:
                audioTabView
            case .system:
                systemTabView
            }

            Spacer(minLength: 2)
        }
        .foregroundColor(palette.phosphor)
    }

    private var statusTabView: some View {
        HStack(spacing: 8) {
            // Live Muse Avatar inside circular CRT porthole
            ZStack {
                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: 104,
                    iconSize: 28,
                    accentColor: palette.phosphor
                )
                .overlay(
                    Circle()
                        .fill(palette.phosphor.opacity((state.isInCall && state.voiceCall.isVideoCall && state.wastelandColorVideo) ? 0.0 : 0.14))
                        .blendMode(.color)
                        .allowsHitTesting(false)
                )
                .overlay(
                    Circle()
                        .stroke(palette.phosphor.opacity(0.80), lineWidth: 1.4)
                        .allowsHitTesting(false)
                )
            }
            .frame(width: 108, height: 108)

            VStack(alignment: .leading, spacing: 4) {
                Text("UNIT: \(state.identity.displayName.prefix(12))")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                Text("STAT: \(state.statusBadge)")
                    .font(.system(size: 8, design: .monospaced))
                    .lineLimit(2)
                Text("VM: \(runtimeStateLabel)")
                    .font(.system(size: 8, design: .monospaced))
                Text("PAIR: \(state.isPaired ? "ACTIVE" : "NONE")")
                    .font(.system(size: 8, design: .monospaced))

                if state.isInCall && state.voiceCall.isVideoCall {
                    Button {
                        state.wastelandColorVideo.toggle()
                    } label: {
                        Text(state.wastelandColorVideo ? "[MONO CRT]" : "[COLOR CAM]")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .overlay(Rectangle().stroke(palette.phosphor, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }

    @ViewBuilder
    private func commsTabView(time: TimeInterval, audioLevel: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("CALL: \(state.isInCall ? "CONNECTED" : "STANDBY")")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                Spacer()
                if state.avatarState == .thinking || state.isConnectingOrSyncing {
                    let spinner = ["|", "/", "-", "\\"][Int(time * 8) % 4]
                    Text("PROC \(spinner)")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                }
            }

            // Live Phosphor Oscilloscope driven by real micLevel / speakerLevel
            Canvas { ctx, size in
                let midY = size.height * 0.5
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: midY))
                grid.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(grid, with: .color(palette.dimPhosphor.opacity(0.45)), lineWidth: 0.7)

                var wave = Path()
                let amp = state.isInCall ? (2.0 + audioLevel * (size.height * 0.42)) : 1.0
                let steps = 56
                for i in 0...steps {
                    let x = (CGFloat(i) / CGFloat(steps)) * size.width
                    let normX = Double(i) / Double(steps)
                    let env = Darwin.sin(normX * .pi)
                    let yOff = state.isInCall
                        ? Darwin.sin(normX * 18.0 + time * 14.0) * Darwin.cos(normX * 7.0 - time * 9.0) * Double(amp) * env
                        : 0.0
                    let pt = CGPoint(x: x, y: midY + CGFloat(yOff))
                    if i == 0 { wave.move(to: pt) } else { wave.addLine(to: pt) }
                }
                ctx.stroke(wave, with: .color(palette.phosphor), lineWidth: 1.4)
            }
            .frame(height: 52)
            .background(palette.dimPhosphor.opacity(0.10))
            .overlay(Rectangle().stroke(palette.phosphor.opacity(0.45), lineWidth: 0.8))

            // Real Call Controls inside Terminal
            HStack(spacing: 6) {
                terminalButton(state.isInCall ? "HANGUP" : "DIAL", disabled: !state.isPaired) {
                    state.toggleCall()
                }
                terminalButton(state.isMuted ? "MIC:OFF" : "MIC:ON", disabled: !state.isInCall) {
                    state.toggleMute()
                }
                terminalButton(state.isSpeakerMuted ? "SPK:OFF" : "SPK:ON", disabled: !state.isInCall) {
                    state.toggleSpeakerMute()
                }
            }

            if !state.voiceCall.reply.isEmpty {
                Text("> \(state.voiceCall.reply)")
                    .font(.system(size: 8, design: .monospaced))
                    .lineLimit(2)
            } else if !state.voiceCall.heard.isEmpty {
                Text("IN> \(state.voiceCall.heard)")
                    .font(.system(size: 8, design: .monospaced))
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 6)
    }

    private var dataTabView: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if state.visibleChatMessages.isEmpty {
                            Text("> NO RECENT PACKETS\n> TYPE BELOW OR DROP FILE")
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundColor(palette.dimPhosphor)
                        } else {
                            ForEach(state.visibleChatMessages.suffix(12)) { msg in
                                Text("\(msg.author == .user ? "USR" : "MUS")> \(msg.text)")
                                    .font(.system(size: 8, design: .monospaced))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .id(msg.id)
                            }
                        }
                        if state.chatIsThinking {
                            Text("MUS> ...")
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundColor(palette.dimPhosphor)
                        }
                        Color.clear.frame(height: 1).id("crt-chat-bottom")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 82)
                .onChange(of: state.visibleChatMessages.count) { _ in
                    proxy.scrollTo("crt-chat-bottom", anchor: .bottom)
                }
                .onChange(of: state.visibleChatMessages.last?.text) { _ in
                    proxy.scrollTo("crt-chat-bottom", anchor: .bottom)
                }
                .onAppear {
                    proxy.scrollTo("crt-chat-bottom", anchor: .bottom)
                }
            }

            HStack(spacing: 4) {
                terminalButton("+", disabled: !state.isPaired) {
                    state.pickFilesToSendToMuse()
                }
                Text(">")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                TextField("MSG...", text: $chatDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(palette.phosphor)
                    .focused($chatFieldFocused)
                    .onSubmit {
                        let trimmed = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, state.isPaired else { return }
                        chatDraft = ""
                        state.sendTextMessage(trimmed)
                    }
                terminalButton("TX", disabled: chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.isPaired) {
                    let trimmed = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, state.isPaired else { return }
                    chatDraft = ""
                    state.sendTextMessage(trimmed)
                }
                terminalButton("POP", disabled: !state.isPaired) {
                    state.toggleChatWindow()
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .overlay(Rectangle().stroke(palette.phosphor.opacity(0.60), lineWidth: 0.8))
            .onAppear {
                state.allowsKeyboardInput = true
                state.syncChatHistory()
            }
            .onDisappear {
                state.allowsKeyboardInput = false
            }
        }
        .padding(.horizontal, 6)
    }

    private var audioTabView: some View {
        VStack(alignment: .leading, spacing: 6) {
            audioBarRow(label: "MIC IN ", value: state.micLevel, muted: state.isMuted)
            audioBarRow(label: "SPK OUT", value: state.speakerLevel, muted: state.isSpeakerMuted)

            HStack(spacing: 6) {
                terminalButton("HEY MUSE: \(state.wakeWordEnabled ? "ON" : "OFF")") {
                    state.wakeWordEnabled.toggle()
                }
                terminalButton("DUPLEX: \(state.fullDuplexCalls ? "FULL" : "HALF")") {
                    state.fullDuplexCalls.toggle()
                }
            }
            terminalButton("MUSE GREETS: \(state.museGreetsFirst ? "YES" : "NO")") {
                state.museGreetsFirst.toggle()
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
    }

    private var systemTabView: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("CRT PALETTE:")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
            HStack(spacing: 5) {
                ForEach(WastelandCRTPalette.allCases) { pal in
                    terminalButton(pal == .green ? "GRN" : (pal == .amber ? "AMB" : "WHT"), selected: state.wastelandPalette == pal) {
                        state.wastelandPalette = pal
                    }
                }
            }

            HStack(spacing: 6) {
                Text("MIC:\(permTag(state.micPermission))")
                Text("CAM:\(permTag(state.cameraPermission))")
                Text("BLE:\(permTag(state.bluetoothPermission))")
            }
            .font(.system(size: 8, design: .monospaced))

            HStack(spacing: 6) {
                terminalButton("SETTINGS") {
                    actions.first(where: { $0.id == "settings" })?.action()
                }
                terminalButton("COLOR CAM: \(state.wastelandColorVideo ? "ON" : "OFF")") {
                    state.wastelandColorVideo.toggle()
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }

    private func audioBarRow(label: String, value: Double, muted: Bool) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
            HStack(spacing: 2) {
                ForEach(0..<14, id: \.self) { seg in
                    let lit = !muted && Double(seg) / 14.0 < value
                    Rectangle()
                        .fill(lit ? palette.phosphor : palette.dimPhosphor.opacity(0.25))
                        .frame(width: 7, height: 8)
                }
            }
            if muted {
                Text("MUTE")
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
            }
        }
    }

    private func terminalButton(_ title: String, selected: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundColor(disabled ? palette.dimPhosphor : (selected ? Color.black : palette.phosphor))
                .padding(.horizontal, 5)
                .padding(.vertical, 2.5)
                .background(selected ? palette.phosphor : Color.clear)
                .overlay(
                    Rectangle().stroke(disabled ? palette.dimPhosphor.opacity(0.4) : palette.phosphor.opacity(0.75), lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .palToolTip(title)
    }

    private func permTag(_ st: MacPermissionStatus) -> String {
        switch st {
        case .granted: return "OK"
        case .denied: return "NO"
        case .notDetermined: return "?"
        case .systemManaged: return "SYS"
        }
    }

    private var runtimeStateLabel: String {
        switch state.runtimeState {
        case .idle: return "IDLE"
        case .fetchingVM: return "VM_FETCH"
        case .connecting: return "LINKING"
        case .handshaking: return "NOISE_XX"
        case .registering: return "REG"
        case .registered: return "ONLINE"
        case .failed: return "FAULT"
        }
    }

    private func selectTab(_ tab: WastelandTab, wheelStep: Int = 1) {
        selectedTab = tab
        withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
            dialAngleDegrees += Double(wheelStep) * 36.0
        }
    }

    private func toggleCRTPower() {
        if crtOn {
            withAnimation(.easeIn(duration: reduceMotion ? 0.08 : 0.22)) {
                crtPower = 0.02
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.08 : 0.24)) {
                crtOn = false
            }
        } else {
            crtOn = true
            withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.36)) {
                crtPower = 1.0
            }
        }
    }

    private func meterNeedle(time: TimeInterval, audioLevel: Double) -> Double {
        if !crtOn { return 0.05 }
        if state.isInCall {
            return min(0.95, 0.22 + audioLevel * 0.72)
        }
        if state.isOnline {
            return reduceMotion ? 0.42 : (0.38 + 0.06 * Darwin.sin(time * 2.1))
        }
        return 0.10
    }

    private func triggerBootSequence() {
        bootLinesShown = 0
        for i in 1...4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.12) {
                bootLinesShown = i
            }
        }
    }

    private func sendTerminalChat() {
        let trimmed = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, state.isOnline else { return }
        chatDraft = ""
        state.sendQuickChat(trimmed)
    }
}

// MARK: - Pip-Boy 3000 Physical Hardware Subviews

private struct PipBoyChassisBody: View {
    let isOnline: Bool
    let isInCall: Bool
    let audioLevel: Double
    let crtOn: Bool
    let palette: WastelandCRTPalette
    let time: TimeInterval
    let reduceMotion: Bool

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height

            // Asymmetric Fallout 3 Pip-Boy 3000 silhouette (stepped left cuff shoulder + rounded main CRT bay + right dial bulge)
            var chassis = Path()
            chassis.move(to: CGPoint(x: 22, y: 14))
            chassis.addLine(to: CGPoint(x: 74, y: 14))
            chassis.addLine(to: CGPoint(x: 90, y: 4))
            chassis.addLine(to: CGPoint(x: w - 58, y: 4))
            chassis.addQuadCurve(to: CGPoint(x: w - 12, y: 36), control: CGPoint(x: w - 20, y: 4))
            chassis.addLine(to: CGPoint(x: w - 4, y: h - 38))
            chassis.addQuadCurve(to: CGPoint(x: w - 36, y: h - 6), control: CGPoint(x: w - 4, y: h - 8))
            chassis.addLine(to: CGPoint(x: 86, y: h - 6))
            chassis.addLine(to: CGPoint(x: 72, y: h - 16))
            chassis.addLine(to: CGPoint(x: 20, y: h - 16))
            chassis.addQuadCurve(to: CGPoint(x: 4, y: h - 34), control: CGPoint(x: 4, y: h - 16))
            chassis.addLine(to: CGPoint(x: 4, y: 32))
            chassis.addQuadCurve(to: CGPoint(x: 22, y: 14), control: CGPoint(x: 4, y: 14))
            chassis.closeSubpath()

            // Cast olive-grey-green metallic body fill
            ctx.fill(
                chassis,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.34, green: 0.37, blue: 0.31),
                        Color(red: 0.24, green: 0.27, blue: 0.22),
                        Color(red: 0.16, green: 0.18, blue: 0.15),
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: h)
                )
            )

            // Subtle weathered metallic bevel & top-left edge wear highlights
            ctx.stroke(
                chassis,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.62, green: 0.65, blue: 0.56).opacity(0.65),
                        Color.black.opacity(0.75),
                    ]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: h)
                ),
                lineWidth: 2.2
            )

            // Recessed center bezel frame line
            let bezelRect = CGRect(x: 70, y: 16, width: 248, height: h - 32)
            let bezelPath = Path(roundedRect: bezelRect, cornerRadius: 14)
            ctx.fill(bezelPath, with: .color(Color.black.opacity(0.22)))
            ctx.stroke(bezelPath, with: .color(Color.white.opacity(0.14)), lineWidth: 1.0)

            // Geiger / Speaker grille slots on top-left shoulder
            for i in 0..<5 {
                let slot = CGRect(x: 18, y: 132 + CGFloat(i) * 5.0, width: 32, height: 2.2)
                ctx.fill(Path(roundedRect: slot, cornerRadius: 1), with: .color(Color.black.opacity(0.68)))
            }

            // 6 Corner recessed screw heads
            let screws = [
                CGPoint(x: 16, y: 24), CGPoint(x: 16, y: h - 26),
                CGPoint(x: w - 68, y: 14), CGPoint(x: w - 18, y: 42),
                CGPoint(x: w - 18, y: h - 42), CGPoint(x: w - 68, y: h - 16),
            ]
            for sc in screws {
                ctx.fill(Path(ellipseIn: CGRect(x: sc.x - 4, y: sc.y - 4, width: 8, height: 8)), with: .color(Color(white: 0.16)))
                ctx.stroke(Path(ellipseIn: CGRect(x: sc.x - 4, y: sc.y - 4, width: 8, height: 8)), with: .color(Color.white.opacity(0.22)), lineWidth: 0.7)
                var slot = Path()
                slot.move(to: CGPoint(x: sc.x - 2.2, y: sc.y - 1.2))
                slot.addLine(to: CGPoint(x: sc.x + 2.2, y: sc.y + 1.2))
                ctx.stroke(slot, with: .color(Color.black.opacity(0.8)), lineWidth: 1.0)
            }
        }
        .overlay(
            Text("ROBCO IND. MODEL 3000")
                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                .foregroundColor(Color(red: 0.76, green: 0.78, blue: 0.68).opacity(0.55))
                .offset(x: 0, y: -124)
                .allowsHitTesting(false)
        )
    }
}

private struct PipBoyVacuumTube: View {
    let lit: Bool
    let intensity: Double

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(white: 0.08))
                .frame(width: 24, height: 34)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color(white: 0.42), lineWidth: 1.0)
                )

            // Glowing filament inside glass tube
            Capsule()
                .fill(
                    RadialGradient(
                        colors: [
                            lit ? Color(red: 1.0, green: 0.78, blue: 0.30) : Color(white: 0.25),
                            lit ? Color(red: 0.95, green: 0.40, blue: 0.10).opacity(0.6) : Color.clear,
                        ],
                        center: .center,
                        startRadius: 1,
                        endRadius: 12
                    )
                )
                .frame(width: 10, height: 20)
                .shadow(color: lit ? Color.orange.opacity(0.8 * intensity) : .clear, radius: 6)

            // Glass tube specular reflection
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.32), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 20, height: 30)
        }
    }
}

private struct PipBoyAnalogMeter: View {
    let needleFraction: Double
    let palette: WastelandCRTPalette

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(red: 0.11, green: 0.13, blue: 0.10))
                .frame(width: 38, height: 28)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color(white: 0.36), lineWidth: 1.0)
                )

            Canvas { ctx, size in
                let pivot = CGPoint(x: size.width * 0.5, y: size.height - 4)
                let r: CGFloat = 17
                var arc = Path()
                arc.addArc(center: pivot, radius: r, startAngle: .degrees(-145), endAngle: .degrees(-35), clockwise: false)
                ctx.stroke(arc, with: .color(palette.phosphor.opacity(0.65)), lineWidth: 1.1)

                let deg = -145.0 + 110.0 * min(1.0, max(0.0, needleFraction))
                let rad = deg * .pi / 180.0
                var needle = Path()
                needle.move(to: pivot)
                needle.addLine(to: CGPoint(x: pivot.x + Darwin.cos(rad) * r, y: pivot.y + Darwin.sin(rad) * r))
                ctx.stroke(needle, with: .color(Color(red: 1.0, green: 0.38, blue: 0.22)), lineWidth: 1.3)
            }
            .frame(width: 38, height: 28)
        }
    }
}

private struct PipBoyScrollWheel: View {
    let angleDegrees: Double
    let onStep: (CGFloat) -> Void

    @State private var hovering = false

    var body: some View {
        ZStack {
            // Wheel recess
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.70))
                .frame(width: 30, height: 58)

            // Knurled rotary drum
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: hovering ? 0.52 : 0.44), Color(white: 0.20), Color(white: 0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 24, height: 52)
                .overlay(
                    VStack(spacing: 3.5) {
                        ForEach(0..<8, id: \.self) { idx in
                            let phase = (Double(idx) + angleDegrees / 18.0).truncatingRemainder(dividingBy: 8.0)
                            Rectangle()
                                .fill(Color.black.opacity(0.55))
                                .frame(height: 1.6)
                                .offset(y: CGFloat(phase - phase))
                        }
                    }
                    .padding(.horizontal, 3)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(hovering ? 0.45 : 0.20), lineWidth: 0.9)
                )

            ScrollWheelCatcher(onScroll: onStep)
                .frame(width: 30, height: 58)
        }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture { onStep(1) }
        .onHover { hovering = $0 }
    }
}

private struct PipBoyTabButton: View {
    let title: String
    let isSelected: Bool
    let phosphor: Color
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .foregroundColor(isSelected ? phosphor : Color(white: hovering ? 0.92 : 0.72))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isSelected
                                    ? [Color(white: 0.18), Color(white: 0.10)]
                                    : [Color(white: hovering ? 0.34 : 0.28), Color(white: 0.18)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            isSelected ? phosphor.opacity(0.80) : Color.black.opacity(0.65),
                            lineWidth: 1.0
                        )
                )
                .offset(y: isSelected ? 1.5 : 0)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.94))
        .onHover { hovering = $0 }
    }
}

private struct PipBoyPhysicalPushButton: View {
    let icon: String
    let label: String
    let isActive: Bool
    let accent: Color
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1.5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: hovering ? 0.38 : 0.30), Color(white: 0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 22)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(
                                    (isActive ? accent : Color.white).opacity(hovering || isActive ? 0.65 : 0.22),
                                    lineWidth: 0.9
                                )
                        )
                        .shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)

                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(isDisabled ? Color.white.opacity(0.25) : (isActive ? accent : Color(white: 0.85)))
                }
                Text(label)
                    .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(white: 0.72))
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90))
        .disabled(isDisabled)
        .onHover { hovering = $0 }
    }
}
