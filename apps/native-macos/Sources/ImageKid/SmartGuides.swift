import CoreGraphics

/// A line the canvas draws while a move or resize snaps to it, in the normalised
/// source space item frames use.
struct SnapGuide: Equatable {
    enum Axis { case vertical, horizontal }

    let axis: Axis
    /// x of a vertical guide, y of a horizontal one.
    let position: CGFloat
    /// The stretch of the other axis the line covers: the snapped item and
    /// everything it lines up with.
    let span: ClosedRange<CGFloat>
}

/// Smart guides: the edges and centre of a moving or resizing item lock onto the
/// edges and centres of the canvas and of other items — each axis on its own — once
/// within a pull distance that is constant on screen, so snapping feels the same
/// at every zoom level.
struct SmartGuides {
    /// Frames to line up with: the canvas and every other visible item.
    let targets: [CGRect]
    /// Pull distance per axis, in normalised units (screen points ÷ displayed size).
    let threshold: CGSize

    struct Move {
        /// Add to the moving frame's origin.
        let offset: CGSize
        let guides: [SnapGuide]
    }

    /// Snap a moving frame. Returns the extra offset to apply and the guides to draw.
    func snapMove(_ frame: CGRect) -> Move {
        let dx = nearestSnap(from: [frame.minX, frame.midX, frame.maxX], axis: .vertical)
        let dy = nearestSnap(from: [frame.minY, frame.midY, frame.maxY], axis: .horizontal)
        let moved = frame.offsetBy(dx: dx ?? 0, dy: dy ?? 0)
        var guides: [SnapGuide] = []
        if dx != nil {
            guides += guidesThrough([moved.minX, moved.midX, moved.maxX], axis: .vertical, moving: moved)
        }
        if dy != nil {
            guides += guidesThrough([moved.minY, moved.midY, moved.maxY], axis: .horizontal, moving: moved)
        }
        return Move(offset: CGSize(width: dx ?? 0, height: dy ?? 0), guides: guides)
    }

    struct Scale {
        /// Uniform scale to apply to the start frame about the anchor.
        let factor: CGFloat
        let guides: [SnapGuide]
    }

    /// Snap a proportional (uniform) resize of `start` about the fixed `anchor`
    /// corner, where the dragged corner moves away from it in direction
    /// (`sx`, `sy`) — each ±1. Snaps whichever dragged edge is relatively closer
    /// to a target line, and keeps the proportions.
    func snapScale(start: CGRect, anchor: CGPoint, sx: CGFloat, sy: CGFloat, proposed: CGFloat) -> Scale {
        func edge(_ factor: CGFloat) -> CGPoint {
            CGPoint(x: anchor.x + sx * start.width * factor, y: anchor.y + sy * start.height * factor)
        }
        let proposedEdge = edge(proposed)
        var best: (factor: CGFloat, closeness: CGFloat)?
        func consider(_ factor: CGFloat, closeness: CGFloat, within: Bool) {
            guard within, factor > 0, closeness < (best?.closeness ?? .infinity) else { return }
            best = (factor, closeness)
        }
        for target in targets {
            for line in [target.minX, target.midX, target.maxX] where start.width > 0 {
                let factor = (line - anchor.x) / (sx * start.width)
                let distance = abs(line - proposedEdge.x)
                consider(factor, closeness: distance / max(threshold.width, .ulpOfOne), within: distance <= threshold.width)
            }
            for line in [target.minY, target.midY, target.maxY] where start.height > 0 {
                let factor = (line - anchor.y) / (sy * start.height)
                let distance = abs(line - proposedEdge.y)
                consider(factor, closeness: distance / max(threshold.height, .ulpOfOne), within: distance <= threshold.height)
            }
        }
        guard let best else { return Scale(factor: proposed, guides: []) }
        let end = edge(best.factor)
        let frame = CGRect(
            x: min(anchor.x, end.x), y: min(anchor.y, end.y),
            width: abs(end.x - anchor.x), height: abs(end.y - anchor.y)
        )
        return Scale(
            factor: best.factor,
            guides: guidesThrough([end.x], axis: .vertical, moving: frame)
                + guidesThrough([end.y], axis: .horizontal, moving: frame)
        )
    }

    /// Snap the dragged edges of a free (non-proportional) resize. `x`/`y` are the
    /// dragged edge positions, nil when that axis isn't being dragged.
    func snapEdges(x: CGFloat?, y: CGFloat?, frame: CGRect) -> (x: CGFloat?, y: CGFloat?, guides: [SnapGuide]) {
        let dx = x.flatMap { nearestSnap(from: [$0], axis: .vertical) }
        let dy = y.flatMap { nearestSnap(from: [$0], axis: .horizontal) }
        let snappedX = x.map { $0 + (dx ?? 0) }
        let snappedY = y.map { $0 + (dy ?? 0) }
        var guides: [SnapGuide] = []
        if let snappedX, dx != nil { guides += guidesThrough([snappedX], axis: .vertical, moving: frame) }
        if let snappedY, dy != nil { guides += guidesThrough([snappedY], axis: .horizontal, moving: frame) }
        return (snappedX, snappedY, guides)
    }

    // MARK: - Internals

    /// The smallest offset that puts one of `lines` on a target line, if within reach.
    private func nearestSnap(from lines: [CGFloat], axis: SnapGuide.Axis) -> CGFloat? {
        let limit = axis == .vertical ? threshold.width : threshold.height
        var best: CGFloat?
        for target in targets {
            for targetLine in Self.lines(of: target, axis: axis) {
                for line in lines {
                    let offset = targetLine - line
                    if abs(offset) <= limit, abs(offset) < abs(best ?? .infinity) {
                        best = offset
                    }
                }
            }
        }
        return best
    }

    /// One guide per position in `positions` that some target shares, spanning
    /// the moving frame and every target on that line.
    private func guidesThrough(_ positions: [CGFloat], axis: SnapGuide.Axis, moving: CGRect) -> [SnapGuide] {
        let tolerance = (axis == .vertical ? threshold.width : threshold.height) * 0.01
        var guides: [SnapGuide] = []
        for position in positions {
            let aligned = targets.filter { target in
                Self.lines(of: target, axis: axis).contains { abs($0 - position) <= tolerance }
            }
            guard !aligned.isEmpty,
                  !guides.contains(where: { abs($0.position - position) <= tolerance }) else { continue }
            let spans = ([moving] + aligned).map { rect in
                axis == .vertical ? (rect.minY, rect.maxY) : (rect.minX, rect.maxX)
            }
            let lower = spans.map(\.0).min() ?? 0
            let upper = spans.map(\.1).max() ?? 0
            guides.append(SnapGuide(axis: axis, position: position, span: lower...upper))
        }
        return guides
    }

    private static func lines(of rect: CGRect, axis: SnapGuide.Axis) -> [CGFloat] {
        axis == .vertical ? [rect.minX, rect.midX, rect.maxX] : [rect.minY, rect.midY, rect.maxY]
    }
}
