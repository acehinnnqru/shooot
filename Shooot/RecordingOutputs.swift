import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class RecordingOutputs {
    private nonisolated static let maxClipboardBytes = 16 * 1024 * 1024
    private let preferences: AppPreferences

    init(preferences: AppPreferences) {
        self.preferences = preferences
    }

    func copy(_ url: URL, asGIF: Bool) async throws {
        let board = NSPasteboard.general
        if asGIF {
            let encoding = Task.detached(priority: .userInitiated) { try await Self.makeGIF(from: url) }
            let data = try await withTaskCancellationHandler {
                try await encoding.value
            } onCancel: {
                encoding.cancel()
            }
            try Task.checkCancellation()
            let item = NSPasteboardItem()
            guard item.setData(data, forType: .init(UTType.gif.identifier)) else { throw OutputError.copyFailed }
            board.clearContents()
            guard board.writeObjects([item]) else { throw OutputError.copyFailed }
            return
        }

        let movie = try await Task.detached(priority: .userInitiated) {
            try Self.makeClipboardMovie(from: url)
        }.value
        do {
            try Task.checkCancellation()
            let fileURL = movie.url as NSURL
            let item: NSPasteboardWriting = movie.data.map { MoviePasteboardItem(url: fileURL, data: $0) }
                ?? fileURL
            board.clearContents()
            guard board.writeObjects([item]) else { throw OutputError.copyFailed }
        } catch {
            discard(movie.url)
            throw error
        }

        // Finder may paste the file after its recording preview has closed.
        let changeCount = board.changeCount
        let clipboardURL = movie.url
        Task {
            while board.changeCount == changeCount {
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
            }
            try? FileManager.default.removeItem(at: clipboardURL)
        }
    }

    func save(_ url: URL) async throws {
        if preferences.folderBookmark == nil, !preferences.chooseFolder() {
            throw CocoaError(.userCancelled)
        }
        while let bookmark = preferences.folderBookmark {
            do {
                let folder = try await Task.detached(priority: .userInitiated) {
                    try Self.saveMovie(url, using: bookmark)
                }.value
                if preferences.folderBookmark == bookmark,
                   folder.bookmark != bookmark || folder.name != preferences.folderName {
                    preferences.updateFolder(bookmark: folder.bookmark, name: folder.name)
                }
                return
            } catch {
                let alert = NSAlert()
                alert.messageText = "Recording Could Not Be Saved"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Choose Folder and Retry…")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn, preferences.chooseFolder() else {
                    throw CocoaError(.userCancelled)
                }
            }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private nonisolated static func makeClipboardMovie(from source: URL) throws -> (url: URL, data: Data?) {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("Recording Clipboard", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(movieFilename())
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let data: Data?
        if let size, size <= maxClipboardBytes {
            data = try Data(contentsOf: source)
        } else {
            data = nil
        }
        try fileManager.copyItem(at: source, to: destination)
        return (destination, data)
    }

    private nonisolated static func saveMovie(_ source: URL, using bookmark: Data) throws -> (bookmark: Data, name: String) {
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let updated = stale ? try folder.bookmarkData(options: .withSecurityScope,
                                                      includingResourceValuesForKeys: nil, relativeTo: nil) : bookmark

        let fileManager = FileManager.default
        let filename = movieFilename()
        let partial = folder.appendingPathComponent(".\(filename).partial")
        defer { try? fileManager.removeItem(at: partial) }
        try fileManager.copyItem(at: source, to: partial)
        try fileManager.moveItem(at: partial, to: folder.appendingPathComponent(filename))
        return (updated, folder.lastPathComponent)
    }

    private nonisolated static func movieFilename() -> String {
        let timestamp = Date.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        return "Recording \(timestamp) \(UUID().uuidString).mp4"
    }

    private nonisolated static func makeGIF(from url: URL) async throws -> Data {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw OutputError.gifFailed }

        let maxFrames = 150
        let interval = max(0.1, duration / Double(maxFrames))
        let frameCount = min(maxFrames, Int((duration / interval).rounded(.up)))
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString,
                                                                  frameCount, nil) else { throw OutputError.gifFailed }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
            as CFDictionary)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let start = Double(index) * interval
            let end = min(duration, Double(index + 1) * interval)
            let time = CMTime(seconds: start, preferredTimescale: 600)
            let image = try await generator.image(at: time).image
            let delay = max(0.02, ((end * 100).rounded() - (start * 100).rounded()) / 100)
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]]
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            guard data.length <= maxClipboardBytes else { throw OutputError.gifTooLarge }
        }
        guard CGImageDestinationFinalize(destination) else { throw OutputError.gifFailed }
        guard data.length <= maxClipboardBytes else { throw OutputError.gifTooLarge }
        return data as Data
    }

    private enum OutputError: LocalizedError {
        case copyFailed, gifFailed, gifTooLarge

        var errorDescription: String? {
            switch self {
            case .copyFailed: "The recording could not be copied to the clipboard."
            case .gifFailed: "The recording could not be converted to a GIF."
            case .gifTooLarge: "The GIF is too large to copy. Trim the recording and try again."
            }
        }
    }
}

private final class MoviePasteboardItem: NSObject, NSPasteboardWriting {
    private static let movieType = NSPasteboard.PasteboardType(UTType.mpeg4Movie.identifier)

    private let url: NSURL
    private let data: Data

    init(url: NSURL, data: Data) {
        self.url = url
        self.data = data
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [Self.movieType] + url.writableTypes(for: pasteboard)
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == Self.movieType { return data }
        return url.pasteboardPropertyList(forType: type)
    }

    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        if type == Self.movieType { return [] }
        return (url as NSPasteboardWriting).writingOptions?(forType: type, pasteboard: pasteboard) ?? []
    }
}
