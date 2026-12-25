//
//  Platform.swift
//  Cross-platform primitives so the shared core works on macOS (AppKit) and
//  iOS (UIKit). ImageKid's model and document layers use these instead of
//  NSImage/NSColor directly, so both apps can share one core.
//

import CoreGraphics
import CoreImage
import Foundation

#if canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
public typealias PlatformColor = NSColor
#elseif canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
public typealias PlatformColor = UIColor
#endif

// MARK: - Rendering bridges

public extension PlatformImage {
    /// The backing CGImage, resolved on both platforms.
    var cgImageForRendering: CGImage? {
        #if canImport(AppKit)
        return cgImage(forProposedRect: nil, context: nil, hints: nil)
        #elseif canImport(UIKit)
        return cgImage
        #else
        return nil
        #endif
    }

    /// Wrap a CGImage in a platform image at the given point size.
    static func fromCGImage(_ cgImage: CGImage, size: CGSize) -> PlatformImage {
        #if canImport(AppKit)
        return NSImage(cgImage: cgImage, size: size)
        #elseif canImport(UIKit)
        return UIImage(cgImage: cgImage)
        #else
        return PlatformImage()
        #endif
    }
}

/// Shared CoreImage/CoreGraphics rendering utilities used by the mask engine.
public enum PlatformRender {
    /// Shared GPU-backed CoreImage context.
    public static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Render a CIImage into a platform image at the given point size.
    public static func image(from ciImage: CIImage, size: CGSize, cropTo extent: CGRect? = nil) -> PlatformImage? {
        let bounds = extent ?? ciImage.extent
        guard let cg = ciContext.createCGImage(ciImage, from: bounds) else { return nil }
        return .fromCGImage(cg, size: size)
    }

    /// The colour space renders use when the caller doesn't pass one.
    public static let defaultColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// The RGB colour space of `image` when a bitmap context can render into it
    /// (so a Display P3 photo keeps its gamut), otherwise sRGB.
    public static func renderColorSpace(for image: CGImage?) -> CGColorSpace {
        guard let space = image?.colorSpace, space.model == .rgb, space.supportsOutput else {
            return defaultColorSpace
        }
        return space
    }

    /// Draw into an image of exactly `size` pixels, in a bottom-left origin,
    /// y-up CoreGraphics context on both platforms.
    ///
    /// The bitmap is always scale 1: never the screen's backing scale, which is
    /// what `NSImage.lockFocus` renders at (and why it doubled output on Retina).
    /// On macOS the context is also current for AppKit drawing, so `NSBezierPath`,
    /// `NSImage.draw` and `NSString.draw` land in the same bitmap.
    /// Returns nil only when the bitmap can't be allocated.
    public static func image(
        size: CGSize,
        colorSpace: CGColorSpace? = nil,
        _ draw: (CGContext) -> Void
    ) -> PlatformImage? {
        let width = max(1, Int(size.width.rounded()))
        let height = max(1, Int(size.height.rounded()))
        let pixelSize = CGSize(width: width, height: height)
        let space = colorSpace ?? defaultColorSpace
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high

        #if canImport(AppKit)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()
        #elseif canImport(UIKit)
        UIGraphicsPushContext(ctx)
        draw(ctx)
        UIGraphicsPopContext()
        #else
        draw(ctx)
        #endif

        guard let cgImage = ctx.makeImage() else { return nil }
        return .fromCGImage(cgImage, size: pixelSize)
    }
}

public extension PlatformImage {
    /// The size of the backing bitmap in pixels. Differs from `size` (points)
    /// for files that carry a DPI other than 72, such as 144-DPI Retina screenshots.
    var bitmapPixelSize: CGSize {
        if let cgImage = cgImageForRendering {
            return CGSize(width: cgImage.width, height: cgImage.height)
        }
        return size
    }
}

public extension PlatformColor {
    /// Construct a color in the sRGB space on both platforms.
    static func sRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> PlatformColor {
        #if canImport(AppKit)
        return PlatformColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
        #elseif canImport(UIKit)
        return PlatformColor(red: red, green: green, blue: blue, alpha: alpha)
        #else
        return PlatformColor()
        #endif
    }

    /// sRGB (red, green, blue, alpha) components in 0…1, resolved on both platforms.
    var sRGBComponents: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        #if canImport(AppKit)
        let c = usingColorSpace(.sRGB) ?? self
        return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
        #elseif canImport(UIKit)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
        #else
        return (0, 0, 0, 1)
        #endif
    }
}

public enum PlatformImageCoding {
    /// Encode an image as base64-encoded PNG (used by the .imagekid format).
    public static func pngBase64(_ image: PlatformImage) -> String? {
        pngData(image)?.base64EncodedString()
    }

    public static func image(fromBase64 string: String?) -> PlatformImage? {
        guard let string, let data = Data(base64Encoded: string) else { return nil }
        return PlatformImage(data: data)
    }

    public static func pngData(_ image: PlatformImage) -> Data? {
        #if canImport(AppKit)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
        #elseif canImport(UIKit)
        return image.pngData()
        #else
        return nil
        #endif
    }
}
