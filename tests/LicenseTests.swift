import Foundation

// Compile with LICENSE_TESTS. URLProtocol replaces both licensing services and
// the manager uses a fresh in-memory Keychain per test case.
final class Stub: URLProtocol {
    static var requests: [URL] = []
    static var code = 200
    static var body = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.requests.append(url)
        let response = HTTPURLResponse(url: url, statusCode: Self.code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct LicenseTests {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let session = URLSession(configuration: config)
        let seed = ["instance-id":"mac-12345678"]
        let original = LicenseManager(session: session, seed: ["license-key":"legacy"])
        precondition(original.licenseKind == .byok && original.storedLicenseKey == "legacy")
        do { try await original.activateLicense("replacement"); fatalError() } catch LicenseManager.Failure.alreadyLinked {}
        precondition(Stub.requests.isEmpty && original.storedLicenseKey == "legacy")

        #if IMPORTED_LIFETIME
        let converted = LicenseManager(session: session, seed: seed)
        Stub.body = #"{"activated":true,"valid":true,"kind":"byok","instance":{"id":"migrated-id"}}"#
        try await converted.activateLicense("Original-key")
        precondition(converted.storedLicenseKey == "Original-key" && converted.licenseKind == .byok)
        precondition(Stub.requests.last?.host == LicenseManager.workerURL.host)
        Stub.body = #"{"valid":true,"kind":"byok","instance":{"id":"migrated-id"},"deactivated":true}"#
        try await original.deactivateLicense()
        precondition(!original.hasStoredLicense && Stub.requests.last?.path == "/v1/licenses/deactivate")
        #else
        for (product, kind) in [(1352278, LicenseKind.pro), (42, .byok)] {
            let client = LicenseManager(session: session, seed: seed)
            Stub.body = #"{"activated":true,"meta":{"product_id":\#(product)},"instance":{"id":"legacy-id"}}"#
            try await client.activateLicense("  legacy-test  ")
            precondition(client.licenseKind == kind && !client.usesWorker)
            precondition(Stub.requests.last?.host == "api.lemonsqueezy.com")
            try await client.deactivateLicense()
            precondition(!client.hasStoredLicense && Stub.requests.last?.absoluteString == "https://api.lemonsqueezy.com/v1/licenses/deactivate")
        }
        #endif
        let key = "TL-" + String(repeating: "a", count: 40)
        let client = LicenseManager(session: session, seed: seed)
        let count = Stub.requests.count
        do { try await client.activateLicense("tl-abc"); fatalError() } catch LicenseManager.Failure.denied {}
        precondition(Stub.requests.count == count)
        Stub.body = #"{"valid":true,"activated":true,"kind":"pro","instance":{"id":"seat"}}"#
        try await client.activateLicense("  " + key.uppercased() + "\n")
        precondition(client.usesWorker && client.licenseKind == .pro && client.storedLicenseKey == key)
        precondition(Stub.requests.last?.host == LicenseManager.workerURL.host)
        Stub.code = 503
        do { try await client.deactivateLicense(); fatalError() } catch LicenseManager.Failure.unavailable {}
        precondition(client.storedLicenseKey == key)
        Stub.code = 200
        Stub.body = #"{"deactivated":true}"#
        try await client.deactivateLicense()
        precondition(!client.hasStoredLicense)
        for code in [403, 503, 200] {
            var stored = seed
            stored["worker-purchase-v1"] = #"{"key":"\#(key)","kind":"byok","instance":"seat","suspended":false}"#
            let restored = LicenseManager(session: session, seed: stored)
            Stub.code = code
            Stub.body = code == 403 ? #"{"valid":false}"# : #"{"valid":true,"kind":"byok","instance":{"id":"seat"}}"#
            await restored.revalidateIfNeeded()
            precondition(restored.hasStoredLicense && restored.isLicensed == (code != 403))
            precondition(Stub.requests.last?.path == "/v1/licenses/validate")
        }
        print("PASS: legacy BYOK and Pro, Worker routing, persistence, offline access, denial and deactivation")
    }
}
