import AVFoundation
import CoreGraphics
import ScreenCaptureKit

@MainActor
final class AreaRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private enum State {
        case idle, preparing, recording, finished
        case starting(CheckedContinuation<Void, Error>)
        case stopping(CheckedContinuation<URL, Error>)
    }

    private let onFailure: (Error) -> Void
    private var state = State.idle
    private var session: (stream: SCStream, output: SCRecordingOutput, url: URL)?

    init(onFailure: @escaping (Error) -> Void) {
        self.onFailure = onFailure
    }

    func start(displayID: CGDirectDisplayID, region: CGRect) async throws {
        guard case .idle = state else { throw RecordingError.unavailable }
        state = .preparing
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let mirroredDisplay = CGDisplayMirrorsDisplay(displayID)
            let target = mirroredDisplay == kCGNullDirectDisplay ? displayID : mirroredDisplay
            guard let display = content.displays.first(where: { $0.displayID == target }) else {
                throw RecordingError.displayUnavailable
            }
            let source = region.intersection(CGRect(origin: .zero, size: display.frame.size))
            guard source.width >= 1, source.height >= 1 else { throw RecordingError.invalidRegion }

            let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = source
            // Keep Retina detail up to 4K, with even dimensions for H.264.
            let scale = min(CGFloat(filter.pointPixelScale), 3840 / max(source.width, source.height),
                            2160 / min(source.width, source.height))
            configuration.width = max(2, Int(source.width * scale) / 2 * 2)
            configuration.height = max(2, Int(source.height * scale) / 2 * 2)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            configuration.capturesAudio = false
            configuration.captureMicrophone = false

            let url = URL.temporaryDirectory.appending(path: "Recording \(UUID().uuidString).mp4")
            let outputConfiguration = SCRecordingOutputConfiguration()
            outputConfiguration.outputURL = url
            outputConfiguration.outputFileType = .mp4
            outputConfiguration.videoCodecType = .h264
            let output = SCRecordingOutput(configuration: outputConfiguration, delegate: self)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try stream.addRecordingOutput(output)
            session = (stream, output, url)

            try await withCheckedThrowingContinuation { continuation in
                state = .starting(continuation)
                stream.startCapture { [weak self] error in
                    guard let error else { return }
                    Task { @MainActor in self?.fail(error) }
                }
            }
        } catch {
            state = .finished
            throw error
        }
    }

    func stop() async throws -> URL {
        guard case .recording = state, let session else { throw RecordingError.unavailable }
        let url: URL = try await withCheckedThrowingContinuation { continuation in
            state = .stopping(continuation)
            session.stream.stopCapture { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.fail(error) }
            }
        }
        do {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard duration.isNumeric, duration > .zero, !videoTracks.isEmpty else {
                throw RecordingError.empty
            }
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            guard case let .starting(continuation) = state else { return }
            state = .recording
            continuation.resume()
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            guard case let .stopping(continuation) = state, let session else {
                fail(RecordingError.interrupted)
                return
            }
            self.session = nil
            state = .finished
            continuation.resume(returning: session.url)
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in fail(error) }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in fail(error) }
    }

    private func fail(_ error: Error) {
        guard let session else { return }
        let previousState = state
        let url = session.url
        self.session = nil
        state = .finished
        session.stream.stopCapture { _ in
            try? FileManager.default.removeItem(at: url)
        }
        switch previousState {
        case let .starting(continuation): continuation.resume(throwing: error)
        case let .stopping(continuation): continuation.resume(throwing: error)
        case .recording: onFailure(error)
        default: break
        }
    }

    private enum RecordingError: LocalizedError {
        case unavailable, displayUnavailable, invalidRegion, interrupted, empty

        var errorDescription: String? {
            switch self {
            case .unavailable: "The recording is no longer available."
            case .displayUnavailable: "The selected display is no longer available."
            case .invalidRegion: "Select an area inside a display."
            case .interrupted: "The recording was interrupted."
            case .empty: "The recording contains no video."
            }
        }
    }
}
