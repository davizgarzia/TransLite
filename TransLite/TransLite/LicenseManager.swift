import Foundation
import Security
import IOKit

/// Which product a license key belongs to.
enum LicenseKind: String, Codable {
    /// Pro subscription: translations run through our proxy with high limits.
    case pro
    /// Lifetime BYOK license: unlocks configuring the user's own API keys.
    case byok
}

/// Manages license validation and the per-device identifier, both persisted
/// in the Keychain. The app has three states: free tier (default), Pro
/// subscriber, or BYOK licensed.
final class LicenseManager {
    static let shared = LicenseManager()

    // LemonSqueezy product ids used to tell a Pro subscription key from a
    // BYOK lifetime key. Must match PRO_PRODUCT_IDS in worker/src/license.ts.
    private static let proProductIDs: Set<Int> = [
        1352278  // TransLite Pro
    ]

    // Keep the historical service name: existing licenses and instance ids
    // were stored under it before the trial was removed.
    #if LICENSE_SANDBOX
    private let service = "com.translite.trial.sandbox"
    #else
    private let service = "com.translite.trial"
    #endif
    private let licenseKey = "license-key"
    private let licenseKindKey = "license-kind"
    private let licenseInstanceKey = "license-instance-id"

    private let session: URLSession
    private let purchaseKey = "worker-purchase-v1"

    // A single Keychain item prevents a partially saved purchase from being
    // mistaken for a historical, untyped BYOK license.
    private struct Purchase: Codable, Equatable {
        let key: String
        let kind: LicenseKind
        let instance: String
        var suspended: Bool
    }

    private var purchase: Purchase? {
        guard let json = getString(forKey: purchaseKey) else { return nil }
        return try? JSONDecoder().decode(Purchase.self, from: Data(json.utf8))
    }

    private func persist(_ record: Purchase) -> Bool {
        guard let data = try? JSONEncoder().encode(record) else { return false }
        return saveString(String(decoding: data, as: UTF8.self), forKey: purchaseKey)
    }

    #if LICENSE_TESTS
    private var storage: [String: String]
    init(session: URLSession = .shared, seed: [String: String] = [:]) {
        self.session = session
        self.storage = seed
    }
    #else
    private init() { session = .shared }
    #endif

    static var workerURL: URL {
        #if LICENSE_SANDBOX
        return URL(string: "https://translite-licenses-sandbox.translite-api.workers.dev")!
        #else
        return URL(string: "https://translite-api.translite-api.workers.dev")!
        #endif
    }

    var usesWorker: Bool { purchase != nil }
    var hasStoredLicense: Bool { usesWorker || getLicenseKey() != nil }
    var hasProPurchase: Bool { (purchase?.kind ?? licenseKind) == .pro }

    enum Failure: LocalizedError {
        case denied, unavailable, storage, alreadyLinked
        var errorDescription: String? {
            switch self {
            case .denied: return "Check your license key and device limit."
            case .unavailable: return "Couldn’t reach the license service. Try again."
            case .storage: return "Couldn’t update your login keychain. Please unlock it and try again."
            case .alreadyLinked: return "Remove your current license before adding another."
            }
        }
    }

    private struct Reply: Decodable {
        struct Instance: Decodable { let id: String }
        let activated: Bool?
        let valid: Bool?
        let deactivated: Bool?
        let kind: LicenseKind?
        let instance: Instance?
    }

    private func call(_ action: String, key: String, instance: String? = nil) async throws -> Reply {
        var request = URLRequest(url: Self.workerURL.appendingPathComponent("v1/licenses/" + action))
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = ["license_key": key]
        if let instance { body["instance_id"] = instance }
        else { body["instance_name"] = deviceId }
        request.httpBody = try JSONEncoder().encode(body)
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { throw Failure.unavailable }
        if http.statusCode == 403,
           (try? JSONDecoder().decode(Reply.self, from: data))?.valid == false { throw Failure.denied }
        guard http.statusCode == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Failure.unavailable }
        return reply
    }

    @MainActor private var checking = false
    @MainActor private var nextCheck = Date.distantPast

    // Keep the last known entitlement on connectivity failures. Retain the
    // activation on a server denial so a recovered subscription can resume.
    @MainActor func revalidateIfNeeded() async {
        guard !checking, Date() >= nextCheck, var current = purchase else { return }
        checking = true
        defer { checking = false }
        nextCheck = Date().addingTimeInterval(60)
        let suspended: Bool
        do {
            let reply = try await call("validate", key: current.key)
            guard reply.valid == true, reply.kind == current.kind,
                  reply.instance?.id == current.instance else { return }
            suspended = false
        } catch Failure.denied {
            suspended = true
        } catch { return }
        guard purchase == current else { return }
        if current.suspended != suspended {
            current.suspended = suspended
            guard persist(current) else { return }
        }
        nextCheck = Date().addingTimeInterval(suspended ? 60 : 900)
    }

    // MARK: - License Management

    var isLicensed: Bool {
        licenseKind != nil
    }

    /// The stored license key, needed by the proxy for Pro requests.
    var storedLicenseKey: String? {
        if let purchase { return purchase.suspended ? nil : purchase.key }
        return getLicenseKey()
    }

    /// Kind of the stored license. Licenses saved before kinds existed
    /// (early BYOK buyers) have no stored kind and default to .byok.
    var licenseKind: LicenseKind? {
        if let purchase { return purchase.suspended ? nil : purchase.kind }
        guard getLicenseKey() != nil else { return nil }
        guard let raw = getString(forKey: licenseKindKey),
              let kind = LicenseKind(rawValue: raw) else { return .byok }
        return kind
    }

    @MainActor func activateLicense(_ raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw Failure.denied }
        guard !hasStoredLicense else { throw Failure.alreadyLinked }

        if key.uppercased().hasPrefix("TL-") {
            let canonical = "TL-" + key.dropFirst(3).lowercased()
            guard canonical.utf8.count == 43,
                  canonical.dropFirst(3).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw Failure.denied }
            return try await activateWorker(canonical)
        }

        #if LICENSE_SANDBOX && !LICENSE_TESTS
        // Never consume a real Lemon Squeezy seat from the isolated test app.
        throw Failure.denied
        #elseif IMPORTED_LIFETIME && !LICENSE_SANDBOX
        // Enable only after the final Lemon Squeezy snapshot and Worker cutover.
        return try await activateWorker(key)
        #else
        guard let result = await validateWithLemonSqueezy(key) else { throw Failure.denied }
        let kind: LicenseKind = Self.proProductIDs.contains(result.productID) ? .pro : .byok
        guard saveString(kind.rawValue, forKey: licenseKindKey),
              result.instanceID.map({ saveString($0, forKey: licenseInstanceKey) }) ?? true,
              saveString(key, forKey: licenseKey) else { throw Failure.storage }
        if result.instanceID == nil { deleteString(forKey: licenseInstanceKey) }
        #endif
    }

    @MainActor private func activateWorker(_ canonical: String) async throws {
        let reply = try await call("activate", key: canonical)
        guard reply.activated == true, reply.valid == true, let kind = reply.kind,
              let id = reply.instance?.id, !id.isEmpty else { throw Failure.unavailable }
        guard persist(Purchase(key: canonical, kind: kind, instance: id, suspended: false)) else {
            _ = try? await call("deactivate", key: canonical, instance: id)
            throw Failure.storage
        }
        nextCheck = Date().addingTimeInterval(900)
    }

    @MainActor func deactivateLicense() async throws {
        if let current = purchase {
            let response = try await call("deactivate", key: current.key, instance: current.instance)
            guard response.deactivated == true else { throw Failure.unavailable }
            deleteString(forKey: purchaseKey)
            guard purchase == nil else { throw Failure.storage }
            return
        }
        #if IMPORTED_LIFETIME && !LICENSE_SANDBOX
        if let key = getLicenseKey(), licenseKind == .byok {
            // Some early builds saved the device but not the activation UUID.
            // Look up the current UUID without consuming a second seat.
            let record = try await call("validate", key: key)
            guard record.valid == true, record.kind == .byok,
                  let id = record.instance?.id, !id.isEmpty else { throw Failure.unavailable }
            let response = try await call("deactivate", key: key, instance: id)
            guard response.deactivated == true else { throw Failure.unavailable }
            removeLicense()
            return
        }
        #endif
        if let key = getLicenseKey(), let instanceID = getString(forKey: licenseInstanceKey) {
            var request = URLRequest(url: URL(string: "https://api.lemonsqueezy.com/v1/licenses/deactivate")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = try JSONEncoder().encode(["license_key": key, "instance_id": instanceID])
            // Preserve the original best-effort behavior for legacy installs.
            _ = try? await session.data(for: request)
        }
        removeLicense()
    }

    /// Validates a license key with LemonSqueezy's API
    /// - Returns: the product id and activation instance id when valid,
    ///   nil otherwise
    private func validateWithLemonSqueezy(_ licenseKey: String) async -> (productID: Int, instanceID: String?)? {
        let url = URL(string: "https://api.lemonsqueezy.com/v1/licenses/activate")!

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Get a unique instance identifier for this Mac
        let instanceId = getOrCreateInstanceId()

        let body: [String: Any] = [
            "license_key": licenseKey,
            "instance_name": instanceId
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await session.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                return nil
            }

            // 200 = activated, 400 = already activated (which is fine)
            if httpResponse.statusCode == 200 || httpResponse.statusCode == 400 {
                // Parse response to check if valid
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let meta = json["meta"] as? [String: Any]
                    // product_id distinguishes Pro subscription from BYOK
                    let productID = meta?["product_id"] as? Int ?? -1
                    // The activation instance is needed to free the seat
                    // on deactivation
                    let instance = json["instance"] as? [String: Any]
                    let instanceID = instance?["id"] as? String

                    // Check if license is valid (activated or already activated)
                    if let activated = json["activated"] as? Bool, activated {
                        return (productID, instanceID)
                    }
                    // Check for "already activated" error (still valid)
                    if let error = json["error"] as? String,
                       error.contains("already") {
                        return (productID, instanceID)
                    }
                    // Check meta for valid status
                    if let valid = meta?["valid"] as? Bool, valid {
                        return (productID, instanceID)
                    }
                }
            }

            return nil
        } catch {
            print("License validation error: \(error)")
            return nil
        }
    }

    func removeLicense() {
        deleteString(forKey: purchaseKey)
        deleteLicenseKey()
        deleteString(forKey: licenseKindKey)
        deleteString(forKey: licenseInstanceKey)
    }

    // MARK: - Device Identity

    /// Stable per-Mac identifier, also used by the free-tier proxy for
    /// daily quota accounting.
    var deviceId: String {
        getOrCreateInstanceId()
    }

    /// Gets or creates a unique instance identifier for this Mac
    private func getOrCreateInstanceId() -> String {
        let instanceKey = "instance-id"

        if let existingId = getString(forKey: instanceKey) {
            return existingId
        }

        // Create a new instance ID based on hardware UUID or generate random
        let newId: String
        if let hardwareUUID = getHardwareUUID() {
            newId = "mac-\(hardwareUUID.prefix(8))"
        } else {
            newId = "mac-\(UUID().uuidString.prefix(8))"
        }

        saveString(newId, forKey: instanceKey)
        return newId
    }

    /// Gets the hardware UUID of this Mac
    private func getHardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }

        guard let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String else {
            return nil
        }

        return uuid
    }

    // MARK: - Keychain Helpers

    @discardableResult
    private func saveString(_ value: String, forKey key: String) -> Bool {
        #if LICENSE_TESTS
        storage[key] = value
        return true
        #else
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
        #endif
    }

    private func getString(forKey key: String) -> String? {
        #if LICENSE_TESTS
        return storage[key]
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
        #endif
    }

    private func saveLicenseKey(_ key: String) {
        saveString(key, forKey: licenseKey)
    }

    private func getLicenseKey() -> String? {
        getString(forKey: licenseKey)
    }

    private func deleteString(forKey key: String) {
        #if LICENSE_TESTS
        storage.removeValue(forKey: key)
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }

    private func deleteLicenseKey() {
        deleteString(forKey: licenseKey)
    }

    // MARK: - Debug Methods

    #if DEBUG
    /// Saves a fake license locally WITHOUT LemonSqueezy validation —
    /// the real activateLicense would reject any non-purchased key.
    func debugActivateLicense(kind: LicenseKind) {
        saveLicenseKey("DEBUG-LICENSE-KEY")
        saveString(kind.rawValue, forKey: licenseKindKey)
    }
    #endif
}
