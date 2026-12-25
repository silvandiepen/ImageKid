import AppKit
import CoreGraphics
import ImageIO
import ImageKidCore
import UniformTypeIdentifiers
import XCTest
@testable import ImageKid

/// Exports, copies and flattens must be exactly the document's pixel size on any
/// display, and must match what the canvas shows (IMAGEKID-023).
final class ExportFidelityTests: XCTestCase {
    // MARK: - Exact pixel size

    @MainActor
    func testRenderIsExactlyTheDocumentPixelSize() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try solidImage(width: 301, height: 173, color: .white))

        let rendered = try XCTUnwrap(ImageRenderer.render(session))
        let cgImage = try XCTUnwrap(rendered.cgImage(forProposedRect: nil, context: nil, hints: nil))

        XCTAssertEqual(cgImage.width, 301)
        XCTAssertEqual(cgImage.height, 173)
    }

    @MainActor
    func testEveryExportFormatWritesTheDocumentPixelSize() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try solidImage(width: 301, height: 173, color: .white))
        session.outputSize = CGSize(width: 150, height: 86)

        for format in [ImageExportFormat.png, .jpeg, .heic, .tiff] {
            let url = temporaryURL(extension: format.fileExtension)
            try ImageRenderer.write(session, to: url, options: ImageExportOptions(format: format))

            let size = try pixelSize(ofFileAt: url)
            XCTAssertEqual(size.width, 150, "\(format)")
            XCTAssertEqual(size.height, 86, "\(format)")
        }
    }

    @MainActor
    func testCanvasSizeAndRotateKeepExactPixels() throws {
        let model = AppModel()
        model.load([try temporaryImageURL(for: solidImage(width: 120, height: 80, color: .white))])

        model.applyCanvasSize(width: 200, height: 90, anchor: .center, fill: nil)
        guard case .image(let resized) = model.media else { return XCTFail("Expected image session") }
        XCTAssertEqual(resized.pixelSize, CGSize(width: 200, height: 90))

        model.rotate90(clockwise: true)
        guard case .image(let rotated) = model.media else { return XCTFail("Expected image session") }
        XCTAssertEqual(rotated.pixelSize, CGSize(width: 90, height: 200))
    }

    @MainActor
    func testNewMaskMatchesLayerPixelsNotPoints() throws {
        // A 144-DPI file: 200×100 pixels presented as 100×50 points.
        let pixels = try XCTUnwrap(try solidImage(width: 200, height: 100, color: .white)
            .cgImage(forProposedRect: nil, context: nil, hints: nil))
        let retinaImage = NSImage(cgImage: pixels, size: CGSize(width: 100, height: 50))
        let session = ImageSession(sourceURL: nil, sourceImage: try solidImage(width: 400, height: 400, color: .white))
        let layerID = session.addImageLayer(retinaImage, name: "Screenshot")

        session.addLayerMask(id: layerID)

        let mask = try XCTUnwrap(session.imageLayers.first(where: { $0.id == layerID })?.mask)
        XCTAssertEqual(mask.bitmapPixelSize, CGSize(width: 200, height: 100))
    }

    // MARK: - Canvas ⇄ export agreement

    @MainActor
    func testStrokeWidthScalesWithTheOutput() throws {
        // A 20 px stroke on a 400 px image is 5 px in a 100 px export, as on the
        // canvas — never clamped to the full 20 px.
        let session = ImageSession(sourceURL: nil, sourceImage: try solidImage(width: 400, height: 400, color: .white))
        session.annotations = [
            Annotation(
                kind: .rectangle,
                frame: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                strokeColor: .black,
                lineWidth: 20
            )
        ]
        session.outputSize = CGSize(width: 100, height: 100)

        let pixels = try PixelGrid(try XCTUnwrap(ImageRenderer.render(session)))
        let darkColumns = (0..<pixels.width).filter { pixels.color(x: $0, y: 50).red < 0.5 }
        // Left edge at x = 25, centred stroke → about 22.5…27.5, i.e. 5 columns.
        let leftEdge = darkColumns.filter { $0 < 50 }
        XCTAssertEqual(leftEdge.count, 5, accuracy: 1)
    }

    @MainActor
    func testAnnotationUnderALayerStaysUnderItAfterAnUpscale() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try solidImage(width: 100, height: 100, color: .white))
        session.annotations = [
            Annotation(
                kind: .rectangle,
                frame: CGRect(x: 0, y: 0, width: 1, height: 1),
                strokeColor: .red,
                fillColor: .red,
                lineWidth: 1,
                z: 1
            )
        ]
        _ = session.addImageLayer(try solidImage(width: 100, height: 100, color: .blue), name: "Cover")
        session.updateImageLayer(id: session.imageLayers[0].id) { $0.frame = CGRect(x: 0, y: 0, width: 1, height: 1) }
        XCTAssertGreaterThan(session.imageLayers[0].z, session.annotations[0].z)

        // What Enhance / Best Quality do: enlarge the base, then draw the rest.
        let base = try ImageRenderer.renderEnhanceBase(for: session)
        let target = CGSize(width: 200, height: 200)
        let enlarged = ImageUpscaleService.imageWithExactPixelSize(base, size: target)
        let result = try ImageRenderer.drawUpperStack(on: enlarged, session: session, targetSize: target)

        let center = try PixelGrid(result).color(x: 100, y: 100)
        XCTAssertGreaterThan(center.blue, 0.9, "the blue layer covers the red annotation")
        XCTAssertLessThan(center.red, 0.1)
    }

    // MARK: - Magic selection composite

    func testMagicCompositeReplacesTheSelectedRegion() throws {
        let base = try solidImage(width: 100, height: 100, color: .white)
        let edit = try solidImage(width: 40, height: 20, color: .red)

        let result = try XCTUnwrap(ImageSelectionRenderer.composite(
            edit,
            into: base,
            normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.25)
        ))

        let pixels = try PixelGrid(result)
        XCTAssertEqual(pixels.width, 100)
        XCTAssertGreaterThan(pixels.color(x: 10, y: 10).red, 0.9)
        XCTAssertLessThan(pixels.color(x: 10, y: 10).green, 0.1, "top-left is the edit")
        XCTAssertGreaterThan(pixels.color(x: 10, y: 90).green, 0.9, "bottom-left is untouched")
    }

    // MARK: - Mask flood fill

    func testMagicWandHidesTheClickedRegionAndKeepsTheRestOfTheMask() throws {
        // Layer: red top half, blue bottom half, plus a blue square in the red.
        let layer = try drawnImage(width: 100, height: 100) { ctx in
            ctx.setFillColor(NSColor.blue.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))       // bottom half (y-up)
            ctx.setFillColor(NSColor.red.cgColor)
            ctx.fill(CGRect(x: 0, y: 50, width: 100, height: 50))      // top half
            ctx.setFillColor(NSColor.blue.cgColor)
            ctx.fill(CGRect(x: 70, y: 70, width: 20, height: 20))      // square near top-right
        }
        // Mask: all kept except a hidden stripe along the bottom edge.
        let mask = try drawnImage(width: 100, height: 100) { ctx in
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 10))
        }

        // Click the red area near the top-left.
        let updated = try XCTUnwrap(MaskPainter.floodHide(
            mask: mask,
            layerImage: layer,
            atNormalized: CGPoint(x: 0.1, y: 0.1),
            tolerance: 0.1
        ))

        let pixels = try PixelGrid(updated)
        XCTAssertLessThan(pixels.color(x: 10, y: 10).red, 0.1, "clicked red region is hidden")
        XCTAssertGreaterThan(pixels.color(x: 80, y: 20).red, 0.9, "blue square inside the red stays kept")
        XCTAssertGreaterThan(pixels.color(x: 50, y: 70).red, 0.9, "blue bottom half stays kept")
        XCTAssertLessThan(pixels.color(x: 50, y: 95).red, 0.1, "existing hidden stripe stays at the bottom")
    }

    // MARK: - Helpers

    private func solidImage(width: Int, height: Int, color: NSColor) throws -> NSImage {
        try drawnImage(width: width, height: height) { ctx in
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func drawnImage(width: Int, height: Int, _ draw: (CGContext) -> Void) throws -> NSImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        draw(ctx)
        let image = try XCTUnwrap(ctx.makeImage())
        return NSImage(cgImage: image, size: CGSize(width: width, height: height))
    }

    private func temporaryURL(extension ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageKidTests-\(UUID().uuidString)")
            .appendingPathExtension(ext)
    }

    private func temporaryImageURL(for image: NSImage) throws -> URL {
        let url = temporaryURL(extension: "png")
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]))
        try data.write(to: url)
        return url
    }

    private func pixelSize(ofFileAt url: URL) throws -> CGSize {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: image.width, height: image.height)
    }
}

/// An image's pixels in sRGB, addressed top-left like the canvas.
private struct PixelGrid {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: NSImage) throws {
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let w = cgImage.width, h = cgImage.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try buffer.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            // A plain draw leaves memory row 0 as the image's top row.
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w
        height = h
        bytes = buffer
    }

    func color(x: Int, y: Int) -> (red: Double, green: Double, blue: Double) {
        let i = (y * width + x) * 4
        return (Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255, Double(bytes[i + 2]) / 255)
    }
}
