import ServiceManagement

// Show active controls inside the helper without bringing it to the foreground.
private final class TourApp: NSApplication {
    override var isActive: Bool { true }

    override func reportException(_ exception: NSException) {
        print("AppKit could not render the tour. \(exception)")
        exit(1)
    }
}

private struct DemoLogin: LoginItemService {
    var status: SMAppService.Status { .notRegistered }
    func register() {}
    func unregister() {}
}

private extension GlobalShortcuts {
    static func example(defaults: UserDefaults) -> GlobalShortcuts {
        // Start with an empty map so the helper never registers global hotkeys.
        defaults.register(defaults: ["captureShortcuts": Data("{}".utf8)])
        let manager = GlobalShortcuts(defaults: defaults) { _ in }
        manager.shortcuts[.area] = .quickCapture
        return manager
    }
}

private extension AreaSelection {
    static func example(in panel: SelectionPanel, target: CGRect) -> AreaSelection {
        let id = CGMainDisplayID()
        let area = AreaSelection(windows: [], snapshots: [:], analysisProvider: { _ in DisplayAnalysis() },
                                 holdToRecordDelay: 3, recordShortcutEnabled: true, mode: .screenshot)
        let canvas = SelectionCanvas(area: area, displayID: id, frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = canvas
        panel.canvas = canvas
        area.panels = [panel]
        area.analyses[id] = DisplayAnalysis(rectangles: [target])
        let point = CGPoint(x: target.maxX - 1, y: target.maxY - 1)
        area.updatePointer(at: panel.convertPoint(toScreen: canvas.convert(point, to: nil)))
        return area
    }
}

private extension ScreenshotEditor {
    func markDeparture() {
        let red = EditorColor.red.color
        edits.add(.mosaic(rect: CGRect(x: 955, y: 486, width: 238, height: 62), blockSize: 14))
        edits.add(.number(value: 1, center: CGPoint(x: 242, y: 459), color: red, diameter: 54))
        edits.add(.number(value: 2, center: CGPoint(x: 510, y: 459), color: red, diameter: 54))
        edits.add(.arrow(start: CGPoint(x: 705, y: 346), end: CGPoint(x: 805, y: 425), color: red, width: 7))
        toolbarState.numberDiameter = 54
        setTool(.number)
    }

    func selectAddress() async throws {
        guard let recognitionTask else { throw CocoaError(.featureUnsupported) }
        _ = try await recognitionTask.value
        guard let overlay = canvas.textOverlay, let range = overlay.text.range(of: "hello@saltbay.example.com") else {
            throw TextRecognition.Failure.noText
        }
        overlay.selectedRanges = [range]
        textSelectionDidChange(overlay)
    }
}

private extension PinnedScreenshot {
    func revealControls() {
        pinnedImage.opacity = 90
        showControls()
    }
}

private extension NSView {
    func descendant<T: NSView>(_ type: T.Type) -> T? {
        if let match = self as? T { return match }
        for child in subviews {
            if let match = child.descendant(type) { return match }
        }
        return nil
    }
}

@main @MainActor
private struct Tour {
    let output: URL
    let names: Set<String>

    func includes(_ name: String) -> Bool { names.isEmpty || names.contains(name) }

    static func main() {
        let app = TourApp.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .aqua)
        Task {
            do {
                let arguments = CommandLine.arguments
                let names = Set(arguments.dropFirst(2).prefix { !$0.hasPrefix("-") })
                try await Tour(output: URL(fileURLWithPath: arguments[1]), names: names).render()
                exit(0)
            } catch {
                print("Could not render the Shooot tour. \(error)")
                exit(1)
            }
        }
        app.run()
    }

    func present(_ window: NSWindow) {
        let edge = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        window.setFrameOrigin(CGPoint(x: edge + 500, y: 0))
        window.ignoresMouseEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView?.wantsLayer = true
        window.orderFrontRegardless()
        window.makeKey()
    }

    func save(_ name: String, _ panel: NSWindow, radius: CGFloat = 16) async throws {
        defer { panel.close() }
        // Sample the wallpaper in the same render pass, outside the window server.
        panel.contentView?.descendant(NSVisualEffectView.self)?.blendingMode = .withinWindow
        // AppKit can resign the first window while setting up the app's event loop.
        try await Task.sleep(for: .milliseconds(150))
        if !panel.isKeyWindow { panel.makeKey() }
        try await Task.sleep(for: .milliseconds(250))
        let scene = Scene(size: panel.frame.insetBy(dx: -32, dy: -32).size)
        try scene.add(panel, at: CGPoint(x: 32, y: 32), shadow: radius)
        try scene.save(name, in: output)
    }

    func render() async throws {
        func editor(_ image: CGImage, extra: CGFloat = 0) -> ScreenshotEditor {
            let panel = ScreenshotEditor(image: image, on: NSScreen.main, copyEditsOnEscape: { true },
                                         copy: { _ in false }, pin: { _, _ in })
            panel.setContentSize(CGSize(width: CGFloat(image.width) / 2 + 24,
                                        height: CGFloat(image.height) / 2 + 74 + extra))
            present(panel)
            return panel
        }
        if includes("smart-capture") { try await smartCapture() }
        if includes("markup") {
            let markup = editor(try sampleImage(Ticket()), extra: 36)
            markup.markDeparture()
            try await save("markup", markup)
        }
        if includes("copy-text") {
            let text = editor(try sampleImage(Message()))
            try await text.selectAddress()
            try await save("copy-text", text)
        }
        if includes("pin") { try await pin() }
        if includes("recording") {
            let preview = try await recordingPreview(directory: output) { progress in
                try sampleImage(SaltBay(progress: progress).frame(width: 696, height: 406))
            }
            try await save("recording", preview)
        }
        if includes("shortcuts") || includes("after-capture") { try await settings() }
    }

    func smartCapture() async throws {
        let size = CGSize(width: 790, height: 500)
        let scene = Scene(size: size)
        let target = CGRect(x: 75, y: 98, width: 640, height: 296)
        scene.add(try sampleImage(Bookings()), in: CGRect(x: 51, y: 32, width: 688, height: 386), radius: 16)
        let panel = SelectionPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                   backing: .buffered, defer: false)
        present(panel)
        defer { panel.close() }
        let selection = AreaSelection.example(in: panel, target: target)
        try await Task.sleep(for: .milliseconds(250))
        try withExtendedLifetime(selection) {
            try scene.add(panel, at: .zero)
            let cursor = NSCursor.pointingHand
            let hand = try sampleImage(Image(nsImage: cursor.image))
            let tip = CGPoint(x: target.maxX - cursor.hotSpot.x, y: target.maxY - cursor.hotSpot.y)
            scene.add(hand, in: CGRect(origin: tip, size: cursor.image.size))
            try scene.save("smart-capture", in: output)
        }
    }

    func pin() async throws {
        let ticket = try sampleImage(Ticket())
        let pin = PinnedScreenshot(image: ticket, on: nil, copyText: {})
        pin.setContentSize(CGSize(width: 480, height: 222))
        present(pin)
        defer { pin.close() }
        pin.revealControls()
        try await Task.sleep(for: .milliseconds(400))
        let notes = try sampleImage(TripNotes())
        let scene = Scene(size: CGSize(width: 886, height: CGFloat(notes.height) / 2 + 64))
        scene.add(notes, in: CGRect(x: 32, y: 32, width: 400, height: CGFloat(notes.height) / 2), radius: 16)
        try scene.add(pin, at: CGPoint(x: 374, y: 101))
        try scene.save("pin", in: output)
    }

    func settings() async throws {
        let suite = "ShoootTour.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = ContentView(preferences: AppPreferences(defaults: defaults), shortcuts: .example(defaults: defaults),
                                   launchAtLogin: LaunchAtLogin(service: DemoLogin()), updates: SoftwareUpdates(), close: {})
        for name in ["shortcuts", "after-capture"] where includes(name) {
            let frame = CGRect(x: 0, y: 0, width: 540, height: name == "shortcuts" ? 590 : 472)
            let panel = SettingsPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSHostingView(rootView: settings.environment(\.appearsActive, true))
            host.sizingOptions = []
            panel.contentView = host
            present(panel)
            try await Task.sleep(for: .milliseconds(300))
            if name == "after-capture" {
                guard let scroll = host.descendant(NSScrollView.self), let document = scroll.documentView else {
                    throw CocoaError(.fileReadUnknown)
                }
                scroll.contentView.scroll(to: CGPoint(x: 0, y: document.bounds.height - scroll.contentView.bounds.height))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await Task.sleep(for: .seconds(1))
            }
            try await save(name, panel, radius: 20)
        }
    }
}
