import Accelerate
import CoreGraphics
import Foundation

/// Pulls a coarse subject mask onto the edges of the photo it was predicted from.
///
/// Segmentation models such as Vision's foreground-instance request predict a small
/// mask (512 px on the long edge) that is then scaled up to the photo, so the cut runs
/// smoothly past hair, fur and fine edges instead of along them. A guided filter (He,
/// Sun & Tang, "Guided Image Filtering", TPAMI 2013) refits the mask, window by window,
/// as a linear function of the photo's own colour, which moves the edge onto the colour
/// boundary the photo actually has. The guide is the full RGB colour rather than
/// luminance: a subject and a background of the same brightness still differ in colour,
/// and high-contrast texture inside the subject (stripes, print, dark hair on a light
/// face) can be explained by colour instead of leaking into the mask.
///
/// It runs as a *fast* guided filter (He & Sun, 2015): the per-window coefficients are
/// solved on a copy no larger than `workingLongEdge`, then scaled up and applied to the
/// full-resolution colours, so single strands still come from the full image while the
/// cost stays bounded by the working size.
public struct EdgeAwareMaskRefiner: Sendable {
    /// The resolution, on its long edge, of the coarse mask being refined. Vision's
    /// foreground mask is predicted at 512 px whatever the input size.
    public var coarseMaskLongEdge: Double
    /// Window radius, in pixels of the coarse mask. A window only learns which colours
    /// are subject when it reaches certain pixels on both sides of the uncertain band —
    /// the coarse mask's soft edge (about two of its pixels) plus the background margin
    /// — and sees enough of the subject's texture there. Three reaches across that band;
    /// much larger starts pulling in unrelated edges nearby.
    public var radiusInCoarsePixels: Double
    /// Regularisation (in 0…1 colour units, squared): how much colour variation a
    /// window needs before the mask follows it. Smaller follows finer strands. The
    /// default, 0.01², sits just above the noise of an 8-bit photo, so any colour edge
    /// the eye can see counts.
    public var epsilon: Float
    /// The coefficients are solved on a copy at most this long on its long edge.
    public var workingLongEdge: Int
    /// Refined alpha at or below this is made fully transparent. Clears the faint
    /// haze a window's linear fit leaves on plain background next to an edge.
    public var transparentBelow: Float
    /// Refined alpha at or above this is made fully opaque, for the same reason on
    /// the subject side. Values in between are stretched to fill 0…1.
    public var opaqueAbove: Float
    /// Coarse values at or above this count as certain subject, at or below
    /// `confidentBackground` as certain background; everything between is the uncertain
    /// band along the edge. A scaled-up mask is soft *and* misplaced there (shrinking a
    /// shape to 512 px and back pulls its outline inwards), so each window's colour fit
    /// learns only from the certain pixels, and the band takes its alpha from its colour.
    /// Inside the certain subject the refined alpha also never drops below 1, so
    /// high-contrast texture near an edge cannot dent the subject.
    public var confidentSubject: Float
    /// See `confidentSubject`.
    public var confidentBackground: Float
    /// How far, in coarse-mask pixels, the uncertain band reaches out past the coarse
    /// mask's own soft edge into what it calls background. A small model misses strands
    /// just beyond its edge while still being sure of itself there; the margin lets
    /// colour decide those pixels too.
    public var backgroundMarginInCoarsePixels: Double

    public init(
        coarseMaskLongEdge: Double = 512,
        radiusInCoarsePixels: Double = 3,
        epsilon: Float = 1e-4,
        workingLongEdge: Int = 1024,
        transparentBelow: Float = 0.06,
        opaqueAbove: Float = 0.96,
        confidentSubject: Float = 0.98,
        confidentBackground: Float = 0.02,
        backgroundMarginInCoarsePixels: Double = 1
    ) {
        self.coarseMaskLongEdge = coarseMaskLongEdge
        self.radiusInCoarsePixels = radiusInCoarsePixels
        self.epsilon = epsilon
        self.workingLongEdge = workingLongEdge
        self.transparentBelow = transparentBelow
        self.opaqueAbove = opaqueAbove
        self.confidentSubject = confidentSubject
        self.confidentBackground = confidentBackground
        self.backgroundMarginInCoarsePixels = backgroundMarginInCoarsePixels
    }

    // MARK: - Public entry points

    /// `image` with its background cut away along `coarseMask` (white = subject),
    /// refined onto the image's own edges. The mask may be any size; it is stretched
    /// over the image. The result is premultiplied RGBA at the image's pixel size.
    public func cutout(from image: CGImage, coarseMask: CGImage) throws -> CGImage {
        let source = try RGBABitmap(drawing: image)
        let working = try workingBitmap(for: source)
        let mask = try Self.grayPlane(of: coarseMask, width: working.width, height: working.height)
        return try cutout(source: source, working: working, coarseMask: mask)
    }

    /// Only the refined alpha for `image` (white = subject), as an 8-bit gray image at
    /// the image's pixel size. `image`'s own transparency is not included.
    public func refinedMask(for image: CGImage, coarseMask: CGImage) throws -> CGImage {
        let source = try RGBABitmap(drawing: image)
        let working = try workingBitmap(for: source)
        let mask = try Self.grayPlane(of: coarseMask, width: working.width, height: working.height)
        let coefficients = try coefficients(guide: working, coarseMask: mask)
        let width = source.width
        var alpha = [UInt8](repeating: 0, count: width * source.height)
        let row = UnsafeMutablePointer<Float>.allocate(capacity: width)
        defer { row.deallocate() }
        var byteRange: Float = 255
        alpha.withUnsafeMutableBufferPointer { output in
            applyCoefficients(coefficients, fullResolution: source) { y, coverage in
                vDSP_vsmul(coverage, 1, &byteRange, row, 1, vDSP_Length(width))
                vDSP_vfixru8(row, 1, output.baseAddress! + y * width, 1, vDSP_Length(width))
            }
        }
        return try Self.grayImage(alpha, width: width, height: source.height)
    }

    // MARK: - Pipeline pieces used by `VisionBackgroundRemover`

    /// The image drawn into an RGBA buffer, and a working copy for solving the filter.
    func prepare(_ image: CGImage) throws -> (source: RGBABitmap, working: RGBABitmap) {
        let source = try RGBABitmap(drawing: image)
        return (source, try workingBitmap(for: source))
    }

    /// Cuts `source` out along `coarseMask` (at the working copy's size, 0…1).
    func cutout(source: RGBABitmap, working: RGBABitmap, coarseMask: Plane) throws -> CGImage {
        let coefficients = try coefficients(guide: working, coarseMask: coarseMask)
        var output = source.pixels
        let width = source.width
        let length = vDSP_Length(width)
        let channel = UnsafeMutablePointer<Float>.allocate(capacity: width)
        defer { channel.deallocate() }
        output.withUnsafeMutableBufferPointer { pixels in
            applyCoefficients(coefficients, fullResolution: source) { y, coverage in
                let start = pixels.baseAddress! + y * source.bytesPerRow
                // Premultiplied pixels: every channel, alpha included, scales by the coverage.
                for component in 0..<4 {
                    vDSP_vfltu8(start + component, 4, channel, 1, length)
                    vDSP_vmul(channel, 1, coverage, 1, channel, 1, length)
                    vDSP_vfixru8(channel, 1, start + component, 4, length)
                }
            }
        }
        return try RGBABitmap(width: source.width, height: source.height, colorSpace: source.colorSpace, pixels: output)
            .makeImage()
    }

    // MARK: - Sizes

    func workingBitmap(for source: RGBABitmap) throws -> RGBABitmap {
        let longEdge = max(source.width, source.height)
        guard longEdge > workingLongEdge, workingLongEdge > 0 else { return source }
        let scale = Double(workingLongEdge) / Double(longEdge)
        let width = max(1, Int((Double(source.width) * scale).rounded()))
        let height = max(1, Int((Double(source.height) * scale).rounded()))
        return try source.resized(width: width, height: height)
    }

    // MARK: - Solving

    /// The linear model for `guide`, fitted to the certain parts of `coarseMask` (same
    /// size, 0…1).
    func coefficients(guide: RGBABitmap, coarseMask: Plane) throws -> Coefficients {
        guard coarseMask.width == guide.width, coarseMask.height == guide.height else {
            throw InferenceError.inputPreparationFailed
        }
        let subject = Self.atOrAbove(coarseMask.values, confidentSubject)
        let background = try Self.eroded(
            Self.atOrAbove(vDSP.negative(coarseMask.values), -confidentBackground),
            width: guide.width,
            height: guide.height,
            radius: coarsePixels(backgroundMarginInCoarsePixels, working: guide)
        )
        // Certain pixels count a hundred times more than uncertain ones. The uncertain
        // ones keep a little weight so a window that lies wholly inside the band still
        // has a fit — the ordinary, unweighted one.
        let weights = vDSP.add(0.01, vDSP.multiply(0.99, vDSP.add(subject, background)))
        let radius = workingRadius(working: guide)
        // Only a window that saw certain subject *and* certain background knows which
        // colours are which. A window that saw one side learns the other from the
        // uncertain ramp, i.e. from the misplaced edge being corrected. So when the
        // windows' fits are averaged into a pixel, each counts by the product of its
        // two certain shares; the constant keeps the plain average wherever no window
        // saw both sides.
        let subjectShare = try Self.boxMean(subject, width: guide.width, height: guide.height, radius: radius)
        let backgroundShare = try Self.boxMean(background, width: guide.width, height: guide.height, radius: radius)
        let trust = vDSP.add(1e-6, vDSP.multiply(subjectShare, backgroundShare))
        var coefficients = try Self.coefficients(
            guide: guide,
            mask: coarseMask,
            weights: weights,
            trust: trust,
            radius: radius,
            epsilon: epsilon
        )
        coefficients.floor = subject
        return coefficients
    }

    /// A 0/1 region shrunk by `radius`: 1 only where the whole (2r+1)² window is 1.
    static func eroded(_ region: [Float], width: Int, height: Int, radius: Int) throws -> [Float] {
        guard radius > 0 else { return region }
        let span = Float(2 * radius + 1)
        // A window with a single 0 in it averages at most 1 − 1/span²; half of that
        // step is a safe line between "all ones" and "not all ones".
        return atOrAbove(try boxMean(region, width: width, height: height, radius: radius), 1 - 0.5 / (span * span))
    }

    /// 1 where `values` is at least `level`, 0 elsewhere.
    static func atOrAbove(_ values: [Float], _ level: Float) -> [Float] {
        var threshold = level
        var half: Float = 0.5
        var signs = [Float](repeating: 0, count: values.count)
        // ±0.5 either side of the threshold, then shifted to 0 / 1.
        vDSP_vthrsc(values, 1, &threshold, &half, &signs, 1, vDSP_Length(signs.count))
        return vDSP.add(0.5, signs)
    }

    /// The filter radius at the working size: `radiusInCoarsePixels` coarse-mask
    /// pixels, measured in working pixels.
    func workingRadius(working: RGBABitmap) -> Int {
        max(1, coarsePixels(radiusInCoarsePixels, working: working))
    }

    /// `count` coarse-mask pixels, measured in pixels of the working copy.
    func coarsePixels(_ count: Double, working: RGBABitmap) -> Int {
        let workingLong = Double(max(working.width, working.height))
        let coarsePixel = workingLong / max(coarseMaskLongEdge, 1)
        return Int((count * coarsePixel).rounded())
    }

    // MARK: - The guided filter

    /// A single-channel float image, row-major, top row first.
    struct Plane {
        var width: Int
        var height: Int
        var values: [Float]
    }

    /// Per-pixel linear model `alpha = aR·R + aG·G + aB·B + b`, averaged over every
    /// window covering the pixel, at the working size, plus the lowest alpha each pixel
    /// may take (1 inside the certain subject, 0 elsewhere).
    struct Coefficients {
        var width: Int
        var height: Int
        var red: [Float]
        var green: [Float]
        var blue: [Float]
        var offset: [Float]
        var floor: [Float]
    }

    /// The fit for every window, each pixel counted by `weights`, then every pixel's
    /// model averaged over the windows covering it, each window counted by `trust`
    /// (both the size of the guide).
    static func coefficients(
        guide: RGBABitmap,
        mask: Plane,
        weights: [Float],
        trust: [Float],
        radius: Int,
        epsilon: Float
    ) throws -> Coefficients {
        let width = guide.width
        let height = guide.height
        let count = width * height
        guard mask.width == width, mask.height == height, weights.count == count, trust.count == count else {
            throw InferenceError.inputPreparationFailed
        }
        // The guide is centred on its overall colour first. The fit does not depend on
        // where the colour origin sits, but the window variances below are differences
        // of two means, and smaller values lose less precision in that subtraction.
        let (red, green, blue) = guide.colourPlanes()
        let centre = (vDSP.mean(red), vDSP.mean(green), vDSP.mean(blue))
        let r = vDSP.add(-centre.0, red)
        let g = vDSP.add(-centre.1, green)
        let bl = vDSP.add(-centre.2, blue)

        func mean(_ values: [Float]) throws -> [Float] {
            try boxMean(values, width: width, height: height, radius: radius)
        }
        let windowWeight = try mean(weights)
        /// Weighted mean over each window: box(w·x) / box(w).
        func weightedMean(_ values: [Float]) throws -> [Float] {
            vDSP.divide(try mean(vDSP.multiply(weights, values)), windowWeight)
        }
        func product(_ a: [Float], _ b: [Float]) -> [Float] { vDSP.multiply(a, b) }
        /// Local covariance: mean(a·b) − mean(a)·mean(b), weighted.
        func covariance(_ a: [Float], _ b: [Float], _ meanA: [Float], _ meanB: [Float]) throws -> [Float] {
            vDSP.subtract(try weightedMean(product(a, b)), product(meanA, meanB))
        }

        let meanR = try weightedMean(r)
        let meanG = try weightedMean(g)
        let meanB = try weightedMean(bl)
        let meanP = try weightedMean(mask.values)

        let window = WindowStatistics(
            rr: try covariance(r, r, meanR, meanR),
            rg: try covariance(r, g, meanR, meanG),
            rb: try covariance(r, bl, meanR, meanB),
            gg: try covariance(g, g, meanG, meanG),
            gb: try covariance(g, bl, meanG, meanB),
            bb: try covariance(bl, bl, meanB, meanB),
            rp: try covariance(r, mask.values, meanR, meanP),
            gp: try covariance(g, mask.values, meanG, meanP),
            bp: try covariance(bl, mask.values, meanB, meanP)
        )
        let (aR, aG, aB) = window.slopes(epsilon: Double(epsilon))

        // b = mean(p) − a · mean(I), then moved back from the centred colours to the
        // photo's own: a · (I − centre) + b = a · I + (b − a · centre).
        let b = vDSP.subtract(
            meanP,
            vDSP.add(
                vDSP.add(product(aR, vDSP.add(centre.0, meanR)), product(aG, vDSP.add(centre.1, meanG))),
                product(aB, vDSP.add(centre.2, meanB))
            )
        )

        let totalTrust = try mean(trust)
        /// A pixel's share of the windows' fits: box(trust · x) / box(trust).
        func trustedMean(_ values: [Float]) throws -> [Float] {
            vDSP.divide(try mean(vDSP.multiply(trust, values)), totalTrust)
        }

        return Coefficients(
            width: width,
            height: height,
            red: try trustedMean(aR),
            green: try trustedMean(aG),
            blue: try trustedMean(aB),
            offset: try trustedMean(b),
            floor: [Float](repeating: 0, count: count)
        )
    }

    /// The colour covariance of every window and the colour's covariance with the mask.
    struct WindowStatistics {
        var rr, rg, rb, gg, gb, bb: [Float]
        var rp, gp, bp: [Float]

        /// a = (Σ + εI)⁻¹ · cov(I, p) for every window.
        ///
        /// A window holding two colours has a covariance of rank one, so Σ + εI is
        /// nearly singular there — which is exactly where the edge is. Its determinant
        /// comes out of terms hundreds of times larger than itself, more cancellation
        /// than single precision survives, so the 3×3 solve runs in double precision,
        /// a block of pixels at a time to keep the extra memory small.
        func slopes(epsilon: Double) -> (red: [Float], green: [Float], blue: [Float]) {
            let count = rr.count
            var red = [Float](repeating: 0, count: count)
            var green = [Float](repeating: 0, count: count)
            var blue = [Float](repeating: 0, count: count)
            let block = 16_384

            for start in stride(from: 0, to: count, by: block) {
                let range = start..<min(start + block, count)
                func wide(_ values: [Float]) -> [Double] { vDSP.floatToDouble(values[range]) }
                func product(_ a: [Double], _ b: [Double]) -> [Double] { vDSP.multiply(a, b) }
                func minor(_ a: [Double], _ b: [Double], _ c: [Double], _ d: [Double]) -> [Double] {
                    vDSP.subtract(product(a, b), product(c, d))
                }

                let s00 = vDSP.add(epsilon, wide(rr)), s11 = vDSP.add(epsilon, wide(gg))
                let s22 = vDSP.add(epsilon, wide(bb))
                let s01 = wide(rg), s02 = wide(rb), s12 = wide(gb)
                let x = wide(rp), y = wide(gp), z = wide(bp)

                // The inverse of a symmetric 3×3 is its cofactor matrix over its determinant.
                let c00 = minor(s11, s22, s12, s12)
                let c01 = minor(s12, s02, s01, s22)
                let c02 = minor(s01, s12, s11, s02)
                let c11 = minor(s00, s22, s02, s02)
                let c12 = minor(s01, s02, s00, s12)
                let c22 = minor(s00, s11, s01, s01)
                let determinant = vDSP.add(vDSP.add(product(s00, c00), product(s01, c01)), product(s02, c02))

                func solve(_ u: [Double], _ v: [Double], _ w: [Double]) -> [Float] {
                    let numerator = vDSP.add(vDSP.add(product(u, x), product(v, y)), product(w, z))
                    return vDSP.doubleToFloat(vDSP.divide(numerator, determinant))
                }
                red.replaceSubrange(range, with: solve(c00, c01, c02))
                green.replaceSubrange(range, with: solve(c01, c11, c12))
                blue.replaceSubrange(range, with: solve(c02, c12, c22))
            }
            return (red, green, blue)
        }
    }

    /// Scales the coefficients up to `fullResolution` one row at a time (bilinear, pixel
    /// centres aligned), evaluates the linear model on that row's own colours, stretches
    /// `transparentBelow…opaqueAbove` to 0…1, raises it to the floor, and hands the
    /// row's alpha (`source.width` values) to `body`.
    func applyCoefficients(
        _ coefficients: Coefficients,
        fullResolution source: RGBABitmap,
        body: (_ row: Int, _ alpha: UnsafePointer<Float>) -> Void
    ) {
        var stretch = 1 / max(opaqueAbove - transparentBelow, .ulpOfOne)
        var shift = -transparentBelow * stretch
        let width = source.width
        let height = source.height
        let smallWidth = coefficients.width
        let smallHeight = coefficients.height
        let length = vDSP_Length(width)

        // Fractional source column for every output column.
        let columnScale = Float(smallWidth) / Float(width)
        let columns: [Float] = (0..<width).map { x in
            min(max((Float(x) + 0.5) * columnScale - 0.5, 0), Float(smallWidth - 1))
        }
        let rowScale = Float(smallHeight) / Float(height)

        let planes = [
            coefficients.red, coefficients.green, coefficients.blue, coefficients.offset, coefficients.floor
        ]
        // `vDSP_vlint` reads the element after each whole-number index, so the
        // blended row carries one padding value past its end.
        let blended = UnsafeMutablePointer<Float>.allocate(capacity: smallWidth + 1)
        let scaled = UnsafeMutablePointer<Float>.allocate(capacity: width * planes.count)
        let colour = UnsafeMutablePointer<Float>.allocate(capacity: width)
        let alpha = UnsafeMutablePointer<Float>.allocate(capacity: width)
        defer {
            blended.deallocate()
            scaled.deallocate()
            colour.deallocate()
            alpha.deallocate()
        }
        var zero: Float = 0
        var one: Float = 1
        var byteScale: Float = 1.0 / 255

        source.pixels.withUnsafeBufferPointer { pixels in
            columns.withUnsafeBufferPointer { columnIndices in
                for y in 0..<height {
                    let position = min(max((Float(y) + 0.5) * rowScale - 0.5, 0), Float(smallHeight - 1))
                    let top = Int(position)
                    let bottom = min(top + 1, smallHeight - 1)
                    var fraction = position - Float(top)

                    for index in planes.indices {
                        planes[index].withUnsafeBufferPointer { plane in
                            let upper = plane.baseAddress! + top * smallWidth
                            let lower = plane.baseAddress! + bottom * smallWidth
                            // blended = upper + fraction · (lower − upper)
                            vDSP_vintb(upper, 1, lower, 1, &fraction, blended, 1, vDSP_Length(smallWidth))
                        }
                        blended[smallWidth] = blended[smallWidth - 1]
                        vDSP_vlint(
                            blended, columnIndices.baseAddress!, 1,
                            scaled + index * width, 1, length, vDSP_Length(smallWidth + 1)
                        )
                    }

                    // alpha = aR·R + aG·G + aB·B + b, colours read from the full-size row.
                    alpha.update(from: scaled + 3 * width, count: width)
                    let start = pixels.baseAddress! + y * source.bytesPerRow
                    for component in 0..<3 {
                        vDSP_vfltu8(start + component, 4, colour, 1, length)
                        vDSP_vsmul(colour, 1, &byteScale, colour, 1, length)
                        vDSP_vma(colour, 1, scaled + component * width, 1, alpha, 1, alpha, 1, length)
                    }
                    vDSP_vsmsa(alpha, 1, &stretch, &shift, alpha, 1, length)
                    vDSP_vclip(alpha, 1, &zero, &one, alpha, 1, length)
                    vDSP_vmax(alpha, 1, scaled + 4 * width, 1, alpha, 1, length)
                    body(y, alpha)
                }
            }
        }
    }

    /// Mean over each (2r+1)² window, edges extended. Cost grows linearly with the
    /// radius; the radius at the working size stays small.
    static func boxMean(_ values: [Float], width: Int, height: Int, radius: Int) throws -> [Float] {
        guard radius > 0 else { return values }
        let span = 2 * radius + 1
        let kernel = [Float](repeating: 1 / Float(span), count: span)
        var source = values
        var horizontal = [Float](repeating: 0, count: values.count)
        var result = [Float](repeating: 0, count: values.count)
        let rowBytes = width * MemoryLayout<Float>.stride

        let status = source.withUnsafeMutableBytes { sourceBytes in
            horizontal.withUnsafeMutableBytes { horizontalBytes in
                result.withUnsafeMutableBytes { resultBytes in
                    kernel.withUnsafeBufferPointer { taps -> vImage_Error in
                        var input = vImage_Buffer(
                            data: sourceBytes.baseAddress, height: vImagePixelCount(height),
                            width: vImagePixelCount(width), rowBytes: rowBytes
                        )
                        var across = vImage_Buffer(
                            data: horizontalBytes.baseAddress, height: vImagePixelCount(height),
                            width: vImagePixelCount(width), rowBytes: rowBytes
                        )
                        var output = vImage_Buffer(
                            data: resultBytes.baseAddress, height: vImagePixelCount(height),
                            width: vImagePixelCount(width), rowBytes: rowBytes
                        )
                        let rows = vImageConvolve_PlanarF(
                            &input, &across, nil, 0, 0, taps.baseAddress!,
                            1, UInt32(span), 0, vImage_Flags(kvImageEdgeExtend)
                        )
                        guard rows == kvImageNoError else { return rows }
                        return vImageConvolve_PlanarF(
                            &across, &output, nil, 0, 0, taps.baseAddress!,
                            UInt32(span), 1, 0, vImage_Flags(kvImageEdgeExtend)
                        )
                    }
                }
            }
        }
        guard status == kvImageNoError else { throw InferenceError.outputDecodingFailed }
        return result
    }

    // MARK: - Conversions

    /// `image`'s gray levels, stretched to `width` × `height`, as 0…1.
    static func grayPlane(of image: CGImage, width: Int, height: Int) throws -> Plane {
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return false
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw InferenceError.inputPreparationFailed }
        var values = [Float](repeating: 0, count: width * height)
        vDSP_vfltu8(bytes, 1, &values, 1, vDSP_Length(bytes.count))
        values = vDSP.divide(values, 255)
        return Plane(width: width, height: height, values: values)
    }

    static func grayImage(_ bytes: [UInt8], width: Int, height: Int) throws -> CGImage {
        var copy = bytes
        let image = copy.withUnsafeMutableBytes { raw -> CGImage? in
            CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.makeImage()
        }
        guard let image else { throw InferenceError.outputDecodingFailed }
        return image
    }
}

/// An 8-bit premultiplied RGBA copy of an image, top row first, in the image's own RGB
/// colour space where Core Graphics can draw into it (sRGB otherwise).
struct RGBABitmap {
    let width: Int
    let height: Int
    let colorSpace: CGColorSpace
    var pixels: [UInt8]

    var bytesPerRow: Int { width * 4 }

    static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    init(width: Int, height: Int, colorSpace: CGColorSpace, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
        self.pixels = pixels
    }

    init(drawing image: CGImage) throws {
        let space = Self.drawableColorSpace(for: image)
        self = try Self.draw(image, width: image.width, height: image.height, colorSpace: space)
    }

    func resized(width: Int, height: Int) throws -> RGBABitmap {
        try Self.draw(makeImage(), width: width, height: height, colorSpace: colorSpace)
    }

    func makeImage() throws -> CGImage {
        var copy = pixels
        let image = copy.withUnsafeMutableBytes { raw -> CGImage? in
            CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: Self.bitmapInfo
            )?.makeImage()
        }
        guard let image else { throw InferenceError.outputDecodingFailed }
        return image
    }

    /// The red, green and blue channels as 0…1 planes.
    func colourPlanes() -> (red: [Float], green: [Float], blue: [Float]) {
        let count = width * height
        var planes = [[Float]](repeating: [Float](repeating: 0, count: count), count: 3)
        pixels.withUnsafeBufferPointer { bytes in
            for component in 0..<3 {
                vDSP_vfltu8(bytes.baseAddress! + component, 4, &planes[component], 1, vDSP_Length(count))
                planes[component] = vDSP.divide(planes[component], 255)
            }
        }
        return (planes[0], planes[1], planes[2])
    }

    private static func draw(_ image: CGImage, width: Int, height: Int, colorSpace: CGColorSpace) throws -> RGBABitmap {
        guard width > 0, height > 0 else { throw InferenceError.inputPreparationFailed }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw InferenceError.inputPreparationFailed }
        return RGBABitmap(width: width, height: height, colorSpace: colorSpace, pixels: pixels)
    }

    private static func drawableColorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput {
            return space
        }
        return ImageConversion.sRGB
    }
}
