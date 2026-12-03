import AppKit

enum ScreenshotAnnotation: Equatable {
    case pen(points: [CGPoint], color: NSColor, width: CGFloat)
    case rectangle(rect: CGRect, color: NSColor, width: CGFloat)
    case ellipse(rect: CGRect, color: NSColor, width: CGFloat)
    case text(value: String, origin: CGPoint, color: NSColor, fontSize: CGFloat)

    var bounds: CGRect {
        switch self {
        case let .pen(points, _, width):
            let rect = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            return rect.insetBy(dx: -width / 2, dy: -width / 2)
        case let .rectangle(rect, _, width), let .ellipse(rect, _, width):
            return rect.insetBy(dx: -width / 2, dy: -width / 2)
        case let .text(value, origin, color, fontSize):
            return TextLayout(value, color: color, fontSize: fontSize).bounds.offsetBy(dx: origin.x, dy: origin.y)
        }
    }

    fileprivate func draw(in context: CGContext) {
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
        case let .text(value, origin, color, fontSize):
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            TextLayout(value, color: color, fontSize: fontSize).draw(at: origin)
        }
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
    private var revisionIndex = 0

    var crop: CGRect { revisions[revisionIndex].crop }
    var annotations: [ScreenshotAnnotation] { revisions[revisionIndex].annotations }
    var canUndo: Bool { revisionIndex > 0 }
    var canRedo: Bool { revisionIndex < revisions.count - 1 }
    var isDirty: Bool { canUndo }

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
        commit(revision)
    }

    func removeAnnotation(at index: Int) {
        var revision = revisions[revisionIndex]
        guard revision.annotations.indices.contains(index) else { return }
        revision.annotations.remove(at: index)
        commit(revision)
    }

    func undo() {
        if canUndo { revisionIndex -= 1 }
    }

    func redo() {
        if canRedo { revisionIndex += 1 }
    }

    private func commit(_ revision: Revision) {
        revisions.removeSubrange((revisionIndex + 1)..<revisions.count)
        revisions.append(revision)
        revisionIndex += 1
    }

    // Geometry stays in top-left coordinates relative to the original image.
    func draw(in context: CGContext, preview: ScreenshotAnnotation? = nil, excludingAnnotation: Int? = nil) {
        context.saveGState()
        context.clip(to: crop)
        context.saveGState()
        context.translateBy(x: 0, y: imageBounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: imageBounds)
        context.restoreGState()

        for (index, annotation) in annotations.enumerated() where index != excludingAnnotation {
            annotation.draw(in: context)
        }
        preview?.draw(in: context)
        context.restoreGState()
    }

    func render() -> CGImage? {
        if annotations.isEmpty {
            return crop == imageBounds ? image : image.cropping(to: crop)
        }

        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = makeBitmap(in: colorSpace ?? sRGB) ?? makeBitmap(in: sRGB) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.translateBy(x: -crop.minX, y: crop.maxY)
        context.scaleBy(x: 1, y: -1)
        draw(in: context)
        return context.makeImage()
    }

    private func makeBitmap(in colorSpace: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: Int(crop.width), height: Int(crop.height), bitsPerComponent: 8,
                  bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
