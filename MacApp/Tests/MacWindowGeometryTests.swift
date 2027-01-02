import Foundation
import CoreGraphics

@main
struct MacWindowGeometryTests {
    static func main() {
        let monterey = CGRect(x: 0, y: 22, width: 1024, height: 722)
        let tallSaved = CGRect(x: 890, y: 130, width: 760, height: 960)
        let fitted = MacWindowGeometry.chat(tallSaved, in: monterey)
        precondition(monterey.insetBy(dx: 6, dy: 6).contains(fitted))
        precondition(fitted.height == 710)
        let external = CGRect(x: -1920, y: 40, width: 1920, height: 1040)
        let overlap = CGRect(x: -640, y: 80, width: 650, height: 640)
        precondition(MacWindowGeometry.bestVisible(for: overlap, screens: [monterey, external], fallback: monterey) == external)
        let lost = CGRect(x: 4111, y: 3000, width: 400, height: 400)
        precondition(MacWindowGeometry.bestVisible(for: lost, screens: [monterey, external], fallback: monterey) == monterey)
        let restoredOrb = MacWindowGeometry.fit(CGRect(x: 1023, y: 400, width: 268, height: 268),
                                                  in: monterey, minSize: CGSize(width: 268, height: 268),
                                                  maxSize: CGSize(width: 268, height: 268))
        precondition(monterey.contains(restoredOrb))
        let tiny = CGRect(x: -200, y: -200, width: 220, height: 260)
        precondition(tiny.insetBy(dx: 6, dy: 6).contains(MacWindowGeometry.chat(tallSaved, in: tiny)))
        let validSaved = CGRect(x: 200, y: 200, width: 340, height: 460)
        precondition(MacWindowGeometry.chat(validSaved, in: monterey) == validSaved)
        var epoch = MacAvatarRenderEpoch()
        let old = epoch.value
        epoch.invalidate()
        precondition(!epoch.accepts(old))
        let current = epoch.value
        precondition(epoch.accepts(current))
        epoch.invalidate()
        precondition(!epoch.accepts(current))
        print("PASS: 6 window geometry and 3 rendering epoch regressions")
    }
}
