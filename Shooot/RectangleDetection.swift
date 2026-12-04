import CoreGraphics
import Vision

enum RectangleDetection {
    static func rectangles(in image: CGImage, displaySize: CGSize) -> [CGRect] {
        guard displaySize.width > 0, displaySize.height > 0, !Task.isCancelled else { return [] }

        let request = VNDetectRectanglesRequest()
        request.minimumConfidence = 0.75
        request.minimumSize = 0.035
        request.minimumAspectRatio = 0.16
        request.maximumAspectRatio = 1
        request.quadratureTolerance = 10
        request.maximumObservations = 32

        let handler = VNImageRequestHandler(cgImage: downsample(image), options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        guard !Task.isCancelled else { return [] }

        let bounds = CGRect(origin: .zero, size: displaySize)
        return (request.results ?? []).compactMap { observation in
            let box = observation.boundingBox
            // Vision uses normalized coordinates measured from the bottom-left corner.
            let rect = CGRect(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height,
                              width: box.width * bounds.width, height: box.height * bounds.height)
                .intersection(bounds)
            guard rect.width >= 44, rect.height >= 36,
                  rect.width * rect.height < bounds.width * bounds.height * 0.9 else { return nil }

            let tolerance = max(2, min(9, min(rect.width, rect.height) * 0.04))
            let topSkew = abs(observation.topLeft.y - observation.topRight.y) * bounds.height
            let bottomSkew = abs(observation.bottomLeft.y - observation.bottomRight.y) * bounds.height
            let leftSkew = abs(observation.topLeft.x - observation.bottomLeft.x) * bounds.width
            let rightSkew = abs(observation.topRight.x - observation.bottomRight.x) * bounds.width
            guard max(topSkew, bottomSkew, leftSkew, rightSkew) <= tolerance else { return nil }
            return rect
        }
    }

    private static func downsample(_ image: CGImage) -> CGImage {
        let longestEdge = max(image.width, image.height)
        guard longestEdge > 1_536 else { return image }
        let scale = 1_536 / CGFloat(longestEdge)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}
