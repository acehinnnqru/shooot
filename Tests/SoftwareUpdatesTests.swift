import XCTest

final class SoftwareUpdatesTests: XCTestCase {
    private let feed = "https://updates.example.org/shooot/appcast.xml"
    private let publicKey = Data(0..<32).base64EncodedString()

    @MainActor
    func testRequiresHTTPSFeedAndPublicKey() {
        XCTAssertTrue(SoftwareUpdates.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": publicKey]))
        XCTAssertFalse(SoftwareUpdates.isConfigured([:]))
        XCTAssertFalse(SoftwareUpdates.isConfigured(["SUPublicEDKey": publicKey]))
        XCTAssertFalse(SoftwareUpdates.isConfigured(["SUFeedURL": feed]))
        for invalid in ["", "appcast.xml", "http://updates.example.org/appcast.xml", "https:///appcast.xml",
                        "https://user:password@updates.example.org/appcast.xml"] {
            XCTAssertFalse(SoftwareUpdates.isConfigured(["SUFeedURL": invalid, "SUPublicEDKey": publicKey]))
        }
        for invalid in ["", "invalid", Data(0..<31).base64EncodedString(), Data(0..<64).base64EncodedString()] {
            XCTAssertFalse(SoftwareUpdates.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": invalid]))
        }
    }

    #if SHOOOT_DIRECT
    @MainActor
    func testUnconfiguredBuildDoesNotStartSparkle() {
        let updates = SoftwareUpdates(delegate: nil)
        XCTAssertFalse(updates.isAvailable)
        XCTAssertFalse(updates.canCheckForUpdates)
        updates.setAutomaticallyChecks(true)
        updates.setAutomaticallyInstalls(true)
        XCTAssertFalse(updates.automaticallyChecks)
        XCTAssertFalse(updates.automaticallyInstalls)
    }
    #endif
}
