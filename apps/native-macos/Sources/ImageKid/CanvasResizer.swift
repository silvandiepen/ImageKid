import AppKit
import ImageKidCore

/// Where the existing content sits when the canvas grows or shrinks.
enum CanvasAnchor: String, CaseIterable, Identifiable {
    case topLeft, top, topRight
    case left, center, right
    case bottomLeft, bottom, bottomRight

    var id: String { rawValue }

    /// Horizontal / vertical placement fraction (0 = left/top, 1 = right/bottom).
    var unit: (x: CGFloat, y: CGFloat) {
        switch self {
        case .topLeft: return (0, 0)
        case .top: return (0.5, 0)
        case .topRight: return (1, 0)
        case .left: return (0, 0.5)
        case .center: return (0.5, 0.5)
        case .right: return (1, 0.5)
        case .bottomLeft: return (0, 1)
        case .bottom: return (0.5, 1)
        case .bottomRight: return (1, 1)
        }
    }

    var symbol: String {
        switch self {
        case .topLeft: "arrow.up.left"
        case .top: "arrow.up"
        case .topRight: "arrow.up.right"
        case .left: "arrow.left"
        case .center: "dot.square"
        case .right: "arrow.right"
        case .bottomLeft: "arrow.down.left"
        case .bottom: "arrow.down"
        case .bottomRight: "arrow.down.right"
        }
    }
}

/// Places existing content onto a new canvas size — adding transparent (or
/// filled) margin, or cropping — without scaling the content, anchored by a grid.
enum CanvasResizer {
    static func place(_ image: NSImage, onCanvas size: CGSize, anchor: CanvasAnchor, fill: NSColor?) -> NSImage? {
        guard size.width >= 1, size.height >= 1,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // Pixels, not points: a 144-DPI image's `size` is half its pixel size.
        let content = CGSize(width: source.width, height: source.height)
        let (fx, fy) = anchor.unit
        let x = ((size.width - content.width) * fx).rounded()
        // The bitmap is bottom-left origin; map the top-based anchor to a y-up origin.
        let y = ((size.height - content.height) * (1 - fy)).rounded()

        return PlatformRender.image(size: size, colorSpace: PlatformRender.renderColorSpace(for: source)) { ctx in
            if let fill {
                ctx.setFillColor(fill.cgColor)
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            ctx.draw(source, in: CGRect(x: x, y: y, width: content.width, height: content.height))
        }
    }
}
