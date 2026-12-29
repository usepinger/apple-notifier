import Foundation

// MARK: - Models

/// A signed-in Use Pinger session on this device.
public struct NotifierSession: Codable, Sendable, Equatable, Hashable {
    /// Firebase Auth user ID.
    public let uid: String
    public let platform: NotifierPlatform
    public let signedInAt: Date

    public init(uid: String, platform: NotifierPlatform, signedInAt: Date) {
        self.uid = uid
        self.platform = platform
        self.signedInAt = signedInAt
    }
}

/// This device's push token(s) and whether they have been uploaded for the signed-in user.
public struct PushTokenRegistration: Codable, Sendable, Equatable, Hashable {
    /// APNs device token as lowercase hex.
    public var apnsToken: String
    /// Firebase Cloud Messaging token, once Firebase Messaging is added.
    public var fcmToken: String?
    public var registeredAt: Date
    /// When the token was last uploaded for the signed-in user. `nil` means an upload is pending.
    public var uploadedAt: Date?

    public init(apnsToken: String, fcmToken: String? = nil, registeredAt: Date, uploadedAt: Date? = nil) {
        self.apnsToken = apnsToken
        self.fcmToken = fcmToken
        self.registeredAt = registeredAt
        self.uploadedAt = uploadedAt
    }

    public var isUploaded: Bool { uploadedAt != nil }

    /// Converts an APNs device token to lowercase hex.
    public static func hexString(fromDeviceToken token: Data) -> String {
        token.map { byte in
            let hex = String(byte, radix: 16)
            return byte < 16 ? "0" + hex : hex
        }.joined()
    }
}

// MARK: - Storage protocols

/// Persists the signed-in session.
public protocol NotifierSessionStoring: Sendable {
    func loadSession() -> NotifierSession?
    func saveSession(_ session: NotifierSession)
    func clearSession()
}

/// Persists this device's push token registration.
public protocol PushTokenRegistrationStoring: Sendable {
    func loadPushTokenRegistration() -> PushTokenRegistration?
    func savePushTokenRegistration(_ registration: PushTokenRegistration)
    func clearPushTokenRegistration()
}

// MARK: - Integration points

/// Exchanges the custom token from an approved Log In for a signed-in user.
///
/// Once `GoogleService-Info.plist` is added, implement this with Firebase Auth:
///
/// ```swift
/// struct FirebaseAuthTokenExchanger: AuthTokenExchanging {
///     func signIn(withCustomToken token: String, uid: String) async throws -> String {
///         try await Auth.auth().signIn(withCustomToken: token).user.uid
///     }
///     func signOut() async throws { try Auth.auth().signOut() }
/// }
/// ```
public protocol AuthTokenExchanging: Sendable {
    /// Signs in and returns the signed-in user ID.
    func signIn(withCustomToken customToken: String, uid: String) async throws -> String
    func signOut() async throws
}

/// Default exchanger used until Firebase Auth is added. It trusts the `uid` from the
/// approved status response and keeps no Firebase session.
public struct PlaceholderAuthTokenExchanger: AuthTokenExchanging {
    public init() {}

    public func signIn(withCustomToken customToken: String, uid: String) async throws -> String {
        uid
    }

    public func signOut() async throws {}
}

/// Uploads push tokens for the signed-in user so the backend can send notifications.
///
/// Implement with Firestore or a backend endpoint once Firebase is added.
public protocol PushTokenUploading: Sendable {
    func upload(_ registration: PushTokenRegistration, for session: NotifierSession) async throws
}

// MARK: - Default stores

/// `UserDefaults`-backed storage for the session and push token registration.
///
/// `UserDefaults` is thread-safe, so this type is safe to share across concurrency domains.
public final class UserDefaultsNotifierSessionStore: NotifierSessionStoring, PushTokenRegistrationStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    private let sessionKey: String
    private let pushTokenKey: String

    public init(defaults: UserDefaults = .standard, keyPrefix: String = "com.usepinger.notifier") {
        self.defaults = defaults
        self.sessionKey = keyPrefix + ".session"
        self.pushTokenKey = keyPrefix + ".pushTokenRegistration"
    }

    public func loadSession() -> NotifierSession? {
        load(NotifierSession.self, key: sessionKey)
    }

    public func saveSession(_ session: NotifierSession) {
        save(session, key: sessionKey)
    }

    public func clearSession() {
        defaults.removeObject(forKey: sessionKey)
    }

    public func loadPushTokenRegistration() -> PushTokenRegistration? {
        load(PushTokenRegistration.self, key: pushTokenKey)
    }

    public func savePushTokenRegistration(_ registration: PushTokenRegistration) {
        save(registration, key: pushTokenKey)
    }

    public func clearPushTokenRegistration() {
        defaults.removeObject(forKey: pushTokenKey)
    }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

/// In-memory storage for previews and tests.
public final class InMemoryNotifierSessionStore: NotifierSessionStoring, PushTokenRegistrationStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var session: NotifierSession?
    private var registration: PushTokenRegistration?

    public init(session: NotifierSession? = nil, registration: PushTokenRegistration? = nil) {
        self.session = session
        self.registration = registration
    }

    public func loadSession() -> NotifierSession? { lock.withLock { session } }
    public func saveSession(_ session: NotifierSession) { lock.withLock { self.session = session } }
    public func clearSession() { lock.withLock { session = nil } }

    public func loadPushTokenRegistration() -> PushTokenRegistration? { lock.withLock { registration } }
    public func savePushTokenRegistration(_ registration: PushTokenRegistration) {
        lock.withLock { self.registration = registration }
    }
    public func clearPushTokenRegistration() { lock.withLock { registration = nil } }
}

// MARK: - Registration store

/// Tracks this device's push registration and recent notifications.
///
/// The app delegate forwards APNs callbacks here. When a session exists and an uploader is
/// set, new tokens are uploaded for that user.
@MainActor
@Observable
public final class NotificationRegistrationStore {
    public enum Status: Equatable, Sendable {
        /// No APNs token yet.
        case notRegistered
        /// APNs token received; not uploaded yet.
        case registered
        /// Token uploaded for the signed-in user.
        case uploaded
        /// Registration or upload failed.
        case failed(String)
    }

    public private(set) var registration: PushTokenRegistration?
    public private(set) var status: Status
    /// Most recent first.
    public private(set) var recentNotifications: [PingerNotification] = []
    public let maxRecentNotifications: Int

    @ObservationIgnored private let storage: any PushTokenRegistrationStoring
    @ObservationIgnored private let uploader: (any PushTokenUploading)?
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(
        storage: any PushTokenRegistrationStoring,
        uploader: (any PushTokenUploading)? = nil,
        maxRecentNotifications: Int = 50,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.storage = storage
        self.uploader = uploader
        self.maxRecentNotifications = max(1, maxRecentNotifications)
        self.now = now
        let saved = storage.loadPushTokenRegistration()
        self.registration = saved
        self.status = Self.status(for: saved)
    }

    /// Call from `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    public func didRegisterForRemoteNotifications(deviceToken: Data, session: NotifierSession?) async {
        let hex = PushTokenRegistration.hexString(fromDeviceToken: deviceToken)
        if registration?.apnsToken != hex {
            let updated = PushTokenRegistration(
                apnsToken: hex,
                fcmToken: registration?.fcmToken,
                registeredAt: now()
            )
            registration = updated
            storage.savePushTokenRegistration(updated)
        }
        status = Self.status(for: registration)
        if let session {
            await uploadIfNeeded(for: session)
        }
    }

    /// Call from `application(_:didFailToRegisterForRemoteNotificationsWithError:)`.
    public func didFailToRegisterForRemoteNotifications(message: String) {
        status = .failed(message)
    }

    /// Call from Firebase Messaging's `messaging(_:didReceiveRegistrationToken:)`.
    public func didReceiveFCMToken(_ token: String, session: NotifierSession?) async {
        guard var current = registration else { return }
        guard current.fcmToken != token else { return }
        current.fcmToken = token
        current.uploadedAt = nil
        registration = current
        storage.savePushTokenRegistration(current)
        status = Self.status(for: current)
        if let session {
            await uploadIfNeeded(for: session)
        }
    }

    /// Uploads the token if it hasn't been uploaded for this session yet.
    public func uploadIfNeeded(for session: NotifierSession) async {
        guard let uploader, let current = registration, current.uploadedAt == nil else { return }
        do {
            try await uploader.upload(current, for: session)
            // Only mark uploaded if the token didn't change during the upload.
            guard registration?.apnsToken == current.apnsToken,
                  registration?.fcmToken == current.fcmToken
            else { return }
            var uploaded = current
            uploaded.uploadedAt = now()
            registration = uploaded
            storage.savePushTokenRegistration(uploaded)
            status = .uploaded
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Call on sign out so the next sign-in uploads the token again.
    public func markNeedsUpload() {
        guard var current = registration else { return }
        current.uploadedAt = nil
        registration = current
        storage.savePushTokenRegistration(current)
        status = Self.status(for: current)
    }

    /// Adds a notification to the top of the recent list, replacing any with the same ID.
    public func record(_ notification: PingerNotification) {
        recentNotifications.removeAll { $0.id == notification.id }
        recentNotifications.insert(notification, at: 0)
        if recentNotifications.count > maxRecentNotifications {
            recentNotifications.removeLast(recentNotifications.count - maxRecentNotifications)
        }
    }

    public func clearRecentNotifications() {
        recentNotifications.removeAll()
    }

    private static func status(for registration: PushTokenRegistration?) -> Status {
        guard let registration else { return .notRegistered }
        return registration.isUploaded ? .uploaded : .registered
    }
}
