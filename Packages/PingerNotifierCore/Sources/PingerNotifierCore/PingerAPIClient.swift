import Foundation

// MARK: - Errors

/// Errors from the Pinger API.
public enum PingerAPIError: Error, Sendable, Equatable, LocalizedError {
    /// `GET /v1/activate/status` returned `status: "invalid"` (400 or 404).
    /// The poll token is unknown or the login was removed. Start a new Log In.
    case invalidLogin(message: String)
    /// The server returned `ok: false` with an error message.
    case server(statusCode: Int, message: String)
    /// The server returned an unexpected HTTP status with no readable error.
    case unexpectedStatusCode(Int)
    /// The response was not HTTP or was missing required fields.
    case invalidResponse
    /// The response body could not be decoded.
    case decoding(String)
    /// The request did not reach the server (offline, timeout, cancelled).
    case transport(String)
    /// No Firebase ID token is available (not signed in to Firebase Auth).
    case notSignedIn
    /// The push token is empty, too long, or contains whitespace. Never sent.
    case invalidPushToken

    public var errorDescription: String? {
        switch self {
        case .invalidLogin(let message):
            return message
        case .server(_, let message):
            return message
        case .unexpectedStatusCode, .invalidResponse, .decoding:
            return "Something went wrong talking to usepinger.com. Try again."
        case .transport:
            return "Can't reach usepinger.com. Check your connection and try again."
        case .notSignedIn:
            return "Your sign-in has expired. Sign out, then Log In again."
        case .invalidPushToken:
            return "This app didn't get a valid push token. Try again later."
        }
    }

    /// Whether a retry might succeed without user action. Polling keeps going on these.
    public var isTransient: Bool {
        switch self {
        case .transport:
            return true
        case .server(let code, _), .unexpectedStatusCode(let code):
            return code >= 500 || code == 429
        case .invalidLogin, .invalidResponse, .decoding, .notSignedIn, .invalidPushToken:
            return false
        }
    }
}

// MARK: - Client

/// The Pinger activation API used to Log In with a Login Code.
public protocol PingerAPIClientProtocol: Sendable {
    /// `POST /v1/activate/mint`. Returns a new Login Code.
    func mintLoginCode(platform: NotifierPlatform) async throws -> LoginCodeSession
    /// `GET /v1/activate/status` with `Authorization: Bearer <pollToken>`.
    func activationStatus(pollToken: String) async throws -> ActivationStatus
}

/// `URLSession` implementation of ``PingerAPIClientProtocol``.
public struct URLSessionPingerAPIClient: PingerAPIClientProtocol {
    public static let defaultBaseURL = URL(string: "https://api.usepinger.com/v1")!

    public let baseURL: URL
    private let session: URLSession
    private let now: @Sendable () -> Date

    public init(
        baseURL: URL = URLSessionPingerAPIClient.defaultBaseURL,
        session: URLSession = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.now = now
    }

    public func mintLoginCode(platform: NotifierPlatform) async throws -> LoginCodeSession {
        var request = URLRequest(url: baseURL.appending(path: "activate/mint"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(MintRequestBody(platform: platform.rawValue))

        let (data, http) = try await perform(request)
        guard (200..<300).contains(http.statusCode) else {
            throw Self.error(from: data, statusCode: http.statusCode)
        }
        let body = try Self.decode(MintResponseBody.self, from: data)
        guard body.ok else { throw Self.error(from: data, statusCode: http.statusCode) }

        return LoginCodeSession(
            userCode: body.userCode,
            userCodeFormatted: body.userCodeFormatted,
            pollToken: body.pollToken,
            expiresAt: body.expiresAt,
            expiresInSeconds: body.expiresInSeconds,
            activateURL: body.activateUrl,
            mintedAt: now()
        )
    }

    public func activationStatus(pollToken: String) async throws -> ActivationStatus {
        var request = URLRequest(url: baseURL.appending(path: "activate/status"))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(pollToken)", forHTTPHeaderField: "Authorization")

        let (data, http) = try await perform(request)
        guard (200..<300).contains(http.statusCode) else {
            throw Self.error(from: data, statusCode: http.statusCode)
        }
        let body = try Self.decode(StatusResponseBody.self, from: data)
        guard body.ok else { throw Self.error(from: data, statusCode: http.statusCode) }

        switch body.status {
        case "pending":
            return .pending
        case "expired":
            return .expired
        case "approved":
            guard let token = body.customToken, !token.isEmpty,
                  let uid = body.uid, !uid.isEmpty
            else { throw PingerAPIError.invalidResponse }
            return .approved(ApprovedLogin(customToken: token, uid: uid))
        default:
            throw PingerAPIError.invalidResponse
        }
    }

    // MARK: Helpers

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw PingerAPIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw PingerAPIError.invalidResponse
        }
        return (data, http)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try makeDecoder().decode(type, from: data)
        } catch {
            throw PingerAPIError.decoding(String(describing: error))
        }
    }

    static func error(from data: Data, statusCode: Int) -> PingerAPIError {
        guard let body = try? makeDecoder().decode(ErrorResponseBody.self, from: data) else {
            return .unexpectedStatusCode(statusCode)
        }
        let message = body.error ?? "Request failed (\(statusCode))."
        if body.status == "invalid" {
            return .invalidLogin(message: message)
        }
        if body.error == nil {
            return .unexpectedStatusCode(statusCode)
        }
        return .server(statusCode: statusCode, message: message)
    }

    /// A decoder that reads ISO-8601 dates with or without fractional seconds.
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = ISO8601DateParser.date(from: text) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date: \(text)"
                )
            }
            return date
        }
        return decoder
    }
}

/// Parses ISO-8601 timestamps such as `2026-01-01T12:00:00Z` and `2026-01-01T12:00:00.123Z`.
public enum ISO8601DateParser {
    public static func date(from text: String) -> Date? {
        // Formatters are created per call so nothing non-Sendable is shared across threads.
        // Dates are parsed once per request, so the cost doesn't matter.
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }

        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        return whole.date(from: text)
    }
}
