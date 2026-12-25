import AppKit
import ImageKidCore

/// Lays out and draws a text annotation with AppKit. The canvas preview and every
/// export draw text through here, so font, weight, line height, alignment and
/// wrapping are identical on screen and in the file — SwiftUI `Text` can't
/// reproduce the fixed line height the exporter uses.
enum AnnotationTextRenderer {
    /// The annotation's font at `scale` drawing units per source pixel.
    static func font(for annotation: Annotation, scale: CGFloat) -> NSFont {
        let size = max(1, annotation.fontSize * scale)
        let weight = annotation.fontWeight.appKitWeight
        guard !annotation.fontFamily.isEmpty else {
            return NSFont.systemFont(ofSize: size, weight: weight)
        }
        return NSFontManager.shared.font(
            withFamily: annotation.fontFamily,
            traits: [],
            weight: annotation.fontWeight.fontManagerWeight,
            size: size
        )
            ?? NSFont(name: annotation.fontFamily, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func attributes(for annotation: Annotation, scale: CGFloat) -> [NSAttributedString.Key: Any] {
        let font = font(for: annotation, scale: scale)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = annotation.textAlignment.paragraphAlignment
        paragraph.minimumLineHeight = font.pointSize * annotation.lineHeight
        paragraph.maximumLineHeight = font.pointSize * annotation.lineHeight
        return [
            .font: font,
            .foregroundColor: annotation.strokeColor,
            .paragraphStyle: paragraph
        ]
    }

    /// Draw `text` into `rect` in the current `NSGraphicsContext`, flipped
    /// (canvas) or not (export) — AppKit keeps the first line at the top either way.
    static func draw(_ text: String, annotation: Annotation, in rect: CGRect, scale: CGFloat) {
        (text as NSString).draw(in: rect, withAttributes: attributes(for: annotation, scale: scale))
    }
}
