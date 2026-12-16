import Foundation

enum CompanionAvoidance {
    /// When relocation is necessary the old panel is ordered out before placing
    /// the new one. Never animate a displacement through a target or display gap.
    static func placement(panel: CGRect, carried: CGRect? = nil, displays: [CGRect], avoid: [CGRect]) -> CGRect? {
        let footprint = carried.map { panel.union($0) } ?? panel
        let exclusions = avoid.map { $0.insetBy(dx: -24, dy: -24) }
        func safe(_ rect: CGRect) -> Bool {
            !exclusions.contains { rect.intersection($0).width > 0 && rect.intersection($0).height > 0 }
        }
        if displays.contains(where: { $0.contains(footprint) }), safe(footprint) { return panel }
        var best: (distance: CGFloat, rect: CGRect)?
        for display in displays where display.width >= footprint.width && display.height >= footprint.height {
            // The nearest feasible origin lies on a boundary or its projection.
            let xs = [min(max(display.minX, footprint.minX), display.maxX - footprint.width)]
                + exclusions.flatMap { [$0.minX - footprint.width, $0.maxX] }
            let ys = [min(max(display.minY, footprint.minY), display.maxY - footprint.height)]
                + exclusions.flatMap { [$0.minY - footprint.height, $0.maxY] }
            for x in xs {
                for y in ys {
                    let candidate = CGRect(origin: CGPoint(x: x, y: y), size: footprint.size)
                    guard display.contains(candidate), safe(candidate) else { continue }
                    let dx = x - footprint.minX, dy = y - footprint.minY
                    let distance = hypot(dx, dy)
                    let rect = panel.offsetBy(dx: dx, dy: dy)
                    if let best, (best.distance, best.rect.minX, best.rect.minY) <= (distance, rect.minX, rect.minY) { continue }
                    best = (distance, rect)
                }
            }
        }
        return best?.rect
    }

    static func safePath(from: CGRect, to: CGRect, displays: [CGRect], avoid: [CGRect]) -> Bool {
        let swept = from.union(to)
        return placement(panel: swept, displays: displays, avoid: avoid) == swept
    }
}
