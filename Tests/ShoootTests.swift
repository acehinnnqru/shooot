import AppKit
import XCTest

final class ShoootTests: XCTestCase {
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
