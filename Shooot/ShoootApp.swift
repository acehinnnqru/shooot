import AppKit
import ScreenCaptureKit

@main
@MainActor
final class ShoootApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Shooot"
    private let preferences = AppPreferences()
    private lazy var shortcuts = GlobalShortcuts { [weak self] mode in self?.handleShortcut(mode) }
    private lazy var settings = SettingsPanelController(preferences: preferences, shortcuts: shortcuts)
    private lazy var outputs = CaptureOutputs(preferences: preferences)
    private lazy var recordingOutputs = RecordingOutputs(preferences: preferences)
    private lazy var screenRecordingPermission = ScreenRecordingPermissionController(displayName: displayName) { [weak self] in
        self?.reopenAfterPermissionChange()
    }
    private var statusItem: NSStatusItem!
    private var recordItem: NSMenuItem!
    private var menuContext: CaptureContext?
    private var menuIsOpen = false
    private var captureInProgress = false
    private var recording: (recorder: AreaRecorder, displayID: CGDirectDisplayID, overlay: RecordingAreaOverlay?)?
    private var recordingPreviews: Set<RecordingPreview> = []
    private var feedback: NSPopover?

    static func main() {
        let app = NSApplication.shared
        let delegate = ShoootApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateRecordingIndicator()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        for mode in CaptureMode.allCases {
            let item = menu.addItem(withTitle: mode.title, action: #selector(captureFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.allowsAutomaticKeyEquivalentLocalization = false
        }
        menu.addItem(.separator())
        recordItem = menu.addItem(withTitle: "Record Area", action: #selector(toggleRecording), keyEquivalent: "")
        recordItem.target = self
        menu.addItem(.separator())
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        let quit = menu.addItem(withTitle: "Quit \(displayName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        // Assigning an image before clearing it opts out of AppKit's default action icons.
        for item in [settingsItem, quit] {
            item.image = NSImage()
            item.image = nil
        }
        statusItem.menu = menu
        _ = shortcuts
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuContext = CaptureContext.current()
        menuIsOpen = true
        feedback?.close()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        recordItem.title = recording == nil ? "Record Area" : "Stop Recording"
        recordItem.isEnabled = !captureInProgress
        for item in menu.items {
            guard let raw = item.representedObject as? String, let mode = CaptureMode(rawValue: raw) else { continue }
            item.isEnabled = !captureInProgress && recording == nil
            let shortcut = shortcuts.registeredShortcut(for: mode)
            item.keyEquivalent = shortcut?.key.equivalent ?? ""
            item.keyEquivalentModifierMask = shortcut?.modifierFlags ?? []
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

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard let recording, let overlay = recording.overlay, overlay.isVisible else { return }
        if let screen = NSScreen.screens.first(where: { CaptureContext.displayID(for: $0) == recording.displayID }) {
            overlay.setFrame(screen.frame, display: true)
        } else {
            overlay.orderOut(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard recording != nil else { return .terminateNow }
        showFeedback("Stop the recording before quitting.")
        return .terminateCancel
    }

    private func reopenAfterPermissionChange() {
        guard !captureInProgress, recording == nil else { return }
        captureInProgress = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = true
        shortcuts.unregisterAll()
        Task {
            defer { captureInProgress = false }
            do {
                try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
                NSApp.terminate(nil)
            } catch {
                shortcuts.registerAll()
                showFeedback(error.localizedDescription)
            }
        }
    }

    @objc private func toggleRecording() {
        guard !captureInProgress else { return }
        if recording == nil {
            let context = menuContext ?? .current(preservingWindow: false)
            guard checkScreenRecordingAccess(on: context.displayID) else { return }
        }
        captureInProgress = true
        feedback?.close()
        screenRecordingPermission.dismiss()
        if let recording {
            recording.overlay?.orderOut(nil)
            Task { await stopRecording(recording.recorder, on: recording.displayID) }
        } else {
            Task { await startRecording() }
        }
    }

    private func startRecording() async {
        defer { captureInProgress = false }
        guard case let .region(displayID, region) = await AreaSelection.select(windows: [], isRecording: true) else {
            return
        }
        let recorder = AreaRecorder { [weak self] error in
            self?.endRecording()
            self?.showCaptureError(error, on: displayID)
        }
        let screen = NSScreen.screens.first { CaptureContext.displayID(for: $0) == displayID }
        let overlay = screen.map { RecordingAreaOverlay(screen: $0, region: region) }
        recording = (recorder, displayID, overlay)
        // Make the overlay visible before ScreenCaptureKit enumerates and excludes Shooot's windows.
        overlay?.orderFrontRegardless()
        do {
            try await recorder.start(displayID: displayID, region: region)
            updateRecordingIndicator()
        } catch {
            endRecording()
            showCaptureError(error, on: displayID)
        }
    }

    private func stopRecording(_ recorder: AreaRecorder, on displayID: CGDirectDisplayID) async {
        defer {
            captureInProgress = false
            endRecording()
        }
        do {
            let url = try await recorder.stop()
            showRecording(url, on: displayID)
        } catch {
            showCaptureError(error, on: displayID)
        }
    }

    private func endRecording() {
        recording?.overlay?.close()
        recording = nil
        updateRecordingIndicator()
    }

    private func updateRecordingIndicator() {
        let isRecording = recording != nil
        let title = isRecording ? "Recording" : displayName
        let icon = NSImage(systemSymbolName: isRecording ? "record.circle.fill" : "camera.viewfinder",
                           accessibilityDescription: title)
        icon?.isTemplate = true
        statusItem.button?.image = icon
        statusItem.button?.contentTintColor = isRecording ? .systemRed : nil
        statusItem.button?.toolTip = title
    }

    private func showRecording(_ url: URL, on displayID: CGDirectDisplayID) {
        let screen = NSScreen.screens.first { CaptureContext.displayID(for: $0) == displayID }
        let outputs = recordingOutputs
        let preview = RecordingPreview(url: url, on: screen, copy: { url, asGIF in
            try await outputs.copy(url, asGIF: asGIF)
        }, save: { url in
            try await outputs.save(url)
        }, discard: { url in
            outputs.discard(url)
        })
        preview.delegate = self
        recordingPreviews.insert(preview)
        NSApp.activate()
        preview.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let preview = notification.object as? RecordingPreview { recordingPreviews.remove(preview) }
    }

    private func capture(_ mode: CaptureMode, context: CaptureContext) {
        guard !captureInProgress, recording == nil, checkScreenRecordingAccess(on: context.displayID) else { return }
        captureInProgress = true
        feedback?.close()
        screenRecordingPermission.dismiss()
        Task {
            defer { captureInProgress = false }
            do {
                guard let result = try await ScreenCapture.capture(mode, context: context) else { return }
                await outputs.deliver(result)
            } catch {
                showCaptureError(error, on: context.displayID)
            }
        }
    }

    private func showCaptureError(_ error: Error, on displayID: CGDirectDisplayID) {
        if (error as? SCStreamError)?.code == .userDeclined || !CGPreflightScreenCaptureAccess() {
            showScreenRecordingPermission(on: displayID)
        } else {
            showFeedback(error.localizedDescription)
        }
    }

    private func checkScreenRecordingAccess(on displayID: CGDirectDisplayID) -> Bool {
        guard CGPreflightScreenCaptureAccess() else {
            showScreenRecordingPermission(on: displayID)
            return false
        }
        return true
    }

    private func showScreenRecordingPermission(on displayID: CGDirectDisplayID) {
        let screen = NSScreen.screens.first { CaptureContext.displayID(for: $0) == displayID }
        screenRecordingPermission.show(on: screen)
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
