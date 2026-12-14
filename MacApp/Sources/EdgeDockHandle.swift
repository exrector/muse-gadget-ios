import AppKit
import SwiftUI

enum EdgeDockEdge: String, CaseIterable {
    case right, left, top, bottom

    /// Поворот иконки лапы так, чтобы она «выглядывала» подушечками внутрь экрана.
    var iconRotationDegrees: Double {
        switch self {
        case .right: return -90
        case .left: return 90
        case .bottom: return 0
        case .top: return 180
        }
    }
}

enum EdgeDockIconStyle: String, CaseIterable, Identifiable {
    case paw
    case scribble
    case edgeTab
    case sideButton
    case peekPerson
    case logo
    case spark
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paw: return PalL10n.text("mac.edge.paw")
        case .scribble: return PalL10n.text("mac.edge.scribble")
        case .edgeTab: return PalL10n.text("mac.edge.tab")
        case .sideButton: return PalL10n.text("mac.edge.side_button")
        case .peekPerson: return PalL10n.text("mac.edge.person")
        case .logo: return PalL10n.text("mac.edge.logo")
        case .spark: return PalL10n.text("mac.edge.spark")
        case .custom: return PalL10n.text("mac.edge.custom")
        }
    }

    var sfSymbolName: String {
        switch self {
        case .paw: return "pawprint.fill"
        case .scribble: return "scribble.variable"
        case .edgeTab: return Self.availableSymbol("arrowtriangle.backward.leadingside.rectangle", fallback: "arrowtriangle.left.fill")
        case .sideButton: return Self.availableSymbol("button.vertical.left.press", fallback: "capsule.portrait.fill")
        case .peekPerson: return Self.availableSymbol("person.fill.turn.left", fallback: "person.fill")
        case .logo: return "dog.fill"
        case .spark: return "sparkles"
        case .custom: return "photo"
        }
    }

    /// Ориентирует символ внутрь экрана в зависимости от края, к которому примагничен маркер.
    func rotationDegrees(for edge: EdgeDockEdge) -> Double {
        switch self {
        case .paw:
            return edge.iconRotationDegrees
        case .edgeTab, .sideButton, .peekPerson:
            // Эти символы по умолчанию направлены влево (идеально для правого края)
            switch edge {
            case .right: return 0
            case .left: return 180
            case .top: return -90
            case .bottom: return 90
            }
        case .scribble, .logo, .spark, .custom:
            return 0
        }
    }

    private static func availableSymbol(_ preferred: String, fallback: String) -> String {
        NSImage(systemSymbolName: preferred, accessibilityDescription: nil) != nil ? preferred : fallback
    }
}

/// Маленькое плавающее окно на краю экрана (собачья лапа / выбранный значок),
/// которое можно перетаскивать вдоль любого края экрана и нажать для разворачивания часов.
final class EdgeDockPanel: NSPanel {
    static let size = NSSize(width: 58, height: 58)

    var onClick: (() -> Void)?
    var onPositionChanged: ((EdgeDockEdge, Double) -> Void)?

    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private var didDrag = false

    init(
        edge: EdgeDockEdge,
        fraction: Double,
        rootView: AnyView
    ) {
        let initialOrigin = Self.origin(for: edge, fraction: fraction, on: NSScreen.main)
        super.init(
            contentRect: NSRect(origin: initialOrigin, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        contentView = NSHostingView(rootView: rootView)
    }

    override var canBecomeKey: Bool { false }

    func snapTo(edge: EdgeDockEdge, fraction: Double) {
        let target = Self.origin(for: edge, fraction: fraction, on: screen ?? NSScreen.main)
        setFrameOrigin(target)
    }

    static func origin(for edge: EdgeDockEdge, fraction: Double, on screen: NSScreen?) -> NSPoint {
        let visible = (screen ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let clamped = min(max(fraction, 0.05), 0.95)
        switch edge {
        case .right:
            let x = visible.maxX - size.width + 6
            let y = visible.minY + (visible.height - size.height) * clamped
            return NSPoint(x: x, y: y)
        case .left:
            let x = visible.minX - 6
            let y = visible.minY + (visible.height - size.height) * clamped
            return NSPoint(x: x, y: y)
        case .top:
            let x = visible.minX + (visible.width - size.width) * clamped
            let y = visible.maxY - size.height + 6
            return NSPoint(x: x, y: y)
        case .bottom:
            let x = visible.minX + (visible.width - size.width) * clamped
            let y = visible.minY - 6
            return NSPoint(x: x, y: y)
        }
    }

    private static func nearestEdgeAndFraction(for origin: NSPoint, on screen: NSScreen?) -> (EdgeDockEdge, Double, NSPoint) {
        let visible = (screen ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let center = NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)

        let distLeft = abs(center.x - visible.minX)
        let distRight = abs(visible.maxX - center.x)
        let distBottom = abs(center.y - visible.minY)
        let distTop = abs(visible.maxY - center.y)

        let minDist = min(distLeft, distRight, distBottom, distTop)
        let edge: EdgeDockEdge
        let fraction: Double

        if minDist == distRight {
            edge = .right
            fraction = Double((origin.y - visible.minY) / max(1, visible.height - size.height))
        } else if minDist == distLeft {
            edge = .left
            fraction = Double((origin.y - visible.minY) / max(1, visible.height - size.height))
        } else if minDist == distTop {
            edge = .top
            fraction = Double((origin.x - visible.minX) / max(1, visible.width - size.width))
        } else {
            edge = .bottom
            fraction = Double((origin.x - visible.minX) / max(1, visible.width - size.width))
        }

        let clamped = min(max(fraction, 0.05), 0.95)
        let snapped = Self.origin(for: edge, fraction: clamped, on: screen)
        return (edge, clamped, snapped)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            dragStartMouse = NSEvent.mouseLocation
            dragStartOrigin = frame.origin
            didDrag = false
            super.sendEvent(event)
        case .leftMouseDragged:
            if let startMouse = dragStartMouse, let startOrigin = dragStartOrigin {
                let current = NSEvent.mouseLocation
                let dx = current.x - startMouse.x
                let dy = current.y - startMouse.y
                if abs(dx) > 3 || abs(dy) > 3 {
                    didDrag = true
                }
                if didDrag {
                    let proposed = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                    let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(current) }) ?? screen ?? NSScreen.main
                    let (edge, fraction, snapped) = Self.nearestEdgeAndFraction(for: proposed, on: activeScreen)
                    setFrameOrigin(snapped)
                    onPositionChanged?(edge, fraction)
                    return
                }
            }
            super.sendEvent(event)
        case .leftMouseUp:
            let wasDrag = didDrag
            dragStartMouse = nil
            dragStartOrigin = nil
            didDrag = false
            if !wasDrag {
                onClick?()
                return
            }
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }
}

struct EdgeDockHandleView: View {
    @ObservedObject var state: PalMacState
    @State private var isHovered = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            iconContent
                .rotationEffect(.degrees(state.edgeDockIconStyle.rotationDegrees(for: state.edgeDockEdge)))
                .scaleEffect(isHovered ? 1.12 : (state.isInCall && pulse ? 1.07 : 1.0))
                .shadow(color: Color.black.opacity(0.38), radius: 5, x: 0, y: 2)
        }
        .frame(width: EdgeDockPanel.size.width, height: EdgeDockPanel.size.height)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .help(PalL10n.text("mac.edge.help"))
    }

    @ViewBuilder
    private var iconContent: some View {
        switch state.edgeDockIconStyle {
        case .paw, .scribble, .edgeTab, .sideButton, .peekPerson:
            let sym = state.edgeDockIconStyle.sfSymbolName
            Image(systemName: sym)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(state.isInCall ? Color.orange : Color.primary.opacity(0.92))
                .padding(8)
                .background(
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
                )
        case .logo:
            Image("PalLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 36, height: 36)
                .clipShape(Circle())
        case .spark:
            Image(systemName: "sparkles")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(state.isInCall ? Color.orange : Color.white)
                .padding(8)
                .background(Circle().fill(Color.black.opacity(0.75)))
        case .custom:
            if let path = state.customEdgeIconPath, let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 38)
            } else {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.92))
            }
        }
    }
}
