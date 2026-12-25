import SwiftUI

enum PalMacLayout {
    static let panelSize = NSSize(width: 268, height: 268)
    /// Фиксированный диаметр внутреннего экрана аватара — одинаковый для всех скинов.
    static let avatarDiameter: CGFloat = 156

    /// Располагает отдельные кнопки (в безеле или снаружи корпуса) в верхней правой дуге
    /// (для ≤4 кнопок: 12–15 часов; для 5 кнопок: ~11:45–15:15, для 6: 11:30–15:30, для 7: 11–16).
    static func quadrantButtonAngle(
        index: Int,
        count: Int,
        startDegrees: Double? = nil,
        endDegrees: Double? = nil
    ) -> Double {
        let defaultStart: Double = count <= 4 ? -90.0 : (count == 5 ? -96.0 : (count == 6 ? -105.0 : -120.0))
        let defaultEnd: Double = count <= 4 ? 0.0 : (count == 5 ? 6.0 : (count == 6 ? 15.0 : 30.0))
        let start = startDegrees ?? defaultStart
        let end = endDegrees ?? defaultEnd
        guard count > 1 else { return (start + end) * 0.5 }
        let t = Double(index) / Double(count - 1)
        return start + (end - start) * t
    }
}

/// Единая модель функциональной кнопки гаджета — один источник истины для всех скинов.
/// Каждый скин сам подстраивает свою геометрию (сегменты, кнопки безеля, пушеры корпуса)
/// под количество и состав этих кнопок.
struct PalMacDialAction: Identifiable {
    let id: String
    let icon: String
    let help: String
    let iconColor: Color?
    let activeTint: Color?
    let action: () -> Void

    static func standardActions(
        state: PalMacState,
        onOpenSettings: @escaping () -> Void,
        onHide: @escaping () -> Void
    ) -> [PalMacDialAction] {
        let greenOn = Color(red: 0.18, green: 0.80, blue: 0.42)
        let redOff = Color(red: 0.96, green: 0.28, blue: 0.26)
        let wakeAvailable = state.wakeWordEnabled && !state.isMuted
        let blueWake = Color(red: 0.16, green: 0.58, blue: 1.0)
        return [
            PalMacDialAction(
                id: "settings",
                icon: "gearshape",
                help: PalL10n.text("mac.action.settings"),
                iconColor: nil,
                activeTint: nil,
                action: onOpenSettings
            ),
            PalMacDialAction(
                id: "call",
                icon: state.isInCall ? "phone.down.fill" : "phone.fill",
                help: state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call"),
                iconColor: state.isInCall ? redOff : greenOn,
                activeTint: state.isInCall ? redOff : nil,
                action: state.toggleCall
            ),
            PalMacDialAction(
                id: "mute",
                icon: state.isMuted ? "mic.slash.fill" : "mic.fill",
                help: state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute"),
                iconColor: state.isMuted ? redOff : greenOn,
                activeTint: state.isMuted ? redOff : nil,
                action: { state.toggleMute() }
            ),
            PalMacDialAction(
                id: "speaker",
                icon: state.isSpeakerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                help: state.isSpeakerMuted ? PalL10n.text("mac.menu.unmute_speaker") : PalL10n.text("mac.menu.mute_speaker"),
                iconColor: state.isSpeakerMuted ? redOff : greenOn,
                activeTint: state.isSpeakerMuted ? redOff : nil,
                action: { state.toggleSpeakerMute() }
            ),
            PalMacDialAction(
                id: "wakeword",
                icon: "waveform",
                help: state.wakeWordEnabled ? PalL10n.text("mac.action.hey_muse_off") : PalL10n.text("mac.action.hey_muse_on"),
                iconColor: wakeAvailable ? blueWake : redOff,
                activeTint: wakeAvailable ? blueWake : nil,
                action: { state.wakeWordEnabled.toggle() }
            ),
            PalMacDialAction(
                id: "chat",
                icon: "keyboard",
                help: state.isChatOpen ? PalL10n.text("mac.action.close_chat") : PalL10n.text("mac.action.open_chat"),
                iconColor: state.isChatOpen ? blueWake : nil,
                activeTint: state.isChatOpen ? blueWake : nil,
                action: { state.toggleChatWindow() }
            ),
            PalMacDialAction(
                id: "captions",
                icon: state.callCaptionsEnabled ? "captions.bubble.fill" : "captions.bubble",
                help: PalL10n.text(state.callCaptionsEnabled ? "cc.disable" : "cc.enable"),
                iconColor: state.callCaptionsEnabled ? blueWake : nil,
                activeTint: state.callCaptionsEnabled ? blueWake : nil,
                action: { state.callCaptionsEnabled.toggle() }
            ),
        ]
    }
}

private struct PalMacAvatarTapKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var palMacAvatarTap: (() -> Void)? {
        get { self[PalMacAvatarTapKey.self] }
        set { self[PalMacAvatarTapKey.self] = newValue }
    }
}

enum PalMacSkin: String, CaseIterable, Identifiable {
    case circuitGlass = "circuit_glass"
    case segmentedGlass = "segmented_glass"
    case stopwatch = "stopwatch"
    case ceramic = "ceramic"
    case eclipse = "eclipse"
    case unibodySilver = "unibody_silver"
    case unibodySpaceBlack = "unibody_space_black"
    case unibodyStarlight = "unibody_starlight"
    case petal = "petal"
    case aperture = "aperture"
    case floating = "floating"
    case floatingSquare = "floating_square"
    case ancientDial = "ancient_dial"
    case personalityCore = "personality_core"
    case arcReactor = "arc_reactor"
    case companionBall = "companion_ball"
    case wastelandTerminal = "wasteland_terminal"
    case federationCommunicator = "federation_communicator"
    case medicalTricorder = "medical_tricorder"
    case macintosh1984 = "macintosh_1984"
    case ipodClassic = "ipod_classic"
    case gameBoyClassic = "game_boy_classic"

    var id: String { rawValue }

    var baseCanvasSize: NSSize {
        switch self {
        case .ancientDial: return NSSize(width: 344, height: 344)
        case .personalityCore: return NSSize(width: 326, height: 312)
        case .arcReactor: return NSSize(width: 314, height: 314)
        case .companionBall: return NSSize(width: 296, height: 332)
        case .wastelandTerminal: return NSSize(width: 404, height: 296)
        case .federationCommunicator: return NSSize(width: 256, height: 448)
        case .medicalTricorder: return NSSize(width: 266, height: 448)
        case .macintosh1984: return NSSize(width: 300, height: 352)
        case .ipodClassic: return NSSize(width: 256, height: 432)
        case .gameBoyClassic: return NSSize(width: 300, height: 472)
        default: return PalMacLayout.panelSize
        }
    }

    var isCircularHitRegion: Bool {
        switch self {
        case .floatingSquare, .wastelandTerminal, .federationCommunicator, .medicalTricorder,
             .macintosh1984, .ipodClassic, .gameBoyClassic:
            return false
        default:
            return true
        }
    }

    var topEdgeOverflow: CGFloat {
        switch self {
        case .wastelandTerminal, .federationCommunicator, .medicalTricorder:
            return 10
        default:
            return 18
        }
    }

    var title: String {
        switch self {
        case .circuitGlass: return "Transparent Edition"
        case .segmentedGlass: return "Liquid Glass"
        case .stopwatch: return "Apple Watch"
        case .ceramic: return "Ceramic"
        case .eclipse: return "Eclipse"
        case .unibodySilver: return "Unibody · Silver"
        case .unibodySpaceBlack: return "Unibody · Space Black"
        case .unibodyStarlight: return "Unibody · Starlight"
        case .petal: return "Petal"
        case .aperture: return "Aperture"
        case .floating: return "Floating"
        case .floatingSquare: return "Floating Square"
        case .ancientDial: return "Ancient Dial"
        case .personalityCore: return "Personality Core"
        case .arcReactor: return "Arc Reactor"
        case .companionBall: return "Companion Ball"
        case .wastelandTerminal: return "Wasteland Terminal"
        case .federationCommunicator: return "Federation Communicator"
        case .medicalTricorder: return "Medical Tricorder"
        case .macintosh1984: return "Macintosh 1984"
        case .ipodClassic: return "iPod Classic"
        case .gameBoyClassic: return "Game Boy Classic"
        }
    }

    var icon: String {
        switch self {
        case .circuitGlass: return "circle.dashed.inset.filled"
        case .segmentedGlass: return "circle.grid.cross"
        case .stopwatch: return "applewatch"
        case .ceramic: return "circle.inset.filled"
        case .eclipse: return "moon.circle.fill"
        case .unibodySilver: return "macmini"
        case .unibodySpaceBlack: return "macmini.fill"
        case .unibodyStarlight: return "laptopcomputer"
        case .petal: return "camera.macro"
        case .aperture: return "camera.aperture"
        case .floating: return "visionpro"
        case .floatingSquare: return "square.grid.2x2"
        case .ancientDial: return "sun.max.circle.fill"
        case .personalityCore: return "eye.circle.fill"
        case .arcReactor: return "bolt.ring.closed"
        case .companionBall: return "circle.bottomhalf.filled"
        case .wastelandTerminal: return "tv.inset.filled"
        case .federationCommunicator: return "flipphone"
        case .medicalTricorder: return "cross.case.fill"
        case .macintosh1984: return "desktopcomputer"
        case .ipodClassic: return "ipod"
        case .gameBoyClassic: return "gamecontroller.fill"
        }
    }

    /// Единый контракт оформления компактного чата для скина — один источник истины
    /// (как `PalMacLayout.avatarDiameter` и `PalMacDialAction`). Любой новый скин обязан вернуть свой `PalMacChatTheme`.
    func chatTheme(state: PalMacState) -> PalMacChatTheme {
        switch self {
        case .circuitGlass:
            return PalMacChatTheme(
                accent: Color(red: 0.16, green: 0.86, blue: 0.66),
                headerTint: Color(red: 0.04, green: 0.16, blue: 0.13).opacity(0.46),
                surfaceTint: Color(red: 0.04, green: 0.14, blue: 0.11).opacity(0.18),
                prefersLightHeaderContent: true
            )
        case .segmentedGlass:
            return PalMacChatTheme(
                accent: Color(red: 0.22, green: 0.64, blue: 1.0),
                headerTint: Color(red: 0.12, green: 0.32, blue: 0.58).opacity(0.22)
            )
        case .stopwatch:
            return PalMacChatTheme(
                accent: Color(red: 0.98, green: 0.54, blue: 0.14),
                headerTint: Color(red: 0.14, green: 0.15, blue: 0.18).opacity(0.56),
                surfaceTint: Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.14),
                prefersLightHeaderContent: true
            )
        case .ceramic:
            return PalMacChatTheme(
                accent: Color(red: 0.68, green: 0.72, blue: 0.80),
                headerTint: Color.white.opacity(0.22),
                surfaceTint: Color.white.opacity(0.12)
            )
        case .eclipse:
            return PalMacChatTheme(
                accent: Color(red: 0.58, green: 0.54, blue: 0.98),
                headerTint: Color.black.opacity(0.62),
                surfaceTint: Color.black.opacity(0.28),
                prefersLightHeaderContent: true
            )
        case .unibodySilver:
            return PalMacChatTheme(
                accent: Color(red: 0.64, green: 0.70, blue: 0.78),
                headerTint: Color(white: 0.75).opacity(0.20)
            )
        case .unibodySpaceBlack:
            return PalMacChatTheme(
                accent: Color(red: 0.44, green: 0.56, blue: 0.72),
                headerTint: Color.black.opacity(0.56),
                surfaceTint: Color.black.opacity(0.20),
                prefersLightHeaderContent: true
            )
        case .unibodyStarlight:
            return PalMacChatTheme(
                accent: Color(red: 0.88, green: 0.75, blue: 0.52),
                headerTint: Color(red: 0.28, green: 0.22, blue: 0.13).opacity(0.26),
                surfaceTint: Color(red: 0.20, green: 0.16, blue: 0.10).opacity(0.10)
            )
        case .petal:
            return PalMacChatTheme(
                accent: Color(red: 0.96, green: 0.42, blue: 0.62),
                headerTint: Color(red: 0.42, green: 0.12, blue: 0.24).opacity(0.26)
            )
        case .aperture:
            return PalMacChatTheme(
                accent: Color(red: 0.34, green: 0.58, blue: 1.0),
                headerTint: Color(red: 0.08, green: 0.10, blue: 0.16).opacity(0.56),
                surfaceTint: Color.black.opacity(0.16),
                prefersLightHeaderContent: true
            )
        case .floating:
            return PalMacChatTheme(
                accent: Color(red: 0.26, green: 0.82, blue: 1.0),
                headerTint: Color(red: 0.08, green: 0.24, blue: 0.34).opacity(0.22)
            )
        case .floatingSquare:
            return PalMacChatTheme(
                accent: Color(red: 0.26, green: 0.82, blue: 1.0),
                headerTint: Color(red: 0.08, green: 0.24, blue: 0.34).opacity(0.22),
                cornerRadius: 14
            )
        case .ancientDial:
            return PalMacChatTheme(
                accent: Color(red: 0.98, green: 0.48, blue: 0.16),
                headerTint: Color(red: 0.20, green: 0.11, blue: 0.05).opacity(0.64),
                surfaceTint: Color(red: 0.16, green: 0.09, blue: 0.04).opacity(0.24),
                cornerRadius: 18,
                prefersLightHeaderContent: true
            )
        case .personalityCore:
            return PalMacChatTheme(
                accent: Color(red: 0.20, green: 0.70, blue: 1.0),
                headerTint: Color(red: 0.12, green: 0.16, blue: 0.22).opacity(0.46),
                surfaceTint: Color.white.opacity(0.08),
                prefersLightHeaderContent: true
            )
        case .arcReactor:
            return PalMacChatTheme(
                accent: Color(red: 0.36, green: 0.88, blue: 1.0),
                headerTint: Color(red: 0.05, green: 0.14, blue: 0.22).opacity(0.62),
                surfaceTint: Color(red: 0.04, green: 0.10, blue: 0.16).opacity(0.24),
                prefersLightHeaderContent: true
            )
        case .companionBall:
            let ballAccent: Color = {
                switch state.companionBallVariant {
                case .classic: return Color(red: 0.92, green: 0.20, blue: 0.20)
                case .great: return Color(red: 0.18, green: 0.52, blue: 0.96)
                case .ultra: return Color(red: 0.96, green: 0.76, blue: 0.16)
                case .premier: return Color(red: 0.90, green: 0.24, blue: 0.24)
                case .luxury: return Color(red: 0.90, green: 0.72, blue: 0.26)
                case .master: return Color(red: 0.64, green: 0.28, blue: 0.92)
                }
            }()
            return PalMacChatTheme(
                accent: ballAccent,
                headerTint: ballAccent.opacity(0.28),
                surfaceTint: Color.black.opacity(0.10)
            )
        case .wastelandTerminal:
            return PalMacChatTheme(
                accent: state.wastelandPalette.phosphor,
                headerTint: Color.black.opacity(0.72),
                surfaceTint: Color.black.opacity(0.38),
                cornerRadius: 14,
                fontDesign: .monospaced,
                prefersLightHeaderContent: true
            )
        case .federationCommunicator:
            return PalMacChatTheme(
                accent: Color(red: 0.96, green: 0.76, blue: 0.20),
                headerTint: Color.black.opacity(0.76),
                surfaceTint: Color(red: 0.06, green: 0.05, blue: 0.03).opacity(0.32),
                cornerRadius: 18,
                prefersLightHeaderContent: true
            )
        case .medicalTricorder:
            return PalMacChatTheme(
                accent: Color(red: 0.16, green: 0.88, blue: 0.94),
                headerTint: Color(red: 0.05, green: 0.12, blue: 0.15).opacity(0.66),
                surfaceTint: Color(red: 0.04, green: 0.10, blue: 0.12).opacity(0.24),
                cornerRadius: 18,
                prefersLightHeaderContent: true
            )
        case .macintosh1984:
            return PalMacChatTheme(
                accent: Color(red: 0.45, green: 0.36, blue: 0.22),
                headerTint: Color(red: 0.87, green: 0.82, blue: 0.72).opacity(0.85),
                surfaceTint: Color(red: 0.94, green: 0.90, blue: 0.82).opacity(0.55),
                cornerRadius: 10
            )
        case .ipodClassic:
            return PalMacChatTheme(
                accent: Color(red: 0.20, green: 0.45, blue: 0.85),
                headerTint: Color(white: 0.93).opacity(0.85),
                surfaceTint: Color(white: 0.97).opacity(0.55),
                cornerRadius: 10
            )
        case .gameBoyClassic:
            return PalMacChatTheme(
                accent: Color(red: 0.55, green: 0.12, blue: 0.30),
                headerTint: Color(red: 0.32, green: 0.32, blue: 0.36).opacity(0.80),
                surfaceTint: Color(red: 0.55, green: 0.62, blue: 0.48).opacity(0.30),
                cornerRadius: 8,
                prefersLightHeaderContent: true
            )
        }
    }
}

/// Единая модель темы компактного чата, привязанная к контракту скина `PalMacSkin`.
struct PalMacChatTheme {
    let accent: Color
    var headerTint: Color = .clear
    var surfaceTint: Color = .clear
    var cornerRadius: CGFloat = 22
    var fontDesign: Font.Design = .default
    var stripHeight: CGFloat = 3.5
    var prefersLightHeaderContent: Bool = false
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
        let actions = PalMacDialAction.standardActions(
            state: state,
            onOpenSettings: onOpenSettings,
            onHide: onHide
        )
        Group {
            switch state.selectedSkin {
            case .circuitGlass:
                CircuitGlassDialView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .segmentedGlass:
                SegmentedLiquidGlassView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .stopwatch:
                StopwatchCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .ceramic:
                CeramicCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .eclipse:
                EclipseCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .unibodySilver:
                UnibodyCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted,
                    finish: .silver
                )
            case .unibodySpaceBlack:
                UnibodyCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted,
                    finish: .spaceBlack
                )
            case .unibodyStarlight:
                UnibodyCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted,
                    finish: .starlight
                )
            case .petal:
                PetalCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .aperture:
                ApertureCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .floating:
                FloatingCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .floatingSquare:
                FloatingSquareCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .ancientDial:
                AncientDialCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .personalityCore:
                PersonalityCoreCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .arcReactor:
                ArcReactorCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .companionBall:
                CompanionBallCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .wastelandTerminal:
                WastelandTerminalCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .federationCommunicator:
                FederationCommunicatorCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .medicalTricorder:
                MedicalTricorderCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .macintosh1984:
                Macintosh1984CharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .ipodClassic:
                IPodClassicCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            case .gameBoyClassic:
                GameBoyClassicCharmView(
                    state: state,
                    actions: actions,
                    isHovered: isHovered,
                    isDropTargeted: isDropTargeted
                )
            }
        }
        .frame(
            width: state.selectedSkin.baseCanvasSize.width,
            height: state.selectedSkin.baseCanvasSize.height
        )
        .overlay(alignment: .bottomLeading) {
            // These four skins draw their own controls instead of iterating over the dial.
            if [.ancientDial, .wastelandTerminal, .federationCommunicator, .medicalTricorder].contains(state.selectedSkin),
               let cc = actions.first(where: { $0.id == "captions" }) {
                SmokedBezelButton(icon: cc.icon, iconColor: cc.iconColor, activeTint: cc.activeTint, help: cc.help, action: cc.action)
                    .help(cc.help)
                    .accessibilityLabel(Text(cc.help))
                    .padding(state.selectedSkin == .ancientDial ? 59 : 14)
            }
        }
        .scaleEffect(state.skinScale)
        .frame(
            width: state.selectedSkin.baseCanvasSize.width * state.skinScale,
            height: state.selectedSkin.baseCanvasSize.height * state.skinScale
        )
        .environment(\.palMacAvatarTap, onHide)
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
        .charmBodyHover(
            size: CGSize(
                width: state.selectedSkin.baseCanvasSize.width * state.skinScale,
                height: state.selectedSkin.baseCanvasSize.height * state.skinScale
            ),
            circular: state.selectedSkin.isCircularHitRegion,
            padding: 14 * state.skinScale,
            isHovered: $isHovered
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            state.acceptDroppedProviders(providers)
        }
        .contextMenu {
            Button(state.isInCall ? PalL10n.text("mac.action.end_call") : PalL10n.text("mac.action.start_call")) {
                state.toggleCall()
            }
            if state.isInCall {
                Button(state.isMuted ? PalL10n.text("mac.action.unmute") : PalL10n.text("mac.action.mute")) {
                    state.toggleMute()
                }
                Button(state.isSpeakerMuted ? PalL10n.text("mac.menu.unmute_speaker") : PalL10n.text("mac.menu.mute_speaker")) {
                    state.toggleSpeakerMute()
                }
                if state.voiceCall.isVideoCall {
                    Button(state.isVideoHidden ? PalL10n.text("mac.menu.show_video") : PalL10n.text("mac.menu.hide_video")) {
                        state.toggleVideoHidden()
                    }
                }
            }
            Button(PalL10n.text(state.callCaptionsEnabled ? "cc.disable" : "cc.enable")) {
                state.callCaptionsEnabled.toggle()
            }
            Button(PalL10n.text(state.isChatOpen ? "mac.action.close_chat" : "mac.action.open_chat")) {
                state.toggleChatWindow()
            }
            if let lastFile = state.lastSavedDownloadURL {
                Divider()
                Button(PalL10n.format("mac.menu.show_in_downloads", lastFile.lastPathComponent)) {
                    state.openLastSavedDownload()
                }
            }
            Menu(PalL10n.text("mac.menu.skin")) {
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
            Menu(PalL10n.text("mac.menu.scale")) {
                ForEach([0.75, 0.85, 1.0, 1.15, 1.25], id: \.self) { scaleVal in
                    Button {
                        state.skinScale = scaleVal
                    } label: {
                        let pct = "\(Int(round(scaleVal * 100)))%"
                        if abs(state.skinScale - scaleVal) < 0.02 {
                            Label(pct, systemImage: "checkmark")
                        } else {
                            Text(pct)
                        }
                    }
                }
            }
            if state.selectedSkin == .companionBall {
                Menu(PalL10n.text("mac.ball.variant")) {
                    ForEach(CompanionBallVariant.allCases) { v in
                        Button {
                            state.companionBallVariant = v
                        } label: {
                            if state.companionBallVariant == v {
                                Label(v.title, systemImage: "checkmark")
                            } else {
                                Text(v.title)
                            }
                        }
                    }
                }
                Toggle(PalL10n.text("mac.ball.auto_close"), isOn: $state.companionBallAutoClose)
            } else if state.selectedSkin == .wastelandTerminal {
                Menu(PalL10n.text("mac.crt.palette")) {
                    ForEach(WastelandCRTPalette.allCases) { pal in
                        Button {
                            state.wastelandPalette = pal
                        } label: {
                            if state.wastelandPalette == pal {
                                Label(pal.title, systemImage: "checkmark")
                            } else {
                                Text(pal.title)
                            }
                        }
                    }
                }
                Toggle(PalL10n.text("mac.crt.color_video"), isOn: $state.wastelandColorVideo)
            } else if state.selectedSkin == .federationCommunicator {
                Toggle(PalL10n.text("mac.comm.sounds"), isOn: $state.communicatorSoundsEnabled)
                Toggle(PalL10n.text("mac.comm.auto_open"), isOn: $state.communicatorAutoOpenOnCall)
            } else if state.selectedSkin == .medicalTricorder {
                Button(state.tricorderScannerDetached ? PalL10n.text("mac.tricorder.dock") : PalL10n.text("mac.tricorder.detach")) {
                    state.tricorderScannerDetached.toggle()
                }
                if state.tricorderScannerDetached {
                    Toggle(PalL10n.text("mac.tricorder.hide_main"), isOn: $state.tricorderMainBodyHidden)
                }
                Toggle(PalL10n.text("mac.comm.sounds"), isOn: $state.tricorderSoundsEnabled)
            }
            Divider()
            Toggle(PalL10n.text("mac.menu.always_on_top"), isOn: $state.isAlwaysOnTop)
            Button(state.showMenuBarIcon ? PalL10n.text("mac.menu.hide_menubar_icon") : PalL10n.text("mac.menu.show_menubar_icon"), action: onToggleMenuBar)
            Button(PalL10n.text("mac.action.settings_ellipsis"), action: onOpenSettings)
            Divider()
            Button(PalL10n.text("mac.menu.hide"), action: onHide)
            Button(PalL10n.text("mac.menu.quit_app"), action: onQuit)
        }
    }
}

// MARK: - Shared Tactile & Glass Helpers

struct TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .brightness(configuration.isPressed ? -0.04 : 0.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Единый нативный AppKit tooltip для кольцевых/полярных сегментов (Floating/LiquidGlass,
/// GlassPetal и любых будущих дуговых скинов), где SwiftUI `.help()` ломается из-за
/// перекрывающихся прямоугольных 240×240 рамок в ZStack.
final class PalNativeToolTip {
    static let shared = PalNativeToolTip()
    private var panel: NSPanel?
    private var label: NSTextField?
    private var showWork: DispatchWorkItem?
    private var activeText: String?

    private init() {}

    func show(_ text: String, delay: TimeInterval = 0.18) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { hide(); return }
        if activeText == trimmed, panel?.isVisible == true { return }
        showWork?.cancel()
        activeText = trimmed
        let work = DispatchWorkItem { [weak self] in
            self?.presentNow(trimmed)
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hide() {
        showWork?.cancel()
        showWork = nil
        activeText = nil
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> (NSPanel, NSTextField) {
        if let panel, let label { return (panel, label) }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 22),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .popUpMenu
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
        box.layer?.cornerRadius = 5
        box.layer?.borderWidth = 0.6
        box.layer?.borderColor = NSColor.separatorColor.cgColor

        let tf = NSTextField(labelWithString: "")
        tf.font = .systemFont(ofSize: 11, weight: .regular)
        tf.textColor = .labelColor
        tf.lineBreakMode = .byTruncatingTail
        tf.frame = NSRect(x: 8, y: 3, width: 100, height: 16)
        box.addSubview(tf)
        p.contentView = box

        self.panel = p
        self.label = tf
        return (p, tf)
    }

    private func presentNow(_ text: String) {
        let (p, tf) = ensurePanel()
        tf.stringValue = text
        tf.sizeToFit()
        let w = ceil(tf.frame.width) + 16
        let h = ceil(tf.frame.height) + 6
        tf.frame = NSRect(x: 8, y: 3, width: tf.frame.width, height: tf.frame.height)
        p.contentView?.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x + 12, y: mouse.y - h - 16)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let vf = screen.visibleFrame
            if origin.x + w > vf.maxX - 4 { origin.x = vf.maxX - w - 4 }
            if origin.x < vf.minX + 4 { origin.x = vf.minX + 4 }
            if origin.y < vf.minY + 4 { origin.y = mouse.y + 18 }
        }
        p.setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)
        p.orderFrontRegardless()
    }
}

/// Контракт для авторов скинов:
/// - На любом органе управления скина используйте `.palToolTip(action.help)` (ДО `.offset(...)`):
///   он показывает единый системный AppKit-тултип (`PalNativeToolTip`, работает даже в неактивном
///   `.nonactivatingPanel` и через `0.18 сек`) и дублирует `.help(text)` для VoiceOver.
/// - Для дуговых/полярных сегментов с общим frame в ZStack: передавайте `tooltips: actions.map(\.help)`
///   в `.ringSegmentHover(...)`.
struct PalToolTipModifier: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside {
                    PalNativeToolTip.shared.show(text)
                } else {
                    PalNativeToolTip.shared.hide()
                }
            }
            .onDisappear {
                PalNativeToolTip.shared.hide()
            }
            .help(text)
    }
}

extension View {
    func palToolTip(_ text: String) -> some View {
        modifier(PalToolTipModifier(text: text))
    }

    /// Точный полярный hover для кольцевых сегментов/лепестков (решает баг macOS SwiftUI,
    /// где `.onHover` и `.palToolTip()` используют прямоугольный frame и последний сегмент перехватывает всё).
    @ViewBuilder
    func ringSegmentHover(
        size: CGFloat,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        count: Int,
        hoveredIndex: Binding<Int?>,
        tooltips: [String] = []
    ) -> some View {
        if #available(macOS 13.0, *) {
            self.onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    let dx = pt.x - size * 0.5
                    let dy = pt.y - size * 0.5
                    let r = hypot(dx, dy)
                    guard r >= innerRadius && r <= outerRadius + 6, count > 0 else {
                        if hoveredIndex.wrappedValue != nil {
                            hoveredIndex.wrappedValue = nil
                            if !tooltips.isEmpty { PalNativeToolTip.shared.hide() }
                        }
                        return
                    }
                    let step = 360.0 / Double(count)
                    let deg = atan2(Double(dy), Double(dx)) * 180.0 / .pi
                    var shifted = (deg - (-90.0 - step * 0.5)).truncatingRemainder(dividingBy: 360.0)
                    if shifted < 0 { shifted += 360.0 }
                    let idx = Int(shifted / step) % count
                    if hoveredIndex.wrappedValue != idx {
                        hoveredIndex.wrappedValue = idx
                        if idx < tooltips.count {
                            PalNativeToolTip.shared.show(tooltips[idx])
                        }
                    }
                case .ended:
                    if hoveredIndex.wrappedValue != nil { hoveredIndex.wrappedValue = nil }
                    if !tooltips.isEmpty { PalNativeToolTip.shared.hide() }
                }
            }
            .onDisappear {
                if !tooltips.isEmpty { PalNativeToolTip.shared.hide() }
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func charmBodyHover(size: CGSize, circular: Bool, padding: CGFloat, isHovered: Binding<Bool>) -> some View {
        if #available(macOS 13.0, *), circular {
            self.onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    let dx = pt.x - size.width * 0.5
                    let dy = pt.y - size.height * 0.5
                    let maxR = min(size.width, size.height) * 0.5 - padding
                    let inside = (dx * dx + dy * dy) <= maxR * maxR
                    if isHovered.wrappedValue != inside {
                        withAnimation(.easeInOut(duration: 0.16)) { isHovered.wrappedValue = inside }
                    }
                case .ended:
                    if isHovered.wrappedValue {
                        withAnimation(.easeInOut(duration: 0.16)) { isHovered.wrappedValue = false }
                    }
                }
            }
        } else {
            self.onHover { hovering in
                withAnimation(.easeInOut(duration: 0.16)) { isHovered.wrappedValue = hovering }
            }
        }
    }

    @ViewBuilder
    func nativeLiquidGlass<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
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
        #else
        self
            .background(shape.fill(.ultraThinMaterial))
            .overlay(shape.fill(tint ?? Color.clear))
        #endif
    }
}

// MARK: - Skin 1: Transparent Edition — Smoked Glass

private struct CircuitGlassDialView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @State private var activityPulse = false

    private var statusRingColor: Color {
        if isDropTargeted { return .white }
        if state.isOnline { return Color(red: 0.18, green: 0.84, blue: 0.44) }
        if state.isConnectingOrSyncing { return Color.white.opacity(0.75) }
        return Color.white.opacity(0.35)
    }

    var body: some View {
        ZStack {
            // Outer smoked glass bezel adapting to desktop wallpaper (surrounding fixed 156pt avatar)
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 232, height: 232)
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
                    // Fine precision knurling along outer rim
                    ForEach(0..<120, id: \.self) { tick in
                        Rectangle()
                            .fill(Color.white.opacity(tick % 2 == 0 ? 0.24 : 0.08))
                            .frame(width: 0.9, height: 3.2)
                            .offset(y: -114.4)
                            .rotationEffect(.degrees(Double(tick) * 3.0))
                    }
                )
                .overlay(
                    // Realistic layered electronics & PCB visible beneath smoked glass
                    SmokedGlassInternalCanvas()
                        .frame(width: 226, height: 226)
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
                            lineWidth: 35
                        )
                        .frame(width: 230, height: 230)
                )
                .overlay(
                    // Natural inner-edge bezel darkening
                    Circle()
                        .stroke(Color.black.opacity(0.42), lineWidth: 5)
                        .blur(radius: 3.5)
                        .frame(width: PalMacLayout.avatarDiameter + 4, height: PalMacLayout.avatarDiameter + 4)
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
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)

            // Central display with fixed diameter (156pt) and refined glass rim
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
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
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                    .allowsHitTesting(false)

                // Delicate animated inner status ring (connection / voice activity)
                Circle()
                    .strokeBorder(
                        statusRingColor.opacity(
                            isDropTargeted ? 0.95 : (state.isInCall ? (activityPulse ? 0.85 : 0.45) : 0.42)
                        ),
                        lineWidth: isDropTargeted ? 2.2 : (state.isInCall ? 1.5 : 1.0)
                    )
                    .frame(width: PalMacLayout.avatarDiameter + 1, height: PalMacLayout.avatarDiameter + 1)
                    .animation(.easeInOut(duration: 1.2), value: activityPulse)
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.white.opacity(0.95))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.42))))
                        .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.6))
                        .offset(y: 46)
                }
            }

            // Functional buttons concentrated in the 12–15 o'clock quadrant (radius 95)
            let count = max(1, actions.count)
            let buttonRadius: CGFloat = PalMacLayout.avatarDiameter * 0.5 + 17.0
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = PalMacLayout.quadrantButtonAngle(index: index, count: count)
                let rad = deg * .pi / 180.0
                SmokedBezelButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    help: item.help,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(x: Darwin.cos(rad) * buttonRadius, y: Darwin.sin(rad) * buttonRadius)
            }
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
    let iconColor: Color?
    let activeTint: Color?
    var help: String = ""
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
                                activeTint.map { $0.opacity(hovering ? 0.26 : 0.18) }
                                    ?? Color.white.opacity(hovering ? 0.16 : 0.08)
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        (activeTint ?? Color.white).opacity(hovering ? 0.70 : 0.45),
                                        Color.white.opacity(0.10)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                    )
                    .frame(width: 26, height: 26)
                    .shadow(color: Color.black.opacity(0.24), radius: 3, y: 1)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(iconColor ?? Color.white.opacity(hovering ? 0.96 : 0.80))
            }
            .scaleEffect(hovering ? 1.07 : 1.0)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.91))
        .onHover { hovering = $0 }
    }
}

/// Реалистичная внутренняя электроника под дымчатым стеклом в эстетике Muse Charm:
/// многослойная графитовая плата, асимметричные дорожки с 45°-изгибами, QFN-чипы,
/// SMD-элементы, переходные отверстия (vias) и крепёжные винты корпуса.
private struct SmokedGlassInternalCanvas: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let rOuter = size.width / 2 - 4.0
            let rInner: CGFloat = 78.0

            func polar(_ r: CGFloat, _ deg: Double) -> CGPoint {
                let rad = deg * .pi / 180.0
                return CGPoint(x: c.x + CGFloat(Darwin.cos(rad)) * r, y: c.y + CGFloat(Darwin.sin(rad)) * r)
            }

            // 1. Dark graphite matte PCB ring substrate
            var ringPath = Path()
            ringPath.addEllipse(in: CGRect(x: c.x - rOuter, y: c.y - rOuter, width: rOuter * 2, height: rOuter * 2))
            ringPath.addEllipse(in: CGRect(x: c.x - rInner, y: c.y - rInner, width: rInner * 2, height: rInner * 2))
            ctx.fill(ringPath, with: .color(Color(white: 0.08).opacity(0.62)), style: FillStyle(eoFill: true))

            // 2. Subtle stepped copper/aluminum bus arcs (asymmetric, not full concentric circles)
            let busArcs: [(r: CGFloat, a1: Double, a2: Double, alpha: Double)] = [
                (rOuter - 8, -110, -35, 0.14),
                (rOuter - 11, -105, -42, 0.10),
                (rOuter - 9, 10, 82, 0.13),
                (rOuter - 12.5, 18, 76, 0.09),
                (rOuter - 10, 128, 198, 0.14),
                (rOuter - 13.5, 134, 190, 0.09),
                (rOuter - 24, -75, 12, 0.11),
                (rOuter - 27, 155, 240, 0.11),
            ]
            for arc in busArcs {
                var p = Path()
                p.addArc(center: c, radius: arc.r, startAngle: .degrees(arc.a1), endAngle: .degrees(arc.a2), clockwise: false)
                ctx.stroke(p, with: .color(Color.white.opacity(arc.alpha)), lineWidth: 1.0)
            }

            // 3. Asymmetric routed PCB traces with 45° bends
            let routedTraces: [[(CGFloat, Double)]] = [
                [(rInner + 4, -84), (rInner + 12, -84), (rInner + 18, -76), (rOuter - 8, -76)],
                [(rInner + 4, -80), (rInner + 10, -80), (rInner + 16, -72), (rOuter - 11, -72)],
                [(rInner + 5, -18), (rInner + 14, -18), (rInner + 21, -10), (rOuter - 9, -10)],
                [(rInner + 5, 48), (rInner + 13, 48), (rInner + 20, 58), (rOuter - 9, 58)],
                [(rInner + 5, 52), (rInner + 11, 52), (rInner + 18, 62), (rOuter - 12.5, 62)],
                [(rInner + 4, 146), (rInner + 13, 146), (rInner + 20, 155), (rOuter - 10, 155)],
                [(rInner + 4, 150), (rInner + 11, 150), (rInner + 18, 159), (rOuter - 13.5, 159)],
                [(rInner + 5, -142), (rInner + 15, -142), (rInner + 22, -133), (rOuter - 10, -133)],
            ]
            for pts in routedTraces {
                var p = Path()
                for (idx, pt) in pts.enumerated() {
                    let point = polar(pt.0, pt.1)
                    if idx == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
                ctx.stroke(p, with: .color(Color.white.opacity(0.15)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
                if let last = pts.last {
                    let v = polar(last.0, last.1)
                    ctx.fill(Path(ellipseIn: CGRect(x: v.x - 2.1, y: v.y - 2.1, width: 4.2, height: 4.2)), with: .color(Color.white.opacity(0.28)))
                    ctx.fill(Path(ellipseIn: CGRect(x: v.x - 0.9, y: v.y - 0.9, width: 1.8, height: 1.8)), with: .color(Color.black.opacity(0.75)))
                }
            }

            // 4. QFN / IC packages rotated tangentially around the bezel ring
            let chips: [(r: CGFloat, deg: Double, w: CGFloat, h: CGFloat, pins: Int)] = [
                (rOuter - 16.5, -56, 15, 11, 4),
                (rOuter - 16.0, 22, 13, 9, 3),
                (rOuter - 16.5, 126, 16, 11, 4),
                (rOuter - 15.5, 206, 14, 10, 3),
                (rOuter - 16.0, -124, 12, 9, 3),
            ]
            for chip in chips {
                let center = polar(chip.r, chip.deg)
                ctx.drawLayer { layerCtx in
                    layerCtx.translateBy(x: center.x, y: center.y)
                    layerCtx.rotate(by: .degrees(chip.deg + 90))
                    let body = CGRect(x: -chip.w / 2, y: -chip.h / 2, width: chip.w, height: chip.h)
                    // Metallic IC pins along top & bottom edges
                    let step = chip.w / CGFloat(chip.pins + 1)
                    for pIdx in 1...chip.pins {
                        let px = -chip.w / 2 + step * CGFloat(pIdx) - 0.8
                        layerCtx.fill(Path(CGRect(x: px, y: -chip.h / 2 - 1.8, width: 1.6, height: 2.0)), with: .color(Color.white.opacity(0.32)))
                        layerCtx.fill(Path(CGRect(x: px, y: chip.h / 2 - 0.2, width: 1.6, height: 2.0)), with: .color(Color.white.opacity(0.32)))
                    }
                    // Matte dark silicon package
                    layerCtx.fill(Path(roundedRect: body, cornerRadius: 1.6), with: .color(Color(white: 0.14).opacity(0.92)))
                    layerCtx.stroke(Path(roundedRect: body, cornerRadius: 1.6), with: .color(Color.white.opacity(0.22)), lineWidth: 0.65)
                    // Pin-1 laser dot
                    layerCtx.fill(Path(ellipseIn: CGRect(x: -chip.w / 2 + 2.2, y: -chip.h / 2 + 2.0, width: 1.8, height: 1.8)), with: .color(Color.white.opacity(0.32)))
                }
            }

            // 5. SMD resistors & capacitors (tiny metallic end-caps + dark body)
            let smds: [(r: CGFloat, deg: Double)] = [
                (rOuter - 11, -94), (rOuter - 16, -91), (rOuter - 21, -88),
                (rOuter - 12, -16), (rOuter - 18, -12), (rOuter - 22, 6),
                (rOuter - 13, 66), (rOuter - 19, 71), (rOuter - 14, 162),
                (rOuter - 20, 168), (rOuter - 12, 174), (rOuter - 16, -158),
            ]
            for smd in smds {
                let pt = polar(smd.r, smd.deg)
                ctx.drawLayer { layerCtx in
                    layerCtx.translateBy(x: pt.x, y: pt.y)
                    layerCtx.rotate(by: .degrees(smd.deg + 90))
                    // Two silver solder pads
                    layerCtx.fill(Path(CGRect(x: -3.2, y: -1.4, width: 1.5, height: 2.8)), with: .color(Color.white.opacity(0.36)))
                    layerCtx.fill(Path(CGRect(x: 1.7, y: -1.4, width: 1.5, height: 2.8)), with: .color(Color.white.opacity(0.36)))
                    // Ceramic/carbon body
                    layerCtx.fill(Path(CGRect(x: -1.7, y: -1.2, width: 3.4, height: 2.4)), with: .color(Color(white: 0.24).opacity(0.9)))
                }
            }

            // 6. Micro chassis screws (machined circular screw heads around the housing, away from the 4 buttons)
            let screwAngles: [Double] = [-90, -14, 148, 212]
            for deg in screwAngles {
                let sc = polar(rOuter - 15.5, deg)
                let outer = CGRect(x: sc.x - 4.5, y: sc.y - 4.5, width: 9.0, height: 9.0)
                ctx.fill(Path(ellipseIn: outer), with: .color(Color(white: 0.18).opacity(0.88)))
                ctx.stroke(Path(ellipseIn: outer), with: .color(Color.white.opacity(0.28)), lineWidth: 0.7)
                let head = CGRect(x: sc.x - 2.8, y: sc.y - 2.8, width: 5.6, height: 5.6)
                ctx.fill(Path(ellipseIn: head), with: .color(Color(white: 0.30).opacity(0.85)))
                // Cross/Torx slot
                var slot = Path()
                slot.move(to: CGPoint(x: sc.x - 1.5, y: sc.y))
                slot.addLine(to: CGPoint(x: sc.x + 1.5, y: sc.y))
                slot.move(to: CGPoint(x: sc.x, y: sc.y - 1.5))
                slot.addLine(to: CGPoint(x: sc.x, y: sc.y + 1.5))
                ctx.stroke(slot, with: .color(Color.black.opacity(0.65)), lineWidth: 0.8)
            }
        }
    }
}

// MARK: - Skin 2: Liquid Glass — Segmented Ring (macOS 26 aesthetic)

private struct SegmentedLiquidGlassView: View {
    @ObservedObject var state: PalMacState
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    @State private var hoveredSegment: Int?

    private var ringAccent: Color {
        if isDropTargeted { return .white }
        if state.isInCall { return Color.green }
        if state.isConnectingOrSyncing { return Color.white.opacity(0.75) }
        return Color.white.opacity(0.45)
    }

    var body: some View {
        let count = max(1, actions.count)
        let gapDegrees: Double = 6.0
        let stepDegrees = 360.0 / Double(count)
        let halfSpan = max(12.0, (stepDegrees - gapDegrees) * 0.5)

        return ZStack {
            // Dynamic Liquid Glass arc segments automatically adapting to actions.count
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let midAngle = -90.0 + stepDegrees * Double(index)
                LiquidGlassSegmentButton(
                    startAngle: midAngle - halfSpan,
                    endAngle: midAngle + halfSpan,
                    midAngle: midAngle,
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    hovering: hoveredSegment == index,
                    help: item.help,
                    action: item.action
                )
            }

            // Central screen with fixed diameter (156pt), thin glass rim and subtle inner highlight
            ZStack {
                Circle()
                    .fill(.clear)
                    .frame(width: PalMacLayout.avatarDiameter + 2, height: PalMacLayout.avatarDiameter + 2)
                    .nativeLiquidGlass(in: Circle())

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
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
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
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
                    .frame(width: PalMacLayout.avatarDiameter + 2, height: PalMacLayout.avatarDiameter + 2)
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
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
        .frame(width: 240, height: 240)
        .ringSegmentHover(
            size: 240,
            innerRadius: PalMacLayout.avatarDiameter * 0.5 + 4,
            outerRadius: PalMacLayout.avatarDiameter * 0.5 + 39,
            count: count,
            hoveredIndex: $hoveredSegment,
            tooltips: actions.map(\.help)
        )
    }
}

private struct LiquidGlassSegmentButton: View {
    let startAngle: Double
    let endAngle: Double
    let midAngle: Double
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let hovering: Bool
    var help: String = ""
    let action: () -> Void

    var body: some View {
        let shape = RoundedRingArcSegment(
            startAngle: .degrees(startAngle),
            endAngle: .degrees(endAngle),
            innerRadius: PalMacLayout.avatarDiameter * 0.5 + 6,
            outerRadius: PalMacLayout.avatarDiameter * 0.5 + 37,
            cornerRadius: 7
        )
        let rad = midAngle * .pi / 180.0
        let iconRadius = PalMacLayout.avatarDiameter * 0.5 + 21.5

        return Button(action: action) {
            ZStack {
                shape
                    .fill(.clear)
                    .nativeLiquidGlass(in: shape, tint: activeTint?.opacity(hovering ? 0.24 : 0.16))
                    .overlay(
                        shape.fill(
                            activeTint?.opacity(hovering ? 0.14 : 0.08)
                                ?? Color.white.opacity(hovering ? 0.16 : 0.06)
                        )
                    )
                    .overlay(
                        shape.stroke(
                            LinearGradient(
                                colors: [
                                    (activeTint ?? Color.white).opacity(hovering ? 0.78 : 0.55),
                                    Color.white.opacity(0.14),
                                    Color.white.opacity(0.24)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: activeTint != nil ? 1.15 : 0.95
                        )
                    )
                    .shadow(color: Color.black.opacity(0.14), radius: 5, y: 2.5)

                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(
                        iconColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Color.primary.opacity(hovering ? 0.96 : 0.82))
                    )
                    .offset(x: Darwin.cos(rad) * iconRadius, y: Darwin.sin(rad) * iconRadius)
            }
            .frame(width: 240, height: 240)
            .contentShape(shape)
            .scaleEffect(hovering ? 1.025 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.76), value: hovering)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
    }
}

/// Сегмент кольца с плавно скруглёнными углами для эстетики Apple Liquid Glass.
struct RoundedRingArcSegment: Shape {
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
            CGPoint(x: c.x + Darwin.cos(a) * r, y: c.y + Darwin.sin(a) * r)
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
    let actions: [PalMacDialAction]
    let isHovered: Bool
    let isDropTargeted: Bool

    private var activeRimColor: Color {
        if isDropTargeted { return .white }
        if state.isOnline { return Color(red: 0.18, green: 0.84, blue: 0.44) }
        if state.isConnectingOrSyncing { return Color.white.opacity(0.70) }
        return Color.white.opacity(0.32)
    }

    var body: some View {
        let bezelWall: CGFloat = 15.0
        let caseDiameter = PalMacLayout.avatarDiameter + bezelWall * 2.0
        let pusherRadius = caseDiameter * 0.5 + 6.0
        let count = max(1, actions.count)

        return ZStack {
            // Side titanium pushers in the unified 12–15 o'clock arc (no extra dummy crown)
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, item in
                let deg = PalMacLayout.quadrantButtonAngle(index: index, count: count)
                let rad = deg * .pi / 180.0
                WatchSideButton(
                    icon: item.icon,
                    iconColor: item.iconColor,
                    activeTint: item.activeTint,
                    rotation: deg + 90.0,
                    help: item.help,
                    action: item.action
                )
                .palToolTip(item.help)
                .offset(x: Darwin.cos(rad) * pusherRadius, y: Darwin.sin(rad) * pusherRadius)
            }

            // Sculpted titanium bezel (15pt wall) around fixed 156pt avatar display -> 186pt outer case
            ZStack {
                // Soft contact & ambient shadow for floating feel over desktop
                Circle()
                    .fill(Color.black.opacity(0.001))
                    .frame(width: caseDiameter, height: caseDiameter)
                    .shadow(color: Color.black.opacity(0.14), radius: 3, y: 2)

                // Dark translucent glass backdrop
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                    .overlay(Circle().fill(Color.black.opacity(0.18)))

                CharmAvatarCenter(
                    state: state,
                    isDropTargeted: isDropTargeted,
                    diameter: PalMacLayout.avatarDiameter,
                    iconSize: 40,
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
                            startRadius: 34,
                            endRadius: PalMacLayout.avatarDiameter * 0.5
                        )
                    )
                    .frame(width: PalMacLayout.avatarDiameter, height: PalMacLayout.avatarDiameter)
                    .allowsHitTesting(false)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.white.opacity(0.03), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .frame(width: PalMacLayout.avatarDiameter - 2, height: PalMacLayout.avatarDiameter - 2)
                    .allowsHitTesting(false)

                // Thick sculpted titanium bezel wall (15pt) with dual specular bevels
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                Color(white: 0.72),
                                Color(white: 0.34),
                                Color(white: 0.18),
                                Color(white: 0.56),
                                Color(white: 0.24),
                                Color(white: 0.72)
                            ]),
                            center: .center,
                            angle: .degrees(-45)
                        ),
                        lineWidth: bezelWall
                    )
                    .frame(width: caseDiameter, height: caseDiameter)
                    .overlay(
                        // Engraved metallic ticks (60 precision notches) around the titanium bezel
                        ForEach(0..<60, id: \.self) { tick in
                            let major = tick % 5 == 0
                            let tickHeight: CGFloat = major ? 7.0 : 4.0
                            let tickWidth: CGFloat = major ? 1.4 : 0.85
                            ZStack {
                                Capsule()
                                    .fill(Color.black.opacity(major ? 0.52 : 0.34))
                                    .frame(width: tickWidth, height: tickHeight)
                                Capsule()
                                    .fill(Color.white.opacity(major ? 0.42 : 0.22))
                                    .frame(width: tickWidth * 0.6, height: tickHeight)
                                    .offset(x: 0.65)
                            }
                            .offset(y: -(caseDiameter * 0.5 - bezelWall * 0.5))
                            .rotationEffect(.degrees(Double(tick) * 6.0))
                        }
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.70), Color.white.opacity(0.12), Color.white.opacity(0.28)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(activeRimColor.opacity(state.isInCall || isDropTargeted ? 0.85 : 0.35), lineWidth: 1.0)
                            .padding(bezelWall - 0.5)
                    )
                    .allowsHitTesting(false)

                if isHovered || isDropTargeted || state.isInCall || !state.isPaired || state.isConnectingOrSyncing {
                    Text(isDropTargeted ? PalL10n.text("mac.drop.send_to_muse") : state.statusBadge)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(Color.black.opacity(0.45))))
                        .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.6))
                        .offset(y: 46)
                }
            }
            .frame(width: caseDiameter, height: caseDiameter)
        }
    }
}

private struct WatchSideButton: View {
    let icon: String
    let iconColor: Color?
    let activeTint: Color?
    let rotation: Double
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: hovering ? 0.50 : 0.42), Color(white: hovering ? 0.24 : 0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(activeTint?.opacity(0.22) ?? Color.clear)
                    )
                    .frame(width: 24, height: 18)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke((activeTint ?? Color.white).opacity(hovering ? 0.72 : 0.45), lineWidth: 0.9)
                    )
                    .shadow(color: Color.black.opacity(0.24), radius: 3, y: 1.5)

                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(iconColor ?? .white.opacity(0.92))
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
    var cornerRadius: CGFloat? = nil
    /// Skins that draw their own single bezel (e.g. Macintosh 1984) opt out of the extra status ring.
    var showsStatusRing: Bool = true

    @Environment(\.palMacAvatarTap) private var onAvatarTap
    @State private var spinAngle: Double = 0
    @State private var dashPhase: CGFloat = 0
    @State private var pulseScale: CGFloat = 1.0

    private var stateGlowColor: Color {
        switch state.avatarState {
        case .listening: return Color.cyan
        case .speaking: return Color.orange
        case .thinking: return Color.purple
        case .idle: return accentColor
        }
    }

    private var onlineRingColor: Color {
        state.isOnline
            ? Color(red: 0.18, green: 0.84, blue: 0.44)
            : Color(red: 0.98, green: 0.78, blue: 0.14)
    }

    @ViewBuilder
    private var avatarMedia: some View {
        if isDropTargeted {
            Image(systemName: "arrow.down.doc.fill")
                .font(.system(size: iconSize, weight: .light))
                .foregroundColor(.white.opacity(0.95))
                .shadow(color: accentColor.opacity(0.45), radius: 7, y: 1)
        } else if state.isInCall && state.isCallVideoVisible {
            MacVideoCallView(
                renderer: state.voiceCall.video,
                subject: state.voiceCall.videoSubject,
                videoSize: state.voiceCall.videoSize,
                removeBackground: state.effectiveRemoveCallBackground,
                backgroundColor: state.avatarBackgroundColor,
                cornerRadius: cornerRadius
            )
            .frame(width: diameter, height: diameter)
        } else if !state.avatarFiles.isEmpty {
            MacAvatarPlayer(
                files: state.avatarFiles,
                name: state.avatarAnimationName,
                version: state.avatarVersion,
                removeBackground: state.effectiveRemoveIdleBackground
            )
            .frame(width: diameter, height: diameter)
        } else if let avatar = (state.effectiveRemoveIdleBackground ? (state.avatarCutoutImage ?? state.avatarImage) : state.avatarImage) {
            Image(nsImage: avatar)
                .resizable()
                .scaledToFill()
                .frame(width: diameter, height: diameter)
        } else {
            Image("PalLogo")
                .resizable()
                .scaledToFill()
                .frame(width: diameter, height: diameter)
                .shadow(color: accentColor.opacity(0.35), radius: 8, y: 1)
        }
    }

    var body: some View {
        ZStack {
            if let r = cornerRadius {
                let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
                let ringShape = RoundedRectangle(cornerRadius: r + 1.5, style: .continuous)
                avatarMedia
                    .background(state.avatarBackgroundColor)
                    .clipShape(shape)

                if showsStatusRing {
                    ringShape
                        .stroke(
                            onlineRingColor.opacity(state.isOnline ? 0.92 : 0.90),
                            lineWidth: 2.5
                        )
                        .frame(width: diameter + 2.5, height: diameter + 2.5)
                        .animation(.easeInOut(duration: 0.35), value: state.isOnline)
                        .allowsHitTesting(false)
                }

                if showsStatusRing && state.isConnectingOrSyncing {
                    let perimeter: CGFloat = max(200, (diameter + 3.0) * 4.0 - r * (8.0 - 2.0 * .pi))
                    ringShape
                        .stroke(
                            accentColor.opacity(0.95),
                            style: StrokeStyle(
                                lineWidth: 2.6,
                                lineCap: .round,
                                dash: [perimeter * 0.18, perimeter * 0.82],
                                dashPhase: dashPhase
                            )
                        )
                        .frame(width: diameter + 3.0, height: diameter + 3.0)
                        .onAppear {
                            dashPhase = 0
                            withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                                dashPhase = -perimeter
                            }
                        }
                        .onDisappear { dashPhase = 0 }
                        .allowsHitTesting(false)
                }
            } else {
                avatarMedia
                    .background(state.avatarBackgroundColor)
                    .clipShape(Circle())

                // Постоянная цветовая полоска статуса сети строго СНАРУЖИ фиксированного диаметра аватара (156pt не трогаем)
                if showsStatusRing {
                    Circle()
                        .stroke(
                            onlineRingColor.opacity(state.isOnline ? 0.92 : 0.90),
                            lineWidth: 2.5
                        )
                        .frame(width: diameter + 2.5, height: diameter + 2.5)
                        .animation(.easeInOut(duration: 0.35), value: state.isOnline)
                        .allowsHitTesting(false)
                }

                if showsStatusRing && state.isConnectingOrSyncing {
                    Circle()
                        .trim(from: 0, to: 0.28)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [accentColor.opacity(0.0), accentColor.opacity(0.95)]),
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 2.6, lineCap: .round)
                        )
                        .frame(width: diameter + 3.0, height: diameter + 3.0)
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
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius ?? (diameter * 0.5), style: .continuous))
        .onTapGesture {
            onAvatarTap?()
        }
        .palToolTip(PalL10n.text("mac.action.hide_to_edge"))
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
    var removeBackground: Bool = false
    var backgroundColor: Color = .white
    var cornerRadius: CGFloat? = nil

    func makeNSView(context: Context) -> MuseVideoLayerView {
        let view = MuseVideoLayerView()
        view.removeBackground = removeBackground
        view.customCornerRadius = cornerRadius
        view.layer?.backgroundColor = NSColor(backgroundColor).cgColor
        view.renderer = renderer
        view.subject = subject
        view.videoSize = videoSize
        return view
    }

    func updateNSView(_ view: MuseVideoLayerView, context: Context) {
        view.removeBackground = removeBackground
        view.customCornerRadius = cornerRadius
        view.layer?.backgroundColor = NSColor(backgroundColor).cgColor
        if view.renderer !== renderer { view.renderer = renderer }
        view.subject = subject
        view.videoSize = videoSize
    }
}
