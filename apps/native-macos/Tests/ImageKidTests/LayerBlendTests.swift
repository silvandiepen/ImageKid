import AppKit
import ImageKidCore
import XCTest
@testable import ImageKid

/// Image layers blend with what's beneath them, in exports and documents (IMAGEKID-027).
@MainActor
final class LayerBlendTests: XCTestCase {
    func testMultiplyKeepsTheLayerOverWhiteAndGoesBlackOverBlack() throws {
        let overWhite = try exportedCentre(base: .white, layer: .red, mode: .multiply)
        XCTAssertEqual(overWhite.red, 1, accuracy: 0.02)
        XCTAssertEqual(overWhite.green, 0, accuracy: 0.02)

        let overBlack = try exportedCentre(base: .black, layer: .red, mode: .multiply)
        XCTAssertEqual(overBlack.red, 0, accuracy: 0.02)
    }

    func testScreenAddsLight() throws {
        // Screen of pure red over pure blue is magenta.
        let result = try exportedCentre(base: .blue, layer: .red, mode: .screen)
        XCTAssertEqual(result.red, 1, accuracy: 0.02)
        XCTAssertEqual(result.green, 0, accuracy: 0.02)
        XCTAssertEqual(result.blue, 1, accuracy: 0.02)
    }

    func testOpacityMixesWithTheBase() throws {
        let result = try exportedCentre(base: .white, layer: .black, mode: .normal, opacity: 0.25)
        XCTAssertEqual(result.red, 0.75, accuracy: 0.03)
    }

    func testBlendModeRoundTripsAndOldFilesOpenAsNormal() throws {
        let layer = ImageLayer(
            name: "Glow", image: try solid(.red), frame: CGRect(x: 0, y: 0, width: 1, height: 1),
            opacity: 0.5, blendMode: .screen
        )
        let encoded = try JSONEncoder().encode(try XCTUnwrap(IKLayer(layer)))
        let decoded = try JSONDecoder().decode(IKLayer.self, from: encoded)
        XCTAssertEqual(decoded.layer?.blendMode, .screen)
        XCTAssertEqual(decoded.layer?.opacity, 0.5)

        // A file written before blend modes has no key.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "blendMode")
        let legacy = try JSONDecoder().decode(IKLayer.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy.layer?.blendMode, .normal)
    }

    func testDuplicateKeepsTheBlendMode() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try solid(.white))
        let id = session.addImageLayer(try solid(.red), name: "Red")
        session.updateImageLayer(id: id) { $0.blendMode = .multiply }

        let copyID = try XCTUnwrap(session.duplicateImageLayer(id: id))

        XCTAssertEqual(session.imageLayers.first(where: { $0.id == copyID })?.blendMode, .multiply)
    }

    func testBlendAndOpacityChangesUndo() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try solid(.white))
        let id = session.addImageLayer(try solid(.red), name: "Red")

        session.updateImageLayer(id: id, .step("Blend mode")) { $0.blendMode = .overlay }
        XCTAssertEqual(session.history.last?.name, "Blend mode")
        session.undo()

        XCTAssertEqual(session.imageLayers[0].blendMode, .normal)
    }

    // MARK: - Helpers

    private func exportedCentre(
        base: NSColor, layer: NSColor, mode: ShapeBlendMode, opacity: Double = 1
    ) throws -> (red: Double, green: Double, blue: Double) {
        let session = ImageSession(sourceURL: nil, sourceImage: try solid(base))
        let id = session.addImageLayer(try solid(layer), name: "Layer")
        session.updateImageLayer(id: id) {
            $0.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            $0.blendMode = mode
            $0.opacity = opacity
        }
        let rendered = try XCTUnwrap(ImageRenderer.render(session))
        let cgImage = try XCTUnwrap(rendered.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try pixel.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(
                data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            // Draw so the image's centre pixel lands on the 1×1 context.
            ctx.draw(cgImage, in: CGRect(x: -CGFloat(cgImage.width / 2), y: -CGFloat(cgImage.height / 2),
                                         width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        }
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    private func solid(_ color: NSColor) throws -> NSImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(try XCTUnwrap(color.usingColorSpace(.sRGB)).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        return NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: CGSize(width: 32, height: 32))
    }
}
