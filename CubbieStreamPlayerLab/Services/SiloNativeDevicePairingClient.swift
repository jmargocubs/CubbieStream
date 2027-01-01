import Foundation

/// Device-code sign-in for a native Silo server.
///
/// This client never opens the activation URL or approves a request. The user
/// must complete approval on a separately signed-in device.
struct SiloNativeDevicePairingClient {
    struct Pairing: Sendable {
        let userCode: String
        let verificationURL: URL
        fileprivate let deviceCode: String
        fileprivate let deadline: Date
        fileprivate let pollInterval: TimeInterval
    }

    enum PairingError: LocalizedError {
        case invalidEndpoint
        case invalidResponse
        case unsafeVerificationURL
        case expired
        case denied
        case canceled
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint: "Code sign-in requires an HTTPS Silo server address."
            case .invalidResponse: "Silo returned an unexpected device-pairing response."
            case .unsafeVerificationURL:
                "The server returned an activation link on a different address. Pairing was stopped."
            case .expired: "The pairing code expired. Start pairing again."
            case .denied: "The pairing request was denied."
            case .canceled: "The pairing request was canceled."
            case .httpStatus(let code): "Silo returned HTTP \(code) during pairing."
            }
        }
    }

    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, session: URLSession = .shared) throws {
        guard baseURL.scheme?.lowercased() == "https",
              baseURL.host != nil,
              baseURL.user == nil, baseURL.password == nil,
              baseURL.query == nil, baseURL.fragment == nil else {
            throw PairingError.invalidEndpoint
        }
        self.baseURL = baseURL
        self.session = session
    }

    /// Checks the optional device-login capability. Missing `allowed` is not
    /// treated as denial; explicit denial, disabled state, or no v2 support is.
    func isAvailable() async -> Bool {
        guard let url = endpoint("/api/v2/auth/device/capability") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(
                for: request, delegate: SiloPairingNoRedirects()
            )
            guard let http = response as? HTTPURLResponse,
                  sameOrigin(http.url, baseURL),
                  (200..<300).contains(http.statusCode),
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }

            return object["state"] as? String == "available"
                && object["allowed"] as? Bool != false
                && (object["protocol_versions"] as? [Int])?.contains(2) == true
        } catch {
            return false
        }
    }

    func start() async throws -> Pairing {
        let data = try JSONSerialization.data(withJSONObject: [
            "client_purpose": "device_login", "device_name": "HayReel on iPhone", "device_platform": "ios"
        ])
        let response: StartResponse
        do {
            response = try await post("/api/v2/auth/device/start", body: data, as: StartResponse.self)
        } catch let error as HTTPFailure {
            throw PairingError.httpStatus(error.status)
        }
        guard !response.deviceCode.isEmpty,
              !response.userCode.isEmpty,
              response.expiresIn > 0,
              response.interval > 0, response.temporary == false,
              let rawURL = response.verificationUriComplete,
              let verificationURL = URL(string: rawURL),
              safeActivationURL(verificationURL) else {
            throw PairingError.unsafeVerificationURL
        }

        return Pairing(
            userCode: response.userCode,
            verificationURL: verificationURL,
            deviceCode: response.deviceCode,
            deadline: Date().addingTimeInterval(TimeInterval(min(response.expiresIn, 1800))),
            pollInterval: TimeInterval(response.interval)
        )
    }

    /// Polls until approval, terminal state, cancellation, or expiry.
    /// A 429 honors Retry-After and is bounded by the current expiry deadline.
    func collect(_ pairing: Pairing) async throws -> SiloNativeCollectionsClient.Login {
        var deadline = pairing.deadline
        let maximumDeadline = Date().addingTimeInterval(1800)
        var interval = max(1, pairing.pollInterval)

        while !Task.isCancelled {
            guard Date() < deadline else { throw PairingError.expired }
            try await Task.sleep(for: .seconds(min(interval, max(0, deadline.timeIntervalSinceNow))))
            try Task.checkCancellation()
            guard Date() < deadline else { throw PairingError.expired }

            let body = try JSONSerialization.data(withJSONObject: [
                "device_code": pairing.deviceCode
            ])
            do {
                let result: PollResponse = try await post(
                    "/api/v2/auth/device/poll", body: body, as: PollResponse.self
                )

                if let expiresAt = result.expiresAt.flatMap(Self.parseDate) {
                    deadline = min(maximumDeadline, expiresAt)
                }
                if let pollAfter = result.pollAfter, pollAfter > 0 {
                    interval = TimeInterval(pollAfter)
                }

                switch result.status.lowercased() {
                case "pending":
                    continue
                case "denied":
                    throw PairingError.denied
                case "canceled", "cancelled":
                    throw PairingError.canceled
                case "expired", "consumed":
                    throw PairingError.expired
                case "approved":
                    guard result.temporary == false, let tokens = result.tokens,
                          !tokens.accessToken.isEmpty,
                          !tokens.refreshToken.isEmpty,
                          !tokens.user.id.isEmpty,
                          tokens.expiresIn > 0 else {
                        throw PairingError.invalidResponse
                    }
                    return SiloNativeCollectionsClient.Login(
                        accountID: tokens.user.id,
                        accessToken: tokens.accessToken,
                        refreshToken: tokens.refreshToken,
                        expiresIn: tokens.expiresIn
                    )
                default:
                    throw PairingError.invalidResponse
                }
            } catch let error as PairingError {
                throw error
            } catch {
                if let http = error as? HTTPFailure, http.status == 429 {
                    let retry = http.retryAfter ?? max(interval, 2)
                    interval = max(1, retry)
                    continue
                }
                if let http = error as? HTTPFailure { throw PairingError.httpStatus(http.status) }
                throw error
            }
        }
        throw CancellationError()
    }

    /// Best-effort withdrawal. Safe to call after local cancellation or expiry.
    func cancel(_ pairing: Pairing) async {
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "device_code": pairing.deviceCode
        ]) else { return }
        _ = try? await post("/api/v2/auth/device/cancel", body: body, as: CancelResponse.self)
    }

    private struct StartResponse: Decodable {
        let deviceCode: String
        let userCode: String
        let verificationUriComplete: String?
        let expiresIn: Int
        let interval: Int
        let temporary: Bool
    }

    private struct PollResponse: Decodable {
        let status: String
        let pollAfter: Int?
        let opened: Bool?
        let profileId: String?
        let profileToken: String?
        let temporary: Bool?
        let expiresAt: String?
        let tokens: TokenPair?
    }

    private struct TokenPair: Decodable {
        let user: User
        let expiresIn: Int64
        let accessToken: String
        let refreshToken: String
    }

    private struct User: Decodable { let id: String }
    private struct CancelResponse: Decodable { let status: String? }

    private struct HTTPFailure: Error {
        let status: Int
        let retryAfter: TimeInterval?
    }

    private func post<Response: Decodable>(
        _ path: String, body: Data, as type: Response.Type
    ) async throws -> Response {
        guard let url = endpoint(path) else { throw PairingError.invalidEndpoint }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await session.data(
            for: request, delegate: SiloPairingNoRedirects()
        )
        guard let http = response as? HTTPURLResponse,
              sameOrigin(http.url, baseURL) else {
            throw PairingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                .flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            throw HTTPFailure(status: http.statusCode, retryAfter: retry)
        }
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(type, from: data)
        } catch {
            throw PairingError.invalidResponse
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func endpoint(_ path: String) -> URL? {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let prefix = (components?.percentEncodedPath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components?.percentEncodedPath = (prefix.isEmpty ? "" : "/" + prefix) + path
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    private func safeActivationURL(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.user == nil, url.password == nil else { return false }
        return sameOrigin(url, baseURL)
    }

    private func sameOrigin(_ candidate: URL?, _ expected: URL) -> Bool {
        guard let candidate,
              let leftScheme = candidate.scheme?.lowercased(),
              let rightScheme = expected.scheme?.lowercased(),
              let leftHost = candidate.host?.lowercased(),
              let rightHost = expected.host?.lowercased() else { return false }
        func port(_ url: URL, _ scheme: String) -> Int {
            url.port ?? (scheme == "https" ? 443 : 80)
        }
        return leftScheme == rightScheme && leftHost == rightHost
            && port(candidate, leftScheme) == port(expected, rightScheme)
    }
}

private final class SiloPairingNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
