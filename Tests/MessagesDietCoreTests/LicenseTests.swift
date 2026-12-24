import XCTest
@testable import MessagesDietCore

final class LicenseTests: XCTestCase {
    private final class RequestBox: @unchecked Sendable {
        var request: URLRequest?
    }

    private func response(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: ProProduct.verifyURL, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    private func successJSON(
        refunded: Bool = false,
        chargebacked: Bool = false,
        disputed: Bool = false,
        disputeWon: Bool = false,
        productID: String = ProProduct.productID
    ) -> Data {
        let json = """
        {"success": true, "uses": 0, "purchase": {
          "id": "purchase-1",
          "product_id": "\(productID)",
          "product_name": "Messages Diet Pro",
          "email": "buyer@example.com",
          "license_key": "KEY-123",
          "refunded": \(refunded),
          "disputed": \(disputed),
          "dispute_won": \(disputeWon),
          "chargebacked": \(chargebacked)
        }}
        """
        return Data(json.utf8)
    }

    func testVerificationPostsFormEncodedRequestWithoutCountingUses() async throws {
        let box = RequestBox()
        let json = successJSON()
        let verifier = LicenseVerifier { request in
            box.request = request
            return (json, self.response(200))
        }

        let outcome = await verifier.verify(licenseKey: "  KEY-123  ")

        let request = try XCTUnwrap(box.request)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url, ProProduct.verifyURL)
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Content-Type"),
            "application/x-www-form-urlencoded; charset=utf-8"
        )

        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        var components = URLComponents()
        components.query = body
        let params = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map {
                ($0.name, ($0.value ?? "").removingPercentEncoding ?? $0.value ?? "")
            }
        )
        XCTAssertEqual(params["product_id"], ProProduct.productID)
        XCTAssertEqual(params["license_key"], "KEY-123")
        XCTAssertEqual(params["increment_uses_count"], "false")

        guard case .valid(let verified) = outcome else {
            return XCTFail("expected a valid outcome, got \(outcome)")
        }
        XCTAssertEqual(verified.email, "buyer@example.com")
        XCTAssertEqual(verified.purchaseID, "purchase-1")
        XCTAssertEqual(verified.productName, "Messages Diet Pro")
    }

    func testUnknownLicenseIsRejectedWithGumroadsMessage() async {
        let json = Data(#"{"success":false,"message":"That license does not exist for the provided product."}"#.utf8)
        let verifier = LicenseVerifier { _ in (json, self.response(404)) }

        let outcome = await verifier.verify(licenseKey: "BAD-KEY")

        XCTAssertEqual(outcome, .invalid("That license does not exist for the provided product."))
    }

    func testRefundedPurchaseIsRejected() async {
        let json = successJSON(refunded: true)
        let verifier = LicenseVerifier { _ in (json, self.response(200)) }

        let outcome = await verifier.verify(licenseKey: "KEY-123")

        guard case .invalid(let message) = outcome else {
            return XCTFail("a refunded purchase must not unlock Pro, got \(outcome)")
        }
        XCTAssertTrue(message.lowercased().contains("refunded"))
    }

    func testChargebackedPurchaseIsRejected() async {
        let json = successJSON(chargebacked: true)
        let verifier = LicenseVerifier { _ in (json, self.response(200)) }

        let outcome = await verifier.verify(licenseKey: "KEY-123")

        guard case .invalid = outcome else {
            return XCTFail("a chargebacked purchase must not unlock Pro, got \(outcome)")
        }
    }

    func testDisputedPurchaseIsRejectedUnlessTheDisputeWasWon() async {
        let lost = successJSON(disputed: true)
        let lostVerifier = LicenseVerifier { _ in (lost, self.response(200)) }
        guard case .invalid = await lostVerifier.verify(licenseKey: "KEY-123") else {
            return XCTFail("an unresolved dispute must not unlock Pro")
        }

        let won = successJSON(disputed: true, disputeWon: true)
        let wonVerifier = LicenseVerifier { _ in (won, self.response(200)) }
        guard case .valid = await wonVerifier.verify(licenseKey: "KEY-123") else {
            return XCTFail("a dispute the seller won must still unlock Pro")
        }
    }

    func testLicenseForAnotherProductIsRejected() async {
        let json = successJSON(productID: "SOME-OTHER-PRODUCT")
        let verifier = LicenseVerifier { _ in (json, self.response(200)) }

        let outcome = await verifier.verify(licenseKey: "KEY-123")

        guard case .invalid(let message) = outcome else {
            return XCTFail("a license for another product must not unlock Pro, got \(outcome)")
        }
        XCTAssertTrue(message.lowercased().contains("different product"))
    }

    func testEmptyKeyIsRejectedWithoutCallingTheNetwork() async {
        let verifier = LicenseVerifier { _ in
            XCTFail("an empty key must not be sent to Gumroad")
            throw URLError(.badURL)
        }

        let outcome = await verifier.verify(licenseKey: "   ")

        guard case .invalid = outcome else {
            return XCTFail("expected an invalid outcome for an empty key, got \(outcome)")
        }
    }

    func testNetworkFailureIsUnavailableNotInvalid() async {
        struct Boom: Error {}
        let verifier = LicenseVerifier { _ in throw Boom() }

        let outcome = await verifier.verify(licenseKey: "KEY-123")

        guard case .unavailable = outcome else {
            return XCTFail("a network failure must not revoke access, got \(outcome)")
        }
    }

    func testNonJSONServerFailureIsUnavailableNotInvalid() async {
        let verifier = LicenseVerifier { _ in (Data("<html>bad gateway</html>".utf8), self.response(502)) }

        let outcome = await verifier.verify(licenseKey: "KEY-123")

        guard case .unavailable = outcome else {
            return XCTFail("a server failure must not revoke access, got \(outcome)")
        }
    }

    func testLicenseStoreRoundTripAndOwnerOnlyPermissions() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("messages-diet-license-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LicenseStore(directory: directory)
        XCTAssertNil(store.load())

        let license = StoredLicense(
            licenseKey: "KEY-123",
            email: "buyer@example.com",
            purchaseID: "purchase-1",
            productName: "Messages Diet Pro",
            verifiedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        try store.save(license)

        XCTAssertEqual(store.load(), license)
        let permissions = try FileManager.default
            .attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)

        store.clear()
        XCTAssertNil(store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testCorruptStoredLicenseReadsAsNoLicense() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("messages-diet-license-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = LicenseStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)

        XCTAssertNil(store.load())
    }
}
