import AppKit
import SwiftUI

@MainActor
final class SettingsPanelController: NSObject, NSWindowDelegate {
    private let preferences: AppPreferences
    private let shortcuts: GlobalShortcuts
    private let launchAtLogin = LaunchAtLogin()
    private var panel: SettingsPanel?

    init(preferences: AppPreferences, shortcuts: GlobalShortcuts) {
        self.preferences = preferences
        self.shortcuts = shortcuts
    }

    func show(updates: SoftwareUpdates) {
        launchAtLogin.refresh()
        if panel == nil {
            let window = SettingsPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 590),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            window.title = "Shooot Settings"
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: ContentView(preferences: preferences, shortcuts: shortcuts,
                                                                    launchAtLogin: launchAtLogin, updates: updates) {
                [weak window] in window?.close()
            })
            if let screen = NSScreen.main {
                window.setContentSize(NSSize(width: min(540, screen.visibleFrame.width),
                                             height: min(590, screen.visibleFrame.height)))
            }
            window.center()
            panel = window
        }
        NSApp.activate()
        panel?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { launchAtLogin.refresh() }
    func windowDidResignKey(_ notification: Notification) { shortcuts.cancelRecording() }
    func windowWillClose(_ notification: Notification) { shortcuts.cancelRecording() }
}

private final class SettingsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

struct ContentView: View {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject var shortcuts: GlobalShortcuts
    @ObservedObject var launchAtLogin: LaunchAtLogin
    @ObservedObject var updates: SoftwareUpdates
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape").foregroundStyle(.secondary).frame(width: 20)
                        Text("Shooot Settings").fontWeight(.medium)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 16))
                    .frame(maxHeight: .infinity)
                    .overlay { HeaderDragRegion() }

                    PanelCloseButton(title: "Close Settings", action: close)
                }
                .padding(.leading, 6)
                .padding(.trailing, 2)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    group("General") {
                        generalControls
                    }
                    group("Keyboard shortcuts") {
                        ForEach(CaptureMode.allCases) { mode in
                            if mode != CaptureMode.allCases.first { Divider().opacity(0.35).padding(.leading, 42) }
                            shortcutRow(mode)
                        }
                    }
                    group("Smart Capture") {
                        smartCaptureControls
                    }
                    group("After capture") {
                        outputControls
                    }
                    if let error = preferences.outputError {
                        Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                            .accessibilityLabel("Output setting: \(error)")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
        .background { PanelMaterial() }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .controlSize(.small)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    private var generalControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            controlRow("Launch at Login") {
                if launchAtLogin.requiresApproval {
                    Button("Open System Settings…", action: launchAtLogin.openSystemSettings)
                        .buttonStyle(PanelButtonStyle())
                        .help("Allow Shooot in Login Items to start it when you sign in.")
                } else {
                    Toggle("Launch at Login", isOn: Binding(get: { launchAtLogin.isEnabled }, set: launchAtLogin.setEnabled))
                        .labelsHidden().toggleStyle(.switch)
                }
            }
            if launchAtLogin.requiresApproval {
                Text("Allow Shooot in Login Items to launch it when you sign in.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else if let error = launchAtLogin.errorMessage {
                Text(error).font(.system(size: 11)).foregroundStyle(.orange)
            }
            #if SHOOOT_DIRECT
            if updates.isAvailable {
                controlRow("Automatically Check for Updates") {
                    Toggle("Automatically Check for Updates", isOn: Binding(get: { updates.automaticallyChecks },
                                                                            set: updates.setAutomaticallyChecks))
                        .labelsHidden().toggleStyle(.switch)
                }
                if updates.allowsAutomaticUpdates {
                    controlRow("Automatically Install Updates on Quit", secondary: true) {
                        Toggle("Automatically Install Updates on Quit", isOn: Binding(get: { updates.automaticallyInstalls },
                                                                                     set: updates.setAutomaticallyInstalls))
                            .labelsHidden().toggleStyle(.switch)
                            .help("Download updates in the background and install them when Shooot quits.")
                    }
                }
            }
            controlRow("Version \(version)", secondary: true) {
                if updates.isAvailable {
                    Button(updates.checkTitle, action: updates.checkForUpdates)
                        .buttonStyle(PanelButtonStyle())
                        .disabled(!updates.canCheckForUpdates)
                } else {
                    Text("Updates are unavailable in this build.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            #else
            Text("Version \(version)").font(.system(size: 11)).foregroundStyle(.secondary)
            #endif
        }
        .padding(12)
    }

    private func group<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 2).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0, content: rows)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func shortcutRow(_ mode: CaptureMode) -> some View {
        HStack(spacing: 10) {
            Image(systemName: mode.symbol).foregroundStyle(.secondary).frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(mode.title).font(.system(size: 13, weight: .medium))
                Text(mode.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                if let error = shortcuts.errors[mode] {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 4)
            shortcutControls(mode)
                .buttonStyle(PanelButtonStyle())
        }
        .padding(12)
    }

    @ViewBuilder private func shortcutControls(_ mode: CaptureMode) -> some View {
        if shortcuts.recording == mode {
            Text("Press keys…").font(.system(size: 12, weight: .medium)).foregroundStyle(.tint)
            Button("Cancel", action: shortcuts.cancelRecording)
                .accessibilityLabel("Cancel setting \(mode.title) shortcut")
                .help("Press Esc to cancel and keep the previous shortcut.")
        } else {
            Button { shortcuts.beginRecording(mode) } label: {
                if let shortcut = shortcuts.shortcuts[mode] {
                    HStack(spacing: 4) {
                        ForEach(Array(shortcut.keycaps.enumerated()), id: \.offset) { _, key in
                            Text(key)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 5).frame(minWidth: 22, minHeight: 22)
                                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
                                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.08)) }
                        }
                    }
                } else {
                    Label("Set Shortcut", systemImage: "plus").foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("Set \(mode.title) shortcut")
            .accessibilityValue(shortcuts.shortcuts[mode]?.keycaps.joined() ?? "Unassigned")
            .help("Press a shortcut, Delete to clear, or Esc to cancel.")
            if shortcuts.shortcuts[mode] != nil {
                Button("Clear") { shortcuts.clear(mode) }
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear \(mode.title) shortcut")
                    .help("Remove this shortcut.")
            }
        }
    }

    private var smartCaptureControls: some View {
        VStack(spacing: 8) {
            controlRow("Hold to Record") {
                Toggle("Hold to Record", isOn: Binding(get: { preferences.holdToRecord }, set: preferences.setHoldToRecord))
                    .labelsHidden().toggleStyle(.switch)
                    .help("Keep the mouse button down and the pointer still on an area or window to start recording.")
            }
            if preferences.holdToRecord {
                controlRow("Hold Duration", secondary: true) {
                    Picker("Hold Duration", selection: Binding(get: { preferences.holdToRecordSeconds },
                                                               set: preferences.setHoldToRecordSeconds)) {
                        ForEach(AppPreferences.holdToRecordSecondsRange, id: \.self) { seconds in
                            Text("\(seconds) s").tag(seconds)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                }
            }
            controlRow("Press R to Switch to Recording") {
                Toggle("Press R to Switch to Recording", isOn: Binding(get: { preferences.recordShortcutEnabled },
                                                                      set: preferences.setRecordShortcutEnabled))
                    .labelsHidden().toggleStyle(.switch)
                    .help("Press R while the Smart Capture overlay is open, then select an area or window.")
            }
        }
        .padding(12)
    }

    @ViewBuilder private var outputControls: some View {
        VStack(spacing: 8) {
            controlRow("Copy Screenshot on Capture") {
                Toggle("Copy Screenshot on Capture", isOn: Binding(get: { preferences.copyToClipboard }, set: preferences.setCopy))
                    .labelsHidden().toggleStyle(.switch)
            }
            controlRow("Preview") {
                Picker("Preview", selection: Binding(get: { preferences.preview }, set: preferences.setPreview)) {
                    ForEach(PreviewMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
            }
            if preferences.preview == .thumbnail {
                controlRow("Thumbnail corner", secondary: true) {
                    Picker("Thumbnail corner", selection: Binding(get: { preferences.corner }, set: preferences.setCorner)) {
                        ForEach(PreviewCorner.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).fixedSize()
                }
            }
            controlRow("Copy Edits on Esc") {
                Toggle("Copy Edits on Esc", isOn: Binding(get: { preferences.copyEditsOnEscape },
                                                         set: preferences.setCopyEditsOnEscape))
                    .labelsHidden().toggleStyle(.switch)
                    .help("Press Esc in the screenshot editor to copy your edits and close the window.")
            }
            controlRow("Automatically Save Screenshots") {
                Toggle("Automatically Save Screenshots", isOn: Binding(get: { preferences.saveToFolder }, set: preferences.setSave))
                    .labelsHidden().toggleStyle(.switch)
            }
            controlRow(preferences.folderName ?? "No save folder selected", secondary: true) {
                Button("Choose…") { _ = preferences.chooseFolder() }
                    .buttonStyle(PanelButtonStyle()).accessibilityLabel("Choose save folder")
                    .help("Choose the default folder for screenshots and recordings.")
            }
        }
        .padding(12)
    }

    private func controlRow<Control: View>(_ title: String, secondary: Bool = false,
                                            @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: secondary ? 11 : 13, weight: secondary ? .regular : .medium))
                .foregroundStyle(secondary ? .secondary : .primary)
                .lineLimit(2).truncationMode(.middle)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 24)
    }
}

struct PanelCloseButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").frame(width: 14, height: 16) }
            .buttonStyle(PanelButtonStyle())
            .keyboardShortcut("w", modifiers: .command)
            .accessibilityLabel(title)
            .help(title)
    }
}

private struct PanelButtonStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .frame(minHeight: 26)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : hovered ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

let panelHeaderHeight: CGFloat = 50

struct PanelHeader<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
                .padding(.horizontal, 12)
                .frame(height: panelHeaderHeight - 1)
            Divider().opacity(0.55)
        }
        .font(.system(size: 12))
        .controlSize(.small)
    }
}

@MainActor
func makePanelSurface(radius: CGFloat = 16) -> NSVisualEffectView {
    let surface = NSVisualEffectView()
    surface.material = .hudWindow
    surface.blendingMode = .behindWindow
    surface.state = .active
    surface.wantsLayer = true
    surface.layer?.cornerRadius = radius
    surface.layer?.masksToBounds = true
    // The window server composites the material separately from the view's layer.
    let maskSize = NSSize(width: 2 * radius + 1, height: 2 * radius + 1)
    let mask = NSImage(size: maskSize, flipped: false) { bounds in
        NSColor.black.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        return true
    }
    mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    mask.resizingMode = .stretch
    surface.maskImage = mask
    return surface
}

private struct PanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { makePanelSurface(radius: 20) }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct HeaderDragRegion: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}
