import AppKit
import Carbon
import Combine

struct CaptureShortcut: Codable, Equatable {
    let keyCode: UInt16
    let modifiers: UInt32

    static let quickCapture = CaptureShortcut(keyCode: UInt16(kVK_ANSI_4), modifiers: UInt32(controlKey | shiftKey))

    init(keyCode: UInt16, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        guard mask & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }
        self.init(keyCode: event.keyCode, modifiers: mask)
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    var keycaps: [String] {
        let flags = modifierFlags
        var keys: [String] = []
        if flags.contains(.control) { keys.append("⌃") }
        if flags.contains(.option) { keys.append("⌥") }
        if flags.contains(.shift) { keys.append("⇧") }
        if flags.contains(.command) { keys.append("⌘") }
        keys.append(key.label)
        return keys
    }

    var key: (label: String, equivalent: String) {
        let special: [Int: (String, NSEvent.SpecialKey)] = [
            kVK_Return: ("↩", .carriageReturn), kVK_Tab: ("⇥", .tab), kVK_Delete: ("⌫", .backspace),
            kVK_ForwardDelete: ("⌦", .delete), kVK_Home: ("↖", .home), kVK_End: ("↘", .end),
            kVK_PageUp: ("⇞", .pageUp), kVK_PageDown: ("⇟", .pageDown),
            kVK_LeftArrow: ("←", .leftArrow), kVK_RightArrow: ("→", .rightArrow),
            kVK_UpArrow: ("↑", .upArrow), kVK_DownArrow: ("↓", .downArrow), kVK_ANSI_KeypadEnter: ("⌤", .enter)
        ]
        if let (label, key) = special[Int(keyCode)] { return (label, String(key.unicodeScalar)) }
        if Int(keyCode) == kVK_Space { return ("Space", " ") }
        if Int(keyCode) == kVK_Escape { return ("⎋", "\u{1B}") }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        if let index = functionKeys.firstIndex(of: Int(keyCode)) {
            let scalar = Unicode.Scalar(NSEvent.SpecialKey.f1.unicodeScalar.value + UInt32(index))!
            return ("F\(index + 1)", String(scalar))
        }

        let fallback = ("Key \(keyCode)", "")
        guard let layout = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return fallback }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return fallback }
        let keyboard = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKey: UInt32 = 0
        var length = 0
        var buffer = [UniChar](repeating: 0, count: 16)
        let status = UCKeyTranslate(keyboard, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKey, buffer.count, &length, &buffer)
        guard status == noErr, length > 0 else { return fallback }
        let character = String(decoding: buffer.prefix(length), as: UTF16.self)
        guard character.rangeOfCharacter(from: .controlCharacters) == nil else { return fallback }
        return (character.uppercased(), character.count == 1 ? character : "")
    }
}

@MainActor
final class GlobalShortcuts: NSObject, ObservableObject {
    @Published private(set) var shortcuts: [CaptureMode: CaptureShortcut] = [:]
    @Published private(set) var errors: [CaptureMode: String] = [:]
    @Published private(set) var recording: CaptureMode?

    private let onCapture: (CaptureMode) -> Void
    private let defaults: UserDefaults
    private let defaultsKey = "captureShortcuts"
    private var handler: EventHandlerRef?
    private var registrations: [CaptureMode: (id: UInt32, ref: EventHotKeyRef)] = [:]
    private var nextID: UInt32 = 0
    private var monitor: Any?
    private var errorBeforeRecording: String?

    init(defaults: UserDefaults = .standard, onCapture: @escaping (CaptureMode) -> Void) {
        self.onCapture = onCapture
        self.defaults = defaults
        super.init()

        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x53686F74 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.handlePress(id: key.id) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)

        if let data = defaults.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([String: CaptureShortcut].self, from: data) {
            for mode in CaptureMode.allCases { shortcuts[mode] = saved[mode.rawValue] }
        } else {
            shortcuts[.area] = .quickCapture
        }
        registerAll()
        NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged),
                                               name: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil)
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        for value in registrations.values { UnregisterEventHotKey(value.ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    @objc private func layoutChanged() { objectWillChange.send() }

    func registerAll() {
        for mode in CaptureMode.allCases where registrations[mode] == nil {
            if let shortcut = shortcuts[mode], register(shortcut, for: mode) { errors[mode] = nil }
        }
    }

    func unregisterAll() {
        for value in registrations.values { UnregisterEventHotKey(value.ref) }
        registrations.removeAll()
    }

    func registeredShortcut(for mode: CaptureMode) -> CaptureShortcut? {
        guard registrations[mode] != nil else { return nil }
        return shortcuts[mode]
    }

    func beginRecording(_ mode: CaptureMode) {
        cancelRecording()
        errorBeforeRecording = errors[mode]
        errors[mode] = nil
        recording = mode
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let mode = self.recording else { return event }
            guard event.type == .keyDown else {
                self.cancelRecording()
                return event
            }
            guard !event.isARepeat else { return nil }
            let bare = event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty
            if bare && event.keyCode == UInt16(kVK_Escape) {
                self.cancelRecording()
            } else if bare && [UInt16(kVK_Delete), UInt16(kVK_ForwardDelete)].contains(event.keyCode) {
                self.clear(mode)
            } else if let shortcut = CaptureShortcut(event: event) {
                self.assign(shortcut, to: mode)
            } else {
                self.errors[mode] = "Include Control, Option or Command in the shortcut."
            }
            return nil
        }
    }

    func cancelRecording() {
        if let recording { errors[recording] = errorBeforeRecording }
        recording = nil
        errorBeforeRecording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handlePress(id: UInt32) {
        guard let mode = registrations.first(where: { $0.value.id == id })?.key else { return }
        if let recording, let shortcut = shortcuts[mode] {
            assign(shortcut, to: recording)
        } else {
            onCapture(mode)
        }
    }

    private func assign(_ shortcut: CaptureShortcut, to mode: CaptureMode) {
        if let other = shortcuts.first(where: { $0.key != mode && $0.value == shortcut })?.key {
            errors[mode] = "Already assigned to \(other.title)."
            return
        }
        if shortcuts[mode] != shortcut || registrations[mode] == nil {
            guard register(shortcut, for: mode) else { return }
            shortcuts[mode] = shortcut
            persist()
        }
        cancelRecording()
        errors[mode] = nil
    }

    @discardableResult
    private func register(_ shortcut: CaptureShortcut, for mode: CaptureMode) -> Bool {
        guard handler != nil else {
            errors[mode] = "Global shortcuts are unavailable. Quit and reopen Shooot to try again."
            return false
        }
        nextID += 1
        let id = EventHotKeyID(signature: 0x53686F74, id: nextID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.modifiers, id,
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            errors[mode] = "This shortcut is unavailable. Choose another combination."
            return false
        }
        if let old = registrations[mode] { UnregisterEventHotKey(old.ref) }
        registrations[mode] = (nextID, ref)
        return true
    }

    private func clear(_ mode: CaptureMode) {
        if let old = registrations.removeValue(forKey: mode) { UnregisterEventHotKey(old.ref) }
        shortcuts[mode] = nil
        persist()
        cancelRecording()
        errors[mode] = nil
    }

    private func persist() {
        let bindings = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: defaultsKey)
        }
    }
}
