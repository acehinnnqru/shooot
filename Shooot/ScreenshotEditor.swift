import AppKit
import SwiftUI
import VisionKit

@MainActor
final class ScreenshotEditor: NSWindow, ImageAnalysisOverlayViewDelegate {
    private let edits: ScreenshotEdits
    private let toolbarState = EditorToolbarState()
    private let canvas: ScreenshotCanvas
    private let scroll = EditorScrollView()
    private let copyEditsOnEscape: () -> Bool
    private let copyImage: (CGImage) -> Bool
    private let pinImage: (CGImage, NSScreen?) -> Void
    private var toolbarHeight: NSLayoutConstraint?
    private var forwardingEscapeToText = false
    private var recognitionTask: Task<TextRecognition, Error>?
    private var copyTextTask: Task<Void, Never>?

    init(image: CGImage, on screen: NSScreen?, copyEditsOnEscape: @escaping () -> Bool,
         copy: @escaping (CGImage) -> Bool, pin: @escaping (CGImage, NSScreen?) -> Void) {
        let edits = ScreenshotEdits(image: image)
        self.edits = edits
        canvas = ScreenshotCanvas(edits: edits, toolbar: toolbarState)
        self.copyEditsOnEscape = copyEditsOnEscape
        copyImage = copy
        pinImage = pin
        let available = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 640)
        let minimumWidth = min(EditorToolbar.minimumWidth, available.width)
        let minimumHeight = min(220, available.height)
        let maxWidth = max(minimumWidth, available.width - 48)
        let maxHeight = max(minimumHeight, available.height - 48)
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let scale = min(1 / (screen?.backingScaleFactor ?? 1), (maxWidth - 24) / imageWidth,
                        (maxHeight - 74) / imageHeight)
        let size = NSSize(width: max(minimumWidth, imageWidth * scale + 24),
                          height: max(minimumHeight, imageHeight * scale + 74))
        super.init(contentRect: NSRect(x: available.midX - size.width / 2,
                                       y: available.midY - size.height / 2,
                                       width: size.width, height: size.height),
                   styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        title = "Screenshot Editor"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        contentMinSize = NSSize(width: minimumWidth, height: minimumHeight)
        acceptsMouseMovedEvents = true
        configureContent(displayScale: screen?.backingScaleFactor ?? backingScaleFactor)
        edits.onChange = { [weak self] in self?.invalidateLiveText() }
        updateLiveText()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private func configureContent(displayScale: CGFloat) {
        let surface = makePanelSurface()

        let header = NSHostingView(rootView: EditorToolbar(
            state: toolbarState, selectTool: { [weak self] in self?.selectTool($0) },
            updateTextStyle: { [weak self] in self?.canvas.updateTextStyle() },
            applyCrop: { [weak self] in self?.canvas.applyCrop() },
            undo: { [weak self] in self?.restoreEdit(redo: false) },
            redo: { [weak self] in self?.restoreEdit(redo: true) },
            fit: { [weak self] in self?.scroll.fitImage() },
            cancel: { [weak self] in self?.close() },
            copy: { [weak self] in self?.copySelectionOrImage() },
            pin: { [weak self] in self?.export(pin: true) }
        ))
        header.sizingOptions = []
        header.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(header)

        scroll.contentView = CenteredImageClipView()
        scroll.documentView = canvas
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.allowsMagnification = true
        scroll.maximumInitialScale = 1 / displayScale
        scroll.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(scroll)

        let height = header.heightAnchor.constraint(equalToConstant: panelHeaderHeight)
        toolbarHeight = height
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            header.topAnchor.constraint(equalTo: surface.topAnchor), height,
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -12),
        ])
        contentView = surface
        initialFirstResponder = canvas
        canvas.onChange = { [weak self] in self?.refreshToolbar() }
        canvas.onCropChange = { [weak self] in self?.scroll.fitImage() }
    }

    private func refreshToolbar() {
        updateLiveText()
        if toolbarState.canUndo != edits.canUndo { toolbarState.canUndo = edits.canUndo }
        if toolbarState.canRedo != edits.canRedo { toolbarState.canRedo = edits.canRedo }
        if toolbarState.canApplyCrop != canvas.canApplyCrop { toolbarState.canApplyCrop = canvas.canApplyCrop }
        if toolbarState.tool == .number {
            let next = edits.nextNumber
            if toolbarState.nextNumber != next { toolbarState.nextNumber = next }
        }
    }

    private func selectTool(_ tool: ScreenshotTool) {
        setTool(toolbarState.tool == tool ? nil : tool)
    }

    private func setTool(_ tool: ScreenshotTool?) {
        canvas.changeTool(to: tool)
        toolbarHeight?.constant = panelHeaderHeight + (tool == nil ? 0 : 36)
        refreshToolbar()
    }

    private func restoreEdit(redo: Bool) {
        canvas.restoreEdit(redo: redo)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == [.command, .shift], key == "c" {
            canvas.commitText()
            canvas.finishDrag()
            canvas.applyCrop()
            copyText()
            return true
        }
        if modifiers == .command {
            switch key {
            case "c":
                if !canvas.performTextAction(#selector(NSText.copy(_:))) { copySelectionOrImage() }
                return true
            case "x":
                if canvas.performTextAction(#selector(NSText.cut(_:))) { return true }
            case "v":
                if canvas.performTextAction(#selector(NSText.paste(_:))) { return true }
            case "a":
                if canvas.performTextAction(#selector(NSText.selectAll(_:))) { return true }
                if let overlay = canvas.textOverlay, !overlay.isHidden {
                    let text = overlay.text
                    overlay.selectedRanges = [text.startIndex..<text.endIndex]
                    return true
                }
            case "w":
                close()
                return true
            case "0":
                scroll.fitImage()
                return true
            default: break
            }
        }
        if key == "z", modifiers == .command || modifiers == [.command, .shift] {
            if canvas.isTextFocused {
                canvas.undoTextEdit(redo: modifiers.contains(.shift))
            } else {
                restoreEdit(redo: modifiers.contains(.shift))
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if event.type == .keyDown, modifiers.isEmpty {
            switch event.keyCode {
            case 53:
                if canvas.isComposingText {
                    forwardingEscapeToText = true
                    super.sendEvent(event)
                    forwardingEscapeToText = false
                } else {
                    escape()
                }
                return
            case 36, 76:
                if canvas.isEditingText, !canvas.isComposingText {
                    canvas.commitText()
                    return
                }
                if toolbarState.tool == .crop, canvas.canApplyCrop {
                    canvas.applyCrop()
                    return
                }
            default: break
            }
        }
        super.sendEvent(event)
        if event.type == .mouseMoved { canvas.updateTextCursor(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if !forwardingEscapeToText { escape() }
    }

    private func escape() {
        if let overlay = canvas.textOverlay, overlay.hasActiveTextSelection {
            overlay.resetSelection()
        } else if toolbarState.tool == .crop, canvas.hasPendingCrop {
            setTool(nil)
        } else if canvas.cancelDrag() {
            return
        } else {
            canvas.commitText()
            if edits.isDirty, copyEditsOnEscape() { export(pin: false) } else { close() }
        }
    }

    private func export(pin: Bool) {
        canvas.commitText()
        canvas.finishDrag()
        canvas.applyCrop()
        guard let image = edits.render() else {
            showOutputError(pin ? "Could Not Pin Screenshot" : "Could Not Copy Screenshot")
            return
        }
        if pin {
            pinImage(image, screen)
        } else if !copyImage(image) {
            showOutputError("Could Not Copy Screenshot")
            return
        }
        close()
    }

    override func close() {
        invalidateLiveText()
        super.close()
    }

    private func invalidateLiveText() {
        recognitionTask?.cancel()
        recognitionTask = nil
        copyTextTask?.cancel()
        canvas.textOverlay?.removeFromSuperview()
        canvas.textOverlay = nil
        toolbarState.hasTextSelection = false
        toolbarState.didCopyText = false
    }

    private func updateLiveText() {
        let enabled = canvas.canSelectText
        if let overlay = canvas.textOverlay {
            if !enabled, overlay.hasActiveTextSelection { overlay.resetSelection() }
            overlay.isHidden = !enabled
        } else if enabled, recognitionTask == nil, ImageAnalyzer.isSupported {
            startRecognition()
        }
    }

    // Retain the task for this revision, including empty results. Canvas refreshes are frequent.
    private func startRecognition() {
        recognitionTask = Task { [weak self] in
            try Task.checkCancellation()
            guard let image = self?.edits.render() else { throw TextRecognition.Failure.recognitionFailed }
            let result = try await TextRecognition.recognize(in: image)
            try Task.checkCancellation()
            if let self {
                canvas.textOverlay = result.installOverlay(in: canvas, delegate: self)
                canvas.textOverlay?.isHidden = !canvas.canSelectText
            }
            return result
        }
    }

    func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
        guard overlayView === canvas.textOverlay else { return }
        toolbarState.hasTextSelection = overlayView.hasActiveTextSelection
        toolbarState.didCopyText = false
    }

    private func copySelectionOrImage() {
        if let overlay = canvas.textOverlay, !overlay.isHidden, overlay.hasActiveTextSelection {
            copyText(selection: overlay.selectedText)
        } else {
            export(pin: false)
        }
    }

    private func copyText(selection: String = "") {
        if recognitionTask == nil { startRecognition() }
        guard let recognitionTask else { return }
        copyTextTask?.cancel()
        let changeCount = NSPasteboard.general.changeCount
        copyTextTask = Task { [weak self] in
            do {
                let result = try await recognitionTask.value
                try result.copy(selection: selection, ifUnchangedSince: changeCount)
                self?.toolbarState.didCopyText = true
            } catch {
                guard !Task.isCancelled else { return }
                if case TextRecognition.Failure.recognitionFailed = error { self?.recognitionTask = nil }
                self?.showOutputError(error.localizedDescription)
            }
        }
    }

    private func showOutputError(_ title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Your edits are still open. Try the action again."
        alert.beginSheetModal(for: self)
    }
}

private enum ScreenshotTool: CaseIterable {
    case crop, pen, arrow, rectangle, ellipse, text, number, mosaic, blur

    var title: String {
        switch self {
        case .crop: "Crop"
        case .pen: "Pen"
        case .arrow: "Arrow"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .text: "Text"
        case .number: "Number"
        case .mosaic: "Mosaic"
        case .blur: "Blur"
        }
    }

    var symbol: String {
        switch self {
        case .crop: "crop"
        case .pen: "pencil.tip"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "oval"
        case .text: "textformat"
        case .number: "1.circle.fill"
        case .mosaic: "checkerboard.rectangle"
        case .blur: "drop.halffull"
        }
    }
}

private enum EditorColor: String, CaseIterable {
    case red = "Red", yellow = "Yellow", blue = "Blue", white = "White", black = "Black"

    var color: NSColor {
        switch self {
        case .red: NSColor(srgbRed: 1, green: 0.22, blue: 0.2, alpha: 1)
        case .yellow: NSColor(srgbRed: 1, green: 0.81, blue: 0, alpha: 1)
        case .blue: NSColor(srgbRed: 0.12, green: 0.54, blue: 1, alpha: 1)
        case .white: .white
        case .black: .black
        }
    }
}

private final class EditorToolbarState: ObservableObject {
    @Published var tool: ScreenshotTool?
    @Published var color: EditorColor = .red
    @Published var strokeWidth: Double = 4
    @Published var fontSize: Double = 26
    @Published var numberDiameter: Double = 48
    @Published var nextNumber = 1
    @Published var blockSize: Double = 16
    @Published var blurRadius: Double = 12
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var canApplyCrop = false
    @Published var hasTextSelection = false
    @Published var didCopyText = false
}

private struct EditorToolbar: View {
    static let minimumWidth: CGFloat = 560

    @ObservedObject var state: EditorToolbarState
    let selectTool: (ScreenshotTool) -> Void
    let updateTextStyle: () -> Void
    let applyCrop: () -> Void
    let undo: () -> Void
    let redo: () -> Void
    let fit: () -> Void
    let cancel: () -> Void
    let copy: () -> Void
    let pin: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader { toolbar }
            if let tool = state.tool {
                options(for: tool)
                    .padding(.horizontal, 12)
                    .frame(height: 35)
                Divider().opacity(0.55)
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text("Screenshot")
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize()
                        .frame(maxHeight: .infinity)
                        .overlay { HeaderDragRegion() }
                    editingTools
                    dragSpacer
                }
                HStack(spacing: 8) {
                    editingTools
                    dragSpacer
                }
                ScrollView(.horizontal) {
                    editingTools
                }
                .scrollIndicators(.hidden)
            }
            icon("arrow.up.left.and.arrow.down.right", title: "Fit Image (⌘0)", action: fit)
            icon("pin", title: "Pin", action: pin)
            Button("Cancel", action: cancel)
                .fixedSize(horizontal: true, vertical: false)
                .help("Discard edits and close (⌘W)")
            Button(action: copy) {
                if state.didCopyText {
                    Label("Copied", systemImage: "checkmark")
                } else {
                    Text(state.hasTextSelection ? "Copy Text" : "Copy")
                }
            }
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
            .help(state.hasTextSelection ? "Copy selected text (⌘C)" : "Copy screenshot and close (⌘C)")
            .task(id: state.didCopyText) {
                guard state.didCopyText else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                state.didCopyText = false
            }
        }
    }

    private var editingTools: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(ScreenshotTool.allCases, id: \.self) { tool in
                    icon(tool.symbol, title: tool.title, selected: state.tool == tool) { selectTool(tool) }
                }
            }
            HStack(spacing: 2) {
                icon("arrow.uturn.backward", title: "Undo (⌘Z)", action: undo)
                    .disabled(!state.canUndo)
                icon("arrow.uturn.forward", title: "Redo (⇧⌘Z)", action: redo)
                    .disabled(!state.canRedo)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var dragSpacer: some View {
        Spacer(minLength: 4).frame(maxHeight: .infinity).overlay { HeaderDragRegion() }
    }

    private func icon(_ symbol: String, title: String, selected: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 25, height: 24)
        }
        .buttonStyle(EditorIconStyle(selected: selected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private func options(for tool: ScreenshotTool) -> some View {
        HStack(spacing: 8) {
            switch tool {
            case .crop:
                Text("Drag to select the area to keep").foregroundStyle(.secondary)
                Spacer()
                Button("Apply", action: applyCrop)
                    .disabled(!state.canApplyCrop)
                    .help("Apply crop (Return)")
            case .mosaic, .blur:
                if tool == .mosaic {
                    sizeSlider("Block size", value: $state.blockSize, range: 4...64)
                } else {
                    sizeSlider("Blur radius", value: $state.blurRadius, range: 2...48)
                }
                Spacer()
                Text(tool == .mosaic ? "Drag to pixelate an area" : "Drag to blur an area")
                    .foregroundStyle(.secondary)
            case .number:
                colors
                sizeSlider("Diameter", value: $state.numberDiameter, range: 16...120)
                Spacer()
                Text("Click to place \(state.nextNumber)").monospacedDigit().foregroundStyle(.secondary)
            case .text:
                colors
                sizeSlider("Text size", value: $state.fontSize, range: 10...100)
                    .onChange(of: state.fontSize) { updateTextStyle() }
                Spacer(minLength: 0)
            case .pen, .arrow, .rectangle, .ellipse:
                colors
                sizeSlider("Line width", value: $state.strokeWidth, range: 1...32)
                Spacer(minLength: 0)
                if tool == .arrow {
                    Text("Hold Shift to snap to 45°").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func sizeSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        Text(label).foregroundStyle(.secondary)
        Slider(value: value, in: range, step: 1) { Text(label) }
            .labelsHidden()
            .frame(width: 92)
        Text("\(Int(value.wrappedValue)) px").monospacedDigit().foregroundStyle(.secondary)
    }

    private var colors: some View {
        ForEach(EditorColor.allCases, id: \.self) { color in
            Button {
                state.color = color
                updateTextStyle()
            } label: {
                Circle()
                    .fill(Color(nsColor: color.color))
                    .strokeBorder(.primary.opacity(0.3), lineWidth: 1)
                    .frame(width: 14, height: 14)
                    .padding(3)
                    .background {
                        Circle().strokeBorder(state.color == color ? Color.accentColor : .clear,
                                              lineWidth: 1.5)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(color.rawValue)
            .accessibilityAddTraits(state.color == color ? .isSelected : [])
            .help(color.rawValue)
        }
    }
}

private struct EditorIconStyle: ButtonStyle {
    var selected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
            .opacity(isEnabled ? 1 : 0.35)
            .background(.primary.opacity(configuration.isPressed ? 0.18 : selected || hovered ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 && isEnabled }
    }
}

private final class CenteredImageClipView: NSClipView {
    override var isFlipped: Bool { true }

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        if let frame = documentView?.frame {
            if frame.width < bounds.width { bounds.origin.x = frame.midX - bounds.width / 2 }
            if frame.height < bounds.height { bounds.origin.y = frame.midY - bounds.height / 2 }
        }
        return bounds
    }
}

private final class EditorScrollView: NSScrollView {
    var maximumInitialScale: CGFloat = 1
    private var previousFit: CGFloat?

    override func layout() {
        super.layout()
        updateFit(force: false)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window {
            maximumInitialScale = 1 / window.backingScaleFactor
            needsLayout = true
        }
    }

    func fitImage() {
        updateFit(force: true)
    }

    private func updateFit(force: Bool) {
        let viewport = contentView.frame.size
        guard let image = documentView?.frame, image.width > 0, image.height > 0,
              viewport.width > 0, viewport.height > 0 else { return }
        let fit = min(maximumInitialScale, viewport.width / image.width, viewport.height / image.height)
        let wasFit = previousFit.map { abs(magnification - $0) < 0.0001 } ?? true
        guard force || previousFit != fit else { return }
        previousFit = fit
        minMagnification = fit
        maxMagnification = max(8, fit)
        if force || wasFit || magnification < fit {
            magnification = fit
            let center = NSPoint(x: image.midX - contentView.bounds.width / 2,
                                 y: image.midY - contentView.bounds.height / 2)
            contentView.scroll(to: center)
            reflectScrolledClipView(contentView)
        }
    }
}

private final class ScreenshotCanvas: NSView, NSTextViewDelegate {
    private enum CropCorner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        func point(in rect: CGRect) -> CGPoint {
            switch self {
            case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
            case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
            case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
            case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
            }
        }

        var opposite: Self {
            switch self {
            case .topLeft: .bottomRight
            case .topRight: .bottomLeft
            case .bottomLeft: .topRight
            case .bottomRight: .topLeft
            }
        }
    }

    private enum Drag {
        case crop(anchor: CGPoint, pointerOffset: CGVector)
        case moveCrop(rect: CGRect, anchor: CGPoint)
        case pen
        case number
        case shape(ScreenshotTool, anchor: CGPoint)
        case move(index: Int, anchor: CGPoint)
    }

    private struct TextInput {
        let index: Int?
        let origin: CGPoint
        let view: NSTextView
    }

    var onChange: (() -> Void)?
    var onCropChange: (() -> Void)?
    var textOverlay: ImageAnalysisOverlayView?
    var canSelectText: Bool { tool == nil && drag == nil && textInput == nil }

    private let edits: ScreenshotEdits
    private let toolbar: EditorToolbarState
    private var tool: ScreenshotTool? { toolbar.tool }
    private var color: NSColor { toolbar.color.color }
    private var strokeWidth: CGFloat { toolbar.strokeWidth }
    private var fontSize: CGFloat { toolbar.fontSize }
    private var drag: Drag?
    private var cropPreview: CGRect?
    private var stroke: [CGPoint] = []
    private var annotationPreview: ScreenshotAnnotation?
    private var textInput: TextInput?

    init(edits: ScreenshotEdits, toolbar: EditorToolbarState) {
        self.edits = edits
        self.toolbar = toolbar
        super.init(frame: NSRect(origin: .zero, size: edits.crop.size))
        setAccessibilityLabel("Screenshot canvas")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var canApplyCrop: Bool {
        guard let cropPreview else { return false }
        return cropPreview.width >= 1 && cropPreview.height >= 1
    }

    var hasPendingCrop: Bool { canApplyCrop || (tool == .crop && drag != nil) }
    var isEditingText: Bool { textInput != nil }
    var isTextFocused: Bool { window?.firstResponder === textInput?.view && textInput != nil }
    var isComposingText: Bool { textInput?.view.hasMarkedText() == true }

    private var imageScale: CGFloat { enclosingScrollView?.magnification ?? 1 }

    func changeTool(to tool: ScreenshotTool?) {
        commitText()
        cancelDrag()
        cropPreview = nil
        toolbar.tool = tool
        window?.makeFirstResponder(self)
        window?.invalidateCursorRects(for: self)
        refresh()
    }

    func applyCrop() {
        guard let cropPreview, canApplyCrop else { return }
        self.cropPreview = nil
        drag = nil
        if edits.applyCrop(cropPreview) { updateCropFrame() }
        refresh()
    }

    func restoreEdit(redo: Bool) {
        commitText()
        cancelDrag()
        cropPreview = nil
        let previousCrop = edits.crop
        if redo { edits.redo() } else { edits.undo() }
        if edits.crop != previousCrop { updateCropFrame() }
        refresh()
    }

    private func updateCropFrame() {
        setFrameSize(edits.crop.size)
        onCropChange?()
    }

    @discardableResult
    func cancelDrag() -> Bool {
        guard let drag else { return false }
        if case .crop = drag { cropPreview = nil }
        self.drag = nil
        stroke.removeAll()
        annotationPreview = nil
        refresh()
        return true
    }

    private func refresh() {
        needsDisplay = true
        onChange?()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let cursor: NSCursor
        switch tool {
        case .crop, .pen, .arrow, .rectangle, .ellipse, .number, .mosaic, .blur: cursor = .crosshair
        case .text: cursor = .iBeam
        case nil: cursor = .arrow
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard let overlay = textOverlay, !overlay.isHidden else { return hit }
        let local = convert(point, from: superview)
        return isSelectableText(at: local, in: overlay) ? hit : self
    }

    private func isSelectableText(at point: NSPoint, in overlay: ImageAnalysisOverlayView) -> Bool {
        guard overlay.hasText(at: overlay.convert(point, from: self)) else { return false }
        // Leave text annotations and numbered markers available for editing.
        let original = CGPoint(x: point.x + edits.crop.minX, y: point.y + edits.crop.minY)
        return movableAnnotation(at: original) == nil
    }

    func updateTextCursor(with event: NSEvent) {
        guard let overlay = textOverlay, !overlay.isHidden else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point) else { return }
        (isSelectableText(at: point, in: overlay) ? NSCursor.iBeam : .arrow).set()
    }

    override func mouseDown(with event: NSEvent) {
        if let overlay = textOverlay, !overlay.isHidden,
           isSelectableText(at: convert(event.locationInWindow, from: nil), in: overlay) { return }
        textOverlay?.resetSelection()
        commitText()
        window?.makeFirstResponder(self)
        let position = imagePoint(for: event)
        switch tool {
        case .crop:
            startCrop(at: position)
        case .pen:
            drag = .pen
            stroke = [position]
        case .arrow, .rectangle, .ellipse, .mosaic, .blur:
            if let tool { drag = .shape(tool, anchor: position) }
        case .text, .number, nil:
            if let index = movableAnnotation(at: position) {
                if event.clickCount > 1, case .text = edits.annotations[index] {
                    startText(at: position, replacing: index)
                } else {
                    drag = .move(index: index, anchor: position)
                }
            } else if tool == .text {
                startText(at: position)
            } else if tool == .number {
                drag = .number
                updateDrag(with: event)
            }
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        updateDrag(with: event)
        refresh()
    }

    override func mouseUp(with event: NSEvent) {
        updateDrag(with: event)
        finishDrag()
    }

    func finishDrag() {
        guard let drag else { return }
        if let annotation = liveAnnotation {
            if case let .move(index, _) = drag {
                edits.replaceAnnotation(at: index, with: annotation)
            } else {
                edits.add(annotation)
            }
        }
        self.drag = nil
        stroke.removeAll()
        annotationPreview = nil
        refresh()
    }

    private func imagePoint(for event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        let position = clampedImagePoint(CGPoint(x: local.x + edits.crop.minX, y: local.y + edits.crop.minY))
        if tool == .crop || tool == .mosaic || tool == .blur {
            return CGPoint(x: position.x.rounded(), y: position.y.rounded())
        }
        return position
    }

    private func clampedImagePoint(_ position: CGPoint) -> CGPoint {
        CGPoint(x: min(max(position.x, edits.crop.minX), edits.crop.maxX),
                y: min(max(position.y, edits.crop.minY), edits.crop.maxY))
    }

    private func startCrop(at position: CGPoint) {
        if let rect = cropPreview {
            let hitRadius = 8 / imageScale
            let corner = CropCorner.allCases.first {
                let handle = $0.point(in: rect)
                return abs(handle.x - position.x) <= hitRadius && abs(handle.y - position.y) <= hitRadius
            }
            if let corner {
                let handle = corner.point(in: rect)
                let offset = CGVector(dx: handle.x - position.x, dy: handle.y - position.y)
                drag = .crop(anchor: corner.opposite.point(in: rect), pointerOffset: offset)
                return
            }
            if rect.contains(position) {
                drag = .moveCrop(rect: rect, anchor: position)
                return
            }
        }
        cropPreview = nil
        drag = .crop(anchor: position, pointerOffset: .zero)
    }

    private func updateDrag(with event: NSEvent) {
        let position = imagePoint(for: event)
        switch drag {
        case let .crop(anchor, offset):
            let corner = clampedImagePoint(CGPoint(x: position.x + offset.dx, y: position.y + offset.dy))
            cropPreview = rectangle(from: anchor, to: corner)
        case let .moveCrop(rect, anchor):
            let x = min(max(rect.minX + position.x - anchor.x, edits.crop.minX), edits.crop.maxX - rect.width)
            let y = min(max(rect.minY + position.y - anchor.y, edits.crop.minY), edits.crop.maxY - rect.height)
            cropPreview = CGRect(origin: CGPoint(x: x, y: y), size: rect.size)
        case .pen:
            if stroke.last != position { stroke.append(position) }
        case .number:
            let diameter = min(toolbar.numberDiameter, edits.crop.width, edits.crop.height)
            annotationPreview = .number(value: toolbar.nextNumber, center: numberCenter(position, diameter: diameter),
                                        color: color, diameter: diameter)
        case let .shape(tool, anchor):
            annotationPreview = shape(tool, from: anchor, to: position, constrained: event.modifierFlags.contains(.shift))
        case let .move(index, anchor):
            let dx = position.x - anchor.x
            let dy = position.y - anchor.y
            annotationPreview = nil
            guard dx != 0 || dy != 0 else { return }
            switch edits.annotations[index] {
            case let .text(value, origin, color, size):
                let moved = clampedImagePoint(CGPoint(x: origin.x + dx, y: origin.y + dy))
                annotationPreview = .text(value: value, origin: moved, color: color, fontSize: size)
            case let .number(value, center, color, diameter):
                let moved = numberCenter(CGPoint(x: center.x + dx, y: center.y + dy), diameter: diameter)
                annotationPreview = .number(value: value, center: moved, color: color, diameter: diameter)
            default: break
            }
        case nil:
            break
        }
    }

    private func numberCenter(_ point: CGPoint, diameter: CGFloat) -> CGPoint {
        let insetX = min(diameter, edits.crop.width) / 2
        let insetY = min(diameter, edits.crop.height) / 2
        return CGPoint(x: min(max(point.x, edits.crop.minX + insetX), edits.crop.maxX - insetX),
                       y: min(max(point.y, edits.crop.minY + insetY), edits.crop.maxY - insetY))
    }

    private func shape(_ tool: ScreenshotTool, from anchor: CGPoint, to point: CGPoint,
                       constrained: Bool) -> ScreenshotAnnotation? {
        if tool == .arrow {
            let dx = point.x - anchor.x
            let dy = point.y - anchor.y
            guard hypot(dx, dy) >= 1 else { return nil }
            var end = point
            if constrained {
                // Snap to 45° increments without extending past the crop.
                let diagonal = min(abs(dx), abs(dy))
                if abs(dy) < abs(dx) * tan(.pi / 8) { end.y = anchor.y }
                else if abs(dx) < abs(dy) * tan(.pi / 8) { end.x = anchor.x }
                else { end = CGPoint(x: anchor.x + copysign(diagonal, dx), y: anchor.y + copysign(diagonal, dy)) }
            }
            return .arrow(start: anchor, end: end, color: color, width: strokeWidth)
        }

        let rect = rectangle(from: anchor, to: point, square: constrained)
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        switch tool {
        case .rectangle: return .rectangle(rect: rect, color: color, width: strokeWidth)
        case .ellipse: return .ellipse(rect: rect, color: color, width: strokeWidth)
        case .mosaic: return .mosaic(rect: rect, blockSize: toolbar.blockSize)
        case .blur: return .blur(rect: rect, radius: toolbar.blurRadius)
        default: return nil
        }
    }

    private func rectangle(from anchor: CGPoint, to point: CGPoint, square: Bool = false) -> CGRect {
        let deltaX = point.x - anchor.x
        let deltaY = point.y - anchor.y
        let side = min(abs(deltaX), abs(deltaY))
        let width = square ? side : abs(deltaX)
        let height = square ? side : abs(deltaY)
        return CGRect(x: anchor.x - (deltaX < 0 ? width : 0), y: anchor.y - (deltaY < 0 ? height : 0),
                      width: width, height: height)
    }

    private var liveAnnotation: ScreenshotAnnotation? {
        if case .pen = drag { return .pen(points: stroke, color: color, width: strokeWidth) }
        return annotationPreview
    }

    private func movableAnnotation(at position: CGPoint) -> Int? {
        let slop = 3 / imageScale
        return edits.annotations.indices.reversed().first { index in
            switch edits.annotations[index] {
            case .text where tool != .number:
                return edits.annotations[index].bounds.insetBy(dx: -slop, dy: -slop).contains(position)
            case let .number(_, center, _, diameter) where tool != .text:
                return hypot(position.x - center.x, position.y - center.y) <= diameter / 2
            default: return false
            }
        }
    }

    private func startText(at position: CGPoint, replacing index: Int? = nil) {
        let editor = NSTextView(frame: .zero)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.textContainerInset = .zero
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.containerSize = CGSize(width: 1_000_000, height: 1_000_000)
        editor.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.85)
        editor.insertionPointColor = .labelColor
        editor.setAccessibilityLabel("Screenshot annotation text")
        let origin: CGPoint
        if let index, case let .text(value, previousOrigin, previousColor, size) = edits.annotations[index] {
            editor.string = value
            origin = previousOrigin
            if let match = EditorColor.allCases.first(where: { $0.color == previousColor }) {
                toolbar.color = match
            }
            toolbar.fontSize = size
        } else {
            origin = CGPoint(x: max(edits.crop.minX, min(position.x, edits.crop.maxX - fontSize)),
                             y: max(edits.crop.minY, min(position.y, edits.crop.maxY - fontSize * 1.2)))
        }
        editor.delegate = self
        textInput = TextInput(index: index, origin: origin, view: editor)
        updateTextStyle()
        addSubview(editor)
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    }

    func updateTextStyle() {
        guard let input = textInput else { return }
        input.view.font = .systemFont(ofSize: fontSize, weight: .semibold)
        input.view.textColor = color
        updateTextFrame()
    }

    private func updateTextFrame() {
        guard let input = textInput else { return }
        let value = input.view.string.isEmpty ? " " : input.view.string
        let frame = ScreenshotAnnotation.text(value: value, origin: input.origin, color: color,
                                             fontSize: fontSize).bounds
        input.view.frame = NSRect(x: input.origin.x - edits.crop.minX, y: input.origin.y - edits.crop.minY,
                                  width: max(frame.width + 6, fontSize * 1.5),
                                  height: max(frame.height + 2, fontSize * 1.3))
    }

    func textDidChange(_ notification: Notification) {
        updateTextFrame()
    }

    func performTextAction(_ action: Selector) -> Bool {
        guard isTextFocused, let view = textInput?.view else { return false }
        return view.tryToPerform(action, with: nil)
    }

    func undoTextEdit(redo: Bool) {
        let manager = textInput?.view.undoManager
        if redo { manager?.redo() } else { manager?.undo() }
    }

    func commitText() {
        guard let input = textInput else { return }
        input.view.unmarkText()
        let value = input.view.string
        let annotation = ScreenshotAnnotation.text(value: value, origin: input.origin,
                                                   color: color, fontSize: fontSize)
        textInput = nil
        if window?.firstResponder === input.view { window?.makeFirstResponder(self) }
        input.view.removeFromSuperview()
        let isBlank = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let index = input.index {
            if isBlank { edits.removeAnnotation(at: index) }
            else { edits.replaceAnnotation(at: index, with: annotation) }
        } else if !isBlank {
            edits.add(annotation)
        }
        refresh()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // The canvas starts at the crop origin. The document retains original image coordinates.
        context.translateBy(x: -edits.crop.minX, y: -edits.crop.minY)
        var excluded = textInput?.index
        if annotationPreview != nil, case let .move(index, _) = drag { excluded = index }
        edits.draw(in: context, preview: liveAnnotation, excludingAnnotation: excluded)
        if let cropPreview, canApplyCrop { drawCrop(cropPreview, in: context) }
        if let annotationPreview, tool == .mosaic || tool == .blur {
            drawSelectionBorder(annotationPreview.bounds, in: context)
        }
        context.restoreGState()
    }

    private func drawSelectionBorder(_ rect: CGRect, in context: CGContext) {
        context.setLineWidth(1 / imageScale)
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.85).cgColor)
        context.stroke(rect.insetBy(dx: -1 / imageScale, dy: -1 / imageScale))
        context.setStrokeColor(NSColor.white.cgColor)
        context.stroke(rect)
    }

    private func drawCrop(_ rect: CGRect, in context: CGContext) {
        context.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        context.addRect(edits.crop)
        context.addRect(rect)
        context.fillPath(using: .evenOdd)
        drawSelectionBorder(rect, in: context)
        context.setFillColor(NSColor.white.cgColor)
        let radius = 3.5 / imageScale
        for corner in CropCorner.allCases {
            let point = corner.point(in: rect)
            let handle = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fill(handle)
        }
    }
}
