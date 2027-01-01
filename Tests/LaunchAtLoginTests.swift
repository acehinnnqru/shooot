import ServiceManagement
import XCTest

final class LaunchAtLoginTests: XCTestCase {
    private final class LoginItem: LoginItemService {
        var status: SMAppService.Status = .notRegistered
        var registrationStatus: SMAppService.Status = .enabled
        var error: Error?

        func register() throws {
            if let error { throw error }
            status = registrationStatus
        }

        func unregister() throws {
            if let error { throw error }
            status = .notRegistered
        }
    }

    @MainActor
    func testToggleRegistersAndUnregistersTheLoginItem() {
        let item = LoginItem()
        let launch = LaunchAtLogin(service: item)
        XCTAssertFalse(launch.isEnabled)

        launch.setEnabled(true)
        XCTAssertEqual(item.status, .enabled)
        XCTAssertTrue(launch.isEnabled)

        launch.setEnabled(false)
        XCTAssertEqual(item.status, .notRegistered)
        XCTAssertFalse(launch.isEnabled)
        XCTAssertNil(launch.errorMessage)
    }

    @MainActor
    func testRegistrationWaitsForApprovalAndTracksSystemSettingsChanges() {
        let item = LoginItem()
        item.registrationStatus = .requiresApproval
        let launch = LaunchAtLogin(service: item)

        launch.setEnabled(true)
        XCTAssertFalse(launch.isEnabled)
        XCTAssertTrue(launch.requiresApproval)
        XCTAssertNil(launch.errorMessage)

        item.status = .enabled
        launch.refresh()
        XCTAssertTrue(launch.isEnabled)
        XCTAssertFalse(launch.requiresApproval)

        item.status = .requiresApproval
        launch.refresh()
        XCTAssertFalse(launch.isEnabled)
        XCTAssertTrue(launch.requiresApproval)
    }

    @MainActor
    func testMissingLoginItemAndFailedRegistrationLeaveToggleOff() {
        let item = LoginItem()
        item.status = .notFound
        let launch = LaunchAtLogin(service: item)
        XCTAssertFalse(launch.isEnabled)
        XCTAssertNotNil(launch.errorMessage)

        item.status = .notRegistered
        launch.refresh()
        XCTAssertNil(launch.errorMessage)

        item.error = CocoaError(.fileWriteNoPermission)
        launch.setEnabled(true)
        XCTAssertFalse(launch.isEnabled)
        XCTAssertNotNil(launch.errorMessage)
    }

    @MainActor
    func testFailureReflectsSystemStateAndRetryClearsError() {
        let item = LoginItem()
        item.status = .enabled
        item.error = CocoaError(.fileWriteNoPermission)
        let launch = LaunchAtLogin(service: item)

        launch.setEnabled(false)
        XCTAssertTrue(launch.isEnabled)
        XCTAssertNotNil(launch.errorMessage)

        item.error = nil
        launch.setEnabled(false)
        XCTAssertFalse(launch.isEnabled)
        XCTAssertNil(launch.errorMessage)
    }
}
