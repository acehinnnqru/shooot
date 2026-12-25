import AVFoundation
import CoreGraphics
import ScreenCaptureKit

@MainActor
final class AreaRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private enum State {
        case idle, preparing, recording, finished
        case starting(CheckedContinuation<Void, Error>)
        case stopping(CheckedContinuation<URL, Error>?)
        case validating(CheckedContinuation<URL, Error>?)
    }

    private let onCompletion: (Result<URL, Error>) -> Void
    private var state = State.idle
    private var session: (stream: SCStream, output: SCRecordingOutput, url: URL)?
    private var callbackTimeout: Task<Void, Never>?
    private var streamErrorWhileStopping: Error?

    init(onCompletion: @escaping (Result<URL, Error>) -> Void) {
        self.onCompletion = onCompletion
    }

    var isRecording: Bool {
        if case .recording = state { return true }
        return false
    }

    func start(target: SelectionTarget) async throws {
        guard case .idle = state else { throw RecordingError.unavailable }
        state = .preparing
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let configuration = SCStreamConfiguration()
            let filter: SCContentFilter
            let size: CGSize
            switch target {
            case let .region(displayID, region):
                let mirroredDisplay = CGDisplayMirrorsDisplay(displayID)
                let sourceDisplay = mirroredDisplay == kCGNullDirectDisplay ? displayID : mirroredDisplay
                guard let display = content.displays.first(where: { $0.displayID == sourceDisplay }) else {
                    throw RecordingError.displayUnavailable
                }
                let source = region.intersection(CGRect(origin: .zero, size: display.frame.size))
                guard source.width >= 1, source.height >= 1 else { throw RecordingError.invalidRegion }
                let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
                configuration.sourceRect = source
                size = source.size
            case let .window(windowID, _):
                guard let window = content.windows.first(where: { $0.windowID == windowID && $0.isOnScreen }) else {
                    throw RecordingError.windowUnavailable
                }
                filter = SCContentFilter(desktopIndependentWindow: window)
                size = filter.contentRect.size
                guard size.width >= 1, size.height >= 1 else { throw RecordingError.windowUnavailable }
                configuration.ignoreShadowsSingleWindow = true
            case .display:
                throw RecordingError.unavailable
            }
            // Keep Retina detail up to 4K, with even dimensions for H.264.
            let scale = min(CGFloat(filter.pointPixelScale), 3840 / max(size.width, size.height),
                            2160 / min(size.width, size.height))
            configuration.width = max(2, Int(size.width * scale) / 2 * 2)
            configuration.height = max(2, Int(size.height * scale) / 2 * 2)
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
                startCallbackTimeout(.startTimedOut)
                stream.startCapture { [weak self] error in
                    guard let error else { return }
                    Task { @MainActor in
                        guard let self, case .starting = self.state else { return }
                        self.handleStreamStop(error)
                    }
                }
            }
        } catch {
            state = .finished
            throw error
        }
    }

    func stop() async throws -> URL {
        guard let session else { throw RecordingError.unavailable }
        return try await withCheckedThrowingContinuation { continuation in
            switch state {
            case .recording:
                state = .stopping(continuation)
                startCallbackTimeout(.stopTimedOut)
                do {
                    // Let the recording output finalize before stopping the stream.
                    try session.stream.removeRecordingOutput(session.output)
                } catch {
                    // The system can already be stopping this stream. Keep waiting for the recording output.
                    streamErrorWhileStopping = error
                    session.stream.stopCapture { _ in }
                }
            case .stopping(nil):
                state = .stopping(continuation)
            case .validating(nil):
                state = .validating(continuation)
            default:
                continuation.resume(throwing: RecordingError.unavailable)
            }
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            guard case let .starting(continuation) = state else { return }
            cancelCallbackTimeout()
            state = .recording
            continuation.resume()
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in await validateRecording() }
    }

    private func validateRecording() async {
        guard let session else { return }
        let waiter: CheckedContinuation<URL, Error>?
        switch state {
        case let .starting(continuation):
            continuation.resume()
            waiter = nil
        case .recording:
            waiter = nil
        case let .stopping(continuation):
            waiter = continuation
        default:
            return
        }

        state = .validating(waiter)
        streamErrorWhileStopping = nil
        startCallbackTimeout(.stopTimedOut)
        Task { [stream = session.stream] in try? await stream.stopCapture() }

        let result: Result<URL, Error>
        do {
            let asset = AVURLAsset(url: session.url)
            let (duration, isPlayable) = try await asset.load(.duration, .isPlayable)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard isPlayable, duration.isNumeric, duration > .zero, !videoTracks.isEmpty else {
                throw RecordingError.empty
            }
            result = .success(session.url)
        } catch {
            result = .failure(error)
        }

        guard case .validating = state else { return }
        if case .failure = result { try? FileManager.default.removeItem(at: session.url) }
        complete(result)
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            if case .validating = state { return }
            fail(error)
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in handleStreamStop(error) }
    }

    private func handleStreamStop(_ error: Error) {
        if (error as? SCStreamError)?.code == .userStopped {
            let previousState = state
            switch previousState {
            case .starting, .recording:
                state = .stopping(nil)
                startCallbackTimeout(.stopTimedOut)
                if case let .starting(continuation) = previousState { continuation.resume() }
            default:
                break
            }
            return
        }

        switch state {
        case .stopping:
            // The recording output can still finish successfully after a stream error.
            streamErrorWhileStopping = error
        case .validating:
            break
        default:
            fail(error)
        }
    }

    private func startCallbackTimeout(_ error: RecordingError) {
        cancelCallbackTimeout()
        callbackTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self else { return }
            fail(streamErrorWhileStopping ?? error)
        }
    }

    private func cancelCallbackTimeout() {
        callbackTimeout?.cancel()
        callbackTimeout = nil
    }

    private func fail(_ error: Error) {
        guard let session else { return }
        if case .validating = state {
            try? FileManager.default.removeItem(at: session.url)
        } else {
            let url = session.url
            session.stream.stopCapture { _ in
                try? FileManager.default.removeItem(at: url)
            }
        }
        complete(.failure(error))
    }

    private func complete(_ result: Result<URL, Error>) {
        cancelCallbackTimeout()
        let previousState = state
        session = nil
        state = .finished
        switch previousState {
        case let .starting(continuation): continuation.resume(with: result.map { _ in () })
        case let .stopping(waiter), let .validating(waiter):
            if let waiter { waiter.resume(with: result) } else { onCompletion(result) }
        case .recording: onCompletion(result)
        default: break
        }
    }

    private enum RecordingError: LocalizedError {
        case unavailable, displayUnavailable, windowUnavailable, invalidRegion, empty
        case startTimedOut, stopTimedOut

        var errorDescription: String? {
            switch self {
            case .unavailable: "The recording is no longer available."
            case .displayUnavailable: "The selected display is no longer available."
            case .windowUnavailable: "The selected window is no longer available."
            case .invalidRegion: "Select an area inside a display."
            case .empty: "The recording did not contain a playable video."
            case .startTimedOut: "The recording could not start in time."
            case .stopTimedOut: "The recording file did not finish in time."
            }
        }
    }
}
