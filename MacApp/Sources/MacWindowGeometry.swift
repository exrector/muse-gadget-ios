import Foundation
import CoreGraphics

/// Pure frame fitting used by floating chat windows and restored avatar positions.
enum MacWindowGeometry {
    static func bestVisible(for frame: CGRect, screens: [CGRect], fallback: CGRect) -> CGRect {
        func area(_ screen: CGRect) -> CGFloat {
            let overlap = screen.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let screen = screens.max(by: { area($0) < area($1) }), area(screen) > 0 else { return fallback }
        return screen
    }

    static func fit(_ frame: CGRect, in visible: CGRect, minSize: CGSize, maxSize: CGSize,
                    margin: CGFloat = 0, topOverflow: CGFloat = 0) -> CGRect {
        let mx = min(margin, max(0, (visible.width - 1) / 2))
        let my = min(margin, max(0, (visible.height - 1) / 2))
        let availableWidth = max(1, visible.width - 2 * mx)
        let availableHeight = max(1, visible.height - 2 * my + topOverflow)
        let width = min(availableWidth, max(minSize.width, min(maxSize.width, frame.width.isFinite ? frame.width : minSize.width)))
        let height = min(availableHeight, max(minSize.height, min(maxSize.height, frame.height.isFinite ? frame.height : minSize.height)))
        let x = min(max(frame.origin.x.isFinite ? frame.origin.x : visible.midX, visible.minX + mx),
                    visible.maxX - mx - width)
        let y = min(max(frame.origin.y.isFinite ? frame.origin.y : visible.midY, visible.minY + my),
                    visible.maxY - my + topOverflow - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func chat(_ frame: CGRect, in visible: CGRect) -> CGRect {
        fit(frame, in: visible, minSize: CGSize(width: 300, height: 340),
            maxSize: CGSize(width: 760, height: 960), margin: 6)
    }
}

/// Incremented when a player changes source, presentation mode or window attachment.
struct MacAvatarRenderEpoch {
    private(set) var value: UInt64 = 0
    mutating func invalidate() { value &+= 1 }
    func accepts(_ ticket: UInt64) -> Bool { value == ticket }
}
