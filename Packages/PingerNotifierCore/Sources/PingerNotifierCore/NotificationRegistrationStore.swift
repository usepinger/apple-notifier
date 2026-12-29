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

/// This device's push tokens and whether the FCM token has been uploaded for the signed-in user.
public struct PushTokenRegistration: Codable, Sendable, Equatable, Hashable {
    /// APNs device token as lowercase hex. `nil` until APNs registration succeeds.
    public var apnsToken: String?
    /// Firebase Cloud Messaging registration token. This is the token the backend stores
    /// (`POST /v1/push/tokens`); it is `nil` when Firebase isn't configured.
    public var fcmToken: String?
    public var registeredAt: Date
    /// When ``fcmToken`` was last uploaded. `nil` means an upload is pending.
    public var uploadedAt: Date?
    /// The user ID the token was uploaded for. A different signed-in user uploads again.
    public var uploadedUID: String?

    public init(
        apnsToken: String? = nil,
        fcmToken: String? = nil,
        registeredAt: Date,
        uploadedAt: Date? = nil,
        uploadedUID: String? = nil
    ) {
        self.apnsToken = apnsToken
        self.fcmToken = fcmToken
        self.registeredAt = registeredAt
        self.uploadedAt = uploadedAt
        self.uploadedUID = uploadedUID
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
/// The apps use `FirebaseAuthTokenExchanger` (Targets/Shared/Sources/Firebase) when
/// `GoogleService-Info.plist` is bundled, and ``PlaceholderAuthTokenExchanger`` otherwise.
public protocol AuthTokenExchanging: Sendable {
    /// Signs in and returns the signed-in user ID.
    func signIn(withCustomToken customToken: String, uid: String) async throws -> String
    func signOut() async throws
    /// Whether this exchanger keeps its own persisted sign-in (Firebase Auth does). When `true`,
    /// ``currentUserID()`` is the source of truth on launch and the saved session follows it.
    var persistsSignIn: Bool { get }
    /// The user ID of the persisted sign-in, if any. Only read when ``persistsSignIn`` is `true`.
    @MainActor func currentUserID() -> String?
}

extension AuthTokenExchanging {
    public var persistsSignIn: Bool { false }
    @MainActor public func currentUserID() -> String? { nil }
}

/// Exchanger used when Firebase isn't configured. It trusts the `uid` from the approved
/// status response and keeps no Firebase session, so push tokens can't be uploaded.
public struct PlaceholderAuthTokenExchanger: AuthTokenExchanging {
    public init() {}

    public func signIn(withCustomToken customToken: String, uid: String) async throws -> String {
        uid
    }

    public func signOut() async throws {}
}

/// Registers and removes this device's FCM token for the signed-in user so the backend can
/// send notifications to it. See ``URLSessionPushTokenUploader``.
public protocol PushTokenUploading: Sendable {
    /// `POST /v1/push/tokens` for `token`.
    func upload(token: String, for session: NotifierSession) async throws
    /// `DELETE /v1/push/tokens` for `token`.
    func delete(token: String, for session: NotifierSession) async throws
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
/// The app delegate forwards APNs and FCM callbacks here. When a session exists and an
/// uploader is set (Firebase is configured), the FCM token is uploaded for that user.
@MainActor
@Observable
public final class NotificationRegistrationStore {
    public enum Status: Equatable, Sendable {
        /// No APNs or FCM token yet.
        case notRegistered
        /// A token was received but the FCM token isn't uploaded yet.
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
    /// An uploaded token is posted again after this long, so the backend's `updatedAt` stays
    /// fresh. `POST /v1/push/tokens` is idempotent.
    public let reuploadInterval: TimeInterval

    /// Whether tokens can be uploaded (Firebase is configured).
    public var canUpload: Bool { uploader != nil }

    public init(
        storage: any PushTokenRegistrationStoring,
        uploader: (any PushTokenUploading)? = nil,
        maxRecentNotifications: Int = 50,
        reuploadInterval: TimeInterval = 7 * 24 * 60 * 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.storage = storage
        self.uploader = uploader
        self.reuploadInterval = reuploadInterval
        self.maxRecentNotifications = max(1, maxRecentNotifications)
        self.now = now
        let saved = storage.loadPushTokenRegistration()
        self.registration = saved
        self.status = Self.status(for: saved)
    }

    /// Call from `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    public func didRegisterForRemoteNotifications(deviceToken: Data, session: NotifierSession?) async {
        let hex = PushTokenRegistration.hexString(fromDeviceToken: deviceToken)
        var current = registration ?? PushTokenRegistration(registeredAt: now())
        if current.apnsToken != hex || registration == nil {
            current.apnsToken = hex
            current.registeredAt = now()
            save(current)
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

    /// Call from Firebase Messaging's `messaging(_:didReceiveRegistrationToken:)`, on launch and
    /// whenever FCM refreshes the token. A new token is uploaded again.
    public func didReceiveFCMToken(_ token: String, session: NotifierSession?) async {
        var current = registration ?? PushTokenRegistration(registeredAt: now())
        if current.fcmToken != token || registration == nil {
            current.fcmToken = token
            current.uploadedAt = nil
            current.uploadedUID = nil
            save(current)
        }
        status = Self.status(for: registration)
        if let session {
            await uploadIfNeeded(for: session)
        }
    }

    /// Uploads the FCM token unless it was already uploaded for this user within
    /// ``reuploadInterval``. Does nothing without an uploader or an FCM token.
    public func uploadIfNeeded(for session: NotifierSession) async {
        guard let uploader, let current = registration, let token = current.fcmToken else { return }
        if let uploadedAt = current.uploadedAt, current.uploadedUID == session.uid,
           now().timeIntervalSince(uploadedAt) < reuploadInterval {
            return
        }
        do {
            try await uploader.upload(token: token, for: session)
            // Only mark uploaded if the token didn't change during the upload.
            guard var latest = registration, latest.fcmToken == token else { return }
            latest.uploadedAt = now()
            latest.uploadedUID = session.uid
            save(latest)
            status = .uploaded
        } catch {
            status = .failed(ActivationViewModel.message(for: error))
        }
    }

    /// Call before signing out, while the user's ID token is still valid. Removes the FCM token
    /// from the account (best effort; errors are ignored) and marks it for upload on the next
    /// sign-in.
    public func unregister(for session: NotifierSession) async {
        if let uploader, let token = registration?.fcmToken {
            try? await uploader.delete(token: token, for: session)
        }
        markNeedsUpload()
    }

    /// Call on sign out so the next sign-in uploads the token again.
    public func markNeedsUpload() {
        guard var current = registration else { return }
        current.uploadedAt = nil
        current.uploadedUID = nil
        save(current)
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

    private func save(_ updated: PushTokenRegistration) {
        registration = updated
        storage.savePushTokenRegistration(updated)
    }

    private static func status(for registration: PushTokenRegistration?) -> Status {
        guard let registration else { return .notRegistered }
        return registration.isUploaded ? .uploaded : .registered
    }
}
