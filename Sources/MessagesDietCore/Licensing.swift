import Foundation

/// Messages Diet Pro is sold once on Gumroad. These constants are the only
/// places the product id, checkout link and license endpoint are written down.
public enum ProProduct {
    public static let productID = "MI-vHXRKDoH9lta0WigFPQ=="
    public static let checkoutURL = URL(string: "https://jacobscott5.gumroad.com/l/messages-diet-pro")!
    public static let verifyURL = URL(string: "https://api.gumroad.com/v2/licenses/verify")!
    public static let priceLabel = "$10"
}

/// What we keep on disk after Gumroad has accepted a license key.
public struct StoredLicense: Codable, Equatable, Sendable {
    public let licenseKey: String
    public let email: String?
    public let purchaseID: String?
    public let productName: String?
    public let verifiedAt: Date

    public init(
        licenseKey: String,
        email: String? = nil,
        purchaseID: String? = nil,
        productName: String? = nil,
        verifiedAt: Date = Date()
    ) {
        self.licenseKey = licenseKey
        self.email = email
        self.purchaseID = purchaseID
        self.productName = productName
        self.verifiedAt = verifiedAt
    }
}

/// Reads and writes the single license record in the app's support folder.
/// The file is created with owner-only permissions; it contains a license
/// key and the buyer's email, so it must never be committed or shared.
public struct LicenseStore {
    public let directory: URL

    public init(directory: URL = Cleaner.defaultSupportDirectory) {
        self.directory = directory
    }

    public var fileURL: URL { directory.appendingPathComponent("license.json") }

    public func load() -> StoredLicense? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StoredLicense.self, from: data)
    }

    public func save(_ license: StoredLicense) throws {
        let manager = FileManager.default
        try manager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(license)
        try data.write(to: fileURL, options: .atomic)
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// The parts of a successful Gumroad verification that we keep.
public struct VerifiedLicense: Equatable, Sendable {
    public let email: String?
    public let purchaseID: String?
    public let productName: String?

    public init(email: String?, purchaseID: String?, productName: String?) {
        self.email = email
        self.purchaseID = purchaseID
        self.productName = productName
    }
}

public enum LicenseVerificationOutcome: Equatable, Sendable {
    /// Gumroad accepted the key and the purchase is still in good standing.
    case valid(VerifiedLicense)
    /// Gumroad said the key is wrong, or the purchase was refunded.
    case invalid(String)
    /// We could not reach or understand Gumroad. Keep whatever access we had.
    case unavailable(String)
}

/// Talks to Gumroad's license verification endpoint. The transport is a
/// closure so tests can supply a canned response without a network.
public struct LicenseVerifier {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let transport: Transport

    public init(transport: @escaping Transport = { request in
        try await URLSession.shared.data(for: request)
    }) {
        self.transport = transport
    }

    /// POST /v2/licenses/verify, form-encoded, without incrementing the use
    /// count. Checking the license on every launch must not burn uses.
    public static func makeRequest(licenseKey: String) -> URLRequest {
        let key = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: ProProduct.verifyURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "product_id", value: ProProduct.productID),
            URLQueryItem(name: "license_key", value: key),
            URLQueryItem(name: "increment_uses_count", value: "false")
        ]
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)
        return request
    }

    public func verify(licenseKey: String) async -> LicenseVerificationOutcome {
        let key = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return .invalid("Enter the license key from your Gumroad receipt.")
        }

        do {
            let (data, response) = try await transport(Self.makeRequest(licenseKey: key))
            let status = (response as? HTTPURLResponse)?.statusCode

            // Gumroad answers a bad key with success:false, and may use a
            // non-2xx status for it. Read the body before judging the status.
            if let payload = try? JSONDecoder().decode(GumroadVerifyPayload.self, from: data) {
                return Self.interpret(payload)
            }

            if status == 429 {
                return .unavailable("Gumroad is limiting requests right now. Try again in a minute.")
            }
            if let status {
                return .unavailable("Gumroad sent an unexpected response (HTTP \(status)). Try again in a moment.")
            }
            return .unavailable("Gumroad sent an unexpected response. Try again in a moment.")
        } catch {
            return .unavailable("Could not reach Gumroad to check the license. Check your internet connection and try again.")
        }
    }

    static func interpret(_ payload: GumroadVerifyPayload) -> LicenseVerificationOutcome {
        guard payload.success else {
            return .invalid(payload.message ?? "Gumroad did not accept this license key.")
        }
        guard let purchase = payload.purchase else {
            return .invalid("Gumroad did not return a purchase for this license key.")
        }
        if purchase.refunded == true || purchase.chargebacked == true {
            return .invalid("This purchase was refunded or charged back, so the license is no longer active.")
        }
        if purchase.disputed == true && purchase.disputeWon != true {
            return .invalid("This purchase is disputed, so the license is not active.")
        }
        if let productID = purchase.productID, productID != ProProduct.productID {
            return .invalid("This license belongs to a different product.")
        }
        return .valid(VerifiedLicense(
            email: purchase.email,
            purchaseID: purchase.id,
            productName: purchase.productName
        ))
    }
}

struct GumroadVerifyPayload: Decodable {
    let success: Bool
    let message: String?
    let purchase: GumroadPurchase?
}

struct GumroadPurchase: Decodable {
    let id: String?
    let productID: String?
    let productName: String?
    let email: String?
    let refunded: Bool?
    let chargebacked: Bool?
    let disputed: Bool?
    let disputeWon: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case productID = "product_id"
        case productName = "product_name"
        case email
        case refunded
        case chargebacked
        case disputed
        case disputeWon = "dispute_won"
    }
}
