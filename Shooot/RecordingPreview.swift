import AppKit
import AVKit
import SwiftUI

@MainActor
final class RecordingPreview: NSPanel {
    private let source: URL
    private let copy: @MainActor (URL, Bool) async throws -> Void
    private let save: @MainActor (URL) async throws -> Void
    private let discard: @MainActor (URL) -> Void
    private let playerView = AVPlayerView()
    private let toolbarState = RecordingToolbarState()
    private var clipReadiness: NSKeyValueObservation?
    private var openClipOnReady = true
    private var clip: CMTimeRange?
    private var renderedClip: URL?
    private var working = false
    private var closed = false

    init(url: URL, on screen: NSScreen?,
         copy: @escaping @MainActor (URL, Bool) async throws -> Void,
         save: @escaping @MainActor (URL) async throws -> Void,
         discard: @escaping @MainActor (URL) -> Void) {
        source = url
        self.copy = copy
        self.save = save
        self.discard = discard
        let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 640)
        let width = min(720, visible.width * 0.9)
        let height = min(480, visible.height * 0.9)
        super.init(contentRect: NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2,
                                       width: width, height: height),
                   styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Recording Preview"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .canJoinAllApplications]
        contentMinSize = NSSize(width: min(360, width), height: min(240, height))
        configureContent()
    }

    override var canBecomeKey: Bool { true }

    func present() {
        orderFrontRegardless()
        makeKeyAndOrderFront(nil)
        guard openClipOnReady, clipReadiness == nil else { return }
        clipReadiness = playerView.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, change in
            guard change.newValue == true else { return }
            Task { @MainActor in
                guard let self, self.openClipOnReady, self.isVisible else { return }
                self.beginClip()
            }
        }
    }

    private func configureContent() {
        let surface = makePanelSurface()
        let header = NSHostingView(rootView: RecordingToolbar(
            state: toolbarState, clip: { [weak self] in self?.beginClip() },
            copy: { [weak self] in self?.copyVideo() }, copyGIF: { [weak self] in self?.copyGIF() },
            save: { [weak self] in self?.saveVideo() }, close: { [weak self] in self?.close() }
        ))
        header.sizingOptions = []
        header.translatesAutoresizingMaskIntoConstraints = false
        playerView.player = AVPlayer(url: source)
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = false
        playerView.showsSharingServiceButton = false
        playerView.allowsPictureInPicturePlayback = false
        playerView.allowsVideoFrameAnalysis = false
        playerView.translatesAutoresizingMaskIntoConstraints = false

        surface.addSubview(header)
        surface.addSubview(playerView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: surface.topAnchor),
            header.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: panelHeaderHeight),
            playerView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            playerView.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
            playerView.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -12),
            playerView.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -12),
        ])
        contentView = surface
        initialFirstResponder = playerView
    }

    override func close() {
        guard !closed else { return }
        closed = true
        stopOpeningClipAutomatically()
        playerView.player?.pause()
        playerView.player = nil
        if !working { discardFiles() }
        super.close()
    }

    private func beginClip() {
        guard !closed, toolbarState.actionsEnabled, playerView.canBeginTrimming else { return }
        stopOpeningClipAutomatically()
        toolbarState.status = ""
        toolbarState.actionsEnabled = false
        playerView.beginTrimming { [weak self] result in
            Task { @MainActor in self?.finishClip(result) }
        }
    }

    private func finishClip(_ result: AVPlayerViewTrimResult) {
        guard !closed else { return }
        toolbarState.actionsEnabled = true
        guard result == .okButton, let player = playerView.player, let item = player.currentItem else { return }
        let start = item.reversePlaybackEndTime.isNumeric ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isNumeric ? item.forwardPlaybackEndTime : item.duration
        guard start.isNumeric, end.isNumeric, start < end else { return }
        let selected = start == .zero && end == item.duration ? nil : CMTimeRange(start: start, end: end)
        if clip != selected {
            if let renderedClip { discard(renderedClip) }
            renderedClip = nil
            clip = selected
        }
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func stopOpeningClipAutomatically() {
        openClipOnReady = false
        clipReadiness = nil
    }

    private func copyVideo() {
        perform("Copying video…", success: "Copied video") { [copy] in try await copy($0, false) }
    }

    private func copyGIF() {
        perform("Creating GIF…", success: "Copied GIF") { [copy] in try await copy($0, true) }
    }

    private func saveVideo() {
        perform("Saving recording…", success: "Saved recording", action: save)
    }

    private func perform(_ progress: String, success: String,
                         action: @escaping @MainActor (URL) async throws -> Void) {
        guard toolbarState.actionsEnabled, !closed else { return }
        stopOpeningClipAutomatically()
        working = true
        toolbarState.actionsEnabled = false
        toolbarState.status = progress
        Task {
            defer {
                working = false
                if closed { discardFiles() } else { toolbarState.actionsEnabled = true }
            }
            do {
                guard !closed else { return }
                let output = try await outputURL()
                guard !closed else { return }
                try await action(output)
                toolbarState.status = success
            } catch let error as CocoaError where error.code == .userCancelled {
                toolbarState.status = ""
            } catch {
                guard !closed else { return }
                toolbarState.status = ""
                let alert = NSAlert()
                alert.messageText = "Could Not Export Recording"
                alert.informativeText = error.localizedDescription
                _ = await alert.beginSheetModal(for: self)
            }
        }
    }

    private func outputURL() async throws -> URL {
        guard let clip else { return source }
        if let renderedClip { return renderedClip }
        let asset = AVURLAsset(url: source)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
              exporter.supportedFileTypes.contains(.mp4) else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let output = source.deletingLastPathComponent().appendingPathComponent("Clip \(UUID().uuidString).mp4")
        exporter.timeRange = clip
        do {
            try await exporter.export(to: output, as: .mp4)
            renderedClip = output
            return output
        } catch {
            discard(output)
            throw error
        }
    }

    private func discardFiles() {
        if let renderedClip { discard(renderedClip) }
        discard(source)
    }
}

@MainActor
private final class RecordingToolbarState: ObservableObject {
    @Published var status = ""
    @Published var actionsEnabled = true
}

private struct RecordingToolbar: View {
    @ObservedObject var state: RecordingToolbarState
    let clip: () -> Void
    let copy: () -> Void
    let copyGIF: () -> Void
    let save: () -> Void
    let close: () -> Void

    var body: some View {
        PanelHeader {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("Recording Preview")
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize()
                    Spacer(minLength: 0)
                    Text(state.status).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxHeight: .infinity)
                .overlay { HeaderDragRegion() }

                HStack(spacing: 8) {
                    Button("Clip", action: clip)
                    Menu {
                        Button("Copy Video", action: copy)
                        Button("Copy as GIF", action: copyGIF)
                    } label: {
                        Text("Copy")
                    } primaryAction: {
                        copy()
                    }
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    Button("Save", action: save).buttonStyle(.borderedProminent)
                }
                .fixedSize()
                .disabled(!state.actionsEnabled)

                PanelCloseButton(title: "Close Recording Preview", action: close)
            }
        }
    }
}
