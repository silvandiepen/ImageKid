import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Vision

/// Built-in background remover using Apple Vision's foreground instance mask.
/// Available on macOS 14+ and iOS 17+, on-device, with no model download. This
/// is the cross-platform equivalent of the app's "Built-in" engine.
///
/// Vision predicts its mask at 512 px, so on its own the cut runs smoothly past
/// hair and fine edges. By default the mask is pulled onto the photo's own edges
/// by `EdgeAwareMaskRefiner` before the background is removed.
public struct VisionBackgroundRemover: BackgroundRemover {
    /// Refine Vision's mask against the photo. Off gives Vision's mask as is.
    public var refinesEdges: Bool
    /// The refinement settings.
    public var refiner: EdgeAwareMaskRefiner

    public init(refinesEdges: Bool = true, refiner: EdgeAwareMaskRefiner = EdgeAwareMaskRefiner()) {
        self.refinesEdges = refinesEdges
        self.refiner = refiner
    }

    public func removeBackground(
        from image: CGImage,
        progress: InferenceProgressHandler?
    ) async throws -> CGImage {
        progress?(InferenceProgress(detail: "Finding the subject", fraction: nil))
        let result = refinesEdges
            ? try refinedCutout(of: image, progress: progress)
            : try visionCutout(of: image)
        progress?(InferenceProgress(detail: "Done", fraction: 1))
        return result
    }

    /// Vision's own composite: the image masked by its 512 px prediction.
    private func visionCutout(of image: CGImage) throws -> CGImage {
        let (handler, observation) = try foreground(in: image)
        let maskedBuffer = try observation.generateMaskedImage(
            ofInstances: observation.allInstances,
            from: handler,
            croppedToInstancesExtent: false
        )

        let output = CIImage(cvPixelBuffer: maskedBuffer)
        let context = CIContext(options: [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull()
        ])
        guard let result = context.createCGImage(output, from: output.extent) else {
            throw InferenceError.outputDecodingFailed
        }
        return result
    }

    /// Vision's mask for the working copy, refined against the photo and applied at
    /// full resolution. Vision reads its input at 512 px anyway, so running it on the
    /// working copy returns the same mask at the size the filter needs.
    private func refinedCutout(of image: CGImage, progress: InferenceProgressHandler?) throws -> CGImage {
        let (source, working) = try refiner.prepare(image)
        let (handler, observation) = try foreground(in: try working.makeImage())
        let scaled = try observation.generateScaledMaskForImage(
            forInstances: observation.allInstances,
            from: handler
        )
        let coarsePixel = Double(max(working.width, working.height)) / max(refiner.coarseMaskLongEdge, 1)
        let mask = Self.extendingBorders(
            try Self.plane(from: scaled, width: working.width, height: working.height),
            by: Int((2 * coarsePixel).rounded(.up))
        )

        progress?(InferenceProgress(detail: "Refining the edges", fraction: nil))
        return try refiner.cutout(source: source, working: working, coarseMask: mask)
    }

    /// Vision treats everything beyond the frame as background, so its mask fades out
    /// over the last coarse pixel or two wherever the subject runs off the edge. The
    /// filter would spread that fade into a see-through band along the border of every
    /// cropped portrait, so the values from just inside it are carried out to the edge.
    static func extendingBorders(_ plane: EdgeAwareMaskRefiner.Plane, by inset: Int) -> EdgeAwareMaskRefiner.Plane {
        let width = plane.width
        let height = plane.height
        guard inset > 0, width > 2 * inset, height > 2 * inset else { return plane }
        var values = plane.values
        values.withUnsafeMutableBufferPointer { pixels in
            let base = pixels.baseAddress!
            for y in 0..<inset {
                (base + y * width).update(from: base + inset * width, count: width)
                let bottom = height - 1 - y
                (base + bottom * width).update(from: base + (height - 1 - inset) * width, count: width)
            }
            for y in 0..<height {
                let row = base + y * width
                for x in 0..<inset {
                    row[x] = row[inset]
                    row[width - 1 - x] = row[width - 1 - inset]
                }
            }
        }
        return EdgeAwareMaskRefiner.Plane(width: width, height: height, values: values)
    }

    private func foreground(in image: CGImage) throws -> (VNImageRequestHandler, VNInstanceMaskObservation) {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw InferenceError.noForegroundFound
        }
        return (handler, observation)
    }

    /// Vision's scaled mask (one float or byte component per pixel) as a 0…1 plane.
    static func plane(from buffer: CVPixelBuffer, width: Int, height: Int) throws -> EdgeAwareMaskRefiner.Plane {
        guard CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height else {
            throw InferenceError.outputDecodingFailed
        }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw InferenceError.outputDecodingFailed }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

        var values = [Float](repeating: 0, count: width * height)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float.self)
                values.withUnsafeMutableBufferPointer { plane in
                    (plane.baseAddress! + y * width).update(from: row, count: width)
                }
            }
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                values.withUnsafeMutableBufferPointer { plane in
                    for x in 0..<width { plane[y * width + x] = Float(row[x]) / 255 }
                }
            }
        default:
            throw InferenceError.outputDecodingFailed
        }
        return EdgeAwareMaskRefiner.Plane(width: width, height: height, values: values)
    }
}
