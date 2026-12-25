import AppKit
import ImageKidCore

enum ImageSelectionRenderer {
    static func crop(_ image: NSImage, normalizedRect: CGRect) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let rect = GeometryMapper.clampedNormalizedRect(normalizedRect)
        let pixelRect = CGRect(
            x: rect.minX * CGFloat(source.width),
            y: rect.minY * CGFloat(source.height),
            width: rect.width * CGFloat(source.width),
            height: rect.height * CGFloat(source.height)
        ).integral

        guard let cropped = source.cropping(to: pixelRect) else { return nil }
        return NSImage(cgImage: cropped, size: CGSize(width: cropped.width, height: cropped.height))
    }

    /// Place `editedImage` back over `baseImage` in the region `crop(_:normalizedRect:)`
    /// took it from. `normalizedRect` is top-left origin; the bitmap context is
    /// y-up, so the rect is flipped before drawing.
    static func composite(_ editedImage: NSImage, into baseImage: NSImage, normalizedRect: CGRect) -> NSImage? {
        guard let base = baseImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let edited = editedImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let baseSize = CGSize(width: base.width, height: base.height)
        let rect = GeometryMapper.clampedNormalizedRect(normalizedRect)
        let target = CGRect(
            x: rect.minX * baseSize.width,
            y: (1 - rect.maxY) * baseSize.height,
            width: rect.width * baseSize.width,
            height: rect.height * baseSize.height
        ).integral

        return PlatformRender.image(size: baseSize, colorSpace: PlatformRender.renderColorSpace(for: base)) { ctx in
            ctx.draw(base, in: CGRect(origin: .zero, size: baseSize))
            ctx.draw(edited, in: target)
        }
    }
}
