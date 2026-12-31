import AppKit
import CoreImage

enum ScreenshotAnnotation: Equatable {
    case pen(points: [CGPoint], color: NSColor, width: CGFloat)
    case rectangle(rect: CGRect, color: NSColor, width: CGFloat)
    case ellipse(rect: CGRect, color: NSColor, width: CGFloat)
    case arrow(start: CGPoint, end: CGPoint, color: NSColor, width: CGFloat)
    case number(value: Int, center: CGPoint, color: NSColor, diameter: CGFloat)
    case text(value: String, origin: CGPoint, color: NSColor, fontSize: CGFloat)
    case mosaic(rect: CGRect, blockSize: CGFloat)
    case blur(rect: CGRect, radius: CGFloat)

    var bounds: CGRect {
        switch self {
        case let .pen(points, _, width):
            let rect = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            return rect.insetBy(dx: -width / 2, dy: -width / 2)
        case let .rectangle(rect, _, width), let .ellipse(rect, _, width):
            return rect.insetBy(dx: -width / 2, dy: -width / 2)
        case let .arrow(start, end, _, width):
            return Self.arrowPath(from: start, to: end, width: width).boundingBoxOfPath
        case let .number(_, center, _, diameter):
            return CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                          width: diameter, height: diameter)
        case let .text(value, origin, color, fontSize):
            return TextLayout(value, color: color, fontSize: fontSize).bounds.offsetBy(dx: origin.x, dy: origin.y)
        case let .mosaic(rect, _), let .blur(rect, _):
            return rect.standardized.integral
        }
    }

    fileprivate func draw(in context: CGContext, filteredImage: CGImage?) {
        switch self {
        case let .pen(points, color, width):
            guard let first = points.first else { return }
            if points.count == 1 {
                context.setFillColor(color.cgColor)
                context.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2,
                                               width: width, height: width))
            } else {
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(width)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.beginPath()
                context.addLines(between: points)
                context.strokePath()
            }
        case let .rectangle(rect, color, width):
            context.setStrokeColor(color.cgColor)
            context.setLineJoin(.miter)
            context.stroke(rect, width: width)
        case let .ellipse(rect, color, width):
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.strokeEllipse(in: rect)
        case let .arrow(start, end, color, width):
            context.setFillColor(color.cgColor)
            context.addPath(Self.arrowPath(from: start, to: end, width: width))
            context.fillPath()
        case let .number(value, center, color, diameter):
            guard diameter > 0 else { return }
            let lightFill = (color.usingColorSpace(.genericGray)?.whiteComponent ?? 0) > 0.6
            let ink: NSColor = lightFill ? .black : .white
            let border = diameter * 0.05
            context.setFillColor(ink.cgColor)
            context.fillEllipse(in: bounds)
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: bounds.insetBy(dx: border, dy: border))

            let label = NSAttributedString(string: String(value), attributes: [
                .font: NSFont.systemFont(ofSize: diameter * 0.58, weight: .bold),
                .foregroundColor: ink
            ])
            let line = CTLineCreateWithAttributedString(label)
            let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let scale = min(1, diameter * 0.72 / glyphs.width)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: scale, y: -scale)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -glyphs.midX, y: -glyphs.midY)
            CTLineDraw(line, context)
            context.restoreGState()
        case let .text(value, origin, color, fontSize):
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            TextLayout(value, color: color, fontSize: fontSize).draw(at: origin)
        case .mosaic, .blur:
            guard let filteredImage else {
                // Never reveal the unfiltered region if the preview cannot be rendered.
                context.setFillColor(NSColor.black.cgColor)
                context.fill(bounds)
                return
            }
            context.saveGState()
            context.setBlendMode(.copy)
            if case .mosaic = self { context.interpolationQuality = .none }
            context.translateBy(x: bounds.minX, y: bounds.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(filteredImage, in: CGRect(origin: .zero, size: bounds.size))
            context.restoreGState()
        }
    }

    private static func arrowPath(from start: CGPoint, to end: CGPoint, width: CGFloat) -> CGPath {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        let path = CGMutablePath()
        guard length > 0, width > 0 else { return path }

        // Build along the x-axis, scaling down both shaft and head for short arrows.
        let transform = CGAffineTransform(translationX: start.x, y: start.y).rotated(by: atan2(dy, dx))
        let radius = min(width / 2, length * 0.12)
        let head = min(max(8, width * 4), length * 0.7)
        let neck = length - head * 0.8
        path.addLines(between: [
            CGPoint(x: radius, y: -radius), CGPoint(x: neck, y: -radius),
            CGPoint(x: length - head, y: -head * 0.45), CGPoint(x: length, y: 0),
            CGPoint(x: length - head, y: head * 0.45),
            CGPoint(x: neck, y: radius), CGPoint(x: radius, y: radius)
        ], transform: transform)
        path.addArc(center: CGPoint(x: radius, y: 0), radius: radius, startAngle: .pi / 2,
                    endAngle: 1.5 * .pi, clockwise: false, transform: transform)
        path.closeSubpath()
        return path
    }

    private struct TextLayout {
        let storage: NSTextStorage
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                    height: CGFloat.greatestFiniteMagnitude))

        init(_ value: String, color: NSColor, fontSize: CGFloat) {
            storage = NSTextStorage(string: value, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: color
            ])
            container.lineFragmentPadding = 0
            storage.addLayoutManager(manager)
            manager.addTextContainer(container)
        }

        var bounds: CGRect {
            manager.ensureLayout(for: container)
            return manager.usedRect(for: container).integral
        }

        func draw(at origin: CGPoint) {
            manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: origin)
        }
    }
}

@MainActor
final class ScreenshotEdits {
    private struct Revision {
        var crop: CGRect
        var annotations: [ScreenshotAnnotation] = []
    }

    let image: CGImage
    private let imageBounds: CGRect
    private var revisions: [Revision]
    private var revisionIndex = 0 {
        didSet { onChange?() }
    }
    var onChange: (() -> Void)?
    private static let filterContext = CIContext()
    // Keep rendered regions out of undo history. Each depends only on the layers through its index.
    private var cachedEffects: [Int: CGImage] = [:]

    var crop: CGRect { revisions[revisionIndex].crop }
    var annotations: [ScreenshotAnnotation] { revisions[revisionIndex].annotations }
    var canUndo: Bool { revisionIndex > 0 }
    var canRedo: Bool { revisionIndex < revisions.count - 1 }
    var isDirty: Bool { canUndo }
    var nextNumber: Int {
        annotations.reduce(1) { next, annotation in
            if case let .number(value, _, _, _) = annotation { return max(next, value + 1) }
            return next
        }
    }

    init(image: CGImage) {
        self.image = image
        imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        revisions = [Revision(crop: imageBounds)]
    }

    @discardableResult
    func applyCrop(_ rect: CGRect) -> Bool {
        let selection = rect.standardized.integral.intersection(crop)
        guard !selection.isEmpty, selection != crop else { return false }
        var revision = revisions[revisionIndex]
        revision.crop = selection
        commit(revision)
        return true
    }

    func add(_ annotation: ScreenshotAnnotation) {
        var revision = revisions[revisionIndex]
        revision.annotations.append(annotation)
        commit(revision)
    }

    func replaceAnnotation(at index: Int, with annotation: ScreenshotAnnotation) {
        var revision = revisions[revisionIndex]
        guard revision.annotations.indices.contains(index), revision.annotations[index] != annotation else { return }
        revision.annotations[index] = annotation
        cachedEffects = cachedEffects.filter { $0.key < index }
        commit(revision)
    }

    func removeAnnotation(at index: Int) {
        var revision = revisions[revisionIndex]
        guard revision.annotations.indices.contains(index) else { return }
        revision.annotations.remove(at: index)
        cachedEffects = cachedEffects.filter { $0.key < index }
        commit(revision)
    }

    func undo() {
        guard canUndo else { return }
        revisionIndex -= 1
        cachedEffects.removeAll()
    }

    func redo() {
        guard canRedo else { return }
        revisionIndex += 1
        cachedEffects.removeAll()
    }

    private func commit(_ revision: Revision) {
        revisions.removeSubrange((revisionIndex + 1)..<revisions.count)
        revisions.append(revision)
        revisionIndex += 1
    }

    // Geometry stays in top-left coordinates relative to the original image.
    @discardableResult
    func draw(in context: CGContext, preview: ScreenshotAnnotation? = nil, excludingAnnotation: Int? = nil) -> Bool {
        var layers = annotations
        var effects = cachedEffects
        if let index = excludingAnnotation {
            effects = effects.filter { $0.key < index }
            if let preview { layers[index] = preview }
            else { layers.remove(at: index) }
        } else if let preview {
            layers.append(preview)
        }

        // Each effect samples the preceding layers at full resolution, independent of canvas zoom.
        var complete = true
        for (index, layer) in layers.enumerated() where effects[index] == nil {
            switch layer {
            case .mosaic, .blur:
                let source = snapshot(in: layer.bounds, layers: layers[..<index], effects: effects)
                guard let source, let result = filter(source, with: layer) else {
                    complete = false
                    continue
                }
                effects[index] = result
                if complete, index < (excludingAnnotation ?? annotations.count) { cachedEffects[index] = result }
            default: break
            }
        }

        context.saveGState()
        context.clip(to: crop)
        paint(in: context, layers: layers[...], effects: effects)
        context.restoreGState()
        return complete
    }

    private func paint(in context: CGContext, layers: ArraySlice<ScreenshotAnnotation>, effects: [Int: CGImage]) {
        context.saveGState()
        context.translateBy(x: 0, y: imageBounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: imageBounds)
        context.restoreGState()

        for (index, layer) in layers.enumerated() {
            layer.draw(in: context, filteredImage: effects[index])
        }
    }

    private func snapshot(in rect: CGRect, layers: ArraySlice<ScreenshotAnnotation>, effects: [Int: CGImage]) -> CGImage? {
        if layers.isEmpty { return image.cropping(to: rect) }
        guard let context = makeCanvas(for: rect) else { return nil }
        paint(in: context, layers: layers, effects: effects)
        return context.makeImage()
    }

    private func filter(_ source: CGImage, with annotation: ScreenshotAnnotation) -> CGImage? {
        switch annotation {
        case let .mosaic(_, blockSize):
            guard blockSize >= 1 else { return nil }
            // Average the region down to one sample per block. Draw it back without interpolation.
            let size = CGSize(width: max(1, (CGFloat(source.width) / blockSize).rounded()),
                              height: max(1, (CGFloat(source.height) / blockSize).rounded()))
            guard let context = makeBitmap(size: size) else { return nil }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(origin: .zero, size: size))
            return context.makeImage()
        case let .blur(_, radius):
            let input = CIImage(cgImage: source)
            let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius)
            return Self.filterContext.createCGImage(output, from: input.extent, format: .RGBA8,
                                                    colorSpace: rgbColorSpace)
        default: return nil
        }
    }

    func render() -> CGImage? {
        if annotations.isEmpty {
            return crop == imageBounds ? image : image.cropping(to: crop)
        }

        guard let context = makeCanvas(for: crop), draw(in: context) else { return nil }
        return context.makeImage()
    }

    private func makeCanvas(for rect: CGRect) -> CGContext? {
        guard let context = makeBitmap(size: rect.size) else { return nil }
        context.translateBy(x: -rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        return context
    }

    private var rgbColorSpace: CGColorSpace? {
        image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
    }

    private func makeBitmap(size: CGSize) -> CGContext? {
        func bitmap(in space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = bitmap(in: rgbColorSpace ?? sRGB) ?? bitmap(in: sRGB) else { return nil }
        context.clear(CGRect(origin: .zero, size: size))
        return context
    }
}
