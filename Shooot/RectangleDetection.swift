import CoreGraphics
import Vision

enum RectangleDetection {
    static func rectangles(in image: CGImage, displaySize: CGSize, edges: [ScreenEdge]) -> [CGRect] {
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
            return refine(rect, using: edges)
        }
    }

    static func refine(_ rect: CGRect, using edges: [ScreenEdge]) -> CGRect {
        let tolerance = min(16, max(4, min(rect.width, rect.height) * 0.06))

        func aligned(_ position: CGFloat, axis: ScreenEdge.Axis, span: ClosedRange<CGFloat>) -> CGFloat {
            let minimumCoverage = (span.upperBound - span.lowerBound) * 0.65
            var closest = position
            var distance = tolerance
            for edge in edges where edge.axis == axis {
                let offset = abs(edge.position - position)
                guard offset <= distance else { continue }
                let overlap = min(edge.span.upperBound, span.upperBound) - max(edge.span.lowerBound, span.lowerBound)
                guard overlap >= minimumCoverage else { continue }
                closest = edge.position
                distance = offset
            }
            return closest
        }

        let x = rect.minX...rect.maxX
        let y = rect.minY...rect.maxY
        let left = aligned(rect.minX, axis: .vertical, span: y)
        let right = aligned(rect.maxX, axis: .vertical, span: y)
        let top = aligned(rect.minY, axis: .horizontal, span: x)
        let bottom = aligned(rect.maxY, axis: .horizontal, span: x)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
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
