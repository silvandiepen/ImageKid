import CoreGraphics
import CoreVideo
import XCTest
@testable import ImageKidInference

final class EdgeAwareMaskRefinerTests: XCTestCase {
    // MARK: - Refinement quality

    /// The case the refiner exists for: a coarse mask, predicted small and scaled up
    /// (as Vision's is), runs smoothly past the subject's real edge and misses its
    /// thinnest strands. Refined against the photo it lands much closer to the truth.
    func testRefinementPullsAScaledUpMaskOntoTheRealEdge() throws {
        let size = 256
        let scene = StripedSubjectScene(size: size)
        let image = try scene.photo()
        let truth = try grayBytes(of: try scene.truthMask(), width: size, height: size)
        let coarse = try scene.coarseMask(longEdge: 32)
        let refiner = EdgeAwareMaskRefiner(coarseMaskLongEdge: 32)

        let coarseError = meanAbsoluteError(try grayBytes(of: coarse, width: size, height: size), truth)
        let refined = try grayBytes(of: try refiner.refinedMask(for: image, coarseMask: coarse), width: size, height: size)
        let refinedError = meanAbsoluteError(refined, truth)

        XCTAssertLessThan(refinedError, coarseError * 0.5, "coarse \(coarseError), refined \(refinedError)")
    }

    /// One-pixel strands running out past the coarse mask's edge are recovered from
    /// the photo's colour; the scaled-up mask has nothing there.
    func testRecoversThinStrandsTheCoarseMaskMisses() throws {
        let size = 256
        let scene = StripedSubjectScene(size: size)
        let coarse = try scene.coarseMask(longEdge: 32)
        let refined = try grayBytes(
            of: try EdgeAwareMaskRefiner(coarseMaskLongEdge: 32).refinedMask(for: try scene.photo(), coarseMask: coarse),
            width: size,
            height: size
        )
        let scaledUp = try grayBytes(of: coarse, width: size, height: size)
        let strandPixels = scene.strandTipPixels()
        XCTAssertFalse(strandPixels.isEmpty)

        let refinedCoverage = strandPixels.map { Double(refined[$0]) }.reduce(0, +) / Double(strandPixels.count)
        let coarseCoverage = strandPixels.map { Double(scaledUp[$0]) }.reduce(0, +) / Double(strandPixels.count)
        XCTAssertGreaterThan(refinedCoverage, coarseCoverage + 40, "coarse \(coarseCoverage), refined \(refinedCoverage)")
    }

    /// Black and white stripes inside the subject bracket the background's brightness,
    /// which a luminance guide cannot tell apart from an edge. The colour guide keeps
    /// the inside of the subject solid.
    func testHighContrastTextureInsideTheSubjectStaysOpaque() throws {
        let size = 256
        let scene = StripedSubjectScene(size: size)
        let refined = try grayBytes(
            of: try EdgeAwareMaskRefiner(coarseMaskLongEdge: 32)
                .refinedMask(for: try scene.photo(), coarseMask: try scene.coarseMask(longEdge: 32)),
            width: size,
            height: size
        )
        let interior = scene.pixels(withinRadius: scene.radius - 4)
        let weakest = interior.map { refined[$0] }.min() ?? 0
        XCTAssertGreaterThanOrEqual(weakest, 245, "an interior pixel came out \(weakest)")
    }

    /// Plain background well away from the subject stays fully transparent.
    func testBackgroundAwayFromTheSubjectStaysClear() throws {
        let size = 256
        let scene = StripedSubjectScene(size: size)
        let refined = try grayBytes(
            of: try EdgeAwareMaskRefiner(coarseMaskLongEdge: 32)
                .refinedMask(for: try scene.photo(), coarseMask: try scene.coarseMask(longEdge: 32)),
            width: size,
            height: size
        )
        let outside = (0..<(size * size)).filter { index in
            let x = Double(index % size) + 0.5 - scene.center, y = Double(index / size) + 0.5 - scene.center
            return (x * x + y * y).squareRoot() > scene.strandEnd + 12
        }
        XCTAssertEqual(outside.map { refined[$0] }.max(), 0)
    }

    /// Solving on a smaller working copy (the fast filter) still beats the coarse mask
    /// clearly, and the result keeps the full image size.
    func testWorkingCopyKeepsTheFullSizeAndTheGain() throws {
        let size = 384
        let scene = StripedSubjectScene(size: size)
        let image = try scene.photo()
        let truth = try grayBytes(of: try scene.truthMask(), width: size, height: size)
        let coarse = try scene.coarseMask(longEdge: 48)
        let refiner = EdgeAwareMaskRefiner(coarseMaskLongEdge: 48, workingLongEdge: 128)

        let mask = try refiner.refinedMask(for: image, coarseMask: coarse)
        XCTAssertEqual(mask.width, size)
        XCTAssertEqual(mask.height, size)

        let coarseError = meanAbsoluteError(try grayBytes(of: coarse, width: size, height: size), truth)
        let refinedError = meanAbsoluteError(try grayBytes(of: mask, width: size, height: size), truth)
        XCTAssertLessThan(refinedError, coarseError * 0.7, "coarse \(coarseError), refined \(refinedError)")
    }

    // MARK: - Edge cases

    func testFullyOpaqueMaskKeepsEveryPixelUnchanged() throws {
        let image = try StripedSubjectScene(size: 64).photo()
        let cutout = try EdgeAwareMaskRefiner().cutout(from: image, coarseMask: try solidMask(white: true))
        let source = try rgbaBytes(of: image)
        let result = try rgbaBytes(of: cutout)
        XCTAssertEqual(result, source)
    }

    func testFullyTransparentMaskRemovesEveryPixel() throws {
        let image = try StripedSubjectScene(size: 64).photo()
        let cutout = try EdgeAwareMaskRefiner().cutout(from: image, coarseMask: try solidMask(white: false))
        let alpha = try rgbaBytes(of: cutout).enumerated().filter { $0.offset % 4 == 3 }.map(\.element)
        XCTAssertEqual(alpha.max(), 0)
    }

    func testTinyImagesKeepTheirSize() throws {
        for (width, height) in [(1, 1), (1, 5), (5, 1), (3, 2)] {
            let image = try makeRGBImage(width: width, height: height) { context in
                context.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            let kept = try EdgeAwareMaskRefiner().cutout(from: image, coarseMask: try solidMask(white: true))
            XCTAssertEqual(kept.width, width)
            XCTAssertEqual(kept.height, height)
            XCTAssertEqual(try rgbaBytes(of: kept), try rgbaBytes(of: image), "\(width)×\(height)")

            let removed = try EdgeAwareMaskRefiner().refinedMask(for: image, coarseMask: try solidMask(white: false))
            XCTAssertEqual(try grayBytes(of: removed, width: width, height: height).max(), 0, "\(width)×\(height)")
        }
    }

    /// A gray photo has no colour to separate by; the colour guide falls back to
    /// brightness and still finds the edge.
    func testGrayscalePhotoIsRefinedByBrightness() throws {
        let size = 128
        let photo = try makeImage(width: size, height: size, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) { context in
            context.setFillColor(gray: 0.85, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            context.setFillColor(gray: 0.15, alpha: 1)
            context.fillEllipse(in: CGRect(x: 30, y: 30, width: 68, height: 68))
        }
        let truth = try makeImage(width: size, height: size, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            context.setFillColor(gray: 1, alpha: 1)
            context.fillEllipse(in: CGRect(x: 30, y: 30, width: 68, height: 68))
        }
        let coarse = try downscaled(truth, longEdge: 16)
        let truthBytes = try grayBytes(of: truth, width: size, height: size)
        let refiner = EdgeAwareMaskRefiner(coarseMaskLongEdge: 16)

        let refined = try grayBytes(of: try refiner.refinedMask(for: photo, coarseMask: coarse), width: size, height: size)
        let scaledUp = try grayBytes(of: coarse, width: size, height: size)
        XCTAssertLessThan(meanAbsoluteError(refined, truthBytes), meanAbsoluteError(scaledUp, truthBytes) * 0.5)
    }

    /// 16-bit and CMYK photos are read through an 8-bit RGB copy; the cut comes back as
    /// 8-bit premultiplied RGBA at the same size.
    func testSixteenBitAndCMYKPhotosAreAccepted() throws {
        let size = 48
        let sixteenBit = try makeImage(
            width: size, height: size,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitsPerComponent: 16,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) { context in
            context.setFillColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
        let cmyk = try makeImage(
            width: size, height: size,
            space: CGColorSpaceCreateDeviceCMYK(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) { context in
            context.setFillColor(cyan: 0.1, magenta: 0.7, yellow: 0.2, black: 0.1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
        for photo in [sixteenBit, cmyk] {
            let cutout = try EdgeAwareMaskRefiner().cutout(from: photo, coarseMask: try solidMask(white: true))
            XCTAssertEqual(cutout.width, size)
            XCTAssertEqual(cutout.height, size)
            XCTAssertEqual(cutout.bitsPerComponent, 8)
            let alpha = try rgbaBytes(of: cutout).enumerated().filter { $0.offset % 4 == 3 }.map(\.element)
            XCTAssertEqual(alpha.min(), 255)
        }
    }

    /// A photo that is already partly transparent keeps that transparency; the matte
    /// only ever removes more.
    func testExistingTransparencyIsKept() throws {
        let size = 32
        let photo = try makeRGBImage(width: size, height: size) { context in
            context.setFillColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 0.5)
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
        let cutout = try EdgeAwareMaskRefiner().cutout(from: photo, coarseMask: try solidMask(white: true))
        let alpha = try rgbaBytes(of: cutout).enumerated().filter { $0.offset % 4 == 3 }.map { Int($0.element) }
        XCTAssertEqual(alpha.min(), alpha.max())
        XCTAssertEqual(Double(alpha[0]), 127.5, accuracy: 1)
    }

    // MARK: - Vision mask handling

    /// Vision fades its mask out over the last pixels at the frame. Those values are
    /// replaced by the ones just inside, on all four sides.
    func testBorderFadeIsReplacedByTheValuesJustInside() {
        let width = 12, height = 10, inset = 2
        var values = [Float](repeating: 1, count: width * height)
        for y in 0..<height {
            for x in 0..<width where x < inset || y < inset || x >= width - inset || y >= height - inset {
                values[y * width + x] = 0.3
            }
        }
        values[5 * width + 2] = 0.8 // a real value just inside the left fade
        let repaired = VisionBackgroundRemover.extendingBorders(
            EdgeAwareMaskRefiner.Plane(width: width, height: height, values: values),
            by: inset
        )
        XCTAssertEqual(repaired.values.min(), 0.8)
        XCTAssertEqual(repaired.values[5 * width + 0], 0.8, "the left edge takes the value just inside")
        XCTAssertEqual(repaired.values[0], 1)
        XCTAssertEqual(repaired.values[(height - 1) * width + width - 1], 1)
    }

    func testBorderRepairLeavesPlanesTooSmallForItAlone() {
        let plane = EdgeAwareMaskRefiner.Plane(width: 4, height: 4, values: (0..<16).map(Float.init))
        XCTAssertEqual(VisionBackgroundRemover.extendingBorders(plane, by: 2).values, plane.values)
    }

    /// Vision's scaled mask arrives as a pixel buffer whose rows can be padded; float
    /// and byte buffers both read back row by row.
    func testReadsFloatAndByteMaskBuffersWithPaddedRows() throws {
        let width = 5, height = 3
        let floatBuffer = try pixelBuffer(
            width: width, height: height, bytesPerPixel: 4, format: kCVPixelFormatType_OneComponent32Float
        ) { base, bytesPerRow in
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float.self)
                for x in 0..<width { row[x] = Float(y * width + x) / 20 }
            }
        }
        let floats = try VisionBackgroundRemover.plane(from: floatBuffer, width: width, height: height)
        XCTAssertEqual(floats.values, (0..<(width * height)).map { Float($0) / 20 })

        let byteBuffer = try pixelBuffer(
            width: width, height: height, bytesPerPixel: 1, format: kCVPixelFormatType_OneComponent8
        ) { base, bytesPerRow in
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { row[x] = UInt8(y * width + x) * 17 }
            }
        }
        let bytes = try VisionBackgroundRemover.plane(from: byteBuffer, width: width, height: height)
        for (index, value) in bytes.values.enumerated() {
            XCTAssertEqual(value, Float(index * 17) / 255, accuracy: 1e-6)
        }

        XCTAssertThrowsError(try VisionBackgroundRemover.plane(from: byteBuffer, width: width + 1, height: height))
    }

    // MARK: - Fixtures

    /// A disc of black and white stripes on a blue backdrop, with one-pixel dark strands
    /// running out from its rim like loose hair.
    private struct StripedSubjectScene {
        let size: Int
        var center: Double { Double(size) / 2 }
        var radius: Double { Double(size) * 0.27 }
        var strandEnd: Double { radius + Double(size) * 0.06 }

        func photo() throws -> CGImage {
            try makeRGBImage(width: size, height: size) { context in
                // A gentle gradient, so the backdrop is not a single flat colour.
                for y in 0..<size {
                    let t = CGFloat(y) / CGFloat(size)
                    context.setFillColor(red: 0.28 + 0.06 * t, green: 0.52 + 0.06 * t, blue: 0.86, alpha: 1)
                    context.fill(CGRect(x: 0, y: y, width: size, height: 1))
                }
                context.saveGState()
                context.addEllipse(in: discRect)
                context.clip()
                let stripe = max(2, size / 40)
                for row in stride(from: 0, to: size, by: stripe) {
                    let light = (row / stripe) % 2 == 0
                    context.setFillColor(red: light ? 0.96 : 0.06, green: light ? 0.95 : 0.06, blue: light ? 0.92 : 0.08, alpha: 1)
                    context.fill(CGRect(x: 0, y: row, width: size, height: stripe))
                }
                context.restoreGState()
                drawStrands(in: context, gray: nil)
            }
        }

        func truthMask() throws -> CGImage {
            try makeImage(width: size, height: size, space: CGColorSpaceCreateDeviceGray(),
                          bitmapInfo: CGImageAlphaInfo.none.rawValue) { context in
                context.setFillColor(gray: 0, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: size, height: size))
                context.setFillColor(gray: 1, alpha: 1)
                context.fillEllipse(in: discRect)
                drawStrands(in: context, gray: 1)
            }
        }

        /// The truth shrunk to `longEdge` pixels: what a small segmentation model sees.
        func coarseMask(longEdge: Int) throws -> CGImage {
            try downscaled(try truthMask(), longEdge: longEdge)
        }

        /// Pixel indices on the strands' outer halves, well past the disc's rim.
        func strandTipPixels() -> [Int] {
            let inner = radius + (strandEnd - radius) * 0.5
            return (0..<(size * size)).filter { index in
                let x = Double(index % size) + 0.5 - center, y = Double(index / size) + 0.5 - center
                let distance = (x * x + y * y).squareRoot()
                guard distance > inner, distance < strandEnd - 1 else { return false }
                let angle = atan2(y, x)
                return strandAngles.contains { abs(remainder(angle - $0, 2 * .pi)) * distance < 0.5 }
            }
        }

        func pixels(withinRadius limit: Double) -> [Int] {
            (0..<(size * size)).filter { index in
                let x = Double(index % size) + 0.5 - center, y = Double(index / size) + 0.5 - center
                return (x * x + y * y).squareRoot() < limit
            }
        }

        private var discRect: CGRect {
            CGRect(x: center - radius, y: center - radius, width: radius * 2, height: radius * 2)
        }

        private var strandAngles: [Double] { (0..<12).map { Double($0) * .pi / 6 + 0.13 } }

        private func drawStrands(in context: CGContext, gray: CGFloat?) {
            if let gray {
                context.setStrokeColor(gray: gray, alpha: 1)
            } else {
                context.setStrokeColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1)
            }
            context.setLineWidth(1)
            for angle in strandAngles {
                // Image rows run top-down in the index maths, CG draws bottom-up.
                let dx = cos(angle), dy = -sin(angle)
                context.move(to: CGPoint(x: center + dx * (radius - 2), y: center + dy * (radius - 2)))
                context.addLine(to: CGPoint(x: center + dx * strandEnd, y: center + dy * strandEnd))
            }
            context.strokePath()
        }
    }

    private func solidMask(white: Bool) throws -> CGImage {
        try makeImage(width: 1, height: 1, space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue) { context in
            context.setFillColor(gray: white ? 1 : 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }

    /// Mean absolute difference, as a fraction of full scale.
    private func meanAbsoluteError(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var total = 0
        for (left, right) in zip(a, b) {
            total += abs(Int(left) - Int(right))
        }
        return Double(total) / Double(a.count) / 255
    }

    private func pixelBuffer(
        width: Int,
        height: Int,
        bytesPerPixel: Int,
        format: OSType,
        fill: (UnsafeMutableRawPointer, Int) -> Void
    ) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        // A 64-byte row alignment pads these narrow rows.
        let attributes = [kCVPixelBufferBytesPerRowAlignmentKey: 64] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, attributes, &buffer), kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        XCTAssertGreaterThan(bytesPerRow, width * bytesPerPixel, "rows should be padded for this test to mean something")
        fill(try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer)), bytesPerRow)
        return pixelBuffer
    }
}

// MARK: - Image helpers

private func makeRGBImage(width: Int, height: Int, draw: (CGContext) -> Void) throws -> CGImage {
    try makeImage(
        width: width,
        height: height,
        space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        draw: draw
    )
}

private func makeImage(
    width: Int,
    height: Int,
    space: CGColorSpace,
    bitsPerComponent: Int = 8,
    bitmapInfo: UInt32,
    draw: (CGContext) -> Void
) throws -> CGImage {
    let context = try XCTUnwrap(CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: bitsPerComponent,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: bitmapInfo
    ))
    draw(context)
    return try XCTUnwrap(context.makeImage())
}

private func downscaled(_ image: CGImage, longEdge: Int) throws -> CGImage {
    let scale = Double(longEdge) / Double(max(image.width, image.height))
    let width = max(1, Int((Double(image.width) * scale).rounded()))
    let height = max(1, Int((Double(image.height) * scale).rounded()))
    return try makeImage(width: width, height: height, space: CGColorSpaceCreateDeviceGray(),
                         bitmapInfo: CGImageAlphaInfo.none.rawValue) { context in
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
}

/// `image` drawn into an 8-bit gray buffer of the given size (stretched if needed).
private func grayBytes(of image: CGImage, width: Int, height: Int) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: width * height)
    let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
        guard let context = CGContext(
            data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return false }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    XCTAssertTrue(drawn)
    return bytes
}

/// `image` as premultiplied sRGB RGBA bytes, top row first.
private func rgbaBytes(of image: CGImage) throws -> [UInt8] {
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
    let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
        guard let context = CGContext(
            data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    XCTAssertTrue(drawn)
    return bytes
}
