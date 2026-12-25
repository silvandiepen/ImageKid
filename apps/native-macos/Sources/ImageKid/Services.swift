import AppKit
import ImageKidCore
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum MediaLoader {
    static func load(url: URL) throws -> MediaItem {
        let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType

        if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true {
            return .video(VideoSession(sourceURL: url))
        }

        guard let image = NSImage(contentsOf: url) else {
            throw MediaLoaderError.unsupportedFile
        }
        return .image(ImageSession(sourceURL: url, sourceImage: image))
    }
}

enum MediaLoaderError: LocalizedError {
    case unsupportedFile

    var errorDescription: String? {
        "ImageKid could not open this file."
    }
}

enum MediaItem {
    case image(ImageSession)
    case video(VideoSession)
}

protocol PromptImageEditProvider {
    var name: String { get }

    @MainActor
    func edit(image: NSImage, prompt: String) async throws -> NSImage
}

enum PromptImageEditError: LocalizedError {
    case missingCredential(String)
    case imageEncodingFailed
    case invalidResponse(String)
    case apiError(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .missingCredential(let providerName):
            "Add a \(providerName) credential in Settings before using prompted edits."
        case .imageEncodingFailed:
            "ImageKid could not prepare this image for prompted editing."
        case .invalidResponse(let providerName):
            "\(providerName) did not return an edited image."
        case .apiError(let message):
            message
        case .timedOut:
            "Magic took too long. Try again with a smaller selection, or check your connection."
        }
    }
}

enum PromptImageEditService {
    @MainActor
    static func edit(image: NSImage, prompt: String, provider: PromptImageEditProvider) async throws -> NSImage {
        try await provider.edit(image: image, prompt: prompt)
    }
}

enum PromptImageEditPayloadScope: Equatable {
    case fullImage
    case selection(CGRect)
}

struct PromptImageEditPayload {
    let image: NSImage
    let sourceImage: NSImage
    let scope: PromptImageEditPayloadScope
}

enum PromptImageEditPayloadBuilder {
    @MainActor
    static func payload(for session: ImageSession) throws -> PromptImageEditPayload {
        guard let sourceImage = ImageRenderer.render(session) else {
            throw PromptImageEditError.imageEncodingFailed
        }

        guard session.hasImageSelection, let selectionRect = session.selectionRect else {
            return PromptImageEditPayload(
                image: sourceImage,
                sourceImage: sourceImage,
                scope: .fullImage
            )
        }

        guard let cropped = ImageSelectionRenderer.crop(sourceImage, normalizedRect: selectionRect) else {
            throw PromptImageEditError.imageEncodingFailed
        }

        return PromptImageEditPayload(
            image: cropped,
            sourceImage: sourceImage,
            scope: .selection(selectionRect)
        )
    }
}

struct OpenAIPromptImageEditProvider: PromptImageEditProvider {
    private static let endpoint = URL(string: "https://api.openai.com/v1/images/edits")!
    private static let model = "gpt-image-1.5"

    let apiKey: String
    var name: String { "OpenAI" }

    @MainActor
    func edit(image: NSImage, prompt: String) async throws -> NSImage {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw PromptImageEditError.missingCredential(name) }
        guard let imageData = ImageRenderer.pngData(for: image) else {
            throw PromptImageEditError.imageEncodingFailed
        }

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")

        let boundary = "ImageKid-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipartBody(
            fields: [
                "model": Self.model,
                "prompt": trimmedPrompt,
                "size": "auto",
                "quality": "medium",
                "output_format": "png"
            ],
            files: [
                MultipartFile(
                    fieldName: "image",
                    fileName: "imagekid-source.png",
                    mimeType: "image/png",
                    data: imageData
                )
            ],
            boundary: boundary
        )

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 420
        let session = URLSession(configuration: configuration)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw PromptImageEditError.timedOut
        }
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw PromptImageEditError.apiError(Self.apiErrorMessage(from: data) ?? "\(name) image editing failed.")
        }

        let editResponse = try JSONDecoder().decode(OpenAIImagesResponse.self, from: data)
        guard
            let base64 = editResponse.data?.first?.b64Json,
            let editedData = Data(base64Encoded: base64),
            let editedImage = NSImage(data: editedData)
        else {
            throw PromptImageEditError.invalidResponse(name)
        }

        return editedImage
    }

    private static func apiErrorMessage(from data: Data) -> String? {
        guard let response = try? JSONDecoder().decode(OpenAIErrorResponse.self, from: data) else {
            return nil
        }
        return response.error.message
    }

    private static func multipartBody(
        fields: [String: String],
        files: [MultipartFile],
        boundary: String
    ) -> Data {
        var body = Data()

        for (name, value) in fields {
            body.append("--\(boundary)\r\n")
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.append("\(value)\r\n")
        }

        for file in files {
            body.append("--\(boundary)\r\n")
            body.append(
                "Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.fileName)\"\r\n"
            )
            body.append("Content-Type: \(file.mimeType)\r\n\r\n")
            body.append(file.data)
            body.append("\r\n")
        }

        body.append("--\(boundary)--\r\n")
        return body
    }
}

private struct MultipartFile {
    let fieldName: String
    let fileName: String
    let mimeType: String
    let data: Data
}

private struct OpenAIImagesResponse: Decodable {
    let data: [OpenAIImageResponse]?
}

private struct OpenAIImageResponse: Decodable {
    let b64Json: String?

    enum CodingKeys: String, CodingKey {
        case b64Json = "b64_json"
    }
}

private struct OpenAIErrorResponse: Decodable {
    let error: OpenAIError
}

private struct OpenAIError: Decodable {
    let message: String
}

private extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}

@MainActor
struct WorkspaceItem: Identifiable {
    let id = UUID()
    var media: MediaItem

    var title: String {
        switch media {
        case .image(let session):
            return session.documentURL?.lastPathComponent
                ?? session.sourceURL?.lastPathComponent
                ?? "Pasted Image"
        case .video(let session):
            return session.sourceURL.lastPathComponent
        }
    }

    var isDirty: Bool {
        switch media {
        case .image(let session): session.isDirty
        case .video: false
        }
    }

    var thumbnail: NSImage? {
        switch media {
        case .image(let session): session.workingSourceImage
        case .video: nil
        }
    }
}

struct PixelSampler {
    static func color(in image: NSImage, at normalizedPoint: CGPoint) -> NSColor? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let coordinates = pixelCoordinates(
            normalizedPoint: normalizedPoint,
            width: cgImage.width,
            height: cgImage.height
        )
        return bitmap.colorAt(x: coordinates.x, y: coordinates.y)
    }

    static func pixelCoordinates(normalizedPoint: CGPoint, width: Int, height: Int) -> (x: Int, y: Int) {
        let x = min(max(Int(normalizedPoint.x * CGFloat(width)), 0), max(width - 1, 0))
        let y = min(max(Int(normalizedPoint.y * CGFloat(height)), 0), max(height - 1, 0))
        return (x, y)
    }
}

@MainActor
enum ImageRenderer {
    static func pngData(for image: NSImage) -> Data? {
        guard
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff)
        else {
            return nil
        }

        return bitmap.representation(using: .png, properties: [:])
    }

    static func render(_ session: ImageSession, options: ImageExportOptions = ImageExportOptions()) -> NSImage? {
        let targetSize = finalSize(for: session, options: options)
        return render(session, targetSize: targetSize, options: options, portion: .all)
    }

    static func renderedImage(
        for session: ImageSession,
        targetSize: CGSize,
        format: ImageExportFormat = .png,
        backgroundColor: NSColor = .white,
        upscaleEngine: UpscaleEngine = .standard,
        upscaleContentMode: UpscaleContentMode = .textAndUI
    ) throws -> NSImage {
        let naturalSize = session.croppedPixelSize
        let effectiveContentMode = ImageUpscaleService.resolvedContentMode(
            for: session.workingSourceImage,
            requestedMode: upscaleContentMode
        )
        let shouldUseBestQuality = upscaleEngine == .bestQuality
            && (effectiveContentMode == .textAndUI || ImageUpscaleService.isBestQualityRuntimeAvailable)
            && (targetSize.width > naturalSize.width || targetSize.height > naturalSize.height)

        let renderSize = shouldUseBestQuality ? naturalSize : targetSize
        let options = ImageExportOptions(format: format, backgroundColor: backgroundColor)
        guard var image = render(
            session,
            targetSize: renderSize,
            options: options,
            portion: shouldUseBestQuality ? .belowAnnotations : .all
        ) else {
            throw ImageRenderError.renderFailed
        }

        if shouldUseBestQuality {
            image = try ImageUpscaleService.upscale(image, to: targetSize, contentMode: upscaleContentMode)
            return try drawUpperStack(on: image, session: session, targetSize: targetSize)
        }

        if upscaleEngine == .bestQuality
            && (targetSize.width > naturalSize.width || targetSize.height > naturalSize.height) {
            throw ImageRenderError.upscaleRuntimeMissing
        }

        return image
    }

    static func renderUpscaleBase(
        for session: ImageSession,
        targetSize: CGSize,
        format: ImageExportFormat = .png,
        backgroundColor: NSColor = .white,
        upscaleEngine: UpscaleEngine,
        upscaleContentMode: UpscaleContentMode
    ) throws -> NSImage {
        let naturalSize = session.croppedPixelSize
        let effectiveContentMode = ImageUpscaleService.resolvedContentMode(
            for: session.workingSourceImage,
            requestedMode: upscaleContentMode
        )
        let shouldUseBestQuality = upscaleEngine == .bestQuality
            && (effectiveContentMode == .textAndUI || ImageUpscaleService.isBestQualityRuntimeAvailable)
            && (targetSize.width > naturalSize.width || targetSize.height > naturalSize.height)

        let renderSize = shouldUseBestQuality ? naturalSize : targetSize
        let options = ImageExportOptions(format: format, backgroundColor: backgroundColor)
        guard let image = render(
            session,
            targetSize: renderSize,
            options: options,
            portion: shouldUseBestQuality ? .belowAnnotations : .all
        ) else {
            throw ImageRenderError.renderFailed
        }
        return image
    }

    /// Renders the current image at its natural (cropped) pixel size, up to the
    /// lowest annotation — the clean base an Enhance engine upscales, before the
    /// rest of the stack is redrawn at the enlarged size.
    static func renderEnhanceBase(for session: ImageSession, backgroundColor: NSColor = .white) throws -> NSImage {
        let options = ImageExportOptions(format: .png, backgroundColor: backgroundColor)
        guard let image = render(
            session,
            targetSize: session.croppedPixelSize,
            options: options,
            portion: .belowAnnotations
        ) else {
            throw ImageRenderError.renderFailed
        }
        return image
    }

    /// Draw the part of the stack an upscale base leaves out (the lowest
    /// annotation and everything above it, in z order) over an enlarged base.
    static func drawUpperStack(on image: NSImage, session: ImageSession, targetSize: CGSize) throws -> NSImage {
        guard let base = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw ImageRenderError.renderFailed
        }
        guard let result = PlatformRender.image(
            size: targetSize,
            colorSpace: PlatformRender.renderColorSpace(for: base),
            { ctx in
                ctx.draw(base, in: CGRect(origin: .zero, size: targetSize))
                drawStack(session: session, targetSize: targetSize, portion: .fromLowestAnnotation)
            }
        ) else {
            throw ImageRenderError.renderFailed
        }
        return result
    }

    static func write(_ session: ImageSession, to url: URL, options: ImageExportOptions) throws {
        let targetSize = finalSize(for: session, options: options)
        guard let image = render(
            session,
            targetSize: targetSize,
            options: options,
            portion: .all
        ) else {
            throw ImageRenderError.renderFailed
        }

        if options.format == .heic {
            try writeHEIC(image, to: url, quality: options.quality)
            return
        }

        guard
            let bitmapType = options.format.bitmapType,
            let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else {
            throw ImageRenderError.renderFailed
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)

        var properties: [NSBitmapImageRep.PropertyKey: Any] = [:]
        if options.format.supportsQuality {
            properties[.compressionFactor] = options.quality
        } else if options.format.supportsCompression {
            properties[.compressionFactor] = options.pngCompression
        }

        guard let data = bitmap.representation(using: bitmapType, properties: properties) else {
            throw ImageRenderError.encodeFailed
        }
        try data.write(to: url, options: .atomic)
    }

    private static func finalSize(for session: ImageSession, options: ImageExportOptions) -> CGSize {
        let baseSize = session.effectivePixelSize
        return CGSize(
            width: max(1, baseSize.width.rounded()),
            height: max(1, baseSize.height.rounded())
        )
    }

    /// Which part of the shared layer stack a render draws. An upscale engine
    /// enlarges everything below the lowest annotation; the rest is then drawn
    /// crisply at the target size, still in z order, so an annotation never jumps
    /// above a layer that covered it.
    enum StackPortion {
        case all
        case belowAnnotations
        case fromLowestAnnotation
    }

    private static func render(
        _ session: ImageSession,
        targetSize: CGSize,
        options: ImageExportOptions,
        portion: StackPortion
    ) -> NSImage? {
        guard let source = session.workingSourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let pixelCrop = CGRect(
            x: session.cropRect.minX * CGFloat(source.width),
            y: session.cropRect.minY * CGFloat(source.height),
            width: session.cropRect.width * CGFloat(source.width),
            height: session.cropRect.height * CGFloat(source.height)
        ).integral

        guard let cropped = source.cropping(to: pixelCrop) else { return nil }
        let canvas = CGRect(origin: .zero, size: targetSize)

        // An exact-pixel bitmap: `lockFocus` would render at the screen's
        // backing scale and export 2× on a Retina display.
        return PlatformRender.image(size: targetSize, colorSpace: PlatformRender.renderColorSpace(for: source)) { ctx in
            if !options.format.supportsAlpha {
                ctx.setFillColor(options.backgroundColor.cgColor)
                ctx.fill(canvas)
            }
            if !session.baseUnlocked && portion != .fromLowestAnnotation {
                ctx.draw(cropped, in: canvas)
            }
            // Interleave image layers and annotations by their shared z-order so a
            // layer moved above an annotation exports above it (matching the canvas).
            drawStack(session: session, targetSize: targetSize, portion: portion)
        }
    }

    private static func drawStack(session: ImageSession, targetSize: CGSize, portion: StackPortion) {
        let crop = session.cropRect
        let lowestAnnotationZ = session.annotations.filter(\.isVisible).map(\.z).min() ?? .infinity
        func included(_ z: Double) -> Bool {
            switch portion {
            case .all: return true
            case .belowAnnotations: return z < lowestAnnotationZ
            case .fromLowestAnnotation: return z >= lowestAnnotationZ
            }
        }
        enum StackItem { case layer(ImageLayer); case annotation(Annotation) }
        var items: [(z: Double, item: StackItem)] = []
        for layer in session.imageLayers where session.isLayerEffectivelyVisible(layer) && included(layer.z) {
            items.append((layer.z, .layer(layer)))
        }
        for annotation in session.annotations where annotation.isVisible && included(annotation.z) {
            items.append((annotation.z, .annotation(annotation)))
        }
        items.sort { $0.z < $1.z }
        for entry in items {
            switch entry.item {
            case .layer(let layer):
                drawLayer(layer, crop: crop, targetSize: targetSize)
            case .annotation(let annotation):
                draw(annotation, cropRect: crop, sourceSize: session.pixelSize, targetSize: targetSize)
            }
        }
    }

    private static func drawLayer(_ layer: ImageLayer, crop: CGRect, targetSize: CGSize) {
        let relativeFrame = CGRect(
            x: (layer.frame.minX - crop.minX) / crop.width,
            y: (layer.frame.minY - crop.minY) / crop.height,
            width: layer.frame.width / crop.width,
            height: layer.frame.height / crop.height
        )
        guard relativeFrame.maxX > 0, relativeFrame.maxY > 0,
              relativeFrame.minX < 1, relativeFrame.minY < 1,
              let ctx = NSGraphicsContext.current?.cgContext,
              let image = layer.renderedImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        // Normalised frame uses a top-left origin; the bitmap is y-up.
        let rect = CGRect(
            x: relativeFrame.minX * targetSize.width,
            y: (1 - relativeFrame.maxY) * targetSize.height,
            width: relativeFrame.width * targetSize.width,
            height: relativeFrame.height * targetSize.height
        )
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(CGFloat(layer.opacity))
        ctx.setBlendMode(layer.blendMode.cg)
        if layer.rotation != 0 || layer.flipH || layer.flipV {
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: CGFloat(-layer.rotation) * .pi / 180)   // y-up is CCW-positive; match the canvas's CW.
            ctx.scaleBy(x: layer.flipH ? -1 : 1, y: layer.flipV ? -1 : 1)
            ctx.draw(image, in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
        } else {
            ctx.draw(image, in: rect)
        }
    }

    private static func writeHEIC(_ image: NSImage, to url: URL, quality: Double) throws {
        var proposedRect = CGRect(origin: .zero, size: image.size)
        guard
            let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil),
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.heic.identifier as CFString,
                1,
                nil
            )
        else {
            throw ImageRenderError.encodeFailed
        }

        let properties: CFDictionary = [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, properties)

        guard CGImageDestinationFinalize(destination) else {
            throw ImageRenderError.encodeFailed
        }
    }

    private static func draw(
        _ annotation: Annotation,
        cropRect: CGRect,
        sourceSize: CGSize,
        targetSize: CGSize
    ) {
        let relativeFrame = CGRect(
            x: (annotation.frame.minX - cropRect.minX) / cropRect.width,
            y: (annotation.frame.minY - cropRect.minY) / cropRect.height,
            width: annotation.frame.width / cropRect.width,
            height: annotation.frame.height / cropRect.height
        )

        guard relativeFrame.maxX > 0, relativeFrame.maxY > 0, relativeFrame.minX < 1, relativeFrame.minY < 1 else {
            return
        }

        let rect = CGRect(
            x: relativeFrame.minX * targetSize.width,
            y: (1 - relativeFrame.maxY) * targetSize.height,
            width: relativeFrame.width * targetSize.width,
            height: relativeFrame.height * targetSize.height
        )

        // Stroke widths, radii, dashes and font sizes are source pixels; scale them
        // exactly as the canvas preview does, so a downscaled export stays in proportion.
        let lineScale = targetSize.width / max(sourceSize.width * cropRect.width, 1)
        let lineWidth = annotation.lineWidth * lineScale

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.setAlpha(annotation.opacity)
        NSGraphicsContext.current?.cgContext.setBlendMode(annotation.blendMode.cg)

        switch annotation.kind {
        case .rectangle:
            let shift = -annotation.strokeAlignment.edgeShift * lineWidth
            let strokeRect = rect.insetBy(dx: shift, dy: shift)
            if let radii = annotation.cornerRadii, radii.count == 4 {
                let s = lineScale
                let sh = annotation.strokeAlignment.edgeShift * lineWidth
                if let fill = annotation.fillColor {
                    fill.setFill()
                    perCornerOutputPath(rect, tl: radii[0] * s, tr: radii[1] * s, br: radii[2] * s, bl: radii[3] * s).fill()
                }
                let strokePath = perCornerOutputPath(
                    strokeRect,
                    tl: max(0, radii[0] * s + sh), tr: max(0, radii[1] * s + sh),
                    br: max(0, radii[2] * s + sh), bl: max(0, radii[3] * s + sh)
                )
                stroke(strokePath, annotation: annotation, lineWidth: lineWidth, scale: lineScale)
            } else {
                let radius = annotation.cornerRadius * lineScale
                let strokeRadius = max(0, radius + annotation.strokeAlignment.edgeShift * lineWidth)
                if let fill = annotation.fillColor {
                    fill.setFill()
                    roundedOutputPath(rect, radius: radius).fill()
                }
                stroke(roundedOutputPath(strokeRect, radius: strokeRadius), annotation: annotation, lineWidth: lineWidth, scale: lineScale)
            }

        case .ellipse:
            let shift = -annotation.strokeAlignment.edgeShift * lineWidth
            let strokeRect = rect.insetBy(dx: shift, dy: shift)
            if let fill = annotation.fillColor {
                fill.setFill()
                NSBezierPath(ovalIn: rect).fill()
            }
            stroke(NSBezierPath(ovalIn: strokeRect), annotation: annotation, lineWidth: lineWidth, scale: lineScale)

        case .line(let start, let end):
            let path = NSBezierPath()
            path.move(to: outputPoint(start, in: rect))
            path.line(to: outputPoint(end, in: rect))
            stroke(path, annotation: annotation, lineWidth: lineWidth, scale: lineScale)

        case .arrow(let start, let end):
            drawArrow(
                from: outputPoint(start, in: rect),
                to: outputPoint(end, in: rect),
                color: annotation.strokeColor,
                lineWidth: lineWidth,
                annotation: annotation,
                scale: lineScale
            )

        case .freehand(let points):
            let mapped = points.map { outputPoint($0, in: rect) }
            guard mapped.count > 0 else { return }
            let path = NSBezierPath()
            path.move(to: mapped[0])
            if mapped.count < 3 {
                for p in mapped.dropFirst() { path.line(to: p) }
            } else {
                for i in 1..<(mapped.count - 1) {
                    let cur = mapped[i], next = mapped[i + 1]
                    let mid = CGPoint(x: (cur.x + next.x) / 2, y: (cur.y + next.y) / 2)
                    path.curve(to: mid, controlPoint1: cur, controlPoint2: cur)
                }
                path.line(to: mapped[mapped.count - 1])
            }
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            stroke(path, annotation: annotation, lineWidth: lineWidth, scale: lineScale)

        case .text(let value):
            AnnotationTextRenderer.draw(value, annotation: annotation, in: rect, scale: lineScale)
        }
    }

    private static func roundedOutputPath(_ rect: CGRect, radius: CGFloat) -> NSBezierPath {
        guard radius > 0 else { return NSBezierPath(rect: rect) }
        let r = min(radius, min(abs(rect.width), abs(rect.height)) / 2)
        return NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
    }

    /// Per-corner rounded rectangle for the (y-up) export context.
    private static func perCornerOutputPath(_ rect: CGRect, tl: CGFloat, tr: CGFloat, br: CGFloat, bl: CGFloat) -> NSBezierPath {
        let cg = GeometryMapper.roundedRectPath(
            rect, topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl, flipped: true
        )
        return NSBezierPath(cgPath: cg)
    }

    /// Stroke a shape/line path with the annotation's dash and colour.
    private static func stroke(_ path: NSBezierPath, annotation: Annotation, lineWidth: CGFloat, scale: CGFloat) {
        path.lineWidth = lineWidth
        applyDash(path, annotation: annotation, lineWidth: lineWidth, scale: scale)
        annotation.strokeColor.setStroke()
        path.stroke()
    }

    /// Plain stroke with an explicit colour (no dash) — used for arrow heads.
    private static func stroke(_ path: NSBezierPath, color: NSColor, lineWidth: CGFloat) {
        path.lineWidth = lineWidth
        color.setStroke()
        path.stroke()
    }

    private static func applyDash(_ path: NSBezierPath, annotation: Annotation, lineWidth: CGFloat, scale: CGFloat) {
        // Preset patterns derive from the drawn (scaled) width, like custom dashes.
        let pattern = annotation.effectiveDash(lineWidth: lineWidth, scale: scale)
        guard !pattern.isEmpty else { return }
        if annotation.dashLength <= 0 && annotation.strokeStyle == .dotted { path.lineCapStyle = .round }
        path.setLineDash(pattern, count: pattern.count, phase: annotation.dashOffset * scale)
    }

    private static func outputPoint(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.minX + point.x * rect.width,
            y: rect.maxY - point.y * rect.height
        )
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, color: NSColor, lineWidth: CGFloat, annotation: Annotation, scale: CGFloat) {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        stroke(path, annotation: annotation, lineWidth: lineWidth, scale: scale)

        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = ArrowGeometry.headLength(lineWidth: lineWidth, scale: scale)
        let spread = ArrowGeometry.spread
        let left = CGPoint(
            x: end.x - cos(angle - spread) * headLength,
            y: end.y - sin(angle - spread) * headLength
        )
        let right = CGPoint(
            x: end.x - cos(angle + spread) * headLength,
            y: end.y - sin(angle + spread) * headLength
        )
        let head = NSBezierPath()
        head.move(to: left)
        head.line(to: end)
        head.line(to: right)
        head.lineCapStyle = .round
        head.lineJoinStyle = .round
        stroke(head, color: color, lineWidth: lineWidth)
    }
}

/// Arrow head proportions shared by the canvas and the exporter.
enum ArrowGeometry {
    static let spread: CGFloat = .pi / 7

    /// Head length for a drawn `lineWidth` (already scaled) at `scale` drawing
    /// units per source pixel: 4× the stroke, never shorter than 10 source pixels.
    static func headLength(lineWidth: CGFloat, scale: CGFloat) -> CGFloat {
        max(10 * scale, lineWidth * 4)
    }
}

enum ImageRenderError: LocalizedError {
    case renderFailed
    case encodeFailed
    case upscaleRuntimeMissing

    var errorDescription: String? {
        switch self {
        case .renderFailed: "The image could not be rendered."
        case .encodeFailed: "The image could not be encoded."
        case .upscaleRuntimeMissing: "Best Quality is not ready yet. Turn it on in Settings > Upscale."
        }
    }
}

extension NSBezierPath {
    /// Build an NSBezierPath from a CGPath (AppKit has no such initializer).
    convenience init(cgPath: CGPath) {
        self.init()
        cgPath.applyWithBlock { elementPtr in
            let element = elementPtr.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint:
                self.move(to: points[0])
            case .addLineToPoint:
                self.line(to: points[0])
            case .addQuadCurveToPoint:
                let start = self.currentPoint
                let control = points[0], end = points[1]
                let c1 = CGPoint(x: start.x + 2.0 / 3.0 * (control.x - start.x),
                                 y: start.y + 2.0 / 3.0 * (control.y - start.y))
                let c2 = CGPoint(x: end.x + 2.0 / 3.0 * (control.x - end.x),
                                 y: end.y + 2.0 / 3.0 * (control.y - end.y))
                self.curve(to: end, controlPoint1: c1, controlPoint2: c2)
            case .addCurveToPoint:
                self.curve(to: points[2], controlPoint1: points[0], controlPoint2: points[1])
            case .closeSubpath:
                self.close()
            @unknown default:
                break
            }
        }
    }
}
