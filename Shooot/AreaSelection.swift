import AppKit
import ScreenCaptureKit

enum SelectionTarget {
    case region(CGDirectDisplayID, CGRect)
    case window(CGWindowID, CGDirectDisplayID)
}

@MainActor
final class AreaSelection: NSObject {
    private let windows: [SCWindow]
    private var panels: [SelectionPanel] = []
    private var completion: CheckedContinuation<SelectionTarget?, Never>?
    fileprivate private(set) var pickingWindow = false
    fileprivate private(set) var highlighted: SCWindow?
    fileprivate private(set) var pointerDisplay: CGDirectDisplayID?
    fileprivate private(set) var dragDisplay: CGDirectDisplayID?

    private init(windows: [SCWindow]) {
        self.windows = windows
    }

    static func select(windows: [SCWindow]) async -> SelectionTarget? {
        let selection = AreaSelection(windows: windows)
        let target = await withTaskCancellationHandler {
            await selection.run()
        } onCancel: {
            Task { @MainActor in selection.finish(nil) }
        }
        return target
    }

    private func run() async -> SelectionTarget? {
        guard !Task.isCancelled else { return nil }
        return await withCheckedContinuation { continuation in
            completion = continuation
            let mouse = NSEvent.mouseLocation
            var keyPanel: SelectionPanel?
            for screen in NSScreen.screens {
                guard let id = CaptureContext.displayID(for: screen) else { continue }
                let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                           backing: .buffered, defer: false)
                panel.setFrame(screen.frame, display: false)
                panel.level = .screenSaver
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.hidesOnDeactivate = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.acceptsMouseMovedEvents = true
                panel.isReleasedWhenClosed = false
                let canvas = SelectionCanvas(area: self, displayID: id, frame: CGRect(origin: .zero, size: screen.frame.size))
                panel.contentView = canvas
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

    fileprivate func finish(_ target: SelectionTarget?) {
        guard let completion else { return }
        self.completion = nil
        NotificationCenter.default.removeObserver(self)
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        completion.resume(returning: target)
    }

    fileprivate func updatePointer() {
        let pointer = NSEvent.mouseLocation
        guard let panel = panels.first(where: { $0.frame.contains(pointer) }),
              let canvas = panel.contentView as? SelectionCanvas else { return }
        let local = canvas.convert(panel.convertPoint(fromScreen: pointer), from: nil)
        let origin = CGDisplayBounds(canvas.displayID).origin
        let point = CGPoint(x: origin.x + local.x, y: origin.y + local.y)
        let candidate = pickingWindow ? windows.first { $0.frame.contains(point) } : nil
        guard candidate?.windowID != highlighted?.windowID || pointerDisplay != canvas.displayID else { return }
        pointerDisplay = canvas.displayID
        highlighted = candidate
        redraw()
    }

    fileprivate func toggleWindowSelection() {
        guard dragDisplay == nil else { return }
        pickingWindow.toggle()
        updatePointer()
        for panel in panels {
            if let view = panel.contentView { panel.invalidateCursorRects(for: view) }
        }
        redraw()
    }

    fileprivate func beginDrag(on displayID: CGDirectDisplayID) {
        dragDisplay = displayID
        redraw()
    }

    fileprivate func endDrag() {
        dragDisplay = nil
        redraw()
    }

    private func redraw() {
        for panel in panels { panel.contentView?.needsDisplay = true }
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class SelectionCanvas: NSView {
    private weak var area: AreaSelection?
    let displayID: CGDirectDisplayID
    private var start: CGPoint?
    private var selection: CGRect?

    init(area: AreaSelection, displayID: CGDirectDisplayID, frame: CGRect) {
        self.area = area
        self.displayID = displayID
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
        addCursorRect(bounds, cursor: area?.pickingWindow == true ? .pointingHand : .crosshair)
    }

    override func mouseMoved(with event: NSEvent) { area?.updatePointer() }
    override func mouseEntered(with event: NSEvent) { area?.updatePointer() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: area?.finish(nil)
        case 49: if !event.isARepeat { area?.toggleWindowSelection() }
        default: break
        }
    }

    private func location(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(0, point.x), bounds.width), y: min(max(0, point.y), bounds.height))
    }

    override func mouseDown(with event: NSEvent) {
        guard let area else { return }
        area.updatePointer()
        if !area.pickingWindow {
            start = location(of: event)
            area.beginDrag(on: displayID)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { area?.updatePointer(); return }
        let point = location(of: event)
        selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(point.x - start.x), height: abs(point.y - start.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let area else { return }
        if area.pickingWindow {
            area.updatePointer()
            if let window = area.highlighted, let id = area.pointerDisplay {
                area.finish(.window(window.windowID, id))
            }
            return
        }
        mouseDragged(with: event)
        start = nil
        if let selection, selection.width >= 1, selection.height >= 1 {
            area.finish(.region(displayID, selection))
        } else {
            selection = nil
            area.endDrag()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let area else { return }
        let highlight: CGRect?
        if let window = area.highlighted, area.pickingWindow {
            let origin = CGDisplayBounds(displayID).origin
            highlight = window.frame.offsetBy(dx: -origin.x, dy: -origin.y).intersection(bounds)
        } else {
            highlight = selection
        }
        let dim = NSBezierPath(rect: bounds)
        if let highlight, !highlight.isNull, !highlight.isEmpty {
            dim.appendRect(highlight)
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.24).setFill()
        dim.fill()
        if let highlight, !highlight.isNull, !highlight.isEmpty {
            let border = NSBezierPath(rect: highlight.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = 1
            NSColor.white.setStroke()
            border.stroke()
        }
        if area.pointerDisplay == displayID, area.dragDisplay == nil {
            let message = area.pickingWindow ? "Click a window · Space for area · Esc to cancel"
                                             : "Drag to capture · Space for window · Esc to cancel"
            let text = NSAttributedString(string: message, attributes: [
                .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 13, weight: .medium)
            ])
            let size = text.size()
            let label = CGRect(x: (bounds.width - size.width) / 2 - 12, y: min(54, bounds.height / 4),
                               width: size.width + 24, height: size.height + 14)
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(roundedRect: label, xRadius: 8, yRadius: 8).fill()
            text.draw(at: CGPoint(x: label.minX + 12, y: label.minY + 7))
        }
    }
}
