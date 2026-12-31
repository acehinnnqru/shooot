import AppKit
import Vision
import VisionKit

struct TextRecognition {
    let text: String
    let analysis: ImageAnalysis?

    enum Failure: LocalizedError {
        case noText, recognitionFailed, clipboardChanged, copyFailed

        var errorDescription: String? {
            switch self {
            case .noText: "No text found. Try a different area."
            case .recognitionFailed: "Could not recognize text. Try again."
            case .clipboardChanged: "The clipboard changed while recognizing text. Try again."
            case .copyFailed: "Could not copy text. Try again."
            }
        }
    }

    static func recognize(in image: CGImage) async throws -> Self {
        try Task.checkCancellation()
        let analysis: ImageAnalysis?
        let transcript: String
        do {
            if ImageAnalyzer.isSupported {
                let result = try await ImageAnalyzer().analyze(image, orientation: .up, configuration: .init(.text))
                analysis = result
                transcript = result.transcript
            } else {
                // Macs without Live Text can still copy the full transcript using Vision.
                analysis = nil
                var request = RecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.automaticallyDetectsLanguage = true
                request.minimumTextHeightFraction = 0
                let lines = try await request.perform(on: image)
                transcript = lines.map(\.transcript).joined(separator: "\n")
            }
        } catch {
            try Task.checkCancellation()
            throw Failure.recognitionFailed
        }
        try Task.checkCancellation()
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.noText }
        return Self(text: text, analysis: analysis)
    }

    @MainActor
    func installOverlay(in view: NSView, delegate: ImageAnalysisOverlayViewDelegate? = nil) -> ImageAnalysisOverlayView? {
        guard let analysis else { return nil }
        let overlay = ImageAnalysisOverlayView(frame: view.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.delegate = delegate
        overlay.preferredInteractionTypes = .textSelection
        overlay.isSupplementaryInterfaceHidden = true
        view.addSubview(overlay)
        overlay.analysis = analysis
        return overlay
    }

    @MainActor
    static func copyText(in image: CGImage, to board: NSPasteboard = .general) async throws {
        let changeCount = board.changeCount
        let result = try await recognize(in: image)
        try result.copy(to: board, ifUnchangedSince: changeCount)
    }

    @MainActor
    func copy(selection: String = "", to board: NSPasteboard = .general, ifUnchangedSince changeCount: Int? = nil) throws {
        try Task.checkCancellation()
        if let changeCount, board.changeCount != changeCount { throw Failure.clipboardChanged }
        let value = selection.isEmpty ? text : selection
        board.clearContents()
        guard board.setString(value, forType: .string) else { throw Failure.copyFailed }
    }
}
