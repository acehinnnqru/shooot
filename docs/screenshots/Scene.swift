import CoreImage
import Metal

// Render the window layers together so macOS materials and AVKit have a backdrop.
// Coordinates below are in points, measured from the top left of the sample desktop.
@MainActor
private struct Scene {
    let desktop = CAGradientLayer()

    init(size: CGSize) {
        desktop.frame = CGRect(origin: .zero, size: size)
        desktop.type = .radial
        desktop.colors = [0x97ECFF, 0xF2FCFF, 0x75D8FF, 0x496AEE, 0xA777F4].map { rgb in
            CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        desktop.locations = [0, 0.42, 0.47, 0.64, 1]
        desktop.startPoint = CGPoint(x: 0.15, y: 1.6)
        desktop.endPoint = CGPoint(x: 1.53, y: -0.87)
    }

    func add(_ image: CGImage, in frame: CGRect, radius: CGFloat = 0) {
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: frame.size)
        layer.contents = image
        layer.cornerRadius = radius
        layer.masksToBounds = true
        place(layer, at: frame.origin, shadow: radius)
    }

    func add(_ window: NSWindow, at point: CGPoint, shadow: CGFloat = 0) throws {
        guard let view = window.contentView else { throw CocoaError(.fileReadUnknown) }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let layer = view.layer else { throw CocoaError(.fileReadUnknown) }
        layer.removeFromSuperlayer()
        place(layer, at: point, shadow: shadow)
        for child in window.childWindows ?? [] {
            try add(child, at: CGPoint(x: point.x + child.frame.minX - window.frame.minX,
                                       y: point.y + window.frame.maxY - child.frame.maxY))
        }
    }

    private func place(_ layer: CALayer, at point: CGPoint, shadow: CGFloat) {
        layer.frame.origin = CGPoint(x: point.x, y: desktop.bounds.height - point.y - layer.frame.height)
        if shadow > 0 {
            // Simulate the window server's shadow without darkening the translucent interior.
            let outline = CGPath(roundedRect: layer.frame, cornerWidth: shadow, cornerHeight: shadow, transform: nil)
            let shade = CALayer()
            shade.shadowPath = outline.copy(strokingWithWidth: 7, lineCap: .round, lineJoin: .round, miterLimit: 1)
            shade.shadowOpacity = 0.34
            shade.shadowRadius = 10
            shade.shadowOffset = CGSize(width: 0, height: -5)
            desktop.addSublayer(shade)
        }
        desktop.addSublayer(layer)
    }

    func save(_ name: String, in directory: URL) throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else {
            throw CocoaError(.featureUnsupported)
        }
        let bounds = desktop.bounds.applying(CGAffineTransform(scaleX: 2, y: 2)).integral
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(bounds.width), height: Int(bounds.height), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        guard let texture = queue.device.makeTexture(descriptor: descriptor) else { throw CocoaError(.fileWriteUnknown) }
        let renderer = CARenderer(mtlTexture: texture, options: [
            kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue
        ])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let root = CALayer()
        root.frame = bounds
        desktop.setAffineTransform(CGAffineTransform(scaleX: 2, y: 2))
        desktop.frame.origin = .zero
        root.addSublayer(desktop)
        renderer.layer = root
        renderer.bounds = bounds
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(bounds)
        renderer.render()
        renderer.endFrame()
        guard let image = CIImage(mtlTexture: texture, options: [.colorSpace: space]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try CIContext(mtlCommandQueue: queue).writePNGRepresentation(
            of: image, to: directory.appending(path: "\(name).png"), format: .RGBA8, colorSpace: space)
        print("Rendered \(name).png")
    }
}
