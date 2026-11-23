import Foundation

private final class NativeSiloProbeProtocol: URLProtocol {
    enum Mode: Equatable { case native, compatibleMissing, unauthorized, redirectedNative }
    static var mode: Mode = .native
    static var seenPaths: [String] = []
    static let lock = NSLock()

    static func reset(_ newMode: Mode) {
        lock.lock(); defer { lock.unlock() }
        mode = newMode
        seenPaths = []
    }

    static func paths() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return seenPaths
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { client?.urlProtocolDidFinishLoading(self); return }
        Self.lock.lock()
        Self.seenPaths.append(url.path)
        let mode = Self.mode
        Self.lock.unlock()

        let status: Int
        var body = "{}"
        var responseURL = url
        if mode == .unauthorized && url.path.hasSuffix("/Users/AuthenticateByName") {
            status = 401
        } else if (mode == .native || mode == .redirectedNative) && url.path.hasSuffix("/api/v2/system/info") {
            status = 200
            body = #"{"api_major":2,"server_version":"1.0.0","contract_digest":"digest","links":{"openapi":"/api/v2/openapi.json","capabilities":"/api/v2/capabilities"}}"#
            if case .redirectedNative = mode { responseURL = URL(string: "https://other.invalid/api/v2/system/info")! }
        } else if mode == .native || mode == .redirectedNative {
            status = 404
        } else if mode == .compatibleMissing {
            status = 404
        } else {
            status = 200
        }
        let response = HTTPURLResponse(url: responseURL, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
struct SiloNativeAPIProbeTests {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NativeSiloProbeProtocol.self]
        return URLSession(configuration: configuration)
    }

    static func main() async throws {
        let base = URL(string: "https://silo.invalid/proxy")!
        precondition(SiloNativeAPIProbe.endpointURL(base)?.path == "/proxy/api/v2/system/info",
                     "Native discovery preserves a reverse-proxy path prefix")

        NativeSiloProbeProtocol.reset(.native)
        let detected = await SiloNativeAPIProbe.detect(serverURL: base, session: session())
        precondition(detected?.version == "1.0.0")
        precondition(NativeSiloProbeProtocol.paths() == ["/proxy/api/v2/system/info"])

        NativeSiloProbeProtocol.reset(.native)
        let probe = try await MediaServerAdapterFactory.probe(provider: .silo, serverURL: base,
                                                               session: session())
        precondition(probe.productName == "Silo native API")
        precondition(probe.warning == SiloNativeAPIProbe.compatibilityMessage)
        precondition(NativeSiloProbeProtocol.paths() == ["/proxy/System/Info/Public", "/proxy/api/v2/system/info"])

        NativeSiloProbeProtocol.reset(.native)
        do {
            _ = try await SiloMediaServerAdapter(session: session()).authenticate(serverURL: base,
                                                                                   username: "user", password: "pass")
            preconditionFailure("Native Silo address must not be mistaken for bad credentials")
        } catch let error as SiloEndpointError {
            precondition(error.localizedDescription == SiloNativeAPIProbe.compatibilityMessage)
            precondition(!SiloMediaServerAdapter().isAuthenticationFailure(error))
        }
        precondition(NativeSiloProbeProtocol.paths() == ["/proxy/api/v2/system/info"],
                     "Native API recognition happens before the password is submitted")

        NativeSiloProbeProtocol.reset(.compatibleMissing)
        do {
            _ = try await MediaServerAdapterFactory.probe(provider: .silo, serverURL: base,
                                                           session: session())
            preconditionFailure("An unrecognized 404 must remain a compatible-route error")
        } catch JellyfinAPIError.signInRouteMissing(let status) {
            precondition(status == 404)
        }

        NativeSiloProbeProtocol.reset(.native)
        do {
            _ = try await MediaServerAdapterFactory.probe(provider: .jellyfin, serverURL: base,
                                                           session: session())
            preconditionFailure("Jellyfin's route classifier must remain unchanged")
        } catch JellyfinAPIError.signInRouteMissing(let status) {
            precondition(status == 404)
        }
        precondition(NativeSiloProbeProtocol.paths() == ["/proxy/System/Info/Public"],
                     "Jellyfin never performs Silo-native discovery")

        NativeSiloProbeProtocol.reset(.unauthorized)
        do {
            _ = try await SiloMediaServerAdapter(session: session()).authenticate(serverURL: base,
                                                                                   username: "user", password: "wrong")
            preconditionFailure("A real auth rejection must remain an auth rejection")
        } catch JellyfinAPIError.unauthorized {
            precondition(SiloMediaServerAdapter().isAuthenticationFailure(JellyfinAPIError.unauthorized))
        }
        precondition(NativeSiloProbeProtocol.paths() == ["/proxy/api/v2/system/info",
                                                          "/proxy/Users/AuthenticateByName"],
                     "A 401 does not trigger native discovery after credentials were sent")

        NativeSiloProbeProtocol.reset(.redirectedNative)
        let redirected = await SiloNativeAPIProbe.detect(serverURL: base, session: session())
        precondition(redirected == nil, "A cross-origin redirect must not identify another server as this Silo")
        print("Silo native endpoint discovery tests passed")
    }
}
