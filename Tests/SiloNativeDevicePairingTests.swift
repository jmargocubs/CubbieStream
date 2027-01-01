import Foundation

private final class SiloDevicePairingTestProtocol: URLProtocol {
    enum Mode {
        case available
        case disabled
        case approved
        case unsafeActivationURL
        case redirect
    }

    private static let lock = NSLock()
    private static var currentMode: Mode = .available
    private static var requests: [(path: String, method: String, body: Data?)] = []

    static func reset(_ mode: Mode) {
        lock.lock()
        currentMode = mode
        requests = []
        lock.unlock()
    }

    static func snapshot() -> [(path: String, method: String, body: Data?)] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    private func bodyData() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 256)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { return result }
            result.append(contentsOf: buffer.prefix(count))
        }
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let sentBody = bodyData()
        Self.lock.lock()
        let mode = Self.currentMode
        Self.requests.append((url.path, request.httpMethod ?? "", sentBody))
        Self.lock.unlock()

        var status: Int
        var body: String
        var headers = ["Content-Type": "application/json"]

        switch url.path {
        case "/proxy/api/v2/auth/device/capability":
            status = 200
            body = mode == .disabled
                ? #"{"state":"available","allowed":false,"protocol_versions":[2]}"#
                : #"{"state":"available","allowed":true,"protocol_versions":[2]}"#

        case "/proxy/api/v2/auth/device/start":
            status = 200
            let verificationURL = mode == .unsafeActivationURL
                ? "https://attacker.invalid/activate?user_code=4821-7730"
                : "https://silo.invalid/proxy/activate?user_code=4821-7730"
            body = """
            {
              "device_code":"fixture-device-code",
              "user_code":"4821-7730",
              "verification_uri_complete":"\(verificationURL)",
              "expires_in":300,
              "interval":1,
              "temporary":false
            }
            """

        case "/proxy/api/v2/auth/device/poll":
            status = 200
            body = """
            {
              "status":"approved",
              "temporary":false,
              "tokens":{
                "user":{"id":"fixture-account-id"},
                "expires_in":3600,
                "access_token":"fixture-access-token",
                "refresh_token":"fixture-refresh-token"
              }
            }
            """

        case "/proxy/api/v2/auth/device/cancel":
            status = 200
            body = #"{"status":"canceled"}"#

        default:
            status = 404
            body = #"{"error":"unexpected fixture path"}"#
        }

        if mode == .redirect && url.path == "/proxy/api/v2/auth/device/capability" {
            status = 302
            body = ""
            headers["Location"] = "https://attacker.invalid/capability"
        }

        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
struct SiloNativeDevicePairingTests {
    private static let baseURL = URL(string: "https://silo.invalid/proxy")!

    private static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SiloDevicePairingTestProtocol.self]
        return URLSession(configuration: configuration)
    }

    private static func jsonObject(_ data: Data?) -> [String: Any]? {
        guard let data,
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return value
    }

    static func main() async throws {
        do {
            _ = try SiloNativeDevicePairingClient(
                baseURL: URL(string: "http://silo.invalid/proxy")!,
                session: session()
            )
            preconditionFailure("Pairing must require HTTPS")
        } catch SiloNativeDevicePairingClient.PairingError.invalidEndpoint {
            // Expected.
        }

        SiloDevicePairingTestProtocol.reset(.available)
        let client = try SiloNativeDevicePairingClient(baseURL: baseURL, session: session())
        let available = await client.isAvailable()
        precondition(available, "An explicitly available v2 capability should be accepted")

        let capabilityRequests = SiloDevicePairingTestProtocol.snapshot()
        precondition(capabilityRequests.map(\.path) == ["/proxy/api/v2/auth/device/capability"])
        precondition(capabilityRequests[0].method == "GET")

        SiloDevicePairingTestProtocol.reset(.disabled)
        let disabledClient = try SiloNativeDevicePairingClient(baseURL: baseURL, session: session())
        let disabled = await disabledClient.isAvailable()
        precondition(!disabled, "Explicit capability denial must disable pairing")

        SiloDevicePairingTestProtocol.reset(.approved)
        let approvedClient = try SiloNativeDevicePairingClient(baseURL: baseURL, session: session())
        let pairing = try await approvedClient.start()
        precondition(pairing.userCode == "4821-7730")
        precondition(pairing.verificationURL.absoluteString ==
                     "https://silo.invalid/proxy/activate?user_code=4821-7730")

        let startRequest = SiloDevicePairingTestProtocol.snapshot().first
        precondition(startRequest?.path == "/proxy/api/v2/auth/device/start")
        precondition(startRequest?.method == "POST")
        let startBody = jsonObject(startRequest?.body)
        precondition(Set(startBody?.keys ?? Dictionary<String, Any>().keys) ==
                     Set(["client_purpose", "device_name", "device_platform"]))
        precondition(startBody?["client_purpose"] as? String == "device_login")
        precondition(startBody?["device_name"] as? String == "HayReel on iPhone")
        precondition(startBody?["device_platform"] as? String == "ios")

        let login = try await approvedClient.collect(pairing)
        precondition(login.accountID == "fixture-account-id")
        precondition(login.accessToken == "fixture-access-token")
        precondition(login.refreshToken == "fixture-refresh-token")
        precondition(login.expiresIn == 3600)

        let approvedRequests = SiloDevicePairingTestProtocol.snapshot()
        precondition(approvedRequests.map(\.path) ==
                     ["/proxy/api/v2/auth/device/start", "/proxy/api/v2/auth/device/poll"])
        let pollBody = jsonObject(approvedRequests.last?.body)
        precondition(pollBody?["device_code"] as? String == "fixture-device-code")

        await approvedClient.cancel(pairing)
        let canceledRequests = SiloDevicePairingTestProtocol.snapshot()
        precondition(canceledRequests.last?.path == "/proxy/api/v2/auth/device/cancel")
        precondition(canceledRequests.last?.method == "POST")
        precondition(jsonObject(canceledRequests.last?.body)?["device_code"] as? String ==
                     "fixture-device-code")

        SiloDevicePairingTestProtocol.reset(.unsafeActivationURL)
        let unsafeClient = try SiloNativeDevicePairingClient(baseURL: baseURL, session: session())
        do {
            _ = try await unsafeClient.start()
            preconditionFailure("A cross-origin activation URL must be rejected")
        } catch SiloNativeDevicePairingClient.PairingError.unsafeVerificationURL {
            // Expected.
        }
        precondition(SiloDevicePairingTestProtocol.snapshot().map(\.path) ==
                     ["/proxy/api/v2/auth/device/start"])

        SiloDevicePairingTestProtocol.reset(.redirect)
        let redirectClient = try SiloNativeDevicePairingClient(baseURL: baseURL, session: session())
        let redirected = await redirectClient.isAvailable()
        precondition(!redirected, "A redirect response must not grant capability")
        precondition(SiloDevicePairingTestProtocol.snapshot().map(\.path) ==
                     ["/proxy/api/v2/auth/device/capability"],
                     "The synthetic cross-origin redirect must not trigger another request")

        print("Silo native device pairing tests passed")
    }
}
