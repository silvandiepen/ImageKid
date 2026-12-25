import CoreGraphics

/// Hit-testing for thin annotations — lines, arrows, freehand strokes — whose
/// bounding box is mostly empty space. A click selects them only near the stroke.
enum StrokeHitTest {
    /// Shortest distance from `point` to the polyline through `points`.
    static func distance(from point: CGPoint, toPolyline points: [CGPoint]) -> CGFloat {
        guard let first = points.first else { return .infinity }
        guard points.count > 1 else { return hypot(point.x - first.x, point.y - first.y) }
        var nearest = CGFloat.infinity
        for (a, b) in zip(points, points.dropFirst()) {
            nearest = min(nearest, distance(from: point, toSegmentFrom: a, to: b))
        }
        return nearest
    }

    static func distance(from p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}
