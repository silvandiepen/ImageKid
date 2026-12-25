import AppKit
import Combine
import ImageKidCore
import XCTest
@testable import ImageKid

/// Every visible edit can be undone, nothing that isn't an edit creates history or
/// dirties the document, and Arrange acts on the shared stack (IMAGEKID-026).
@MainActor
final class HistoryTests: XCTestCase {
    func testInspectorEditIsUndoable() throws {
        let (session, id) = try sessionWithRectangle()

        session.updateAnnotation(id: id) { $0.strokeColor = .systemBlue }
        XCTAssertEqual(session.annotations[0].strokeColor, .systemBlue)

        session.undo()
        XCTAssertEqual(session.annotations[0].strokeColor, .systemRed)
    }

    func testContinuousEditBecomesOneStep() throws {
        let (session, id) = try sessionWithRectangle()
        let steps = session.history.count

        for width in [4, 6, 8, 10] as [CGFloat] {
            session.updateAnnotation(id: id) { $0.lineWidth = width }
        }

        XCTAssertEqual(session.history.count, steps + 1)
        session.undo()
        XCTAssertEqual(session.annotations[0].lineWidth, 3)
    }

    func testBurstThatReturnsToTheStartLeavesNoStep() throws {
        let (session, id) = try sessionWithRectangle()
        let steps = session.history.count

        session.updateAnnotation(id: id) { $0.lineWidth = 9 }
        session.updateAnnotation(id: id) { $0.lineWidth = 3 }

        XCTAssertEqual(session.history.count, steps)
        XCTAssertFalse(session.isDirty)
    }

    func testEditsToDifferentItemsAreSeparateSteps() throws {
        let (session, id) = try sessionWithRectangle()
        let other = Annotation(kind: .ellipse, frame: CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2), z: session.nextStackZ)
        session.annotations.append(other)
        session.record("Add ellipse", systemImage: "circle")
        let steps = session.history.count

        session.updateAnnotation(id: id) { $0.lineWidth = 9 }
        session.updateAnnotation(id: other.id) { $0.lineWidth = 9 }

        XCTAssertEqual(session.history.count, steps + 2)
    }

    func testRecordingWithoutAChangeAddsNoStepAndStaysClean() throws {
        let (session, id) = try sessionWithRectangle()
        session.markSaved()
        let steps = session.history.count

        // What a plain click does: select, then end the "move" gesture.
        session.selectedAnnotationID = id
        session.updateAnnotation(id: id, .live) { _ in }
        session.record("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right")

        XCTAssertEqual(session.history.count, steps)
        XCTAssertFalse(session.isDirty)
    }

    func testUndoingBackToTheSavedStateIsClean() throws {
        let (session, id) = try sessionWithRectangle()
        session.markSaved()

        session.updateAnnotation(id: id) { $0.lineWidth = 12 }
        XCTAssertTrue(session.isDirty)

        session.undo()
        XCTAssertFalse(session.isDirty, "back at the saved state")

        session.undo()
        XCTAssertTrue(session.isDirty, "before the saved state")
    }

    func testReplacedContentStaysUnsavedWhenUndoneToTheStart() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try image())
        session.markUnsaved()
        XCTAssertTrue(session.isDirty)

        session.annotations.append(Annotation(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)))
        session.record("Add rectangle", systemImage: "rectangle")
        session.undo()

        XCTAssertTrue(session.isDirty)
    }

    func testRotationSliderIsUndoableAsOneStep() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try image())
        let layerID = session.addImageLayer(try image(), name: "Photo")
        let steps = session.history.count

        for degrees in [5.0, 12, 20, 33] {
            session.setLayerRotation(id: layerID, degrees: degrees)
        }

        XCTAssertEqual(session.history.count, steps + 1)
        session.undo()
        XCTAssertEqual(session.imageLayers[0].rotation, 0)
    }

    func testArrangeMovesItemsInTheSharedStack() throws {
        let (session, annotationID) = try sessionWithRectangle()
        let layerID = session.addImageLayer(try image(), name: "Photo")
        XCTAssertEqual(session.stackBottomToTop.last?.id, layerID)

        session.moveStackItemToEnd(annotationID, front: true)
        XCTAssertEqual(session.stackBottomToTop.last?.id, annotationID)

        session.moveStackItemToEnd(annotationID, front: false)
        XCTAssertEqual(session.stackBottomToTop.first?.id, annotationID)

        session.moveStackItem(annotationID, up: true)
        XCTAssertEqual(session.stackBottomToTop.last?.id, annotationID)

        session.undo()
        XCTAssertEqual(session.stackBottomToTop.first?.id, annotationID)
    }

    func testArrangeMenuActsOnASelectedLayer() throws {
        let model = AppModel()
        model.load([try temporaryImageURL()])
        guard case .image(let session) = model.media else { return XCTFail("Expected image session") }
        let bottom = session.addImageLayer(try image(), name: "Bottom")
        _ = session.addImageLayer(try image(), name: "Top")
        session.selectedLayerID = bottom
        XCTAssertTrue(model.hasSelectedStackItem)

        model.moveSelection(toFront: true)

        XCTAssertEqual(session.stackBottomToTop.last?.id, bottom)
    }

    func testDocumentEditsRefreshTheAppModelForTheEditMenu() throws {
        let model = AppModel()
        model.load([try temporaryImageURL()])
        guard case .image(let session) = model.media else { return XCTFail("Expected image session") }
        let id = session.addImageLayer(try image(), name: "Photo")
        var publishes = 0
        let observation = model.objectWillChange.sink { publishes += 1 }
        defer { observation.cancel() }

        // An inspector edit changes only the document; Undo in the Edit menu
        // (which observes the app model) must still update.
        session.updateImageLayer(id: id, .step("Layer opacity")) { $0.opacity = 0.5 }
        XCTAssertGreaterThan(publishes, 0)
        XCTAssertTrue(model.imageSession?.canUndo == true)

        let beforeUndo = publishes
        session.undo()
        XCTAssertGreaterThan(publishes, beforeUndo)
    }

    // MARK: - Stroke hit-testing

    func testStrokeHitTestMeasuresDistanceToTheStrokeNotItsBox() {
        let diagonal = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100)]

        XCTAssertEqual(StrokeHitTest.distance(from: CGPoint(x: 50, y: 50), toPolyline: diagonal), 0, accuracy: 0.001)
        // Inside the bounding box but far from the line.
        XCTAssertGreaterThan(StrokeHitTest.distance(from: CGPoint(x: 90, y: 10), toPolyline: diagonal), 50)
        // Past the end: distance to the endpoint.
        XCTAssertEqual(StrokeHitTest.distance(from: CGPoint(x: 103, y: 104), toPolyline: diagonal), 5, accuracy: 0.001)
    }

    // MARK: - Helpers

    private func sessionWithRectangle() throws -> (ImageSession, UUID) {
        let session = ImageSession(sourceURL: nil, sourceImage: try image())
        let rectangle = Annotation(
            kind: .rectangle,
            frame: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
            strokeColor: .systemRed,
            lineWidth: 3,
            z: session.nextStackZ
        )
        session.annotations.append(rectangle)
        session.record("Add rectangle", systemImage: "rectangle")
        session.markSaved()
        return (session, rectangle.id)
    }

    private func image() throws -> NSImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: CGSize(width: 64, height: 64))
    }

    private func temporaryImageURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageKidTests-\(UUID().uuidString).png")
        let cgImage = try XCTUnwrap(try image().cgImage(forProposedRect: nil, context: nil, hints: nil))
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]))
        try data.write(to: url)
        return url
    }
}
