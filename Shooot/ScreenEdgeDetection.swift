import Accelerate
import CoreGraphics
import Darwin

struct ScreenEdge: Equatable, Sendable {
    enum Axis: Sendable { case horizontal, vertical }

    let axis: Axis
    let position: CGFloat
    let span: ClosedRange<CGFloat>
}

enum ScreenEdgeDetection {
    private struct Run {
        let position: Int
        let span: Range<Int>
        let score: CGFloat
    }

    static func edges(in image: CGImage, displaySize: CGSize) -> [ScreenEdge] {
        guard displaySize.width.isFinite, displaySize.height.isFinite,
              displaySize.width > 0, displaySize.height > 0, !Task.isCancelled else { return [] }

        // Bound the pixels scanned while retaining contrast at one-pixel UI edges.
        let scale = min(1, 1_536 / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let bytesPerRow = (width + 15) & ~15
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return [] }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let scaleX = displaySize.width / CGFloat(width)
        let scaleY = displaySize.height / CGFloat(height)
        return withExtendedLifetime(context) {
            let horizontal = runs(in: pixels, lineCount: height, lineLength: width,
                                  lineStride: bytesPerRow, sampleStride: 1, pointsPerSample: scaleX)
            var source = vImage_Buffer(data: data, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: bytesPerRow)
            let vertical = verticalRuns(in: &source, pointsPerSample: scaleY)
            return edges(from: horizontal, axis: .horizontal, positionScale: scaleY, spanScale: scaleX)
                + edges(from: vertical, axis: .vertical, positionScale: scaleX, spanScale: scaleY)
        }
    }

    private static func verticalRuns(in source: inout vImage_Buffer, pointsPerSample: CGFloat) -> [Run] {
        let width = Int(source.width)
        let height = Int(source.height)
        if var rotated = try? vImage_Buffer(width: height, height: width, bitsPerPixel: 8) {
            defer { rotated.free() }
            let status = vImageRotate90_Planar8(&source, &rotated, UInt8(kRotate90DegreesCounterClockwise),
                                               0, vImage_Flags(kvImageNoFlags))
            if status == kvImageNoError {
                // Each original column is now a contiguous row with samples still ordered top to bottom.
                return runs(in: rotated.data.assumingMemoryBound(to: UInt8.self), lineCount: width,
                            lineLength: height, lineStride: rotated.rowBytes, sampleStride: 1,
                            pointsPerSample: pointsPerSample, reverseLines: true)
            }
        }
        return runs(in: source.data.assumingMemoryBound(to: UInt8.self), lineCount: width,
                    lineLength: height, lineStride: 1, sampleStride: source.rowBytes,
                    pointsPerSample: pointsPerSample)
    }

    private static func runs(in pixels: UnsafePointer<UInt8>, lineCount: Int, lineLength: Int,
                             lineStride: Int, sampleStride: Int, pointsPerSample: CGFloat,
                             reverseLines: Bool = false) -> [Run] {
        // Ignore fragments shorter than ordinary dividers, even when the contrast is high.
        let minimumLength = max(10, Int(min(CGFloat(lineLength + 1), (38 / pointsPerSample).rounded(.up))))
        guard lineCount > 1, lineLength >= minimumLength else { return [] }
        var candidates: [Run] = []

        for line in 1..<lineCount {
            guard !Task.isCancelled else { return [] }
            let row = reverseLines ? lineCount - line : line
            let previous = pixels.advanced(by: (row - 1) * lineStride)
            let current = previous.advanced(by: lineStride)
            if sampleStride == 1, memcmp(previous, current, lineLength) == 0 { continue }
            var start = 0
            var end = 0
            var support = 0
            var signedContrast = 0

            func appendRun() {
                let length = end - start
                guard length >= minimumLength, support * 5 >= length * 4 else { return }
                // A true edge is predominantly a transition in the same direction.
                let averageContrast = CGFloat(abs(signedContrast)) / CGFloat(length)
                guard averageContrast >= 3.5 else { return }
                let score = min(averageContrast, 32) * CGFloat(length).squareRoot()
                candidates.append(Run(position: line, span: start..<end, score: score))
            }

            var blockStart = 0
            while blockStart < lineLength {
                let blockEnd = min(blockStart + 32, lineLength)
                // Equal blocks contain only zero contrasts. A gap of two samples ends a run.
                if sampleStride == 1, memcmp(previous + blockStart, current + blockStart, blockEnd - blockStart) == 0 {
                    if support > 0, blockEnd > end + 1 {
                        appendRun()
                        support = 0
                        signedContrast = 0
                    }
                } else {
                    for sample in blockStart..<blockEnd {
                        let offset = sample * sampleStride
                        let contrast = Int(current[offset]) - Int(previous[offset])
                        if abs(contrast) >= 4 {
                            if support == 0 { start = sample }
                            end = sample + 1
                            support += 1
                            signedContrast += contrast
                        } else if support > 0, sample > end {
                            appendRun()
                            support = 0
                            signedContrast = 0
                        }
                    }
                }
                blockStart = blockEnd
            }
            if support > 0 { appendRun() }
        }
        return candidates
    }

    private static func edges(from candidates: [Run], axis: ScreenEdge.Axis,
                              positionScale: CGFloat, spanScale: CGFloat) -> [ScreenEdge] {
        var accepted: [Run] = []
        for run in candidates.sorted(by: { $0.score > $1.score }) {
            // Collapse adjacent traces of the same rule while retaining separate, nearby spans.
            let duplicate = accepted.contains { edge in
                guard abs(run.position - edge.position) <= 2 else { return false }
                let overlap = run.span.clamped(to: edge.span).count
                return overlap >= max(run.span.count, edge.span.count) * 4 / 5
            }
            guard !duplicate else { continue }
            accepted.append(run)
            if accepted.count == 256 { break }
        }
        return accepted.map { run in
            let low = CGFloat(run.span.lowerBound) * spanScale
            let high = CGFloat(run.span.upperBound) * spanScale
            return ScreenEdge(axis: axis, position: CGFloat(run.position) * positionScale, span: low...high)
        }
    }
}
