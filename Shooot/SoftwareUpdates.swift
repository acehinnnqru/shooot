import Combine
import Foundation
#if SHOOOT_DIRECT
import Sparkle
#endif

@MainActor
final class SoftwareUpdates: NSObject, ObservableObject {
    static func isConfigured(_ info: [String: Any]) -> Bool {
        guard let feed = info["SUFeedURL"] as? String,
              let url = URL(string: feed, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              let key = info["SUPublicEDKey"] as? String else { return false }
        return Data(base64Encoded: key)?.count == 32
    }

    #if SHOOOT_DIRECT
    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecks = false
    @Published private(set) var automaticallyInstalls = false
    @Published private(set) var allowsAutomaticUpdates = false
    @Published private(set) var updateAvailable = false

    var isAvailable: Bool { controller != nil }
    var checkTitle: String { updateAvailable ? "Update Available…" : "Check for Updates…" }

    init(delegate: SPUUpdaterDelegate?) {
        super.init()
        guard Self.isConfigured(Bundle.main.infoDictionary ?? [:]) else { return }

        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: delegate,
                                                      userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticallyChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automaticallyInstalls)
        updater.publisher(for: \.allowsAutomaticUpdates).assign(to: &$allowsAutomaticUpdates)
    }

    func setAutomaticallyChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticallyInstalls(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
    }

    @objc func checkForUpdates() {
        guard canCheckForUpdates else { return }
        controller?.checkForUpdates(nil)
    }
    #endif
}

#if SHOOOT_DIRECT
extension SoftwareUpdates: @MainActor SPUStandardUserDriverDelegate {
    // Keep scheduled reminders in the menu bar instead of interrupting a capture.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        updateAvailable = !handleShowingUpdate
    }

    func standardUserDriverWillFinishUpdateSession() {
        updateAvailable = false
    }
}
#endif
