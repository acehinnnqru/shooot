import AppKit
import ScreenCaptureKit

enum CaptureMode: String, CaseIterable, Identifiable {
    case smart, area, display, allDisplays, focusedWindow, copyText

    var id: Self { self }

    var title: String {
        switch self {
        case .smart: return "Smart Capture…"
        case .area: return "Capture Area…"
        case .display: return "Capture This Display"
        case .allDisplays: return "Capture All Displays"
        case .focusedWindow: return "Capture Focused Window"
        case .copyText: return "Copy Text from Area…"
        }
    }

    var detail: String {
        switch self {
        case .smart: return "Pick a window, rectangle, or display, or drag an area."
        case .area: return "Drag to select."
        case .display: return "The display under the pointer."
        case .allDisplays: return "Combine the displays into one image."
        case .focusedWindow: return "The front window of the active app."
        case .copyText: return "Drag to copy text using on-device OCR."
        }
    }

    var symbol: String {
        switch self {
        case .smart: return "sparkle.magnifyingglass"
        case .area: return "viewfinder"
        case .display: return "display"
        case .allDisplays: return "display.2"
        case .focusedWindow: return "macwindow"
        case .copyText: return "text.viewfinder"
        }
    }
}

struct CaptureContext {
    let displayID: CGDirectDisplayID
    let windowID: CGWindowID?
    let ownerPID: pid_t?

    @MainActor
    static func current(preservingWindow: Bool = true) -> Self {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) }
        let displayID = screen.flatMap { Self.displayID(for: $0) } ?? CGMainDisplayID()
        guard preservingWindow else { return Self(displayID: displayID, windowID: nil, ownerPID: nil) }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windowID = frontWindow(of: pid, in: orderedWindows())
        return Self(displayID: displayID, windowID: windowID, ownerPID: pid)
    }

    static func frontWindow(of pid: pid_t?, in windows: [[String: Any]]) -> CGWindowID? {
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        // Quartz lists windows front to back. An always-on-top utility palette can sit above the key document.
        let modalLevel = Int(CGWindowLevelForKey(.modalPanelWindow))
        let window = windows.first { info in
            guard let layer = info[kCGWindowLayer as String] as? Int else { return false }
            return info[kCGWindowOwnerPID as String] as? pid_t == pid
                && (layer == 0 || layer == modalLevel)
                && (info[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }
        return window?[kCGWindowNumber as String] as? CGWindowID
    }

    @MainActor
    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    fileprivate static func orderedWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
    }
}

struct CaptureResult {
    let image: CGImage
    let displayID: CGDirectDisplayID
}

enum CaptureOutcome {
    case screenshot(CaptureResult)
    case recording(SelectionTarget)
}

@MainActor
enum ScreenCapture {
    static func capture(_ mode: CaptureMode, context: CaptureContext, holdToRecordDelay: TimeInterval?,
                        recordShortcutEnabled: Bool) async throws -> CaptureOutcome? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownApps = ownApplications(in: content)
        let displays = content.displays.filter { CGDisplayMirrorsDisplay($0.displayID) == kCGNullDirectDisplay }
        let targetID = CGDisplayMirrorsDisplay(context.displayID)
        let pointerDisplay = targetID == kCGNullDirectDisplay ? context.displayID : targetID

        switch mode {
        case .area, .copyText:
            // Freeze exactly what the user can read, including text on pinned screenshots.
            let snapshots = mode == .copyText ? try await captureSnapshots(displays, excluding: []) : [:]
            guard let selection = await AreaSelection.select(snapshots: snapshots,
                                                             mode: mode == .copyText ? .copyText : .screenshot),
                  case let .region(id, rect) = selection.target else {
                return nil
            }
            return .screenshot(try await captureRegion(rect, on: id, from: displays, excluding: ownApps,
                                                       snapshot: snapshots[id]))
        case .smart:
            let highestPickableLayer = Int(CGWindowLevelForKey(.modalPanelWindow))
            let candidates = content.windows.filter { window in
                guard let owner = window.owningApplication else { return false }
                return window.isOnScreen && (0...highestPickableLayer).contains(window.windowLayer)
                    && !window.frame.isEmpty && owner.processID != ProcessInfo.processInfo.processIdentifier
            }
            let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.windowID, $0) })
            let ordered = CaptureContext.orderedWindows().compactMap { info -> SCWindow? in
                if (info[kCGWindowAlpha as String] as? Double ?? 1) <= 0 { return nil }
                return (info[kCGWindowNumber as String] as? CGWindowID).flatMap { byID[$0] }
            }
            let snapshots = try await captureSnapshots(displays, excluding: ownApps)
            let analysisProvider: AreaSelection.AnalysisProvider = { id in
                guard let snapshot = snapshots[id], let display = displays.first(where: { $0.displayID == id }) else {
                    return DisplayAnalysis()
                }
                return await analyzeDisplay(snapshot, displaySize: display.frame.size)
            }
            guard let selection = await AreaSelection.select(windows: ordered, snapshots: snapshots,
                                                             analysisProvider: analysisProvider,
                                                             holdToRecordDelay: holdToRecordDelay,
                                                             recordShortcutEnabled: recordShortcutEnabled) else {
                return nil
            }
            if selection.isRecording { return .recording(selection.target) }
            switch selection.target {
            case let .region(id, rect):
                return .screenshot(try await captureRegion(rect, on: id, from: displays,
                                                          excluding: ownApps, snapshot: snapshots[id]))
            case let .window(id, displayID):
                guard let window = byID[id] else { throw CaptureError.windowUnavailable }
                return .screenshot(try await captureWindow(window, on: displayID))
            case let .display(id):
                if let snapshot = snapshots[id] { return .screenshot(CaptureResult(image: snapshot, displayID: id)) }
                return .screenshot(try await captureSingleDisplay(id, from: displays, excluding: ownApps))
            }
        case .display:
            return .screenshot(try await captureSingleDisplay(pointerDisplay, from: displays, excluding: ownApps))
        case .allDisplays:
            let image = try await captureDesktop(displays, excluding: ownApps)
            return .screenshot(CaptureResult(image: image, displayID: pointerDisplay))
        case .focusedWindow:
            guard let window = content.windows.first(where: {
                $0.windowID == context.windowID && $0.owningApplication?.processID == context.ownerPID && $0.isOnScreen
            }) else { throw CaptureError.windowUnavailable }
            let display = displays.max { lhs, rhs in
                overlap(lhs.frame, window.frame) < overlap(rhs.frame, window.frame)
            }
            return .screenshot(try await captureWindow(window, on: display?.displayID ?? pointerDisplay))
        }
    }

    private static func ownApplications(in content: SCShareableContent) -> [SCRunningApplication] {
        content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
    }

    private static func captureSnapshots(_ displays: [SCDisplay], excluding apps: [SCRunningApplication]) async throws
        -> [CGDirectDisplayID: CGImage] {
        guard !displays.isEmpty else { throw CaptureError.displayUnavailable }
        return try await withThrowingTaskGroup(of: (CGDirectDisplayID, CGImage).self) { group in
            for display in displays {
                group.addTask { @MainActor in
                    try await (display.displayID, captureDisplay(display, excluding: apps))
                }
            }
            var snapshots: [CGDirectDisplayID: CGImage] = [:]
            for try await (id, snapshot) in group { snapshots[id] = snapshot }
            return snapshots
        }
    }

    private static func analyzeDisplay(_ image: CGImage, displaySize: CGSize) async -> DisplayAnalysis {
        let detection = Task.detached(priority: .userInitiated) {
            let edges = ScreenEdgeDetection.edges(in: image, displaySize: displaySize)
            let rectangles = RectangleDetection.rectangles(in: image, displaySize: displaySize, edges: edges)
            return DisplayAnalysis(rectangles: rectangles, edges: edges + rectangles.flatMap(SmartCaptureGeometry.borders))
        }
        return await withTaskCancellationHandler {
            await detection.value
        } onCancel: {
            detection.cancel()
        }
    }

    private static func overlap(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    private static func captureDisplay(_ display: SCDisplay, excluding apps: [SCRunningApplication]) async throws -> CGImage {
        let filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        return try await captureImage(filter)
    }

    private static func captureRegion(_ rect: CGRect, on id: CGDirectDisplayID, from displays: [SCDisplay],
                                      excluding apps: [SCRunningApplication], snapshot: CGImage? = nil) async throws -> CaptureResult {
        guard let display = displays.first(where: { $0.displayID == id }) else { throw CaptureError.displayUnavailable }
        let image: CGImage
        if let snapshot {
            image = snapshot
        } else {
            image = try await captureDisplay(display, excluding: apps)
        }
        let scaleX = CGFloat(image.width) / display.frame.width
        let scaleY = CGFloat(image.height) / display.frame.height
        let pixels = rect.applying(CGAffineTransform(scaleX: scaleX, y: scaleY)).integral
        guard let crop = image.cropping(to: pixels) else { throw CaptureError.emptySelection }
        return CaptureResult(image: crop, displayID: id)
    }

    private static func captureSingleDisplay(_ id: CGDirectDisplayID, from displays: [SCDisplay],
                                             excluding apps: [SCRunningApplication]) async throws -> CaptureResult {
        guard let display = displays.first(where: { $0.displayID == id }) else { throw CaptureError.displayUnavailable }
        return try await CaptureResult(image: captureDisplay(display, excluding: apps), displayID: id)
    }

    private static func captureWindow(_ window: SCWindow, on displayID: CGDirectDisplayID) async throws -> CaptureResult {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return try await CaptureResult(image: captureImage(filter), displayID: displayID)
    }

    private static func captureImage(_ filter: SCContentFilter) async throws -> CGImage {
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int((filter.contentRect.width * scale).rounded()))
        configuration.height = max(1, Int((filter.contentRect.height * scale).rounded()))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private static func captureDesktop(_ displays: [SCDisplay], excluding apps: [SCRunningApplication]) async throws -> CGImage {
        guard let first = displays.first else { throw CaptureError.displayUnavailable }
        if displays.count == 1 { return try await captureDisplay(first, excluding: apps) }
        let tiles = try await withThrowingTaskGroup(of: (CGRect, CGImage).self) { group in
            for display in displays {
                group.addTask { @MainActor in
                    let image = try await captureDisplay(display, excluding: apps)
                    return (display.frame, image)
                }
            }
            var tiles: [(CGRect, CGImage)] = []
            for try await tile in group { tiles.append(tile) }
            return tiles
        }
        return try stitch(tiles)
    }

    static func stitch(_ tiles: [(CGRect, CGImage)]) throws -> CGImage {
        let bounds = tiles.reduce(CGRect.null) { $0.union($1.0) }
        guard let scale = tiles.map({ CGFloat($0.1.width) / $0.0.width }).max(),
              let canvas = CGContext(data: nil, width: Int((bounds.width * scale).rounded()),
                                     height: Int((bounds.height * scale).rounded()), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CaptureError.cannotCombineDisplays }
        canvas.clear(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        canvas.interpolationQuality = .high
        for (frame, image) in tiles {
            // ScreenCaptureKit uses top-left desktop coordinates; the bitmap context draws bottom-up.
            let left = ((frame.minX - bounds.minX) * scale).rounded()
            let right = ((frame.maxX - bounds.minX) * scale).rounded()
            let bottom = ((bounds.maxY - frame.maxY) * scale).rounded()
            let top = ((bounds.maxY - frame.minY) * scale).rounded()
            canvas.draw(image, in: CGRect(x: left, y: bottom, width: right - left, height: top - bottom))
        }
        guard let image = canvas.makeImage() else { throw CaptureError.cannotCombineDisplays }
        return image
    }

    private enum CaptureError: LocalizedError {
        case displayUnavailable, emptySelection, windowUnavailable, cannotCombineDisplays

        var errorDescription: String? {
            switch self {
            case .displayUnavailable: "The selected display is no longer available."
            case .emptySelection: "Select an area inside a display."
            case .windowUnavailable: "There is no available window to capture. Focus a window and try again."
            case .cannotCombineDisplays: "The displays could not be combined into an image."
            }
        }
    }
}
