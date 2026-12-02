import AppKit
import ScreenCaptureKit

@main
@MainActor
final class ShoootApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Shooot"
    private let preferences = AppPreferences()
    private lazy var shortcuts = GlobalShortcuts { [weak self] mode in self?.handleShortcut(mode) }
    private lazy var settings = SettingsPanelController(preferences: preferences, shortcuts: shortcuts)
    private lazy var outputs = CaptureOutputs(preferences: preferences)
    private var statusItem: NSStatusItem!
    private var menuContext: CaptureContext?
    private var menuIsOpen = false
    private var captureInProgress = false
    private var feedback: NSPopover?

    static func main() {
        let app = NSApplication.shared
        let delegate = ShoootApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: displayName)
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.toolTip = displayName
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        for mode in CaptureMode.allCases {
            let item = menu.addItem(withTitle: mode.title, action: #selector(captureFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
        }
        menu.addItem(.separator())
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        let quit = menu.addItem(withTitle: "Quit \(displayName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        statusItem.menu = menu
        _ = shortcuts
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuContext = CaptureContext.current()
        menuIsOpen = true
        feedback?.close()
        let font = NSFont.menuFont(ofSize: 0)
        let titleWidth = CaptureMode.allCases.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let labels = CaptureMode.allCases.compactMap { shortcuts.menuLabel(for: $0) }
        let keyWidth = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: ceil(titleWidth + keyWidth + 24))]
        for item in menu.items {
            guard let raw = item.representedObject as? String, let mode = CaptureMode(rawValue: raw) else { continue }
            item.isEnabled = !captureInProgress
            if let label = shortcuts.menuLabel(for: mode) {
                item.attributedTitle = NSAttributedString(string: mode.title + "\t" + label, attributes: [.font: font, .paragraphStyle: style])
            } else {
                item.attributedTitle = nil
                item.title = mode.title
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        // AppKit can close the menu before dispatching the selected item's action.
        menuIsOpen = false
    }

    @objc private func captureFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = CaptureMode(rawValue: raw) else { return }
        capture(mode, context: menuContext ?? .current())
    }

    private func handleShortcut(_ mode: CaptureMode) {
        let context = (menuIsOpen ? menuContext : nil) ?? .current(preservingWindow: mode == .focusedWindow)
        if menuIsOpen { statusItem.menu?.cancelTrackingWithoutAnimation() }
        capture(mode, context: context)
    }

    @objc private func openSettings() {
        settings.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    private func capture(_ mode: CaptureMode, context: CaptureContext) {
        guard !captureInProgress else { return }
        captureInProgress = true
        feedback?.close()
        Task {
            defer { captureInProgress = false }
            do {
                guard let result = try await ScreenCapture.capture(mode, context: context) else { return }
                await outputs.deliver(result)
            } catch let error as SCStreamError where error.code == .userDeclined {
                let alert = NSAlert()
                alert.messageText = "Screen Recording Access Needed"
                alert.informativeText = "Allow \(displayName) in System Settings → Privacy & Security → Screen & System Audio Recording. Then quit and reopen \(displayName) and try again."
                alert.addButton(withTitle: "Open System Settings")
                alert.addButton(withTitle: "Cancel")
                NSApp.activate()
                if alert.runModal() == .alertFirstButtonReturn,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            } catch {
                showFeedback(error.localizedDescription)
            }
        }
    }

    private func showFeedback(_ message: String) {
        guard let button = statusItem.button else { return }
        let label = NSTextField(wrappingLabelWithString: message)
        label.preferredMaxLayoutWidth = 250
        let stack = NSStackView(views: [label])
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        let controller = NSViewController()
        controller.view = stack
        controller.preferredContentSize = stack.fittingSize
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        feedback = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        Task { [weak popover] in
            try? await Task.sleep(for: .seconds(4))
            popover?.close()
        }
    }
}
