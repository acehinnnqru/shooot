import AVKit
import CoreImage

// Give AVKit a short silent movie to populate the native trim strip.
@MainActor
private func recordingPreview(directory: URL, imageAt: (CGFloat) throws -> CGImage) async throws -> RecordingPreview {
    let url = directory.appending(path: "Sample-\(UUID()).mp4")
    let writer = try AVAssetWriter(url: url, fileType: .mp4)
    let image = try imageAt(0)
    let width = image.width / 2 * 2, height = image.height / 2 * 2
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
    ])
    let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
                                                     size: .init(width: width, height: height))
    let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
    try writer.start()
    writer.startSession(atSourceTime: .zero)
    let context = CIContext()
    for index in 0..<24 {
        let buffer = try CVMutablePixelBuffer(attributes)
        let sample = try imageAt(CGFloat(index) / 23)
        buffer.withUnsafeBuffer { context.render(CIImage(cgImage: sample), to: $0) }
        let frame = CVReadOnlyPixelBuffer(buffer)
        try await receiver.append(frame, with: CMTime(value: Int64(index), timescale: 4))
    }
    receiver.finish()
    await writer.finishWriting()
    if let error = writer.error { throw error }

    let panel = RecordingPreview(url: url, on: nil, copy: { _, _ in }, save: { _ in }, discard: { _ in })
    try await panel.showSample()
    return panel
}

private extension RecordingPreview {
    func showSample() async throws {
        let edge = NSScreen.screens.map(\.frame.maxX).max() ?? 0
        setFrameOrigin(CGPoint(x: edge + 500, y: 0))
        ignoresMouseEvents = true
        orderFrontRegardless()
        for _ in 0..<100 {
            if playerView.isReadyForDisplay && playerView.canBeginTrimming {
                beginClip()
                try await Task.sleep(for: .milliseconds(800))
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw CocoaError(.fileReadUnknown)
    }
}
