import AppKit
import ImageKidCore
import XCTest
@testable import ImageKid

/// Smart guides, proportional resize and nudging (IMAGEKID-025).
final class SmartGuidesTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 1, height: 1)
    private let pull = CGSize(width: 0.01, height: 0.01)

    func testMovingNearTheCanvasCentreSnapsToIt() {
        let guides = SmartGuides(targets: [canvas], threshold: pull)
        let frame = CGRect(x: 0.296, y: 0.1, width: 0.4, height: 0.2)   // midX 0.496

        let snap = guides.snapMove(frame)

        XCTAssertEqual(snap.offset.width, 0.004, accuracy: 1e-9)
        XCTAssertEqual(snap.offset.height, 0, "nothing near on the y axis")
        XCTAssertEqual(snap.guides, [SnapGuide(axis: .vertical, position: 0.5, span: 0...1)])
    }

    func testMovingSnapsEdgeToEdgeWithAnotherItem() {
        let other = CGRect(x: 0.6, y: 0.3, width: 0.2, height: 0.2)
        let guides = SmartGuides(targets: [canvas, other], threshold: pull)
        // maxX 0.601 is 0.001 from the other's left edge; midX 0.496 is 0.004
        // from the canvas centre, so the edge wins.
        let frame = CGRect(x: 0.391, y: 0.605, width: 0.21, height: 0.1)

        let snap = guides.snapMove(frame)

        XCTAssertEqual(snap.offset.width, -0.001, accuracy: 1e-9)
        XCTAssertEqual(snap.offset.height, 0)
        XCTAssertEqual(snap.guides.count, 1)
        let vertical = snap.guides.first { $0.axis == .vertical }
        XCTAssertEqual(vertical?.position ?? 0, 0.6, accuracy: 1e-9)
        // The guide runs from the other item down to the moved one.
        XCTAssertEqual(vertical?.span.lowerBound ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(vertical?.span.upperBound ?? 0, 0.705, accuracy: 1e-9)
    }

    func testNothingSnapsBeyondThePullDistance() {
        let guides = SmartGuides(targets: [canvas], threshold: pull)

        let snap = guides.snapMove(CGRect(x: 0.2, y: 0.2, width: 0.1, height: 0.1))

        XCTAssertEqual(snap.offset, .zero)
        XCTAssertTrue(snap.guides.isEmpty)
    }

    func testTheClosestLineWinsPerAxis() {
        let near = CGRect(x: 0.402, y: 0.8, width: 0.1, height: 0.1)
        let nearer = CGRect(x: 0.399, y: 0.0, width: 0.05, height: 0.05)
        let guides = SmartGuides(targets: [near, nearer], threshold: pull)

        let snap = guides.snapMove(CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1))

        XCTAssertEqual(snap.offset.width, -0.001, accuracy: 1e-9)
    }

    func testProportionalResizeSnapsWhileKeepingTheShape() {
        // Dragging the bottom-right corner of a 0.2 × 0.1 frame from (0.1, 0.1):
        // at factor 2.04 its right edge is 0.508 — 0.008 from the canvas centre.
        let start = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1)
        let guides = SmartGuides(targets: [canvas], threshold: pull)

        let snap = guides.snapScale(start: start, anchor: CGPoint(x: 0.1, y: 0.1), sx: 1, sy: 1, proposed: 2.04)

        XCTAssertEqual(snap.factor, 2.0, accuracy: 1e-9, "right edge lands on 0.5")
        XCTAssertEqual(snap.guides.first?.position ?? 0, 0.5, accuracy: 1e-9)
    }

    func testFreeResizeSnapsOnlyTheDraggedEdges() {
        let other = CGRect(x: 0.7, y: 0.2, width: 0.1, height: 0.1)
        let guides = SmartGuides(targets: [other], threshold: pull)

        let snap = guides.snapEdges(x: 0.695, y: nil, frame: CGRect(x: 0.3, y: 0.5, width: 0.395, height: 0.2))

        XCTAssertEqual(snap.x ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertNil(snap.y)
        XCTAssertEqual(snap.guides.count, 1)
    }

    // MARK: - Nudge

    @MainActor
    func testArrowNudgeMovesByWholePixelsAsOneStep() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try image(width: 200, height: 100))
        let layerID = session.addImageLayer(try image(width: 20, height: 20), name: "Tiny")
        session.updateImageLayer(id: layerID, .live) { $0.frame = CGRect(x: 0.5, y: 0.5, width: 0.005, height: 0.01) }
        session.record("Place", systemImage: "photo")
        let steps = session.history.count
        let start = session.imageLayers[0].frame

        XCTAssertTrue(session.nudgeSelection(byPixels: CGSize(width: 1, height: 0)))
        XCTAssertTrue(session.nudgeSelection(byPixels: CGSize(width: 10, height: 0)))
        XCTAssertTrue(session.nudgeSelection(byPixels: CGSize(width: 0, height: -1)))

        let frame = session.imageLayers[0].frame
        XCTAssertEqual(frame.minX, start.minX + 11.0 / 200, accuracy: 1e-9)
        XCTAssertEqual(frame.minY, start.minY - 1.0 / 100, accuracy: 1e-9)
        XCTAssertEqual(frame.width, start.width, accuracy: 1e-12, "a small item keeps its size")
        XCTAssertEqual(session.history.count, steps + 1)

        session.undo()
        XCTAssertEqual(session.imageLayers[0].frame, start)
    }

    @MainActor
    func testNudgeWithoutASelectionDoesNothing() throws {
        let session = ImageSession(sourceURL: nil, sourceImage: try image(width: 64, height: 64))
        XCTAssertFalse(session.nudgeSelection(byPixels: CGSize(width: 1, height: 0)))
    }

    private func image(width: Int, height: Int) throws -> NSImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return NSImage(cgImage: try XCTUnwrap(ctx.makeImage()), size: CGSize(width: width, height: height))
    }
}
