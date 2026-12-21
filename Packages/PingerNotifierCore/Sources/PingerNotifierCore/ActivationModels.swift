import Foundation

/// The platform sent to `POST /v1/activate/mint`.
///
/// The backend also accepts platform values for Android and Pinger clients; those are not Apple
/// Notifier targets. watchOS and tvOS report `other`.
public enum NotifierPlatform: String, Codable, Sendable, CaseIterable {
    case ios
    case macos
    case other

    /// The platform of the running app.
    public static var current: NotifierPlatform {
        #if os(iOS)
        return .ios
        #elseif os(macOS)
        return .macos
        #else
        return .other
        #endif
    }
}

/// A minted Login Code and the poll token used to watch for approval.
public struct LoginCodeSession: Sendable, Equatable, Hashable {
    /// The raw 6-character Login Code, e.g. `ABC234`.
    public let userCode: String
    /// The Login Code formatted for display, e.g. `ABC-234`.
    public let userCodeFormatted: String
    /// Secret token for `GET /v1/activate/status`. Never show it.
    public let pollToken: String
    /// Server expiry time.
    public let expiresAt: Date
    /// Lifetime of the code in seconds, as reported by the server.
    public let expiresInSeconds: Int
    /// Where the user enters the Login Code, e.g. `https://usepinger.com/activate`.
    public let activateURL: URL
    /// Device time when the code was received. Used with `expiresInSeconds` so the
    /// countdown is not thrown off by clock differences between the device and the server.
    public let mintedAt: Date

    public init(
        userCode: String,
        userCodeFormatted: String,
        pollToken: String,
        expiresAt: Date,
        expiresInSeconds: Int,
        activateURL: URL,
        mintedAt: Date
    ) {
        self.userCode = userCode
        self.userCodeFormatted = userCodeFormatted
        self.pollToken = pollToken
        self.expiresAt = expiresAt
        self.expiresInSeconds = expiresInSeconds
        self.activateURL = activateURL
        self.mintedAt = mintedAt
    }

    /// Device-clock deadline for this Login Code.
    public var deadline: Date {
        mintedAt.addingTimeInterval(TimeInterval(expiresInSeconds))
    }

    /// Whole seconds left before the Login Code expires (never negative).
    public func secondsRemaining(at date: Date = Date()) -> Int {
        max(0, Int(deadline.timeIntervalSince(date).rounded(.up)))
    }

    public func isExpired(at date: Date = Date()) -> Bool {
        date >= deadline
    }

    /// The activate URL without the scheme, for display (e.g. `usepinger.com/activate`).
    public var activateURLDisplay: String {
        var text = activateURL.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Formats seconds as `m:ss`, e.g. `4:05`.
    public static func formatCountdown(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let remainder = clamped % 60
        return "\(minutes):" + (remainder < 10 ? "0\(remainder)" : "\(remainder)")
    }
}

/// The result of an approved Log In: a Firebase custom token for the user.
public struct ApprovedLogin: Sendable, Equatable, Hashable, Codable {
    /// Firebase custom token. Pass to `Auth.auth().signIn(withCustomToken:)`.
    public let customToken: String
    /// Firebase Auth user ID.
    public let uid: String

    public init(customToken: String, uid: String) {
        self.customToken = customToken
        self.uid = uid
    }
}

/// A successful (`ok: true`) response from `GET /v1/activate/status`.
///
/// An `ok: false, status: "invalid"` response is thrown as ``PingerAPIError/invalidLogin(message:)``.
public enum ActivationStatus: Sendable, Equatable {
    case pending
    case approved(ApprovedLogin)
    case expired
}

// MARK: - Wire formats

struct MintRequestBody: Encodable, Sendable {
    let platform: String
}

struct MintResponseBody: Decodable, Sendable {
    let ok: Bool
    let userCode: String
    let userCodeFormatted: String
    let pollToken: String
    let expiresAt: Date
    let expiresInSeconds: Int
    let activateUrl: URL
}

struct StatusResponseBody: Decodable, Sendable {
    let ok: Bool
    let status: String?
    let customToken: String?
    let uid: String?
    let error: String?
}

struct ErrorResponseBody: Decodable, Sendable {
    let ok: Bool?
    let status: String?
    let error: String?
}
