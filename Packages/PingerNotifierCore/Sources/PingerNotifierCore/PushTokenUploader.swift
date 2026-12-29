import Foundation

// MARK: - Platform and label

/// The `platform` sent to `POST /v1/push/tokens`.
///
/// The backend also accepts `android` and `web`; those are not Apple notifier apps.
public enum PushTokenPlatform: String, Codable, Sendable, CaseIterable {
    case ios
    case macos
    case watchos
    case tvos

    /// The platform of the running app.
    public static var current: PushTokenPlatform {
        #if os(iOS)
        return .ios
        #elseif os(macOS)
        return .macos
        #elseif os(watchOS)
        return .watchos
        #else
        return .tvos
        #endif
    }
}

/// Builds `label` and `appVersion` values that pass `POST /v1/push/tokens` validation.
public enum PushTokenMetadata {
    /// Backend limit for `label` and `appVersion`, in UTF-16 code units (JavaScript `length`).
    public static let maxLength = 64

    /// Makes a `label` the backend accepts: whitespace collapsed to single spaces and trimmed,
    /// only letters, digits, spaces, and `( ) . , ' + / -` (backend pattern
    /// `^[\p{L}\p{N} ().,'+/-]+$`), at most 64 UTF-16 code units. Typographic apostrophes and
    /// dashes become `'` and `-`; other characters are dropped. Returns `nil` when nothing is left,
    /// so the field is omitted.
    public static func label(_ raw: String) -> String? {
        let replacements: [Character: Character] = [
            "\u{2018}": "'", "\u{2019}": "'", "\u{02BC}": "'", "`": "'",
            "\u{2010}": "-", "\u{2011}": "-", "\u{2012}": "-", "\u{2013}": "-", "\u{2014}": "-",
            "_": "-",
        ]
        let allowedPunctuation: Set<Unicode.Scalar> = [" ", "(", ")", ".", ",", "'", "+", "/", "-"]

        // Precompose so accented letters are single \p{L} scalars, not letter + combining mark.
        let normalized = raw.precomposedStringWithCanonicalMapping
        var scalars = String.UnicodeScalarView()
        for character in normalized {
            let character = replacements[character] ?? character
            for scalar in character.unicodeScalars {
                if scalar.properties.isWhitespace {
                    scalars.append(" ")
                } else if allowedPunctuation.contains(scalar) || isLetterOrNumber(scalar) {
                    scalars.append(scalar)
                }
            }
        }
        let collapsed = String(scalars)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        let truncated = truncate(collapsed, maxUTF16: maxLength)
            .trimmingCharacters(in: .whitespaces)
        return truncated.isEmpty ? nil : truncated
    }

    /// A trimmed `appVersion` of at most 64 characters, or `nil` when blank.
    public static func appVersion(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return truncate(trimmed, maxUTF16: maxLength)
    }

    /// `CFBundleShortVersionString (CFBundleVersion)`, e.g. `0.1.0 (1)`.
    public static func appVersion(bundle: Bundle) -> String? {
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (short, build) {
        case let (short?, build?) where short != build: return appVersion("\(short) (\(build))")
        case let (short?, _): return appVersion(short)
        case let (nil, build?): return appVersion(build)
        case (nil, nil): return nil
        }
    }

    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// Cuts whole characters until the UTF-16 length fits.
    private static func truncate(_ text: String, maxUTF16: Int) -> String {
        guard text.utf16.count > maxUTF16 else { return text }
        var result = ""
        for character in text {
            if result.utf16.count + character.utf16.count > maxUTF16 { break }
            result.append(character)
        }
        return result
    }
}

// MARK: - ID token

/// Supplies the signed-in user's Firebase ID token for `Authorization: Bearer`.
public protocol IDTokenProviding: Sendable {
    /// The current ID token. `forceRefresh` asks for a new one (used once after a `401`).
    func idToken(forceRefresh: Bool) async throws -> String
}

// MARK: - Uploader

/// `URLSession` implementation of ``PushTokenUploading`` for `POST` and `DELETE`
/// `https://api.usepinger.com/v1/push/tokens` (see functions/endpoints.md in usepinger.com).
///
/// Every request sends `Authorization: Bearer <Firebase ID token>`. A `401` is retried once with
/// a refreshed ID token.
public struct URLSessionPushTokenUploader: PushTokenUploading {
    public let baseURL: URL
    public let platform: PushTokenPlatform
    /// Sent as `appVersion`; omitted when `nil`.
    public let appVersion: String?
    /// Sent as `label`; already sanitized with ``PushTokenMetadata/label(_:)``. Omitted when `nil`.
    public let label: String?
    private let idTokenProvider: any IDTokenProviding
    private let session: URLSession
    private let timeout: TimeInterval

    public init(
        idTokenProvider: any IDTokenProviding,
        platform: PushTokenPlatform = .current,
        appVersion: String? = nil,
        label: String? = nil,
        baseURL: URL = URLSessionPingerAPIClient.defaultBaseURL,
        session: URLSession = .shared,
        timeout: TimeInterval = 20
    ) {
        self.idTokenProvider = idTokenProvider
        self.platform = platform
        self.appVersion = PushTokenMetadata.appVersion(appVersion)
        self.label = label.flatMap(PushTokenMetadata.label)
        self.baseURL = baseURL
        self.session = session
        self.timeout = timeout
    }

    public var endpoint: URL { baseURL.appending(path: "push/tokens") }

    public func upload(token: String, for session: NotifierSession) async throws {
        _ = try await register(token: token)
    }

    public func delete(token: String, for session: NotifierSession) async throws {
        _ = try await remove(token: token)
    }

    /// `POST /v1/push/tokens`. Returns the backend's `tokenId` and whether it was new.
    @discardableResult
    public func register(token: String) async throws -> PushTokenRegisterResult {
        let body = PushTokenPostBody(
            token: try Self.validToken(token),
            platform: platform.rawValue,
            appVersion: appVersion,
            label: label
        )
        let data = try await send(method: "POST", body: body)
        let response = try URLSessionPingerAPIClient.decode(PushTokenPostResponse.self, from: data)
        guard response.ok, let tokenId = response.tokenId else { throw PingerAPIError.invalidResponse }
        return PushTokenRegisterResult(tokenId: tokenId, created: response.created ?? false)
    }

    /// `DELETE /v1/push/tokens` by raw token. Returns whether a token was removed.
    @discardableResult
    public func remove(token: String) async throws -> Bool {
        let body = PushTokenDeleteBody(token: try Self.validToken(token))
        let data = try await send(method: "DELETE", body: body)
        let response = try URLSessionPingerAPIClient.decode(PushTokenDeleteResponse.self, from: data)
        guard response.ok else { throw PingerAPIError.invalidResponse }
        return response.deleted ?? false
    }

    /// Builds a request. Exposed for tests.
    func makeRequest<Body: Encodable>(method: String, body: Body, idToken: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    // MARK: Helpers

    /// Same rules as the backend: trimmed, 1 to 4096 characters, no whitespace.
    static func validToken(_ token: String) throws -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096,
              !trimmed.unicodeScalars.contains(where: { $0.properties.isWhitespace })
        else { throw PingerAPIError.invalidPushToken }
        return trimmed
    }

    private func send<Body: Encodable>(method: String, body: Body) async throws -> Data {
        var forceRefresh = false
        while true {
            let idToken: String
            do {
                idToken = try await idTokenProvider.idToken(forceRefresh: forceRefresh)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw PingerAPIError.notSignedIn
            }
            guard !idToken.isEmpty else { throw PingerAPIError.notSignedIn }

            let request = try makeRequest(method: method, body: body, idToken: idToken)
            let (data, http) = try await perform(request)
            if http.statusCode == 401 && !forceRefresh {
                forceRefresh = true
                continue
            }
            guard (200..<300).contains(http.statusCode) else {
                throw URLSessionPingerAPIClient.error(from: data, statusCode: http.statusCode)
            }
            return data
        }
    }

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
        guard let http = response as? HTTPURLResponse else { throw PingerAPIError.invalidResponse }
        return (data, http)
    }
}

/// A successful `POST /v1/push/tokens`.
public struct PushTokenRegisterResult: Sendable, Equatable {
    /// Lowercase SHA-256 hex of the token, the document ID under `users/{uid}/pushTokens`.
    public let tokenId: String
    /// `true` for `201` (new token), `false` when it was already registered.
    public let created: Bool
}

// MARK: - Wire formats

struct PushTokenPostBody: Encodable, Sendable {
    let token: String
    let platform: String
    let appVersion: String?
    let label: String?
}

struct PushTokenDeleteBody: Encodable, Sendable {
    let token: String
}

struct PushTokenPostResponse: Decodable, Sendable {
    let ok: Bool
    let tokenId: String?
    let created: Bool?
}

struct PushTokenDeleteResponse: Decodable, Sendable {
    let ok: Bool
    let tokenId: String?
    let deleted: Bool?
}
