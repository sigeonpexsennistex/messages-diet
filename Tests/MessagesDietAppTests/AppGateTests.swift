import XCTest
@testable import MessagesDiet
import MessagesDietCore

final class AppGateTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("messages-diet-gate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        setenv("MESSAGES_DIET_SUPPORT_DIR", directory.path, 1)
        setenv("MESSAGES_DIET_DB_PATH", directory.appendingPathComponent("chat.db").path, 1)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func response() -> HTTPURLResponse {
        HTTPURLResponse(url: ProProduct.verifyURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
    }

    private func successJSON() -> Data {
        let json = """
        {"success": true, "uses": 0, "purchase": {
          "id": "purchase-1", "product_id": "\(ProProduct.productID)",
          "product_name": "Messages Diet Pro", "email": "buyer@example.com",
          "refunded": false, "disputed": false, "chargebacked": false
        }}
        """
        return Data(json.utf8)
    }

    private func unreachableVerifier() -> LicenseVerifier {
        LicenseVerifier { _ in throw URLError(.notConnectedToInternet) }
    }

    // MARK: - Gating

    @MainActor
    func testPaidActionsStayLockedWithoutALicense() {
        let model = AppModel(licenseVerifier: unreachableVerifier())
        XCTAssertFalse(model.isPro)

        model.paywall = nil
        model.remove([])
        XCTAssertNotNil(model.paywall, "remove must be gated")

        model.paywall = nil
        model.collapseDuplicates()
        XCTAssertNotNil(model.paywall, "collapse must be gated")

        model.paywall = nil
        model.exportReport(.csv)
        XCTAssertNotNil(model.paywall, "report export must be gated")

        model.paywall = nil
        model.undoLastRemoval()
        XCTAssertNotNil(model.paywall, "undo must be gated")
    }

    @MainActor
    func testProActionsDoNotPromptOnceALicenseIsStored() throws {
        let store = LicenseStore(directory: directory)
        try store.save(StoredLicense(
            licenseKey: "KEY-123",
            email: "buyer@example.com",
            purchaseID: "purchase-1",
            productName: "Messages Diet Pro"
        ))
        let model = AppModel(licenseVerifier: unreachableVerifier())

        XCTAssertTrue(model.isPro)
        XCTAssertTrue(model.requirePro())
        XCTAssertNil(model.paywall)
    }

    // MARK: - Activation

    @MainActor
    func testActivatingAValidKeyStoresTheLicenseAndUnlocksPro() async throws {
        let json = successJSON()
        let verifier = LicenseVerifier { _ in (json, self.response()) }
        let model = AppModel(licenseVerifier: verifier)

        let activated = await model.activateLicense("  KEY-123  ")

        XCTAssertTrue(activated)
        XCTAssertTrue(model.isPro)
        XCTAssertNil(model.licenseMessage)
        XCTAssertEqual(model.license?.licenseKey, "KEY-123")
        XCTAssertEqual(model.license?.email, "buyer@example.com")

        let stored = LicenseStore(directory: directory).load()
        XCTAssertEqual(stored?.licenseKey, "KEY-123")
        XCTAssertEqual(stored?.email, "buyer@example.com")
    }

    @MainActor
    func testInvalidKeyLeavesTheAppFree() async {
        let json = Data(#"{"success":false,"message":"That license does not exist for the provided product."}"#.utf8)
        let verifier = LicenseVerifier { _ in (json, self.response()) }
        let model = AppModel(licenseVerifier: verifier)

        let activated = await model.activateLicense("NOPE")

        XCTAssertFalse(activated)
        XCTAssertFalse(model.isPro)
        XCTAssertEqual(model.licenseMessage, "That license does not exist for the provided product.")
        XCTAssertNil(LicenseStore(directory: directory).load())
    }

    // MARK: - Re-check at launch

    @MainActor
    func testRefreshRevokesARefundedLicense() async throws {
        let store = LicenseStore(directory: directory)
        try store.save(StoredLicense(
            licenseKey: "KEY-123",
            email: "buyer@example.com",
            purchaseID: "purchase-1",
            productName: "Messages Diet Pro"
        ))
        let json = Data("""
        {"success": true, "uses": 1, "purchase": {
          "id": "purchase-1", "product_id": "\(ProProduct.productID)",
          "product_name": "Messages Diet Pro", "email": "buyer@example.com",
          "refunded": true
        }}
        """.utf8)
        let verifier = LicenseVerifier { _ in (json, self.response()) }
        let model = AppModel(licenseVerifier: verifier)
        XCTAssertTrue(model.isPro)

        await model.refreshLicense()

        XCTAssertFalse(model.isPro)
        XCTAssertNil(store.load())
        XCTAssertNotNil(model.alert)
    }

    @MainActor
    func testRefreshKeepsTheLicenseWhenGumroadIsUnreachable() async throws {
        let store = LicenseStore(directory: directory)
        try store.save(StoredLicense(
            licenseKey: "KEY-123",
            email: "buyer@example.com",
            purchaseID: "purchase-1",
            productName: "Messages Diet Pro"
        ))
        let model = AppModel(licenseVerifier: unreachableVerifier())

        await model.refreshLicense()

        XCTAssertTrue(model.isPro)
        XCTAssertNotNil(store.load())
        XCTAssertNil(model.alert)
    }
}
