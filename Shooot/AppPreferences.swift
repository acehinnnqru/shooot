import AppKit
import Combine

enum PreviewMode: String, CaseIterable, Identifiable {
    case off, thumbnail, window

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum PreviewCorner: String, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight

    var id: Self { self }
    var title: String {
        switch self {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }
}

@MainActor
final class AppPreferences: ObservableObject {
    static let holdToRecordSecondsRange = 1...10
    private static let defaultHoldToRecordSeconds = 3

    @Published private(set) var holdToRecord: Bool
    @Published private(set) var holdToRecordSeconds: Int
    @Published private(set) var recordShortcutEnabled: Bool
    @Published private(set) var copyToClipboard: Bool
    @Published private(set) var copyEditsOnEscape: Bool
    @Published private(set) var preview: PreviewMode
    @Published private(set) var corner: PreviewCorner
    @Published private(set) var saveToFolder: Bool
    @Published private(set) var folderName: String?
    @Published private(set) var outputError: String?

    private let defaults: UserDefaults
    private(set) var folderBookmark: Data?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["holdToRecord": true, "holdToRecordSeconds": Self.defaultHoldToRecordSeconds,
                                     "recordShortcutEnabled": true, "copyToClipboard": true,
                                     "copyEditsOnEscape": true, "saveToFolder": false])
        holdToRecord = defaults.bool(forKey: "holdToRecord")
        let seconds = defaults.integer(forKey: "holdToRecordSeconds")
        holdToRecordSeconds = Self.holdToRecordSecondsRange.contains(seconds) ? seconds : Self.defaultHoldToRecordSeconds
        recordShortcutEnabled = defaults.bool(forKey: "recordShortcutEnabled")
        let mode = PreviewMode(rawValue: defaults.string(forKey: "preview") ?? "") ?? .thumbnail
        let bookmark = defaults.data(forKey: "folderBookmark")
        let save = defaults.bool(forKey: "saveToFolder") && bookmark != nil
        copyToClipboard = defaults.bool(forKey: "copyToClipboard") || (mode == .off && !save)
        copyEditsOnEscape = defaults.bool(forKey: "copyEditsOnEscape")
        preview = mode
        corner = PreviewCorner(rawValue: defaults.string(forKey: "previewCorner") ?? "") ?? .bottomRight
        saveToFolder = save
        folderName = defaults.string(forKey: "folderName")
        folderBookmark = bookmark
    }

    func setHoldToRecord(_ enabled: Bool) {
        holdToRecord = enabled
        defaults.set(enabled, forKey: "holdToRecord")
    }

    func setHoldToRecordSeconds(_ seconds: Int) {
        guard Self.holdToRecordSecondsRange.contains(seconds) else { return }
        holdToRecordSeconds = seconds
        defaults.set(seconds, forKey: "holdToRecordSeconds")
    }

    func setRecordShortcutEnabled(_ enabled: Bool) {
        recordShortcutEnabled = enabled
        defaults.set(enabled, forKey: "recordShortcutEnabled")
    }

    func setCopy(_ enabled: Bool) {
        guard acceptDestinations(copy: enabled, preview: preview, save: saveToFolder) else { return }
        copyToClipboard = enabled
        defaults.set(enabled, forKey: "copyToClipboard")
    }

    func setCopyEditsOnEscape(_ enabled: Bool) {
        copyEditsOnEscape = enabled
        defaults.set(enabled, forKey: "copyEditsOnEscape")
    }

    func setPreview(_ mode: PreviewMode) {
        guard acceptDestinations(copy: copyToClipboard, preview: mode, save: saveToFolder) else { return }
        preview = mode
        defaults.set(mode.rawValue, forKey: "preview")
    }

    func setCorner(_ corner: PreviewCorner) {
        self.corner = corner
        defaults.set(corner.rawValue, forKey: "previewCorner")
    }

    func setSave(_ enabled: Bool) {
        guard acceptDestinations(copy: copyToClipboard, preview: preview, save: enabled) else { return }
        if enabled && folderBookmark == nil && !chooseFolder() { return }
        saveToFolder = enabled
        defaults.set(enabled, forKey: "saveToFolder")
    }

    private func acceptDestinations(copy: Bool, preview: PreviewMode, save: Bool) -> Bool {
        guard copy || preview != .off || save else {
            outputError = "Keep at least one screenshot destination enabled."
            return false
        }
        outputError = nil
        return true
    }

    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose Save Folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope,
                                                includingResourceValuesForKeys: nil, relativeTo: nil)
            updateFolder(bookmark: bookmark, name: url.lastPathComponent)
            outputError = nil
            return true
        } catch {
            outputError = "Could not remember this folder. " + error.localizedDescription
            return false
        }
    }

    func updateFolder(bookmark: Data, name: String) {
        folderBookmark = bookmark
        folderName = name
        defaults.set(bookmark, forKey: "folderBookmark")
        defaults.set(name, forKey: "folderName")
    }
}
