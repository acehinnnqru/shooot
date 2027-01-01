import AppKit
import ScreenCaptureKit

@main
@MainActor
final class ShoootApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Shooot"
    private let preferences = AppPreferences()
    private lazy var shortcuts = GlobalShortcuts { [weak self] mode in self?.handleShortcut(mode) }
    #if SHOOOT_DIRECT
    private lazy var updates = SoftwareUpdates(delegate: self)
    private let updateItem = NSMenuItem()
    #else
    private let updates = SoftwareUpdates()
    #endif
    private lazy var settings = SettingsPanelController(preferences: preferences, shortcuts: shortcuts)
    private lazy var outputs = CaptureOutputs(preferences: preferences) { [weak self] in self?.showFeedback($0) }
    private lazy var recordingOutputs = RecordingOutputs(preferences: preferences)
    private lazy var screenRecordingPermission = ScreenRecordingPermissionController(displayName: displayName) { [weak self] in
        self?.reopenAfterPermissionChange()
    }
    private var statusItem: NSStatusItem!
    private var recordItem: NSMenuItem!
    private var previewItem: NSMenuItem!
    private var menuContext: CaptureContext?
    private var menuIsOpen = false
    private var captureInProgress = false
    private var recording: (recorder: AreaRecorder, displayID: CGDirectDisplayID, overlay: RecordingOverlay?)?
    private var recordingPreviews: [RecordingPreview] = []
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
        previewItem = menu.addItem(withTitle: "Show Recording Preview", action: #selector(showLatestRecordingPreview),
                                   keyEquivalent: "")
        previewItem.target = self
        previewItem.isHidden = true
        menu.addItem(.separator())
        let firstAppItem = menu.numberOfItems
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        #if SHOOOT_DIRECT
        updateItem.title = updates.checkTitle
        updateItem.action = #selector(SoftwareUpdates.checkForUpdates)
        updateItem.target = updates
        updateItem.isHidden = !updates.isAvailable
        menu.addItem(updateItem)
        #endif
        let quit = menu.addItem(withTitle: "Quit \(displayName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        // Assigning an image before clearing it opts out of AppKit's default action icons.
        for item in menu.items.dropFirst(firstAppItem) {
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
        previewItem.isHidden = recordingPreviews.isEmpty
        #if SHOOOT_DIRECT
        updateItem.title = updates.checkTitle
        updateItem.isEnabled = updates.canCheckForUpdates
        #endif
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
        settings.show(updates: updates)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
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
        if recording != nil {
            showFeedback("Stop the recording before quitting.")
        } else if recordingPreviews.contains(where: \.isExporting) {
            showFeedback("Wait for the recording to finish exporting before quitting.")
        } else {
            return .terminateNow
        }
        return .terminateCancel
    }

    private func checkCanRelaunch() -> Bool {
        guard !captureInProgress, recording == nil, recordingPreviews.isEmpty, !outputs.hasOpenEditor else {
            showFeedback("Finish capturing and close editors and recording previews before restarting Shooot.")
            return false
        }
        return true
    }

    private func reopenAfterPermissionChange() {
        guard checkCanRelaunch() else { return }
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
            Task { await selectRecordingArea() }
        }
    }

    private func selectRecordingArea() async {
        defer { captureInProgress = false }
        guard let selection = await AreaSelection.select(mode: .recording) else { return }
        await startRecording(selection.target)
    }

    private func startRecording(_ target: SelectionTarget) async {
        let displayID: CGDirectDisplayID
        let region: CGRect?
        switch target {
        case let .region(id, rect):
            displayID = id
            region = rect
        case let .window(_, id):
            displayID = id
            region = nil
        case .display:
            return
        }
        let screen = NSScreen.screens.first { CaptureContext.displayID(for: $0) == displayID }
        let overlay = screen.map { RecordingOverlay(screen: $0, region: region) }
        let recorder = AreaRecorder { [weak self] result in
            self?.finishRecording(result, on: displayID)
        }
        recording = (recorder, displayID, overlay)
        // Make the overlay visible before ScreenCaptureKit enumerates and excludes Shooot's windows.
        overlay?.orderFrontRegardless()
        do {
            try await recorder.start(target: target)
            guard recorder.isRecording else { return }
            updateRecordingIndicator()
            overlay?.showStartToast()
        } catch {
            endRecording()
            showCaptureError(error, on: displayID)
        }
    }

    private func stopRecording(_ recorder: AreaRecorder, on displayID: CGDirectDisplayID) async {
        defer { captureInProgress = false }
        guard recording?.recorder === recorder else { return }
        do {
            finishRecording(.success(try await recorder.stop()), on: displayID)
        } catch {
            finishRecording(.failure(error), on: displayID)
        }
    }

    private func finishRecording(_ result: Result<URL, Error>, on displayID: CGDirectDisplayID) {
        endRecording()
        switch result {
        case let .success(url):
            showRecording(url, on: displayID)
        case let .failure(error):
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
        recordingPreviews.append(preview)
        preview.present()
    }

    @objc private func showLatestRecordingPreview() {
        recordingPreviews.last?.present()
    }

    func windowWillClose(_ notification: Notification) {
        if let preview = notification.object as? RecordingPreview {
            recordingPreviews.removeAll { $0 === preview }
        }
    }

    private func capture(_ mode: CaptureMode, context: CaptureContext) {
        guard !captureInProgress, recording == nil, checkScreenRecordingAccess(on: context.displayID) else { return }
        captureInProgress = true
        feedback?.close()
        screenRecordingPermission.dismiss()
        Task {
            defer { captureInProgress = false }
            do {
                let delay = preferences.holdToRecord ? TimeInterval(preferences.holdToRecordSeconds) : nil
                let outcome = try await ScreenCapture.capture(mode, context: context, holdToRecordDelay: delay,
                                                              recordShortcutEnabled: preferences.recordShortcutEnabled)
                switch outcome {
                case let .screenshot(result) where mode == .copyText: await outputs.copyText(in: result.image)
                case let .screenshot(result): await outputs.deliver(result)
                case let .recording(target): await startRecording(target)
                case nil: break
                }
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
        feedback?.close()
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

#if SHOOOT_DIRECT
import Sparkle

extension ShoootApp: SPUUpdaterDelegate {
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        checkCanRelaunch()
    }
}
#endif
