import Combine
import ServiceManagement

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

@MainActor
final class LaunchAtLogin: ObservableObject {
    private let service: any LoginItemService
    @Published private var status: SMAppService.Status = .notRegistered
    @Published private(set) var errorMessage: String?

    var isEnabled: Bool { status == .enabled }
    var requiresApproval: Bool { status == .requiresApproval }

    init(service: any LoginItemService = SMAppService.mainApp) {
        self.service = service
        refresh()
    }

    func refresh() {
        status = service.status
        errorMessage = status == .notFound ? "macOS couldn’t find Shooot’s login item." : nil
    }

    func setEnabled(_ enabled: Bool) {
        do {
            switch (enabled, service.status) {
            case (true, .notRegistered), (true, .notFound):
                try service.register()
            case (false, .enabled), (false, .requiresApproval):
                try service.unregister()
            default:
                break
            }
            refresh()
        } catch {
            refresh()
            if !requiresApproval && isEnabled != enabled {
                errorMessage = "Could not change Launch at Login. " + error.localizedDescription
            }
        }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
