import AppKit
import AVKit

@MainActor
final class RecordingPreview: NSPanel {
    private let source: URL
    private let copy: @MainActor (URL, Bool) async throws -> Void
    private let save: @MainActor (URL) async throws -> Void
    private let discard: @MainActor (URL) -> Void
    private let playerView = AVPlayerView()
    private let clipButton = NSButton()
    private let copyControl = NSSegmentedControl()
    private let saveButton = NSButton()
    private let status = NSTextField(labelWithString: "")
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
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Recording Preview"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .canJoinAllApplications]
        contentMinSize = NSSize(width: min(360, width), height: min(240, height))
        configureContent()
    }

    override var canBecomeKey: Bool { true }

    private func configureContent() {
        let surface = NSView()
        playerView.player = AVPlayer(url: source)
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = false
        playerView.showsSharingServiceButton = false
        playerView.allowsPictureInPicturePlayback = false
        playerView.allowsVideoFrameAnalysis = false
        playerView.translatesAutoresizingMaskIntoConstraints = false

        clipButton.title = "Clip"
        clipButton.target = self
        clipButton.action = #selector(beginClip)
        saveButton.title = "Save"
        saveButton.target = self
        saveButton.action = #selector(saveVideo)
        clipButton.bezelStyle = .rounded
        saveButton.bezelStyle = .rounded

        copyControl.segmentCount = 2
        copyControl.trackingMode = .momentary
        copyControl.setLabel("Copy", forSegment: 0)
        copyControl.setToolTip("Copy video", forSegment: 0)
        copyControl.setToolTip("Copy options", forSegment: 1)
        copyControl.target = self
        copyControl.action = #selector(copySelectedSegment)
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy Video", action: #selector(copyVideo), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy as GIF", action: #selector(copyGIF), keyEquivalent: "").target = self
        copyControl.setMenu(menu, forSegment: 1)
        copyControl.setShowsMenuIndicator(true, forSegment: 1)
        copyControl.setWidth(22, forSegment: 1)

        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [status, clipButton, copyControl, saveButton])
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(header)
        surface.addSubview(playerView)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: surface.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -12),
            playerView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            playerView.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            playerView.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
        ])
        contentView = surface
    }

    override func close() {
        guard !closed else { return }
        closed = true
        playerView.player?.pause()
        playerView.player = nil
        if !working { discardFiles() }
        super.close()
    }

    @objc private func beginClip() {
        guard playerView.canBeginTrimming else { return }
        status.stringValue = ""
        setControlsEnabled(false)
        playerView.beginTrimming { [weak self] result in
            Task { @MainActor in self?.finishClip(result) }
        }
    }

    private func finishClip(_ result: AVPlayerViewTrimResult) {
        guard !closed else { return }
        setControlsEnabled(true)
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

    @objc private func copySelectedSegment() {
        if copyControl.selectedSegment == 0 { copyVideo() }
    }

    @objc private func copyVideo() {
        perform("Copying video…", success: "Copied video") { [copy] in try await copy($0, false) }
    }

    @objc private func copyGIF() {
        perform("Creating GIF…", success: "Copied GIF") { [copy] in try await copy($0, true) }
    }

    @objc private func saveVideo() {
        perform("Saving recording…", success: "Saved recording", action: save)
    }

    private func perform(_ progress: String, success: String,
                         action: @escaping @MainActor (URL) async throws -> Void) {
        guard !working, !closed else { return }
        working = true
        setControlsEnabled(false)
        status.stringValue = progress
        Task {
            defer {
                working = false
                if closed { discardFiles() } else { setControlsEnabled(true) }
            }
            do {
                guard !closed else { return }
                let output = try await outputURL()
                guard !closed else { return }
                try await action(output)
                status.stringValue = success
            } catch let error as CocoaError where error.code == .userCancelled {
                status.stringValue = ""
            } catch {
                guard !closed else { return }
                status.stringValue = ""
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

    private func setControlsEnabled(_ enabled: Bool) {
        clipButton.isEnabled = enabled
        copyControl.isEnabled = enabled
        saveButton.isEnabled = enabled
    }
}
