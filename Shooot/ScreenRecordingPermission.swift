import AppKit
import SwiftUI

@MainActor
final class ScreenRecordingPermissionController {
    private let displayName: String
    private let appURL: URL
    private let reopen: () -> Void
    private var panel: NSPanel?

    init(displayName: String, appURL: URL = Bundle.main.bundleURL, reopen: @escaping () -> Void) {
        self.displayName = displayName
        self.appURL = appURL
        self.reopen = reopen
    }

    func show(on screen: NSScreen?) {
        if let panel, panel.isVisible {
            panel.orderFrontRegardless()
            return
        }

        let window = panel ?? makePanel()
        panel = window
        if let frame = (screen ?? NSScreen.main)?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: frame.minX + 20, y: frame.maxY - 20))
        } else {
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func dismiss() { panel?.close() }

    private func makePanel() -> NSPanel {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        let content = NSHostingView(rootView: PermissionGuide(displayName: displayName, appURL: appURL, icon: icon,
                                                            openSettings: Self.openSystemSettings, reopen: reopen))
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                             styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        window.title = "Screen Recording Permission"
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    private static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct PermissionGuide: View {
    let displayName: String
    let appURL: URL
    let icon: NSImage
    let openSettings: () -> Void
    let reopen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Drag this app into **Screen & System Audio Recording** in System Settings, or add it with **+**.")
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Image(nsImage: icon).resizable().scaledToFit().frame(width: 44, height: 44)
                Text(displayName).fontWeight(.medium)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)))
            .overlay { AppBundleDragRegion(appURL: appURL, icon: icon) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(displayName)
            .accessibilityHint("Drag this app to System Settings. Use Show in Finder for another way to locate it.")

            Text("Turn on access for \(displayName), then quit and reopen the app.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([appURL]) }
                Spacer(minLength: 8)
                Button("Open System Settings", action: openSettings)
                    .keyboardShortcut(.defaultAction)
                Button("Quit & Reopen", action: reopen)
            }
        }
        .padding(18)
        .frame(width: 450)
    }
}

private struct AppBundleDragRegion: NSViewRepresentable {
    let appURL: URL
    let icon: NSImage

    func makeNSView(context: Context) -> AppBundleDragView { AppBundleDragView(appURL: appURL, icon: icon) }
    func updateNSView(_ nsView: AppBundleDragView, context: Context) {}
}

private final class AppBundleDragView: NSView, NSDraggingSource {
    private let appURL: URL
    private let icon: NSImage
    private var dragStart: NSPoint?

    init(appURL: URL, icon: NSImage) {
        self.appURL = appURL
        self.icon = icon
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) { dragStart = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { dragStart = nil }

    override func mouseDragged(with event: NSEvent) {
        let location = event.locationInWindow
        guard let dragStart, hypot(location.x - dragStart.x, location.y - dragStart.y) >= 3 else { return }
        self.dragStart = nil

        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        let point = convert(location, from: nil)
        item.setDraggingFrame(NSRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
