import Foundation
import simd

// Offline geometry experiment. No camera, DockKit, storage or networking.
// All positions and axes must be registered to the same gravity-aligned room.
// +Z of the rear ARCamera points out of the screen. Measure yaw polarity
// with an independent second reference, never from the mirrored preview.
struct RoomBearing {
    typealias V = SIMD3<Double>
    struct Reference {
        let screen: V
        let yaw: Double // radians, measured encoder position
    }

    static func horizontal(_ v: V) -> V? {
        guard v.x.isFinite, v.y.isFinite, v.z.isFinite else { return nil }
        let h = V(v.x, 0, v.z)
        guard simd_length(h) > 1e-6 else { return nil }
        return simd_normalize(h)
    }

    static func angle(_ a: V, _ b: V) -> Double {
        atan2(simd_cross(a, b).y, simd_dot(a, b))
    }

    // Return a hint relative to the mechanical zero, never a motion command.
    static func hint(origin: V, target: V, first: Reference, second: Reference,
                     registered: Bool, sector: ClosedRange<Double>) -> Double? {
        guard registered, let base = horizontal(first.screen),
              let check = horizontal(second.screen), let ray = horizontal(target - origin) else { return nil }
        let delta = second.yaw - first.yaw
        let measured = atan2(sin(delta), cos(delta))
        let observed = angle(base, check)
        guard (0.15...1.4).contains(abs(measured)),
              abs(abs(measured) - abs(observed)) < 0.05 else { return nil }
        let sign = measured * observed > 0 ? 1.0 : -1.0
        let raw = first.yaw + sign * angle(base, ray)
        let yaw = atan2(sin(raw), cos(raw))
        return sector.contains(yaw) ? yaw : nil
    }
}

typealias V = RoomBearing.V
let pivot = V(3, 1, -4)
func direction(_ deg: Double) -> V {
    let r = deg * .pi / 180
    return V(sin(r), 0, cos(r))
}
func test(_ target: V, _ expected: Double?, base: Double = 0, yaw: Double = 0,
          turn: Double = 20, valid: Bool = true) {
    let result = RoomBearing.hint(origin: pivot, target: target,
        first: .init(screen: direction(base), yaw: yaw * .pi / 180),
        second: .init(screen: direction(base + turn), yaw: (yaw + 20) * .pi / 180),
        registered: valid, sector: (-Double.pi/3)...(Double.pi/3))
    if let expected {
        guard let result, abs(result * 180 / .pi - expected) < 1e-6 else { fatalError("wrong bearing") }
    } else { precondition(result == nil) }
}
test(pivot + direction(0), 0)
test(pivot + direction(45), 45)
test(pivot + direction(-45), -45)
test(pivot + direction(45), -45, turn: -20)
test(pivot + direction(-170), 20, base: 170)
test(pivot + direction(10), 5, base: 30, yaw: 25)
test(pivot + direction(20) + V(0, 4, 0), 20)
test(pivot + direction(180), nil)
test(pivot + direction(65), nil)
test(pivot, nil)
test(pivot + V(0, 1, 0), nil)
test(pivot + direction(10), nil, valid: false)
test(pivot + direction(10), nil, turn: 3)
test(V(.nan, 0, 1), nil)
print("14 room bearing checks passed")
