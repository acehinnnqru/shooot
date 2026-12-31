import AppKit
import ScreenCaptureKit

enum SelectionTarget: Equatable {
    case region(CGDirectDisplayID, CGRect)
    case window(CGWindowID, CGDirectDisplayID)
    case display(CGDirectDisplayID)

    var supportsRecording: Bool {
        switch self {
        case .region, .window: true
        case .display: false
        }
    }
}

struct CaptureSelection {
    let target: SelectionTarget
    let isRecording: Bool
}

struct CaptureEdges: OptionSet {
    let rawValue: UInt8
    static let left = Self(rawValue: 1 << 0)
    static let right = Self(rawValue: 1 << 1)
    static let top = Self(rawValue: 1 << 2)
    static let bottom = Self(rawValue: 1 << 3)
}

struct CaptureGuides: Equatable {
    var vertical: CGFloat?
    var horizontal: CGFloat?

    func aligning(_ point: CGPoint) -> CGPoint {
        CGPoint(x: vertical ?? point.x, y: horizontal ?? point.y)
    }
}

struct DisplayAnalysis {
    var rectangles: [CGRect] = []
    var edges: [ScreenEdge] = []
}

enum SmartCaptureGeometry {
    static func displayCorner(in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.maxX - 62, y: bounds.maxY - 54, width: 42, height: 34)
    }

    static func startsDrag(from start: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) >= 4
    }

    static func hasMovedDuringHold(from anchor: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - anchor.x, point.y - anchor.y) >= 2
    }

    static func edges(near point: CGPoint, of frame: CGRect) -> CaptureEdges {
        edgeHit(near: point, of: frame)?.edges ?? []
    }

    static func rectangle(near point: CGPoint, in frames: [CGRect]) -> (frame: CGRect, edges: CaptureEdges)? {
        let match = frames.compactMap { frame in
            edgeHit(near: point, of: frame).map { (frame: frame, edges: $0.edges, distance: $0.distance) }
        }.min { lhs, rhs in
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            return lhs.frame.width * lhs.frame.height < rhs.frame.width * rhs.frame.height
        }
        return match.map { ($0.frame, $0.edges) }
    }

    static func borders(of frame: CGRect) -> [ScreenEdge] {
        [ScreenEdge(axis: .vertical, position: frame.minX, span: frame.minY...frame.maxY),
         ScreenEdge(axis: .vertical, position: frame.maxX, span: frame.minY...frame.maxY),
         ScreenEdge(axis: .horizontal, position: frame.minY, span: frame.minX...frame.maxX),
         ScreenEdge(axis: .horizontal, position: frame.maxY, span: frame.minX...frame.maxX)]
    }

    static func visibleWindowBorders(_ windows: [CGRect], in bounds: CGRect) -> [ScreenEdge] {
        var foreground: [CGRect] = []
        var visible: [ScreenEdge] = []
        for frame in windows where frame.intersects(bounds) {
            for edge in borders(of: frame) {
                let vertical = edge.axis == .vertical
                let positions = vertical ? bounds.minX...bounds.maxX : bounds.minY...bounds.maxY
                guard positions.contains(edge.position) else { continue }
                let lower = max(edge.span.lowerBound, vertical ? bounds.minY : bounds.minX)
                let upper = min(edge.span.upperBound, vertical ? bounds.maxY : bounds.maxX)
                guard lower < upper else { continue }
                var spans = [lower...upper]
                for cover in foreground {
                    let coverPositions = vertical ? cover.minX...cover.maxX : cover.minY...cover.maxY
                    guard coverPositions.contains(edge.position) else { continue }
                    let covered = vertical ? cover.minY...cover.maxY : cover.minX...cover.maxX
                    spans = spans.flatMap { span -> [ClosedRange<CGFloat>] in
                        guard span.overlaps(covered) else { return [span] }
                        var remaining: [ClosedRange<CGFloat>] = []
                        if span.lowerBound < covered.lowerBound { remaining.append(span.lowerBound...covered.lowerBound) }
                        if span.upperBound > covered.upperBound { remaining.append(covered.upperBound...span.upperBound) }
                        return remaining
                    }
                }
                visible += spans.map { ScreenEdge(axis: edge.axis, position: edge.position, span: $0) }
            }
            foreground.append(frame)
        }
        return visible
    }

    static func anchorGuides(at point: CGPoint, in bounds: CGRect, edges: [ScreenEdge]) -> CaptureGuides {
        CaptureGuides(
            vertical: snapPosition(point.x, span: point.y...point.y, axis: .vertical,
                                   limits: bounds.minX...bounds.maxX, edges: edges),
            horizontal: snapPosition(point.y, span: point.x...point.x, axis: .horizontal,
                                     limits: bounds.minY...bounds.maxY, edges: edges)
        )
    }

    static func snapGuides(from start: CGPoint, to point: CGPoint, in bounds: CGRect,
                           edges: [ScreenEdge], keeping previous: CaptureGuides = CaptureGuides()) -> CaptureGuides {
        CaptureGuides(
            vertical: snapPosition(point.x, anchor: start.x, span: span(start.y, point.y), axis: .vertical,
                                   limits: bounds.minX...bounds.maxX, edges: edges, previous: previous.vertical),
            horizontal: snapPosition(point.y, anchor: start.y, span: span(start.x, point.x), axis: .horizontal,
                                     limits: bounds.minY...bounds.maxY, edges: edges, previous: previous.horizontal)
        )
    }

    private static func span(_ first: CGFloat, _ second: CGFloat) -> ClosedRange<CGFloat> {
        min(first, second)...max(first, second)
    }

    private static func snapPosition(_ coordinate: CGFloat, anchor: CGFloat? = nil, span: ClosedRange<CGFloat>,
                                     axis: ScreenEdge.Axis, limits: ClosedRange<CGFloat>, edges: [ScreenEdge],
                                     previous: CGFloat? = nil) -> CGFloat? {
        guard coordinate > limits.lowerBound, coordinate < limits.upperBound else { return nil }
        if let anchor, abs(coordinate - anchor) < 1 { return nil }
        let approach: CGFloat = 6
        let release: CGFloat = 10
        let padding = anchor == nil ? approach : 4
        let nearbySpan = (span.lowerBound - padding)...(span.upperBound + padding)
        var nearest: CGFloat?
        var nearestDistance = approach
        for edge in edges where edge.axis == axis {
            let position = edge.position
            let distance = abs(position - coordinate)
            let keepsPrevious = distance <= release && position == previous
            guard (keepsPrevious || distance <= nearestDistance),
                  limits.contains(position), edge.span.overlaps(nearbySpan) else { continue }
            if let anchor {
                let size = coordinate > anchor ? position - anchor : anchor - position
                guard size >= 1 else { continue }
            }
            if keepsPrevious { return position }
            nearest = position
            nearestDistance = distance
        }
        return nearest
    }

    private static func edgeHit(near point: CGPoint, of frame: CGRect) -> (edges: CaptureEdges, distance: CGFloat)? {
        let tolerance: CGFloat = 8
        guard frame.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return nil }
        let left = abs(point.x - frame.minX)
        let right = abs(point.x - frame.maxX)
        let top = abs(point.y - frame.minY)
        let bottom = abs(point.y - frame.maxY)
        var edges: CaptureEdges = []
        if min(left, right) <= tolerance { edges.insert(left <= right ? .left : .right) }
        if min(top, bottom) <= tolerance { edges.insert(top <= bottom ? .top : .bottom) }
        return edges.isEmpty ? nil : (edges, min(left, right, top, bottom))
    }
}

private struct SmartHighlight: Equatable {
    let target: SelectionTarget
    let frame: CGRect // Quartz desktop coordinates.
    var edges: CaptureEdges = []
}

@MainActor
final class AreaSelection: NSObject {
    typealias AnalysisProvider = @MainActor (CGDirectDisplayID) async -> DisplayAnalysis

    enum Mode {
        case screenshot, recording, copyText

        var hint: String {
            switch self {
            case .screenshot: "Drag to capture · Esc to cancel"
            case .recording: "Drag to record · Esc to cancel"
            case .copyText: "Drag to copy text · Esc to cancel"
            }
        }
    }

    private let windows: [SCWindow]
    private let snapshots: [CGDirectDisplayID: CGImage]
    private let analysisProvider: AnalysisProvider?
    private let holdToRecordDelay: TimeInterval?
    fileprivate let recordShortcutEnabled: Bool
    private var analyses: [CGDirectDisplayID: DisplayAnalysis] = [:]
    private var analysisTasks: [CGDirectDisplayID: Task<Void, Never>] = [:]
    private var snapEdgesByDisplay: [CGDirectDisplayID: [ScreenEdge]] = [:]
    private var panels: [SelectionPanel] = []
    private var completion: CheckedContinuation<CaptureSelection?, Never>?
    private var recordingHold: (target: SelectionTarget, anchor: CGPoint)?
    private var recordingHoldTask: Task<Void, Never>?
    fileprivate private(set) var pointerDisplay: CGDirectDisplayID?
    fileprivate private(set) var dragDisplay: CGDirectDisplayID?
    fileprivate private(set) var smartHighlight: SmartHighlight?
    fileprivate private(set) var mode: Mode
    fileprivate var recordsSelection: Bool { mode == .recording }
    fileprivate var isSmart: Bool { analysisProvider != nil }
    fileprivate var isHoldingToRecord: Bool { recordingHold != nil }

    private init(windows: [SCWindow], snapshots: [CGDirectDisplayID: CGImage],
                 analysisProvider: AnalysisProvider?, holdToRecordDelay: TimeInterval?,
                 recordShortcutEnabled: Bool, mode: Mode) {
        self.windows = windows
        self.snapshots = snapshots
        self.analysisProvider = analysisProvider
        self.holdToRecordDelay = holdToRecordDelay
        self.recordShortcutEnabled = recordShortcutEnabled
        self.mode = mode
    }

    static func select(windows: [SCWindow] = [], snapshots: [CGDirectDisplayID: CGImage] = [:],
                       analysisProvider: AnalysisProvider? = nil, holdToRecordDelay: TimeInterval? = nil,
                       recordShortcutEnabled: Bool = false, mode: Mode = .screenshot) async -> CaptureSelection? {
        let selection = AreaSelection(windows: windows, snapshots: snapshots, analysisProvider: analysisProvider,
                                      holdToRecordDelay: holdToRecordDelay, recordShortcutEnabled: recordShortcutEnabled,
                                      mode: mode)
        return await withTaskCancellationHandler {
            await selection.run()
        } onCancel: {
            Task { @MainActor in selection.finish(nil) }
        }
    }

    private func run() async -> CaptureSelection? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            completion = continuation
            let mouse = NSEvent.mouseLocation
            var keyPanel: SelectionPanel?
            for screen in NSScreen.screens {
                guard let id = CaptureContext.displayID(for: screen) else { continue }
                let snapshot = snapshots[id]
                if !snapshots.isEmpty, snapshot == nil { continue }
                let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                           backing: .buffered, defer: false)
                panel.setFrame(screen.frame, display: false)
                panel.level = .screenSaver
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.hidesOnDeactivate = false
                panel.isOpaque = snapshot != nil
                panel.backgroundColor = snapshot == nil ? .clear : .black
                panel.hasShadow = false
                panel.acceptsMouseMovedEvents = true
                panel.isReleasedWhenClosed = false
                let canvas = SelectionCanvas(area: self, displayID: id, frame: CGRect(origin: .zero, size: screen.frame.size))
                if let snapshot {
                    let content = NSView(frame: canvas.frame)
                    content.wantsLayer = true
                    let background = NSImageView(frame: canvas.frame)
                    background.image = NSImage(cgImage: snapshot, size: canvas.frame.size)
                    background.imageScaling = .scaleAxesIndependently
                    content.addSubview(background)
                    content.addSubview(canvas)
                    panel.contentView = content
                } else {
                    panel.contentView = canvas
                }
                panel.canvas = canvas
                panel.makeFirstResponder(canvas)
                panel.orderFrontRegardless()
                if screen.frame.contains(mouse) { keyPanel = panel }
                panels.append(panel)
            }
            guard let active = keyPanel ?? panels.first else { finish(nil); return }
            active.makeKeyAndOrderFront(nil)
            updatePointer()
            NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
    }

    @objc private func displaysChanged() { finish(nil) }

    fileprivate func finish(_ target: SelectionTarget?, forceRecording: Bool = false) {
        guard let completion else { return }
        self.completion = nil
        cancelRecordingHold()
        NotificationCenter.default.removeObserver(self)
        for task in analysisTasks.values { task.cancel() }
        analysisTasks.removeAll()
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        completion.resume(returning: target.map {
            CaptureSelection(target: $0, isRecording: $0.supportsRecording && (recordsSelection || forceRecording))
        })
    }

    fileprivate func toggleRecordingMode() {
        guard isSmart, recordShortcutEnabled else { return }
        mode = recordsSelection ? .screenshot : .recording
        cancelRecordingHold()
        redraw(updatingCursors: false)
    }

    fileprivate func updateRecordingHold(for target: SelectionTarget?, at pointer: CGPoint) {
        guard completion != nil, isSmart, !recordsSelection, let delay = holdToRecordDelay, delay.isFinite, delay > 0,
              let target, target.supportsRecording else {
            cancelRecordingHold()
            return
        }
        if let hold = recordingHold, !SmartCaptureGeometry.hasMovedDuringHold(from: hold.anchor, to: pointer) {
            return
        }
        let wasHolding = isHoldingToRecord
        recordingHoldTask?.cancel()
        recordingHold = (target, pointer)
        if !wasHolding { redraw(updatingCursors: false) }
        recordingHoldTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.completeRecordingHold()
        }
    }

    fileprivate func cancelRecordingHold() {
        guard recordingHold != nil else { return }
        recordingHoldTask?.cancel()
        recordingHoldTask = nil
        recordingHold = nil
        if completion != nil { redraw(updatingCursors: false) }
    }

    private func completeRecordingHold() {
        guard let hold = recordingHold, NSEvent.pressedMouseButtons & 1 != 0,
              !SmartCaptureGeometry.hasMovedDuringHold(from: hold.anchor, to: NSEvent.mouseLocation) else {
            cancelRecordingHold()
            return
        }
        let target: SelectionTarget?
        if let dragDisplay {
            target = panels.lazy.compactMap(\.canvas).first { $0.displayID == dragDisplay }?.selectedRegionTarget
        } else {
            updatePointer()
            target = smartHighlight?.target == hold.target ? hold.target : nil
        }
        guard let target else { cancelRecordingHold(); return }
        finish(target, forceRecording: true)
    }

    fileprivate func updatePointer(at position: CGPoint? = nil) {
        guard dragDisplay == nil else { return }
        let pointer = position ?? NSEvent.mouseLocation
        guard let panel = panels.first(where: { $0.frame.contains(pointer) }),
              let canvas = panel.canvas else {
            if pointerDisplay != nil {
                pointerDisplay = nil
                smartHighlight = nil
                redraw()
            }
            return
        }
        if isSmart {
            let local = canvas.convert(panel.convertPoint(fromScreen: pointer), from: nil)
            let origin = canvas.displayOrigin
            let point = CGPoint(x: origin.x + local.x, y: origin.y + local.y)
            analyzeDisplay(canvas.displayID)
            let target = smartTarget(at: local, desktopPoint: point, origin: origin, on: canvas)
            guard target != smartHighlight || pointerDisplay != canvas.displayID else { return }
            let cursorChanged = (smartHighlight == nil) != (target == nil) || pointerDisplay != canvas.displayID
            smartHighlight = target
            pointerDisplay = canvas.displayID
            redraw(updatingCursors: cursorChanged)
            return
        }
        guard pointerDisplay != canvas.displayID else { return }
        pointerDisplay = canvas.displayID
        redraw()
    }

    private func smartTarget(at local: CGPoint, desktopPoint: CGPoint, origin: CGPoint,
                             on canvas: SelectionCanvas) -> SmartHighlight? {
        let id = canvas.displayID
        if SmartCaptureGeometry.displayCorner(in: canvas.bounds).contains(local) {
            return SmartHighlight(target: .display(id), frame: canvas.bounds.offsetBy(dx: origin.x, dy: origin.y))
        }
        if let front = windows.first(where: { $0.frame.contains(desktopPoint) }) {
            let edges = SmartCaptureGeometry.edges(near: desktopPoint, of: front.frame)
            if !edges.isEmpty {
                return SmartHighlight(target: .window(front.windowID, id), frame: front.frame, edges: edges)
            }
        }
        if let hit = SmartCaptureGeometry.rectangle(near: local, in: analyses[id]?.rectangles ?? []) {
            return SmartHighlight(target: .region(id, hit.frame), frame: hit.frame.offsetBy(dx: origin.x, dy: origin.y),
                                  edges: hit.edges)
        }
        return nil
    }

    private func analyzeDisplay(_ id: CGDirectDisplayID) {
        guard let analysisProvider, analyses[id] == nil, analysisTasks[id] == nil else { return }
        analysisTasks[id] = Task { [weak self] in
            let analysis = await analysisProvider(id)
            guard !Task.isCancelled, let self else { return }
            // The cache contains only window borders until analysis finishes.
            if let borders = self.snapEdgesByDisplay[id] {
                self.snapEdgesByDisplay[id] = analysis.edges + borders
            }
            self.analyses[id] = analysis
            self.analysisTasks[id] = nil
            if self.dragDisplay == id {
                self.refreshActiveDrag()
            } else {
                self.updatePointer()
            }
        }
    }

    fileprivate func snapEdges(on canvas: SelectionCanvas) -> [ScreenEdge] {
        let id = canvas.displayID
        if let cached = snapEdgesByDisplay[id] { return cached }
        let origin = canvas.displayOrigin
        let frames = windows.map { $0.frame.offsetBy(dx: -origin.x, dy: -origin.y) }
        let borders = SmartCaptureGeometry.visibleWindowBorders(frames, in: canvas.bounds)
        let edges = (analyses[id]?.edges ?? []) + borders
        snapEdgesByDisplay[id] = edges
        return edges
    }

    fileprivate func refreshActiveDrag(bypassingSnap bypass: Bool? = nil) {
        guard isSmart, let dragDisplay else { return }
        let canvas = panels.lazy.compactMap(\.canvas).first { $0.displayID == dragDisplay }
        canvas?.refreshDrag(bypassingSnap: bypass)
    }

    fileprivate func beginDrag(on displayID: CGDirectDisplayID) {
        dragDisplay = displayID
        redraw()
    }

    fileprivate func endDrag() {
        dragDisplay = nil
        updatePointer()
        redraw()
    }

    private func redraw(updatingCursors: Bool = true) {
        for panel in panels {
            guard let view = panel.canvas else { continue }
            if updatingCursors { panel.invalidateCursorRects(for: view) }
            view.needsDisplay = true
        }
    }
}

private final class SelectionPanel: NSPanel {
    weak var canvas: SelectionCanvas?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class RecordingOverlay: NSPanel {
    private let mask: MaskView

    init(screen: NSScreen, region: CGRect?) {
        mask = MaskView(region: region)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        contentView = mask
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func showStartToast() {
        mask.showsStartToast = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            mask.showsStartToast = false
            if mask.region == nil { orderOut(nil) }
        }
    }

    private final class MaskView: NSView {
        let region: CGRect?
        var showsStartToast = false {
            didSet { needsDisplay = true }
        }

        init(region: CGRect?) {
            self.region = region
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            if let region {
                drawDimMask(in: bounds, excluding: region, opacity: 0.24)
            }
            if showsStartToast {
                drawCaptureHint("Recording started · Stop from the menu bar", in: bounds, atTop: true, recording: true)
            }
        }
    }
}

private final class SelectionCanvas: NSView {
    private weak var area: AreaSelection?
    let displayID: CGDirectDisplayID
    let displayOrigin: CGPoint
    private var start: CGPoint?
    private var selection: CGRect?
    private var pressedTarget: SelectionTarget?
    private var dragLocation: CGPoint?
    private var bypassesSnap = false
    private var startGuides = CaptureGuides()
    private var dragGuides = CaptureGuides()

    fileprivate var selectedRegionTarget: SelectionTarget? {
        guard let selection, selection.width >= 1, selection.height >= 1 else { return nil }
        return .region(displayID, selection)
    }

    init(area: AreaSelection, displayID: CGDirectDisplayID, frame: CGRect) {
        self.area = area
        self.displayID = displayID
        displayOrigin = CGDisplayBounds(displayID).origin
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved,
                                                                .mouseEnteredAndExited], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        let smartClick = area?.pointerDisplay == displayID && area?.smartHighlight != nil && area?.dragDisplay == nil
        addCursorRect(bounds, cursor: smartClick ? .pointingHand : .crosshair)
    }

    override func mouseMoved(with event: NSEvent) { area?.updatePointer() }
    override func mouseEntered(with event: NSEvent) { area?.updatePointer() }
    override func mouseExited(with event: NSEvent) { area?.updatePointer() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            area?.finish(nil)
        } else if !event.isARepeat, event.charactersIgnoringModifiers?.lowercased() == "r",
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            area?.toggleRecordingMode()
        }
    }

    override func flagsChanged(with event: NSEvent) {
        area?.refreshActiveDrag(bypassingSnap: event.modifierFlags.contains(.option))
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        return CGPoint(x: min(max(0, point.x), bounds.width), y: min(max(0, point.y), bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        guard let area else { return }
        let pointer = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        area.updatePointer(at: pointer)
        let point = clamped(convert(event.locationInWindow, from: nil))
        start = point
        pressedTarget = area.smartHighlight?.target
        if area.isSmart {
            startGuides = event.modifierFlags.contains(.option) ? CaptureGuides()
                : SmartCaptureGeometry.anchorGuides(at: point, in: bounds, edges: area.snapEdges(on: self))
            needsDisplay = true
            area.updateRecordingHold(for: pressedTarget, at: pointer)
        } else {
            area.beginDrag(on: displayID)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let area else { return }
        guard let start else { area.updatePointer(); return }
        let location = convert(event.locationInWindow, from: nil)
        let pointer = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        if area.dragDisplay == nil {
            guard SmartCaptureGeometry.startsDrag(from: start, to: location) else {
                area.updateRecordingHold(for: pressedTarget, at: pointer)
                return
            }
            area.cancelRecordingHold()
            area.beginDrag(on: displayID)
        }
        dragLocation = clamped(location)
        refreshDrag(bypassingSnap: event.modifierFlags.contains(.option))
        area.updateRecordingHold(for: selectedRegionTarget, at: pointer)
    }

    fileprivate func refreshDrag(bypassingSnap bypass: Bool? = nil) {
        guard let area, let start, let location = dragLocation else { return }
        if let bypass { bypassesSnap = bypass }
        let previousGuides = dragGuides
        let anchor: CGPoint
        if area.isSmart, !bypassesSnap {
            anchor = startGuides.aligning(start)
            dragGuides = SmartCaptureGeometry.snapGuides(from: anchor, to: location, in: bounds,
                                                         edges: area.snapEdges(on: self),
                                                         keeping: dragGuides)
        } else {
            anchor = start
            dragGuides = CaptureGuides()
        }
        let point = dragGuides.aligning(location)
        let nextSelection = CGRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                                   width: abs(point.x - anchor.x), height: abs(point.y - anchor.y))
        if area.isSmart, let previousSelection = selection, previousGuides == dragGuides {
            guard previousSelection != nextSelection else { return }
            setNeedsDisplay(previousSelection.union(nextSelection).insetBy(dx: -2, dy: -2))
        } else {
            needsDisplay = true
        }
        selection = nextSelection
    }

    override func mouseUp(with event: NSEvent) {
        guard let area else { return }
        let pointer = window?.convertPoint(toScreen: event.locationInWindow)
        guard start != nil else { return }
        mouseDragged(with: event)
        area.cancelRecordingHold()
        start = nil
        dragLocation = nil
        startGuides = CaptureGuides()
        dragGuides = CaptureGuides()
        let clickedTarget = pressedTarget
        pressedTarget = nil
        if area.isSmart, area.dragDisplay == nil {
            area.updatePointer(at: pointer)
            needsDisplay = true
            if let clickedTarget, clickedTarget == area.smartHighlight?.target { area.finish(clickedTarget) }
        } else if let selectedRegionTarget {
            area.finish(selectedRegionTarget)
        } else {
            selection = nil
            area.endDrag()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let area else { return }
        if area.isSmart {
            drawSmartOverlay(for: area)
            return
        }

        drawDimMask(in: bounds, excluding: selection, opacity: 0.34)
        if let selection, !selection.isEmpty {
            let border = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            NSColor.white.setStroke()
            border.stroke()
        }
        if area.pointerDisplay == displayID, area.dragDisplay == nil {
            drawCaptureHint(area.mode.hint, in: bounds, atTop: true)
        }
    }

    private func drawSmartOverlay(for area: AreaSelection) {
        let target = area.dragDisplay == nil ? area.smartHighlight : nil
        let outline = target?.frame.offsetBy(dx: -displayOrigin.x, dy: -displayOrigin.y) ?? selection
        drawDimMask(in: bounds, excluding: outline, opacity: outline == nil ? 0.22 : 0.34)

        if let outline, outline.intersects(bounds) {
            let pixel = 1 / (window?.backingScaleFactor ?? 2)
            let aligned = backingAlignedRect(outline, options: .alignAllEdgesNearest)
            let border = NSBezierPath(rect: aligned.insetBy(dx: pixel / 2, dy: pixel / 2))
            border.lineWidth = pixel
            if (area.recordsSelection || area.isHoldingToRecord), target?.target.supportsRecording != false {
                NSColor.systemRed.withAlphaComponent(0.9).setStroke()
            } else {
                NSColor.white.withAlphaComponent(target == nil ? 0.9 : 0.46).setStroke()
            }
            border.stroke()
        }

        if area.dragDisplay == displayID {
            drawGuides(dragGuides)
        } else if start == nil, area.pointerDisplay == displayID, let target, let outline {
            drawGuides(CaptureGuides(
                vertical: target.edges.contains(.left) ? outline.minX : target.edges.contains(.right) ? outline.maxX : nil,
                horizontal: target.edges.contains(.top) ? outline.minY : target.edges.contains(.bottom) ? outline.maxY : nil
            ))
        }
        if area.dragDisplay == nil { drawDisplayCorner(active: target?.target == .display(displayID)) }
        guard (area.dragDisplay ?? area.pointerDisplay) == displayID else { return }
        let message: String
        if area.recordsSelection {
            let shortcut = area.recordShortcutEnabled ? " · R to switch back" : ""
            message = "Record mode · Select an area or window\(shortcut) · Esc to cancel"
        } else if area.isHoldingToRecord {
            message = "Hold still to record · Release for screenshot"
        } else {
            guard area.dragDisplay == nil, area.recordShortcutEnabled || target == nil else { return }
            let action = target == nil ? "Hover an edge or drag" : "Click or drag"
            let shortcut = area.recordShortcutEnabled ? " · R to record" : ""
            message = "\(action)\(shortcut) · Esc to cancel"
        }
        drawCaptureHint(message, in: bounds, atTop: false)
    }

    private func drawGuides(_ guides: CaptureGuides) {
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        let path = NSBezierPath()
        if let vertical = guides.vertical, (bounds.minX...bounds.maxX).contains(vertical) {
            let x = min(bounds.maxX - pixel / 2, floor(vertical / pixel) * pixel + pixel / 2)
            path.move(to: CGPoint(x: x, y: bounds.minY))
            path.line(to: CGPoint(x: x, y: bounds.maxY))
        }
        if let horizontal = guides.horizontal, (bounds.minY...bounds.maxY).contains(horizontal) {
            let y = min(bounds.maxY - pixel / 2, floor(horizontal / pixel) * pixel + pixel / 2)
            path.move(to: CGPoint(x: bounds.minX, y: y))
            path.line(to: CGPoint(x: bounds.maxX, y: y))
        }
        path.lineWidth = pixel
        NSColor.controlAccentColor.withAlphaComponent(0.88).setStroke()
        path.stroke()
    }

    private func drawDisplayCorner(active: Bool) {
        let rect = SmartCaptureGeometry.displayCorner(in: bounds).insetBy(dx: 5, dy: 4)
        let button = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        NSColor.black.withAlphaComponent(active ? 0.56 : 0.28).setFill()
        button.fill()
        button.lineWidth = 1 / (window?.backingScaleFactor ?? 2)
        NSColor.white.withAlphaComponent(active ? 0.66 : 0.26).setStroke()
        button.stroke()
        let configuration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [.white.withAlphaComponent(active ? 1 : 0.82)]))
        if let icon = NSImage(systemSymbolName: "display", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            let iconFrame = CGRect(x: rect.midX - icon.size.width / 2, y: rect.midY - icon.size.height / 2,
                                   width: icon.size.width, height: icon.size.height)
            icon.draw(in: iconFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

private func drawCaptureHint(_ message: String, in bounds: CGRect, atTop: Bool, recording: Bool = false) {
    let text = NSAttributedString(string: message, attributes: [
        .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 15, weight: .medium)
    ])
    let size = text.size()
    let dotSpace: CGFloat = recording ? 18 : 0
    let width = size.width + 28 + dotSpace
    let height = size.height + 16
    let y = atTop ? min(54, bounds.height / 4) : bounds.maxY - height - 26
    let label = CGRect(x: bounds.midX - width / 2, y: y, width: width, height: height).integral
    NSColor.black.withAlphaComponent(0.76).setFill()
    NSBezierPath(roundedRect: label, xRadius: 10, yRadius: 10).fill()
    if recording {
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: CGRect(x: label.minX + 14, y: label.midY - 5, width: 10, height: 10)).fill()
    }
    text.draw(at: CGPoint(x: label.minX + 14 + dotSpace, y: label.minY + 8))
}

private func drawDimMask(in bounds: CGRect, excluding outline: CGRect?, opacity: CGFloat) {
    let dim = NSBezierPath(rect: bounds)
    if let highlight = outline?.intersection(bounds), !highlight.isEmpty {
        dim.appendRect(highlight)
        dim.windingRule = .evenOdd
    }
    NSColor.black.withAlphaComponent(opacity).setFill()
    dim.fill()
}
