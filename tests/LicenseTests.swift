import Foundation

// Compile with LICENSE_TESTS. URLProtocol replaces the licensing service and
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

        #if !LICENSE_SANDBOX
        for code in [503, 403, 200] {
            var legacy = seed
            legacy["license-key"] = "Original-key"
            let installed = LicenseManager(session: session, seed: legacy)
            Stub.code = code
            Stub.body = code == 403 ? #"{"valid":false}"# : #"{"valid":true,"kind":"byok","instance":{"id":"migrated-id"}}"#
            let before = Stub.requests.count
            await installed.revalidateIfNeeded()
            precondition(Stub.requests.count == before + 1)
            precondition(Stub.requests.last?.path == "/v1/licenses/validate")
            precondition(installed.usesWorker == (code != 503) && installed.hasStoredLicense)
            precondition(installed.isLicensed == (code != 403))
            if code == 200 {
                Stub.body = #"{"deactivated":true}"#
                try await installed.deactivateLicense()
                precondition(!installed.hasStoredLicense)
            }
        }
        let converted = LicenseManager(session: session, seed: seed)
        Stub.body = #"{"activated":true,"valid":true,"kind":"byok","instance":{"id":"migrated-id"}}"#
        try await converted.activateLicense("Original-key")
        precondition(converted.storedLicenseKey == "Original-key" && converted.licenseKind == .byok)
        precondition(Stub.requests.last?.host == LicenseManager.workerURL.host)
        Stub.body = #"{"valid":true,"kind":"byok","instance":{"id":"migrated-id"},"deactivated":true}"#
        try await original.deactivateLicense()
        precondition(!original.hasStoredLicense && Stub.requests.last?.path == "/v1/licenses/deactivate")
        #else
        let isolated = LicenseManager(session: session, seed: seed)
        do { try await isolated.activateLicense("Original-key"); fatalError() } catch LicenseManager.Failure.denied {}
        precondition(Stub.requests.isEmpty)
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
        precondition(Stub.requests.allSatisfy { $0.host == LicenseManager.workerURL.host })
        print("PASS: Lifetime and Pro, Worker routing, persistence, offline access, denial and deactivation")
    }
}
