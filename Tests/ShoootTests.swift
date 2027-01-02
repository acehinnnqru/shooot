import AppKit
import Carbon
import Vision
import VisionKit
import XCTest

final class ShoootTests: XCTestCase {
    func testSmartCaptureHighlightsTheHoveredEdgesOfARectangle() {
        let frame = CGRect(x: 80, y: 60, width: 200, height: 160)

        XCTAssertEqual(SmartCaptureGeometry.edges(near: CGPoint(x: 81, y: 120), of: frame), .left)
        XCTAssertEqual(SmartCaptureGeometry.edges(near: CGPoint(x: 220, y: 62), of: frame), .top)
        XCTAssertEqual(SmartCaptureGeometry.edges(near: CGPoint(x: 277, y: 219), of: frame), [.right, .bottom])
        XCTAssertTrue(SmartCaptureGeometry.edges(near: CGPoint(x: 190, y: 150), of: frame).isEmpty)
        XCTAssertTrue(SmartCaptureGeometry.edges(near: CGPoint(x: 81, y: 30), of: frame).isEmpty)
    }

    func testSmartCaptureChoosesTheNearestRectangleEdge() {
        let outer = CGRect(x: 80, y: 60, width: 200, height: 160)
        let inner = CGRect(x: 84, y: 70, width: 100, height: 130)
        let hit = SmartCaptureGeometry.rectangle(near: CGPoint(x: 85, y: 110), in: [outer, inner])

        XCTAssertEqual(hit?.frame, inner)
        XCTAssertEqual(hit?.edges, .left)
        XCTAssertNil(SmartCaptureGeometry.rectangle(near: CGPoint(x: 130, y: 110), in: [outer, inner]))
    }

    func testSmartCaptureKeepsTheDisplayControlInsetAndToleratesClickMovement() {
        let display = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let corner = SmartCaptureGeometry.displayCorner(in: display)

        XCTAssertTrue(display.contains(corner))
        XCTAssertLessThan(corner.maxX, display.maxX)
        XCTAssertLessThan(corner.maxY, display.maxY)
        XCTAssertFalse(SmartCaptureGeometry.startsDrag(from: .zero, to: CGPoint(x: 2, y: 2)))
        XCTAssertTrue(SmartCaptureGeometry.startsDrag(from: .zero, to: CGPoint(x: 3, y: 3)))
    }

    func testSmartCaptureHoldUsesPointerMovementAndOnlyRecordsRegionsOrWindows() {
        let anchor = CGPoint(x: 40, y: 80)
        XCTAssertFalse(SmartCaptureGeometry.hasMovedDuringHold(from: anchor, to: CGPoint(x: 41, y: 81)))
        XCTAssertTrue(SmartCaptureGeometry.hasMovedDuringHold(from: anchor, to: CGPoint(x: 42, y: 80)))
        XCTAssertTrue(SelectionTarget.region(1, CGRect(x: 0, y: 0, width: 20, height: 20)).supportsRecording)
        XCTAssertTrue(SelectionTarget.window(7, 1).supportsRecording)
        XCTAssertFalse(SelectionTarget.display(1).supportsRecording)
    }

    func testSmartCaptureSnapsBothMovingEdgesToTheNearestRelevantLines() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let start = CGPoint(x: 220, y: 200)
        let end = CGPoint(x: 103, y: 84)
        let edges = [
            ScreenEdge(axis: .vertical, position: 102, span: 10...35),
            ScreenEdge(axis: .vertical, position: 106, span: 75...150),
            ScreenEdge(axis: .vertical, position: 101, span: 75...150),
            ScreenEdge(axis: .horizontal, position: 80, span: 130...210)
        ]

        let guides = SmartCaptureGeometry.snapGuides(from: start, to: end, in: bounds, edges: edges)

        XCTAssertEqual(guides.vertical, 101)
        XCTAssertEqual(guides.horizontal, 80)
        XCTAssertEqual(guides.aligning(end), CGPoint(x: 101, y: 80))
    }

    func testSmartCaptureSnapsAllFourSidesFromEitherCorner() {
        let display = CGRect(x: 0, y: 0, width: 400, height: 300)
        let frame = CGRect(x: 80, y: 60, width: 200, height: 160)
        let borders = SmartCaptureGeometry.borders(of: frame)
        let upperLeft = (raw: CGPoint(x: 75, y: 55), snapped: CGPoint(x: 80, y: 60))
        let lowerRight = (raw: CGPoint(x: 284, y: 225), snapped: CGPoint(x: 280, y: 220))

        for (press, release) in [(upperLeft, lowerRight), (lowerRight, upperLeft)] {
            let start = SmartCaptureGeometry.anchorGuides(at: press.raw, in: display, edges: borders).aligning(press.raw)
            let end = SmartCaptureGeometry.snapGuides(from: start, to: release.raw, in: display,
                                                     edges: borders).aligning(release.raw)

            XCTAssertEqual(start, press.snapped)
            XCTAssertEqual(end, release.snapped)
        }
    }

    func testSmartCaptureAnchorSnapsOnlyToEdgesNearThePress() {
        let display = CGRect(x: 0, y: 0, width: 400, height: 300)
        let press = CGPoint(x: 105, y: 75)
        let lines = [ScreenEdge(axis: .vertical, position: 106, span: 5...40),
                     ScreenEdge(axis: .horizontal, position: 80, span: 90...180)]

        let guides = SmartCaptureGeometry.anchorGuides(at: press, in: display, edges: lines)

        XCTAssertNil(guides.vertical)
        XCTAssertEqual(guides.horizontal, 80)
        XCTAssertEqual(guides.aligning(press), CGPoint(x: 105, y: 80))
    }

    func testSmartCaptureReleasesTheGuideOutsideItsSnapRangeAndPreservesTheDisplayLimit() {
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 100)
        let start = CGPoint(x: 20, y: 20)
        let edges = [ScreenEdge(axis: .vertical, position: 100, span: 10...80),
                     ScreenEdge(axis: .vertical, position: 117, span: 10...80)]
        let previous = CaptureGuides(vertical: 100)

        func guide(at x: CGFloat) -> CGFloat? {
            SmartCaptureGeometry.snapGuides(from: start, to: CGPoint(x: x, y: 60), in: bounds,
                                            edges: edges, keeping: previous).vertical
        }

        XCTAssertEqual(guide(at: 109), 100)
        XCTAssertNil(guide(at: 110.5))
        XCTAssertEqual(guide(at: 115), 117)
        XCTAssertNil(guide(at: 120))
    }

    func testSmartCaptureWindowBordersExcludeCoveredAndArtificialScreenEdges() {
        let display = CGRect(x: 0, y: 0, width: 400, height: 300)
        let front = CGRect(x: 80, y: 120, width: 90, height: 50)
        let back = CGRect(x: 130, y: 80, width: 350, height: 150)

        let edges = SmartCaptureGeometry.visibleWindowBorders([front, back], in: display)

        XCTAssertEqual(edges.filter { $0.axis == .vertical && $0.position == 130 }.map(\.span), [80...120, 170...230])
        XCTAssertFalse(edges.contains { $0.axis == .vertical && $0.position == 400 })
    }

    func testScreenEdgeDetectionFindsStandaloneDividersInDisplayCoordinates() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 480, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 320))
        context.setFillColor(gray: 0.65, alpha: 1)
        context.fill(CGRect(x: 40, y: 200, width: 200, height: 1))
        context.fill(CGRect(x: 300, y: 40, width: 1, height: 120))

        let image = try XCTUnwrap(context.makeImage())
        let edges = ScreenEdgeDetection.edges(in: image, displaySize: CGSize(width: 240, height: 160))

        let horizontal = try XCTUnwrap(edges.first { $0.axis == .horizontal })
        let vertical = try XCTUnwrap(edges.first { $0.axis == .vertical })
        XCTAssertEqual(horizontal.position, 60, accuracy: 1)
        XCTAssertEqual(horizontal.span.lowerBound, 20, accuracy: 1)
        XCTAssertEqual(vertical.position, 150, accuracy: 1)
        XCTAssertEqual(vertical.span.lowerBound, 80, accuracy: 1)
    }

    func testScreenEdgeDetectionPreservesShortGapsAtScanBlockBoundaries() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 160, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 96))
        context.setFillColor(gray: 0.4, alpha: 1)
        context.fill(CGRect(x: 10, y: 63, width: 54, height: 1))
        context.fill(CGRect(x: 65, y: 63, width: 65, height: 1))
        context.fill(CGRect(x: 10, y: 31, width: 54, height: 1))
        context.fill(CGRect(x: 66, y: 31, width: 64, height: 1))

        let image = try XCTUnwrap(context.makeImage())
        let horizontal = ScreenEdgeDetection.edges(in: image, displaySize: CGSize(width: 160, height: 96))
            .filter { $0.axis == .horizontal }

        XCTAssertEqual(horizontal.filter { (32...33).contains($0.position) }.map(\.span), [10...130])
        XCTAssertEqual(horizontal.filter { (64...65).contains($0.position) }.map(\.span)
            .sorted { $0.lowerBound < $1.lowerBound }, [10...64, 66...130])
    }

    func testRectangleDetectionRecoversTheRightEdgeOfARoundedCard() throws {
        let displaySize = CGSize(width: 600, height: 400)
        let card = CGRect(x: 100, y: 100, width: 454, height: 250)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.translateBy(x: 0, y: 800)
        context.scaleBy(x: 2, y: -2)
        context.setFillColor(gray: 0.96, alpha: 1)
        context.fill(CGRect(origin: .zero, size: displaySize))
        context.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: CGColor(gray: 0, alpha: 0.12))
        context.setFillColor(gray: 1, alpha: 1)
        context.addPath(CGPath(roundedRect: card, cornerWidth: 12, cornerHeight: 12, transform: nil))
        context.fillPath()

        let image = try XCTUnwrap(context.makeImage())
        let edges = ScreenEdgeDetection.edges(in: image, displaySize: displaySize)
        let underfit = CGRect(x: card.minX, y: card.minY, width: card.width - 8, height: card.height)
        let refined = RectangleDetection.refine(underfit, using: edges)

        XCTAssertEqual(refined.minX, card.minX, accuracy: 1)
        XCTAssertEqual(refined.minY, card.minY, accuracy: 1)
        XCTAssertEqual(refined.maxX, card.maxX, accuracy: 1)
        XCTAssertEqual(refined.maxY, card.maxY, accuracy: 1)
    }

    func testRectangleDetectionKeepsTheProposalWithoutASupportedEdge() {
        let proposal = CGRect(x: 100, y: 100, width: 446, height: 250)
        let edges = [ScreenEdge(axis: .vertical, position: 547, span: 180...240),
                     ScreenEdge(axis: .vertical, position: 575, span: 100...350)]

        XCTAssertEqual(RectangleDetection.refine(proposal, using: edges), proposal)
    }

    func testFocusSnapshotUsesTheActiveAppsFrontDocumentOrModalDialog() {
        let activePID: pid_t = 424_240
        func window(_ id: CGWindowID, pid: pid_t, layer: CGWindowLevel = 0) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: Int(layer)]
        }
        let ordered = [
            window(1, pid: activePID + 1),
            window(2, pid: activePID, layer: CGWindowLevelForKey(.floatingWindow)),
            window(3, pid: activePID),
            window(4, pid: activePID)
        ]
        XCTAssertEqual(CaptureContext.frontWindow(of: activePID, in: ordered), 3)
        let modal = window(5, pid: activePID, layer: CGWindowLevelForKey(.modalPanelWindow))
        XCTAssertEqual(CaptureContext.frontWindow(of: activePID, in: [modal] + ordered), 5)
        XCTAssertNil(CaptureContext.frontWindow(of: nil, in: ordered))
    }

    @MainActor
    func testMixedScaleDisplaysKeepOrientationAndTransparentGaps() throws {
        let red: [UInt8] = [255, 0, 0, 255]
        let blue: [UInt8] = [0, 0, 255, 255]
        let green: [UInt8] = [0, 255, 0, 255]
        let clear: [UInt8] = [0, 0, 0, 0]
        let upper = try image(width: 4, rowColors: [red, red, blue, blue])
        let lower = try image(width: 2, rowColors: [green])

        let result = try ScreenCapture.stitch([
            (CGRect(x: 0, y: 1, width: 2, height: 1), lower),
            (CGRect(x: -2, y: -1, width: 2, height: 2), upper)
        ])

        XCTAssertEqual(result.width, 8)
        XCTAssertEqual(result.height, 6)
        XCTAssertEqual(try pixel(result, x: 0, y: 0), red)
        XCTAssertEqual(try pixel(result, x: 3, y: 3), blue)
        XCTAssertEqual(try pixel(result, x: 5, y: 4), green)
        XCTAssertEqual(try pixel(result, x: 7, y: 5), green)
        XCTAssertEqual(try pixel(result, x: 5, y: 1), clear)
        XCTAssertEqual(try pixel(result, x: 1, y: 5), clear)
    }

    @MainActor
    func testEmptyDesktopThrows() {
        XCTAssertThrowsError(try ScreenCapture.stitch([]))
    }

    @MainActor
    func testCropAndAnnotationsExportAtOriginalPixelResolution() throws {
        let blue: [UInt8] = [0, 0, 255, 255]
        let clear: [UInt8] = [0, 0, 0, 0]
        let red: [UInt8] = [255, 0, 0, 255]
        let original = try image(width: 8, rowColors: [blue, blue, clear, clear, clear, clear])
        let edits = ScreenshotEdits(image: original)
        edits.add(.pen(points: [CGPoint(x: 4, y: 3), CGPoint(x: 4, y: 5)],
                       color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 2))
        XCTAssertTrue(edits.applyCrop(CGRect(x: 2, y: 1, width: 5, height: 5)))
        let cropped = try XCTUnwrap(edits.render())
        XCTAssertEqual(cropped.width, 5)
        XCTAssertEqual(cropped.height, 5)
        XCTAssertEqual(try pixel(cropped, x: 0, y: 0), blue)
        XCTAssertEqual(try pixel(cropped, x: 1, y: 2), red)
        XCTAssertEqual(try pixel(cropped, x: 4, y: 3), clear)

        edits.undo()
        edits.undo()
        XCTAssertFalse(edits.isDirty)
        XCTAssertEqual(try XCTUnwrap(edits.render()).width, 8)
        edits.redo()
        edits.redo()
        XCTAssertEqual(try pixel(XCTUnwrap(edits.render()), x: 1, y: 2), red)
    }

    @MainActor
    func testMosaicGroupsRowsIntoBlocksAtTheOriginalImageCoordinates() throws {
        let rows: [[UInt8]] = (0..<64).map { row in
            let gray = UInt8(row * 4)
            return [gray, gray, gray, 255]
        }
        let edits = ScreenshotEdits(image: try image(width: 40, rowColors: rows))
        edits.add(.mosaic(rect: CGRect(x: 8, y: 8, width: 16, height: 16), blockSize: 8))
        edits.applyCrop(CGRect(x: 3, y: 5, width: 32, height: 48))

        let result = try XCTUnwrap(edits.render())
        let levels = try (3..<19).map { try pixel(result, x: 5, y: $0)[0] }
        XCTAssertTrue((2...3).contains(Set(levels).count))
        XCTAssertLessThan(levels[0], levels[15])
        XCTAssertEqual(try pixel(result, x: 4, y: 12), rows[17])
        XCTAssertEqual(try pixel(result, x: 21, y: 12), rows[17])
        XCTAssertEqual(try pixel(result, x: 5, y: 19), rows[24])
    }

    @MainActor
    func testBlurSoftensAnEdgeOnlyInsideTheSelectedRectangle() throws {
        let black: [UInt8] = [0, 0, 0, 255]
        let white: [UInt8] = [255, 255, 255, 255]
        let rows = Array(repeating: black, count: 16) + Array(repeating: white, count: 48)
        let edits = ScreenshotEdits(image: try image(width: 40, rowColors: rows))
        edits.applyCrop(CGRect(x: 3, y: 5, width: 32, height: 48))
        edits.add(.blur(rect: CGRect(x: 8, y: 8, width: 16, height: 16), radius: 4))

        let result = try XCTUnwrap(edits.render())
        let dark = try pixel(result, x: 12, y: 10)[0]
        let light = try pixel(result, x: 12, y: 11)[0]
        XCTAssertGreaterThan(dark, 0)
        XCTAssertLessThan(dark, light)
        XCTAssertLessThan(light, 255)
        XCTAssertEqual(try pixel(result, x: 4, y: 10), black)
        XCTAssertEqual(try pixel(result, x: 21, y: 11), white)
    }

    @MainActor
    func testOverlappingEffectsFollowEarlierAnnotationsThroughUndoAndReplacement() throws {
        let black: [UInt8] = [0, 0, 0, 255]
        let original = try image(width: 48, rowColors: Array(repeating: black, count: 48))
        let edits = ScreenshotEdits(image: original)
        let stroke = [CGPoint(x: 4, y: 24), CGPoint(x: 44, y: 24)]
        edits.add(.pen(points: stroke, color: .white, width: 12))
        edits.add(.mosaic(rect: CGRect(x: 8, y: 8, width: 32, height: 32), blockSize: 32))
        edits.add(.blur(rect: CGRect(x: 16, y: 16, width: 16, height: 16), radius: 4))

        let result = try XCTUnwrap(edits.render())
        let block = try pixel(result, x: 12, y: 12)[0]
        XCTAssertGreaterThan(block, 0)
        XCTAssertLessThan(block, 255)
        XCTAssertEqual(Int(try pixel(result, x: 24, y: 24)[0]), Int(block), accuracy: 1)

        edits.replaceAnnotation(at: 0, with: .pen(points: stroke, color: .black, width: 12))
        XCTAssertEqual(try pixel(XCTUnwrap(edits.render()), x: 24, y: 24), black)
        edits.undo()
        XCTAssertEqual(try pixel(XCTUnwrap(edits.render()), x: 12, y: 12)[0], block)
        edits.removeAnnotation(at: 0)
        XCTAssertFalse(edits.canRedo)
        XCTAssertEqual(try pixel(XCTUnwrap(edits.render()), x: 24, y: 24), black)
    }

    @MainActor
    func testLeftwardArrowHasItsHeadAtTheDragEndpoint() throws {
        let clear: [UInt8] = [0, 0, 0, 0]
        let edits = ScreenshotEdits(image: try image(width: 100, rowColors: Array(repeating: clear, count: 40)))
        edits.add(.arrow(start: CGPoint(x: 90, y: 20), end: CGPoint(x: 10, y: 20), color: .white, width: 4))

        let result = try XCTUnwrap(edits.render())
        XCTAssertEqual(try pixel(result, x: 50, y: 20)[3], 255)
        XCTAssertTrue(try (10..<40).contains { try pixel(result, x: $0, y: 16)[3] > 0 })
        XCTAssertFalse(try (60..<90).contains { try pixel(result, x: $0, y: 16)[3] > 0 })
    }

    @MainActor
    func testNumberMarkersRenderDigitsAndFollowUndoHistory() throws {
        let clear: [UInt8] = [0, 0, 0, 0]
        let edits = ScreenshotEdits(image: try image(width: 96, rowColors: Array(repeating: clear, count: 48)))
        XCTAssertEqual(edits.nextNumber, 1)
        edits.add(.number(value: edits.nextNumber, center: CGPoint(x: 24, y: 24), color: .black, diameter: 40))
        let result = try XCTUnwrap(edits.render())
        let middle = try (10..<38).map { try pixel(result, x: $0, y: 24) }
        XCTAssertTrue(middle.contains([0, 0, 0, 255]))
        XCTAssertTrue(middle.contains { $0[0] > 128 })
        XCTAssertEqual(try pixel(result, x: 2, y: 2), clear)

        edits.add(.pen(points: [.zero], color: .white, width: 2))
        XCTAssertEqual(edits.nextNumber, 2)
        edits.add(.number(value: edits.nextNumber, center: CGPoint(x: 72, y: 24), color: .black, diameter: 40))
        XCTAssertEqual(edits.nextNumber, 3)
        edits.undo()
        XCTAssertEqual(edits.nextNumber, 2)
        edits.redo()
        XCTAssertEqual(edits.nextNumber, 3)
        edits.removeAnnotation(at: 0)
        XCTAssertEqual(edits.nextNumber, 3)
    }

    @MainActor
    func testClosingPreviewImmediatelyAfterSaveWaitsForOutputBeforeCleanup() async throws {
        _ = NSApplication.shared
        let source = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        var saved: [URL] = []
        var discarded: [URL] = []
        let preview = RecordingPreview(url: source, on: nil, copy: { _, _ in XCTFail() }, save: { url in
            XCTAssertTrue(discarded.isEmpty)
            saved.append(url)
        }, discard: { discarded.append($0) })

        XCTAssertFalse(preview.isExporting)
        let save = try XCTUnwrap(preview.saveVideo())
        XCTAssertTrue(preview.isExporting)
        preview.close()
        preview.close()
        XCTAssertTrue(preview.isExporting)
        XCTAssertNil(preview.saveVideo())
        XCTAssertTrue(discarded.isEmpty)
        await save.value

        XCTAssertFalse(preview.isExporting)
        XCTAssertEqual(saved, [source])
        XCTAssertEqual(discarded, [source])
        XCTAssertNil(preview.saveVideo())
    }

    @MainActor
    func testCancellingSaveAfterCloseRequestKeepsRecordingForRetry() async throws {
        _ = NSApplication.shared
        let source = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        var attempts = 0
        var discarded: [URL] = []
        weak var window: RecordingPreview?
        let preview = RecordingPreview(url: source, on: nil, copy: { _, _ in XCTFail() }, save: { url in
            XCTAssertEqual(url, source)
            attempts += 1
            if attempts == 1 {
                window?.close()
                throw CocoaError(.userCancelled)
            }
        }, discard: { discarded.append($0) })
        window = preview

        let first = try XCTUnwrap(preview.saveVideo())
        await first.value
        XCTAssertFalse(preview.isExporting)
        XCTAssertTrue(discarded.isEmpty)
        let retry = try XCTUnwrap(preview.saveVideo())
        await retry.value
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(discarded.isEmpty)
        preview.close()
        XCTAssertEqual(discarded, [source])
    }

    @MainActor
    private func croppedTextScreenshot() throws -> CGImage {
        let original = try image(width: 640, rowColors: Array(repeating: [255, 255, 255, 255], count: 270))
        let edits = ScreenshotEdits(image: original)
        for (index, line) in ["Hidden", "文字识别与复制", "Screen Capture"].enumerated() {
            edits.add(.text(value: line, origin: CGPoint(x: 30, y: index * 90 + 16), color: .black, fontSize: 42))
        }
        XCTAssertTrue(edits.applyCrop(CGRect(x: 0, y: 90, width: 640, height: 180)))
        return try XCTUnwrap(edits.render())
    }

    @MainActor
    func testCroppedScreenshotRendersBothVisibleTextRows() throws {
        let screenshot = try croppedTextScreenshot()
        XCTAssertEqual(screenshot.width, 640)
        XCTAssertEqual(screenshot.height, 180)
        for y in [42, 132] {
            XCTAssertTrue(try (30..<330).contains { try pixel(screenshot, x: $0, y: y)[0] < 80 })
        }
    }

    // Probe the system directly so a regression in Shooot cannot disable the OCR assertions.
    @MainActor
    private func systemCanRecognizeText() async throws -> Bool {
        let sample = NSImage(size: NSSize(width: 640, height: 320), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Screen Capture" as NSString).draw(at: CGPoint(x: 32, y: 120), withAttributes: [
                .font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black
            ])
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        if ImageAnalyzer.isSupported {
            let analysis = try await ImageAnalyzer().analyze(image, orientation: .up, configuration: .init(.text))
            return !analysis.transcript.isEmpty
        }
        let lines = try await RecognizeTextRequest().perform(on: image)
        return !lines.isEmpty
    }

    @MainActor
    func testTextRecognitionCopiesVisibleLinesFromEditedScreenshot() async throws {
        let screenshot = try croppedTextScreenshot()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }

        do {
            try await TextRecognition.copyText(in: screenshot, to: board)
        } catch TextRecognition.Failure.noText {
            let available = try await systemCanRecognizeText()
            try XCTSkipUnless(available, "System OCR also returned no text for a known-good control image.")
            throw TextRecognition.Failure.noText
        }

        let text = try XCTUnwrap(board.string(forType: .string))
        let lines = text.split(whereSeparator: \.isNewline)
        XCTAssertGreaterThanOrEqual(lines.count, 2, text)
        XCTAssertTrue(lines.first?.contains("文字") == true, text)
        XCTAssertTrue(lines.last?.localizedCaseInsensitiveContains("Capture") == true, text)
        XCTAssertFalse(text.localizedCaseInsensitiveContains("Hidden"))
    }

    @MainActor
    func testTextRecognitionInvalidatesOnEachImageChangeIncludingUndoAndRedo() throws {
        let original = try image(width: 4, rowColors: [[255, 255, 255, 255]])
        let edits = ScreenshotEdits(image: original)
        var changes = 0
        edits.onChange = { changes += 1 }

        XCTAssertFalse(edits.applyCrop(edits.crop))
        edits.undo()
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(edits.applyCrop(CGRect(x: 0, y: 0, width: 2, height: 1)))
        edits.add(.text(value: "OCR", origin: .zero, color: .black, fontSize: 12))
        edits.undo()
        edits.redo()
        XCTAssertEqual(changes, 4)
    }

    @MainActor
    func testTextRecognitionCopiesSelectionOrFullPlainText() throws {
        let result = TextRecognition(text: "文字识别\nScreen Capture", analysis: nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setData(Data(), forType: .png))

        try result.copy(selection: "文字", to: board)
        XCTAssertEqual(board.string(forType: .string), "文字")
        XCTAssertNil(board.data(forType: .png))

        try result.copy(to: board)
        XCTAssertEqual(board.string(forType: .string), result.text)

        let before = board.changeCount
        board.clearContents()
        XCTAssertTrue(board.setString("New copy", forType: .string))
        XCTAssertThrowsError(try result.copy(to: board, ifUnchangedSince: before)) { error in
            XCTAssertEqual(error as? TextRecognition.Failure, .clipboardChanged)
        }
        XCTAssertEqual(board.string(forType: .string), "New copy")
    }

    @MainActor
    func testTextRecognitionLeavesClipboardUntouchedForBlankImage() async throws {
        let blank = try image(width: 320, rowColors: Array(repeating: [255, 255, 255, 255], count: 160))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setString("Keep this", forType: .string))
        let changeCount = board.changeCount

        do {
            try await TextRecognition.copyText(in: blank, to: board)
            XCTFail("Expected no text in a blank screenshot")
        } catch TextRecognition.Failure.noText {}

        XCTAssertEqual(board.changeCount, changeCount)
        XCTAssertEqual(board.string(forType: .string), "Keep this")
    }

    @MainActor
    func testCancelledTextRecognitionDoesNotWriteToClipboard() async throws {
        let image = try image(width: 8, rowColors: [[255, 255, 255, 255]])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let changeCount = board.changeCount
        let task = Task { try await TextRecognition.copyText(in: image, to: board) }
        task.cancel()

        do {
            try await task.value
            XCTFail("Expected text recognition to be cancelled")
        } catch is CancellationError {}
        XCTAssertEqual(board.changeCount, changeCount)
    }

    @MainActor
    func testCaptureShortcutsStartUnassignedEvenWithUnreadablePreferences() throws {
        _ = NSApplication.shared
        let domain = "ShoootTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        for data in [nil, Data("invalid".utf8)] {
            defaults.set(data, forKey: "captureShortcuts")
            let shortcuts = GlobalShortcuts(defaults: defaults) { _ in XCTFail() }
            XCTAssertTrue(shortcuts.shortcuts.isEmpty)
            XCTAssertTrue(shortcuts.errors.isEmpty)
            for mode in CaptureMode.allCases { XCTAssertNil(shortcuts.registeredShortcut(for: mode)) }
        }
    }

    @MainActor
    func testCancelKeepsSavedShortcutAndClearRemovesOnlyThatBinding() throws {
        _ = NSApplication.shared
        let domain = "ShoootTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        let area = CaptureShortcut(keyCode: UInt16(kVK_F18), modifiers: modifiers)
        let display = CaptureShortcut(keyCode: UInt16(kVK_F19), modifiers: modifiers)
        let saved = try JSONEncoder().encode(["area": area, "display": display])
        defaults.set(saved, forKey: "captureShortcuts")
        let shortcuts = GlobalShortcuts(defaults: defaults) { _ in XCTFail() }
        let registered = shortcuts.registeredShortcut(for: .area)

        shortcuts.beginRecording(.area)
        XCTAssertEqual(shortcuts.recording, .area)
        shortcuts.cancelRecording()
        XCTAssertNil(shortcuts.recording)
        XCTAssertEqual(shortcuts.shortcuts[.area], area)
        XCTAssertEqual(shortcuts.registeredShortcut(for: .area), registered)
        XCTAssertEqual(defaults.data(forKey: "captureShortcuts"), saved)

        shortcuts.clear(.area)
        XCTAssertNil(shortcuts.registeredShortcut(for: .area))
        XCTAssertNil(shortcuts.errors[.area])
        XCTAssertEqual(shortcuts.shortcuts, [.display: display])
        shortcuts.unregisterAll()
        let restored = GlobalShortcuts(defaults: defaults) { _ in XCTFail() }
        XCTAssertEqual(restored.shortcuts, [.display: display])
        restored.clear(.display)
        XCTAssertTrue(GlobalShortcuts(defaults: defaults) { _ in XCTFail() }.shortcuts.isEmpty)
    }

    @MainActor
    func testEscapeCancelsAfterInvalidKeysAndDeleteClearsWhileRecording() throws {
        let app = NSApplication.shared
        let domain = "ShoootTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let shortcut = CaptureShortcut(keyCode: UInt16(kVK_F19), modifiers: UInt32(controlKey | optionKey | cmdKey))
        defaults.set(try JSONEncoder().encode(["smart": shortcut]), forKey: "captureShortcuts")
        let shortcuts = GlobalShortcuts(defaults: defaults) { _ in XCTFail() }
        let initialError = shortcuts.errors[.smart]

        func press(_ keyCode: Int, _ characters: String) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                                                      charactersIgnoringModifiers: characters, isARepeat: false,
                                                      keyCode: UInt16(keyCode)))
            app.sendEvent(event)
        }

        shortcuts.beginRecording(.smart)
        try press(kVK_ANSI_A, "a")
        XCTAssertNotNil(shortcuts.errors[.smart])
        try press(kVK_Escape, "\u{1b}")
        XCTAssertNil(shortcuts.recording)
        XCTAssertEqual(shortcuts.errors[.smart], initialError)
        XCTAssertEqual(shortcuts.shortcuts[.smart], shortcut)

        shortcuts.beginRecording(.smart)
        try press(kVK_Delete, "\u{7f}")
        XCTAssertNil(shortcuts.recording)
        XCTAssertTrue(shortcuts.shortcuts.isEmpty)
        XCTAssertNil(shortcuts.registeredShortcut(for: .smart))
    }

    @MainActor
    func testSmartCaptureRecordingPreferencesDefaultAndPersistIndependently() throws {
        let domain = "ShoootTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.holdToRecord)
        XCTAssertEqual(preferences.holdToRecordSeconds, 3)
        XCTAssertTrue(preferences.recordShortcutEnabled)

        preferences.setHoldToRecord(false)
        preferences.setHoldToRecordSeconds(5)
        let restored = AppPreferences(defaults: defaults)
        XCTAssertFalse(restored.holdToRecord)
        XCTAssertEqual(restored.holdToRecordSeconds, 5)
        XCTAssertTrue(restored.recordShortcutEnabled)

        restored.setRecordShortcutEnabled(false)
        restored.setHoldToRecordSeconds(0)
        XCTAssertEqual(restored.holdToRecordSeconds, 5)
        defaults.set(20, forKey: "holdToRecordSeconds")
        let afterInvalidDuration = AppPreferences(defaults: defaults)
        XCTAssertFalse(afterInvalidDuration.holdToRecord)
        XCTAssertEqual(afterInvalidDuration.holdToRecordSeconds, 3)
        XCTAssertFalse(afterInvalidDuration.recordShortcutEnabled)
    }

    @MainActor
    func testDestinationsAndFolderPersistIndependently() throws {
        let domain = "ShoootTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.copyToClipboard)
        XCTAssertTrue(preferences.copyEditsOnEscape)
        XCTAssertEqual(preferences.preview, .thumbnail)
        XCTAssertEqual(preferences.corner, .bottomRight)
        XCTAssertFalse(preferences.saveToFolder)
        XCTAssertNil(preferences.folderBookmark)

        preferences.setPreview(.off)
        preferences.setCopy(false)
        XCTAssertTrue(preferences.copyToClipboard)
        XCTAssertNotNil(preferences.outputError)

        let bookmark = Data("example-folder".utf8)
        preferences.updateFolder(bookmark: bookmark, name: "Screenshots")
        XCTAssertFalse(preferences.saveToFolder)
        preferences.setSave(true)
        preferences.setCopy(false)
        XCTAssertNil(preferences.outputError)
        preferences.setSave(false)
        XCTAssertTrue(preferences.saveToFolder)
        XCTAssertNotNil(preferences.outputError)

        preferences.setPreview(.window)
        preferences.setCorner(.topLeft)
        preferences.setSave(false)
        XCTAssertTrue(preferences.copyEditsOnEscape)
        preferences.setCopyEditsOnEscape(false)
        let restored = AppPreferences(defaults: defaults)
        XCTAssertFalse(restored.copyToClipboard)
        XCTAssertFalse(restored.copyEditsOnEscape)
        XCTAssertEqual(restored.preview, .window)
        XCTAssertEqual(restored.corner, .topLeft)
        XCTAssertFalse(restored.saveToFolder)
        XCTAssertEqual(restored.folderBookmark, bookmark)
        XCTAssertEqual(restored.folderName, "Screenshots")
        restored.setSave(true)
        XCTAssertTrue(AppPreferences(defaults: defaults).saveToFolder)
        restored.setCopy(true)
        XCTAssertFalse(AppPreferences(defaults: defaults).copyEditsOnEscape)
    }

    private func image(width: Int, rowColors: [[UInt8]]) throws -> CGImage {
        var bytes = Data()
        for color in rowColors {
            for _ in 0..<width { bytes.append(contentsOf: color) }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let format = CGBitmapInfo.byteOrder32Big.union(.init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(CGImage(width: width, height: rowColors.count, bitsPerComponent: 8,
                                     bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                     bitmapInfo: format,
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let crop = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                             bytesPerRow: 4, space: space, bitmapInfo: format))
        bitmap.setBlendMode(.copy)
        bitmap.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: bytes, count: 4))
    }
}
