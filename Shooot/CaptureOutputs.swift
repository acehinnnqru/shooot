import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class CaptureOutputs: NSObject, NSWindowDelegate {
    private let preferences: AppPreferences
    private var thumbnail: NSPanel?
    private var thumbnailTimer: Task<Void, Never>?
    private var deadline: TimeInterval?
    private var remaining: TimeInterval = 4
    private var previews: Set<NSWindow> = []

    init(preferences: AppPreferences) {
        self.preferences = preferences
    }

    func deliver(_ result: CaptureResult) async {
        let image = result.image
        let shouldSave = preferences.saveToFolder
        var bookmark = preferences.folderBookmark
        let copyFailed = preferences.copyToClipboard && !Self.copy(image)
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == result.displayID
        } ?? NSScreen.main

        dismissThumbnail()
        switch preferences.preview {
        case .off: break
        case .thumbnail:
            if let screen { showThumbnail(image, on: screen, corner: preferences.corner) }
        case .window: showPreview(image, on: screen)
        }

        if shouldSave {
            while true {
                do {
                    guard let selected = bookmark else { throw CocoaError(.fileNoSuchFile) }
                    let folder = try await Task.detached(priority: .userInitiated) {
                        try Self.savePNG(image, using: selected)
                    }.value
                    if preferences.folderBookmark == selected,
                       folder.bookmark != selected || folder.name != preferences.folderName {
                        preferences.updateFolder(bookmark: folder.bookmark, name: folder.name)
                    }
                    break
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Screenshot Could Not Be Saved"
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: "Choose Folder and Retry…")
                    alert.addButton(withTitle: "Keep in Preview")
                    NSApp.activate(ignoringOtherApps: true)
                    if alert.runModal() == .alertFirstButtonReturn, preferences.chooseFolder() {
                        bookmark = preferences.folderBookmark
                        continue
                    }
                    showPreview(image, on: screen)
                    break
                }
            }
        }
        if copyFailed {
            let alert = NSAlert()
            alert.messageText = "Screenshot Could Not Be Copied"
            alert.informativeText = "Open the screenshot to try copying it again."
            alert.addButton(withTitle: "Open Preview")
            alert.addButton(withTitle: "Dismiss")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { showPreview(image, on: screen) }
        }
    }

    @discardableResult
    fileprivate static func copy(_ image: CGImage) -> Bool {
        let board = NSPasteboard.general
        board.clearContents()
        return board.writeObjects([NSImage(cgImage: image, size: .zero)])
    }

    private nonisolated static func savePNG(_ image: CGImage, using bookmark: Data) throws -> (bookmark: Data, name: String) {
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let updated = stale ? try folder.bookmarkData(options: .withSecurityScope,
                                                      includingResourceValuesForKeys: nil, relativeTo: nil) : bookmark

        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw CocoaError(.fileWriteUnknown) }
        let timestamp = Date.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let filename = "Screenshot \(timestamp) \(UUID().uuidString).png"
        try (data as Data).write(to: folder.appendingPathComponent(filename), options: .atomic)
        return (updated, folder.lastPathComponent)
    }

    private func showThumbnail(_ image: CGImage, on screen: NSScreen, corner: PreviewCorner) {
        let visible = screen.visibleFrame.insetBy(dx: 16, dy: 16)
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1 / screen.backingScaleFactor, min(200, visible.width) / width,
                        min(144, visible.height) / height)
        let size = NSSize(width: max(1, width * scale), height: max(1, height * scale))
        let right = corner == .topRight || corner == .bottomRight
        let top = corner == .topLeft || corner == .topRight
        let origin = NSPoint(x: right ? visible.maxX - size.width : visible.minX,
                             y: top ? visible.maxY - size.height : visible.minY)
        let frame = NSRect(origin: origin, size: size).integral
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        let view = ThumbnailView(frame: NSRect(origin: .zero, size: frame.size))
        view.image = NSImage(cgImage: image, size: .zero)
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel("Open screenshot preview")
        view.open = { [weak self, weak panel] in
            guard let self, let panel, self.thumbnail === panel else { return }
            self.dismissThumbnail()
            self.showPreview(image, on: screen)
        }
        view.hover = { [weak self, weak panel] inside in
            guard let self, let panel, self.thumbnail === panel else { return }
            self.setThumbnailHovered(inside)
        }
        panel.contentView = view
        thumbnail = panel
        remaining = 4
        panel.orderFrontRegardless()
        setThumbnailHovered(frame.contains(NSEvent.mouseLocation))
    }

    private func setThumbnailHovered(_ inside: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if inside {
            if let deadline { remaining = max(0, deadline - now) }
            deadline = nil
            thumbnailTimer?.cancel()
        } else if deadline == nil {
            deadline = now + remaining
            let duration = remaining
            thumbnailTimer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                self?.dismissThumbnail()
            }
        }
    }

    private func dismissThumbnail() {
        thumbnailTimer?.cancel()
        thumbnailTimer = nil
        deadline = nil
        let panel = thumbnail
        thumbnail = nil
        panel?.close()
    }

    private func showPreview(_ image: CGImage, on screen: NSScreen?) {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = PreviewWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Screenshot"
        window.delegate = self
        window.image = image
        let view = NSImageView()
        view.image = NSImage(cgImage: image, size: .zero)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("Screenshot")
        window.contentView = view
        let available = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 640)
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1 / (screen?.backingScaleFactor ?? 1), max(1, available.width - 48) / width,
                        max(1, available.height - 48 - window.frame.height) / height)
        window.setContentSize(NSSize(width: min(available.width, max(220, width * scale)),
                                     height: min(available.height, max(100, height * scale))))
        window.setFrameOrigin(NSPoint(x: available.midX - window.frame.width / 2,
                                      y: available.midY - window.frame.height / 2))
        previews.insert(window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { previews.remove(window) }
    }
}

private final class PreviewWindow: NSWindow {
    var image: CGImage?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c", let image {
            if !CaptureOutputs.copy(image) { NSSound.beep() }
            return true
        }
        if modifiers.isEmpty, event.keyCode == 53 {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { close() }
}

private final class ThumbnailView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }
    var open: (() -> Void)?
    var hover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: bounds)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { open?() }
    }
    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
    override func accessibilityPerformPress() -> Bool {
        open?()
        return true
    }
}
