import Foundation

// QR code login: a signed-in user shows a QR code on usepinger.com, and a signed-out notifier
// app scans it and redeems it for a Firebase custom token. See "QR code login flow (notifier
// apps)" and "POST /v1/qr-login/redeem" in the backend's functions/endpoints.md.
//
// Everything here is platform-neutral. Only the iOS app has a scanner and shows QR login.
// QR login never creates a monitored device, a Device ID, or a Device Name.

// MARK: - Payload

/// The text a Pinger login QR code holds: `pinger-login:v1:<43-char base64url token>`.
public enum QRLoginPayload {
    public static let prefix = "pinger-login:v1:"
    public static let tokenLength = 43

    /// Returns the token from `text`, or `nil` if `text` isn't a Pinger login QR code.
    ///
    /// Matches `^pinger-login:v1:([A-Za-z0-9_-]{43})$` exactly: no surrounding whitespace,
    /// no URL, lowercase prefix.
    public static func token(from text: String) -> String? {
        guard text.hasPrefix(prefix) else { return nil }
        let token = text.dropFirst(prefix.count)
        guard token.utf8.count == tokenLength, token.utf8.allSatisfy(isTokenByte) else { return nil }
        return String(token)
    }

    /// `A-Z`, `a-z`, `0-9`, `-`, `_` (base64url, no padding).
    private static func isTokenByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"):
            return true
        default:
            return false
        }
    }
}

// MARK: - Errors

/// Why `POST /v1/qr-login/redeem` didn't sign in.
public enum QRLoginError: Error, Sendable, Equatable, LocalizedError {
    /// 400 or 404 (`status: "invalid"`): the token is malformed, never minted, or deleted.
    case invalid
    /// 409 (`status: "used"`): already redeemed.
    case used
    /// 410 (`status: "expired"`): past `expiresAt`.
    case expired
    /// 500 or another unexpected response. The token may already be used, so scan the next code.
    case server(statusCode: Int?)
    /// The request didn't reach the server (offline, timeout). Retrying the same token may work.
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .invalid:
            return "This QR code isn't valid. Scan the code on usepinger.com again."
        case .used:
            return "This QR code has already been used. Scan the new code."
        case .expired:
            return "This QR code has expired. Scan the new code."
        case .server:
            return "Something went wrong on usepinger.com. Scan the new code."
        case .network:
            return "Can't reach usepinger.com. Check your connection and try again."
        }
    }

    /// Whether retrying the same token might work. Only network failures; every other error
    /// means the token is spent or unknown, so the user scans the next code.
    public var isRetryable: Bool {
        if case .network = self { return true }
        return false
    }
}

// MARK: - Client

/// Redeems a scanned QR login token.
public protocol QRLoginRedeeming: Sendable {
    /// `POST /v1/qr-login/redeem` with `{"token": "<token>"}`. Throws ``QRLoginError``.
    func redeemQRLogin(token: String) async throws -> ApprovedLogin
}

extension URLSessionPingerAPIClient: QRLoginRedeeming {
    public func redeemQRLogin(token: String) async throws -> ApprovedLogin {
        var request = URLRequest(url: baseURL.appending(path: "qr-login/redeem"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(QRRedeemRequestBody(token: token))

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await perform(request)
        } catch let error as PingerAPIError {
            if case .transport(let message) = error { throw QRLoginError.network(message) }
            throw QRLoginError.server(statusCode: nil)
        }
        return try Self.redeemResult(statusCode: http.statusCode, data: data)
    }

    /// Maps a redeem response to a login or a ``QRLoginError``.
    static func redeemResult(statusCode: Int, data: Data) throws -> ApprovedLogin {
        switch statusCode {
        case 200..<300:
            guard let body = try? JSONDecoder().decode(StatusResponseBody.self, from: data),
                  body.ok, body.status == "redeemed",
                  let customToken = body.customToken, !customToken.isEmpty,
                  let uid = body.uid, !uid.isEmpty
            else { throw QRLoginError.server(statusCode: statusCode) }
            return ApprovedLogin(customToken: customToken, uid: uid)
        case 400, 404:
            throw QRLoginError.invalid
        case 409:
            throw QRLoginError.used
        case 410:
            throw QRLoginError.expired
        default:
            throw QRLoginError.server(statusCode: statusCode)
        }
    }
}

struct QRRedeemRequestBody: Encodable, Sendable {
    let token: String
}
