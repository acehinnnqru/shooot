import AppKit
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var isCapturing = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 40))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("Main Display")
                    .font(.title2.bold())
                Text("Save a PNG with Shooot’s windows hidden.")
                    .foregroundStyle(.secondary)
            }

            Button("Take Screenshot…") {
                Task { await takeScreenshot() }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(isCapturing)
        }
        .padding(32)
        .frame(width: 380)
        .alert("Screenshot Failed", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @MainActor
    private func takeScreenshot() async {
        guard !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }

        do {
            let image = try await ScreenCapture.mainDisplay()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            let timestamp = Date.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
            panel.nameFieldStringValue = "Screenshot \(timestamp).png"
            guard await panel.begin() == .OK, let url = panel.url else { return }

            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .atomic)
        } catch let error as SCStreamError where error.code == .userDeclined {
            errorMessage = "Allow Shooot to record the screen in System Settings under Privacy & Security, then reopen Shooot and try again."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
