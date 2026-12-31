import AppKit
import VisionKit

@MainActor
final class PinnedScreenshot: NSPanel {
    private let pinnedImage: PinnedImageView
    private var controls: PinControls?
    private var hideControlsTask: Task<Void, Never>?
    private var recognitionTask: Task<Void, Never>?
    private var copyTextTask: Task<Void, Never>?

    init(image: CGImage, on screen: NSScreen?, copyText: @escaping @MainActor () async -> Void) {
        let screen = screen ?? NSScreen.main
        let available = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 640)
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let naturalScale = 1 / (screen?.backingScaleFactor ?? 1)
        let scale = min(max(naturalScale, 32 / max(width, height)),
                        available.width * 0.65 / width, available.height * 0.65 / height)
        let size = NSSize(width: width * scale, height: height * scale)
        let frame = NSRect(x: available.midX - size.width / 2, y: available.midY - size.height / 2,
                           width: size.width, height: size.height)
        pinnedImage = PinnedImageView(image: image, size: size)

        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        contentView = pinnedImage
        pinnedImage.onHover = { [weak self] in self?.handleHover($0) }
        pinnedImage.onGeometryChange = { [weak self] in self?.positionControls() }
        pinnedImage.onInteraction = { [weak self] in self?.dismissOpacitySlider() }
        pinnedImage.onOpacityChange = { [weak self] in self?.controls?.setOpacity($0) }
        pinnedImage.onCopyText = { [weak self] in
            self?.copyTextTask?.cancel()
            self?.copyTextTask = Task { await copyText() }
        }
        if ImageAnalyzer.isSupported {
            recognitionTask = Task { [weak pinnedImage] in
                guard let result = try? await TextRecognition.recognize(in: image), !Task.isCancelled else { return }
                pinnedImage?.enableSelection(result)
            }
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
           pinnedImage.hasTextSelection {
            pinnedImage.copySelection()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func close() {
        recognitionTask?.cancel()
        copyTextTask?.cancel()
        hideControlsTask?.cancel()
        hideControls()
        super.close()
    }

    private func handleHover(_ inside: Bool) {
        hideControlsTask?.cancel()
        if inside {
            showControls()
        } else {
            // Keep the controls visible while the pointer crosses between the two windows.
            hideControlsTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                self?.hideControlsIfOutside()
            }
        }
    }

    private func showControls() {
        guard isVisible, controls?.isVisible != true else { return }
        if controls == nil {
            controls = PinControls(onOpacityChange: { [weak self] in self?.pinnedImage.opacity = $0 },
                                   onClose: { [weak self] in self?.close() },
                                   onHover: { [weak self] in self?.handleHover($0) },
                                   onSliderToggle: { [weak self] in self?.toggleOpacitySlider() },
                                   onSliderFinished: { [weak self] in
                                       self?.dismissOpacitySlider()
                                       self?.handleHover(false)
                                   })
        }
        guard let controls else { return }
        controls.setOpacity(pinnedImage.opacity)
        positionControls()
        addChildWindow(controls, ordered: .above)
        controls.orderFrontRegardless()
    }

    private func positionControls(animated: Bool = false) {
        guard let controls else { return }
        let buttonSize = PinControlsView.buttonsSize
        let expandedWidth = PinControlsView.expandedOpacityWidth
        let closeWidth = buttonSize.height
        let gap: CGFloat = 6
        let compactWidth = buttonSize.width - closeWidth - gap
        let minimumSliderWidth: CGFloat = 72
        let available = screen?.visibleFrame.insetBy(dx: 3, dy: 3)
            ?? frame.insetBy(dx: -expandedWidth, dy: -buttonSize.height)
        let interiorOpacityRight = frame.maxX - 16 - closeWidth - gap
        let fitsInside = frame.width >= buttonSize.width + 22 && frame.height >= buttonSize.height + 12
            && interiorOpacityRight >= available.minX + minimumSliderWidth
        let outsideY = frame.maxY + buttonSize.height <= available.maxY ? frame.maxY : frame.minY - buttonSize.height
        // Keep the full right-hand resize area clear when the buttons are over the image.
        let preferredX = frame.maxX - buttonSize.width - (fitsInside ? 16 : 0)
        let minX = available.minX + minimumSliderWidth - compactWidth
        let buttons = constrainedControls(NSRect(x: max(preferredX, minX),
                                                 y: fitsInside ? frame.maxY - buttonSize.height - 6 : outsideY,
                                                 width: buttonSize.width, height: buttonSize.height), in: available)
        let close = NSRect(x: buttons.maxX - closeWidth, y: buttons.minY,
                           width: closeWidth, height: buttonSize.height)
        let opacityRight = close.minX - gap
        let opacityWidth = controls.isSliderExpanded ? min(expandedWidth, opacityRight - available.minX) : compactWidth
        let opacity = NSRect(x: opacityRight - opacityWidth, y: buttons.minY,
                             width: opacityWidth, height: buttonSize.height)
        controls.position(opacity: opacity, close: close, animated: animated)
    }

    private func constrainedControls(_ rect: NSRect, in available: NSRect) -> NSRect {
        NSRect(x: min(max(rect.minX, available.minX), available.maxX - rect.width),
               y: min(max(rect.minY, available.minY), available.maxY - rect.height),
               width: rect.width, height: rect.height)
    }

    private func toggleOpacitySlider() {
        guard let controls else { return }
        controls.isSliderExpanded.toggle()
        positionControls(animated: true)
    }

    private func dismissOpacitySlider() {
        guard let controls, controls.isSliderExpanded else { return }
        controls.isSliderExpanded = false
        positionControls(animated: true)
    }

    private func hideControlsIfOutside() {
        guard let controls, !controls.isAdjustingOpacity else { return }
        let pointer = NSEvent.mouseLocation
        if !frame.contains(pointer), !controls.frame.contains(pointer) { hideControls() }
    }

    private func hideControls() {
        guard let controls, controls.parent === self else { return }
        controls.isSliderExpanded = false
        removeChildWindow(controls)
        controls.orderOut(nil)
        positionControls()
    }
}

private final class PinnedImageView: NSView {
    private let image: NSImage
    private var recognition: TextRecognition?
    private var textOverlay: ImageAnalysisOverlayView?
    private var tracking: NSTrackingArea?
    private var resize: ResizeDrag?
    var onHover: ((Bool) -> Void)?
    var onGeometryChange: (() -> Void)?
    var onInteraction: (() -> Void)?
    var onOpacityChange: ((Int) -> Void)?
    var onCopyText: (() -> Void)?
    var opacity = 100 {
        didSet {
            guard opacity != oldValue else { return }
            needsDisplay = true
            onOpacityChange?(opacity)
        }
    }

    init(image: CGImage, size: NSSize) {
        self.image = NSImage(cgImage: image, size: .zero)
        super.init(frame: NSRect(origin: .zero, size: size))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Pinned screenshot")
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: CGFloat(opacity) / 100)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func enableSelection(_ result: TextRecognition) {
        recognition = result
        textOverlay = result.installOverlay(in: self)
    }

    var hasTextSelection: Bool { textOverlay?.hasActiveTextSelection == true }

    @objc func copySelection() {
        guard let recognition, let text = textOverlay?.selectedText, !text.isEmpty else { return }
        do { try recognition.copy(selection: text) } catch { NSSound.beep() }
    }

    // Live Text accepts hits across its entire frame. Keep the rest of the pin draggable.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        let event = window?.currentEvent
        let local = convert(point, from: superview)
        guard event?.type != .rightMouseDown, corner(at: local) == nil,
              canSelectText(at: local, modifiers: event?.modifierFlags ?? []) else { return self }
        return hit
    }

    private func canSelectText(at point: NSPoint, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let textOverlay, modifiers.intersection([.option, .control]).isEmpty else { return false }
        return textOverlay.hasText(at: textOverlay.convert(point, from: self))
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            NSMenu.popUpContextMenu(pinMenu(), with: event, for: self)
            return
        }
        guard let window else { return }
        onInteraction?()
        let point = convert(event.locationInWindow, from: nil)
        if let corner = corner(at: point) {
            resize = ResizeDrag(corner: corner, frame: window.frame, pointer: NSEvent.mouseLocation,
                                available: window.screen?.visibleFrame)
        } else if canSelectText(at: point, modifiers: event.modifierFlags) {
            // VisionKit's pan gesture can forward the initial press to the image.
            window.makeKey()
        } else {
            textOverlay?.resetSelection()
            window.performDrag(with: event)
            onGeometryChange?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let resize else { return }
        resize.corner.cursor.set()
        window?.setFrame(resize.frame(for: NSEvent.mouseLocation), display: true)
        onGeometryChange?()
    }

    override func mouseUp(with event: NSEvent) {
        resize = nil
        updateCursor(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways,
                                                       .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(with: event)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        if resize == nil { NSCursor.arrow.set() }
        onHover?(false)
    }

    override func menu(for event: NSEvent) -> NSMenu? { pinMenu() }

    override func accessibilityPerformShowMenu() -> Bool {
        pinMenu().popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
    }

    private func corner(at point: NSPoint) -> ResizeCorner? {
        ResizeCorner.allCases.first { $0.hitArea(in: bounds).contains(point) }
    }

    private func updateCursor(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let corner = corner(at: point) {
            corner.cursor.set()
        } else if canSelectText(at: point, modifiers: event.modifierFlags) {
            NSCursor.iBeam.set()
        } else {
            (bounds.contains(point) ? NSCursor.openHand : .arrow).set()
        }
    }

    private func pinMenu() -> NSMenu {
        let menu = NSMenu()
        if hasTextSelection {
            let selection = menu.addItem(withTitle: "Copy Selection", action: #selector(copySelection), keyEquivalent: "c")
            selection.target = self
        }
        let copy = menu.addItem(withTitle: "Copy Text", action: #selector(copyText), keyEquivalent: "")
        copy.target = self
        menu.addItem(.separator())
        let opacityItem = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let levels = NSMenu()
        for value in [100, 80, 60, 40, 20] {
            let item = NSMenuItem(title: "\(value)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = value
            item.state = opacity == value ? .on : .off
            levels.addItem(item)
        }
        opacityItem.submenu = levels
        menu.addItem(opacityItem)
        menu.addItem(.separator())
        let close = NSMenuItem(title: "Close Pin", action: #selector(closePin), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        return menu
    }

    @objc private func copyText() { onCopyText?() }

    @objc private func setOpacity(_ sender: NSMenuItem) {
        opacity = sender.tag
    }

    @objc private func closePin() { window?.close() }
}

private final class PinControls: NSPanel {
    private let bar: PinControlsView
    private var layoutRevision = 0
    var isSliderExpanded = false

    init(onOpacityChange: @escaping (Int) -> Void, onClose: @escaping () -> Void,
         onHover: @escaping (Bool) -> Void, onSliderToggle: @escaping () -> Void,
         onSliderFinished: @escaping () -> Void) {
        bar = PinControlsView(onOpacityChange: onOpacityChange, onClose: onClose, onHover: onHover,
                              onSliderToggle: onSliderToggle, onSliderFinished: onSliderFinished)
        super.init(contentRect: bar.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
        contentView = bar
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    var isAdjustingOpacity: Bool { bar.slider.isTracking }

    func setOpacity(_ value: Int) { bar.setOpacity(value) }

    func position(opacity: NSRect, close: NSRect, animated: Bool) {
        layoutRevision += 1
        let revision = layoutRevision
        let destination = opacity.union(close).insetBy(dx: -2, dy: -2)
        let shouldAnimate = animated && isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard shouldAnimate else {
            applyLayout(opacity: opacity, close: close, in: destination)
            return
        }

        let start = bar.displayedOpacityFrame.offsetBy(dx: frame.minX, dy: frame.minY)
        // Give the glass room to animate while keeping the close button's screen position fixed.
        let animationFrame = destination.union(frame)
        if frame != animationFrame { setFrame(animationFrame, display: false) }
        bar.layoutControls(opacity: opacity.offsetBy(dx: -animationFrame.minX, dy: -animationFrame.minY),
                           close: close.offsetBy(dx: -animationFrame.minX, dy: -animationFrame.minY),
                           expanded: isSliderExpanded,
                           from: start.offsetBy(dx: -animationFrame.minX, dy: -animationFrame.minY)) { [weak self] in
            guard let self, layoutRevision == revision else { return }
            applyLayout(opacity: opacity, close: close, in: destination)
        }
    }

    private func applyLayout(opacity: NSRect, close: NSRect, in bounds: NSRect) {
        if frame != bounds { setFrame(bounds, display: false) }
        bar.layoutControls(opacity: opacity.offsetBy(dx: -bounds.minX, dy: -bounds.minY),
                           close: close.offsetBy(dx: -bounds.minX, dy: -bounds.minY), expanded: isSliderExpanded)
    }
}

private final class PinControlsView: NSView {
    static let buttonsSize = NSSize(width: 82, height: 28)
    static let expandedOpacityWidth: CGFloat = 118

    private struct OpacityTransition {
        let startTime: CFTimeInterval
        let startFrame: NSRect
        let endFrame: NSRect
        let startProgress: CGFloat
        let endProgress: CGFloat
        let completion: (() -> Void)?
    }

    let slider = PinOpacitySlider(value: 100, minValue: 20, maxValue: 100, target: nil, action: nil)
    private let percentage = NSButton(title: "100%", target: nil, action: nil)
    private let close = NSButton(title: "", target: nil, action: nil)
    private let opacityContent = NSView()
    private lazy var opacitySurface = Self.glassSurface(around: opacityContent, cornerRadius: Self.buttonsSize.height / 2)
    private lazy var closeSurface = Self.glassSurface(around: close, cornerRadius: Self.buttonsSize.height / 2)
    private let onOpacityChange: (Int) -> Void
    private let onClose: () -> Void
    private let onHover: (Bool) -> Void
    private let onSliderToggle: () -> Void
    private var tracking: NSTrackingArea?
    private var opacityProgress: CGFloat = 0
    private var transition: OpacityTransition?
    private var animationDisplayLink: CADisplayLink?

    init(onOpacityChange: @escaping (Int) -> Void, onClose: @escaping () -> Void,
         onHover: @escaping (Bool) -> Void, onSliderToggle: @escaping () -> Void,
         onSliderFinished: @escaping () -> Void) {
        self.onOpacityChange = onOpacityChange
        self.onClose = onClose
        self.onHover = onHover
        self.onSliderToggle = onSliderToggle
        super.init(frame: NSRect(origin: .zero, size: Self.buttonsSize))
        wantsLayer = true

        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slideOpacity)
        slider.toolTip = "Opacity"
        slider.setAccessibilityLabel("Pin opacity")
        slider.didFinishTracking = onSliderFinished

        percentage.target = self
        percentage.action = #selector(toggleSlider)
        percentage.isBordered = false
        percentage.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        percentage.toolTip = "Adjust Pin Opacity"
        opacityContent.addSubview(percentage)
        opacityContent.addSubview(slider)

        close.target = self
        close.action = #selector(closePin)
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(
            .init(pointSize: 11, weight: .semibold)
        )
        close.imagePosition = .imageOnly
        close.isBordered = false
        close.toolTip = "Close Pin"
        close.setAccessibilityLabel("Close Pin")

        addSubview(opacitySurface)
        addSubview(closeSurface)
        setOpacity(100)
        let height = Self.buttonsSize.height
        let closeFrame = NSRect(x: Self.buttonsSize.width - height, y: 0, width: height, height: height)
        let opacityFrame = NSRect(x: 0, y: 0, width: closeFrame.minX - 6, height: height)
        layoutControls(opacity: opacityFrame, close: closeFrame, expanded: false)
    }

    required init?(coder: NSCoder) { nil }

    func setOpacity(_ value: Int) {
        slider.integerValue = value
        percentage.title = "\(value)%"
        percentage.setAccessibilityLabel("Pin opacity \(value) percent")
    }

    var displayedOpacityFrame: NSRect { opacitySurface.frame }

    func layoutControls(opacity: NSRect, close closeFrame: NSRect, expanded: Bool,
                        from start: NSRect? = nil, completion: (() -> Void)? = nil) {
        stopOpacityTransition()
        closeSurface.frame = closeFrame
        close.frame = closeSurface.bounds
        percentage.setAccessibilityExpanded(expanded)
        percentage.isEnabled = !expanded
        slider.isEnabled = expanded

        let endProgress: CGFloat = expanded ? 1 : 0
        if let start, start != opacity || opacityProgress != endProgress {
            transition = OpacityTransition(startTime: CACurrentMediaTime(), startFrame: start, endFrame: opacity,
                                           startProgress: opacityProgress, endProgress: endProgress,
                                           completion: completion)
            renderOpacity(frame: start, progress: opacityProgress)
            let link = displayLink(target: self, selector: #selector(animateOpacity(_:)))
            animationDisplayLink = link
            link.add(to: .main, forMode: .common)
        } else {
            renderOpacity(frame: opacity, progress: endProgress)
            completion?()
        }
    }

    @objc private func animateOpacity(_ link: CADisplayLink) {
        guard let transition else { return }
        let elapsed = link.targetTimestamp - transition.startTime
        let fraction = smoothStep(CGFloat(elapsed / 0.25))
        let start = transition.startFrame
        let end = transition.endFrame
        let frame = NSRect(x: start.minX + (end.minX - start.minX) * fraction,
                           y: start.minY + (end.minY - start.minY) * fraction,
                           width: start.width + (end.width - start.width) * fraction,
                           height: start.height + (end.height - start.height) * fraction)
        let progress = transition.startProgress + (transition.endProgress - transition.startProgress) * fraction
        renderOpacity(frame: frame, progress: progress)
        guard fraction >= 1 else { return }
        stopOpacityTransition()
        transition.completion?()
    }

    private func stopOpacityTransition() {
        animationDisplayLink?.invalidate()
        animationDisplayLink = nil
        transition = nil
    }

    private func renderOpacity(frame: NSRect, progress: CGFloat) {
        opacityProgress = progress
        opacitySurface.frame = frame
        let bounds = NSRect(origin: .zero, size: frame.size)
        let labelWidth = Self.buttonsSize.width - Self.buttonsSize.height - 6
        opacityContent.frame = bounds
        percentage.frame = NSRect(x: bounds.maxX - labelWidth, y: 0, width: labelWidth, height: bounds.height)
        slider.frame = bounds.insetBy(dx: 10, dy: 4)
        // Fade the label out before revealing the track so the two never compete for the same space.
        let labelAlpha = 1 - smoothStep(progress / 0.38)
        let sliderAlpha = smoothStep((progress - 0.40) / 0.60)
        percentage.alphaValue = labelAlpha
        percentage.isHidden = labelAlpha == 0
        slider.alphaValue = sliderAlpha
        slider.isHidden = sliderAlpha == 0
    }

    private func smoothStep(_ value: CGFloat) -> CGFloat {
        let fraction = min(1, max(0, value))
        return fraction * fraction * (3 - 2 * fraction)
    }

    private static func glassSurface(around content: NSView, cornerRadius: CGFloat) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.addSubview(content)
        return effect
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        onHover(true)
    }

    override func mouseExited(with event: NSEvent) { onHover(false) }

    @objc private func slideOpacity() { onOpacityChange(slider.integerValue) }
    @objc private func toggleSlider() { onSliderToggle() }
    @objc private func closePin() { onClose() }
}

private final class PinOpacitySlider: NSSlider {
    private(set) var isTracking = false
    var didFinishTracking: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        isTracking = true
        defer {
            isTracking = false
            didFinishTracking?()
        }
        super.mouseDown(with: event)
    }
}

private enum ResizeCorner: CaseIterable {
    case bottomLeft, bottomRight, topLeft, topRight

    var isLeft: Bool { self == .bottomLeft || self == .topLeft }
    var isBottom: Bool { self == .bottomLeft || self == .bottomRight }

    @MainActor var cursor: NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition
            switch self {
            case .bottomLeft: position = .bottomLeft
            case .bottomRight: position = .bottomRight
            case .topLeft: position = .topLeft
            case .topRight: position = .topRight
            }
            return .frameResize(position: position, directions: .all)
        }
        return .crosshair
    }

    func hitArea(in bounds: NSRect) -> NSRect {
        let width = min(14, bounds.width / 3)
        let height = min(14, bounds.height / 3)
        return NSRect(x: isLeft ? bounds.minX : bounds.maxX - width,
                      y: isBottom ? bounds.minY : bounds.maxY - height, width: width, height: height)
    }
}

private struct ResizeDrag {
    let corner: ResizeCorner
    let frame: NSRect
    let pointer: NSPoint
    let available: NSRect?

    func frame(for position: NSPoint) -> NSRect {
        let dx = frame.width * (corner.isLeft ? -1 : 1)
        let dy = frame.height * (corner.isBottom ? -1 : 1)
        let deltaX = position.x - pointer.x
        let deltaY = position.y - pointer.y
        // Project the drag onto the image diagonal so the opposite corner stays fixed.
        let projectedScale = 1 + (dx * deltaX + dy * deltaY) / (dx * dx + dy * dy)
        let minimumScale = min(1, 32 / max(frame.width, frame.height))
        let maximumScale = available.map { max(1, min($0.width / frame.width, $0.height / frame.height)) } ?? 8
        let scale = min(maximumScale, max(minimumScale, projectedScale))
        let width = frame.width * scale
        let height = frame.height * scale
        return NSRect(x: corner.isLeft ? frame.maxX - width : frame.minX,
                      y: corner.isBottom ? frame.maxY - height : frame.minY,
                      width: width, height: height)
    }
}
