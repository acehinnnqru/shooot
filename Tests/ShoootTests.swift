import AppKit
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
    func testClosingPreviewImmediatelyAfterSaveWaitsForOutputBeforeCleanup() async throws {
        _ = NSApplication.shared
        let source = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        var saved: [URL] = []
        var discarded: [URL] = []
        let preview = RecordingPreview(url: source, on: nil, copy: { _, _ in XCTFail() }, save: { url in
            XCTAssertTrue(discarded.isEmpty)
            saved.append(url)
        }, discard: { discarded.append($0) })

        let save = try XCTUnwrap(preview.saveVideo())
        preview.close()
        preview.close()
        XCTAssertNil(preview.saveVideo())
        XCTAssertTrue(discarded.isEmpty)
        await save.value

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
        XCTAssertTrue(discarded.isEmpty)
        let retry = try XCTUnwrap(preview.saveVideo())
        await retry.value
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(discarded.isEmpty)
        preview.close()
        XCTAssertEqual(discarded, [source])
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
