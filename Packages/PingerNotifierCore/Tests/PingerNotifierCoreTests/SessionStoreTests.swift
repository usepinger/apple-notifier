import Foundation
import Testing
@testable import PingerNotifierCore

@Suite("Session and registration stores")
struct SessionStoreTests {
    /// A throwaway `UserDefaults` suite per test.
    func makeDefaults() -> (UserDefaults, String) {
        let suite = "PingerNotifierCoreTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func userDefaultsPersistsSessionAcrossInstances() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = NotifierSession(uid: "user-1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 1_800_000_000))
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)

        let reloaded = UserDefaultsNotifierSessionStore(defaults: defaults)
        #expect(reloaded.loadSession() == session)

        reloaded.clearSession()
        #expect(UserDefaultsNotifierSessionStore(defaults: defaults).loadSession() == nil)
    }

    @Test func userDefaultsPersistsPushTokenRegistration() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let registration = PushTokenRegistration(
            apnsToken: "00ff",
            fcmToken: "fcm",
            registeredAt: Date(timeIntervalSince1970: 1),
            uploadedAt: Date(timeIntervalSince1970: 2)
        )
        let store = UserDefaultsNotifierSessionStore(defaults: defaults)
        store.savePushTokenRegistration(registration)
        #expect(UserDefaultsNotifierSessionStore(defaults: defaults).loadPushTokenRegistration() == registration)

        // Clearing the session keeps the device's push token.
        store.clearSession()
        #expect(store.loadPushTokenRegistration() == registration)

        store.clearPushTokenRegistration()
        #expect(store.loadPushTokenRegistration() == nil)
    }

    @Test func keyPrefixesAreIsolated() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = UserDefaultsNotifierSessionStore(defaults: defaults, keyPrefix: "a")
        let b = UserDefaultsNotifierSessionStore(defaults: defaults, keyPrefix: "b")
        a.saveSession(NotifierSession(uid: "a", platform: .macos, signedInAt: Date()))
        #expect(b.loadSession() == nil)
        #expect(a.loadSession()?.platform == .macos)
    }

    @Test func corruptDataLoadsAsNil() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("nope".utf8), forKey: "com.usepinger.notifier.session")
        #expect(UserDefaultsNotifierSessionStore(defaults: defaults).loadSession() == nil)
    }

    @Test func hexEncodesDeviceToken() {
        let token = Data([0x00, 0x0f, 0xa0, 0xff])
        #expect(PushTokenRegistration.hexString(fromDeviceToken: token) == "000fa0ff")
    }

    @Test func placeholderExchangerReturnsUID() async throws {
        let uid = try await PlaceholderAuthTokenExchanger().signIn(withCustomToken: "token", uid: "u-9")
        #expect(uid == "u-9")
    }
}

@MainActor
@Suite("NotificationRegistrationStore")
struct NotificationRegistrationStoreTests {
    let token = Data([0xde, 0xad, 0xbe, 0xef])
    let session = NotifierSession(uid: "user-1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))

    @Test func startsNotRegistered() {
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore())
        #expect(store.status == .notRegistered)
        #expect(store.registration == nil)
    }

    @Test func savesTokenWithoutSession() async {
        let storage = InMemoryNotifierSessionStore()
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: storage, uploader: uploader)

        await store.didRegisterForRemoteNotifications(deviceToken: token, session: nil)
        await store.didReceiveFCMToken("fcm-1", session: nil)

        #expect(store.status == .registered)
        #expect(store.registration?.apnsToken == "deadbeef")
        #expect(storage.loadPushTokenRegistration()?.apnsToken == "deadbeef")
        #expect(storage.loadPushTokenRegistration()?.fcmToken == "fcm-1")
        #expect(await uploader.count == 0)
    }

    @Test func apnsTokenAloneIsNeverUploaded() async {
        // Without Firebase there is no FCM token, so nothing goes to the backend.
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)

        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)

        #expect(store.status == .registered)
        #expect(await uploader.count == 0)
    }

    @Test func withoutUploaderTokensStayLocal() async {
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore())
        #expect(!store.canUpload)

        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)
        await store.didReceiveFCMToken("fcm-1", session: session)

        #expect(store.status == .registered)
        #expect(store.registration?.isUploaded == false)
    }

    @Test func uploadsFCMTokenWithSessionOnce() async {
        let storage = InMemoryNotifierSessionStore()
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: storage, uploader: uploader)
        #expect(store.canUpload)

        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)
        await store.didReceiveFCMToken("fcm-1", session: session)
        #expect(store.status == .uploaded)
        #expect(storage.loadPushTokenRegistration()?.isUploaded == true)
        #expect(storage.loadPushTokenRegistration()?.uploadedUID == "user-1")

        // Same tokens again: no second upload.
        await store.didReceiveFCMToken("fcm-1", session: session)
        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)
        #expect(await uploader.count == 1)
        #expect(await uploader.uploads.first?.token == "fcm-1")
    }

    @Test func fcmTokenRefreshReuploads() async {
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)
        await store.didReceiveFCMToken("fcm-1", session: session)

        await store.didReceiveFCMToken("fcm-2", session: session)

        #expect(await uploader.uploads.map(\.token) == ["fcm-1", "fcm-2"])
        #expect(store.registration?.fcmToken == "fcm-2")
        #expect(store.status == .uploaded)
    }

    @Test func fcmTokenBeforeAPNsTokenIsKept() async {
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)

        await store.didReceiveFCMToken("fcm-1", session: session)

        #expect(store.registration?.apnsToken == nil)
        #expect(store.registration?.fcmToken == "fcm-1")
        #expect(await uploader.count == 1)
    }

    @Test func differentUserUploadsAgain() async {
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)
        await store.didReceiveFCMToken("fcm-1", session: session)

        let other = NotifierSession(uid: "user-2", platform: .ios, signedInAt: Date())
        await store.uploadIfNeeded(for: other)

        #expect(await uploader.uploads.map(\.session.uid) == ["user-1", "user-2"])
    }

    @Test func staleUploadIsRefreshed() async {
        let clock = TestClock(start: Date(timeIntervalSince1970: 1_000))
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(
            storage: InMemoryNotifierSessionStore(),
            uploader: uploader,
            reuploadInterval: 100,
            now: { clock.now }
        )
        await store.didReceiveFCMToken("fcm-1", session: session)
        clock.advance(by: 50)
        await store.uploadIfNeeded(for: session)
        #expect(await uploader.count == 1)

        clock.advance(by: 60)
        await store.uploadIfNeeded(for: session)
        #expect(await uploader.count == 2)
    }

    @Test func uploadFailureIsReported() async {
        let uploader = RecordingUploader()
        await uploader.setShouldFail(true)
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)

        await store.didReceiveFCMToken("fcm-1", session: session)

        #expect(store.status == .failed(PingerAPIError.transport("offline").errorDescription!))
        #expect(store.registration?.uploadedAt == nil)
    }

    @Test func unregisterDeletesTokenAndMarksForUpload() async {
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)
        await store.didReceiveFCMToken("fcm-1", session: session)

        await store.unregister(for: session)

        #expect(await uploader.deletes.map(\.token) == ["fcm-1"])
        #expect(store.status == .registered)
        #expect(store.registration?.uploadedAt == nil)
        #expect(store.registration?.uploadedUID == nil)
        #expect(store.registration?.fcmToken == "fcm-1")
    }

    @Test func unregisterIgnoresDeleteFailure() async {
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)
        await store.didReceiveFCMToken("fcm-1", session: session)
        await uploader.setShouldFail(true)

        await store.unregister(for: session)

        #expect(await uploader.deletes.count == 1)
        #expect(store.status == .registered)
    }

    @Test func decodesRegistrationSavedBeforeFCM() throws {
        // Milestone 2 saved apnsToken/registeredAt/uploadedAt only.
        let old = #"{"apnsToken":"aa","registeredAt":0}"#
        let decoded = try JSONDecoder().decode(PushTokenRegistration.self, from: Data(old.utf8))
        #expect(decoded.apnsToken == "aa")
        #expect(decoded.fcmToken == nil)
        #expect(decoded.uploadedUID == nil)
    }

    @Test func registrationFailureIsReported() {
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore())
        store.didFailToRegisterForRemoteNotifications(message: "No aps-environment entitlement.")
        #expect(store.status == .failed("No aps-environment entitlement."))
    }

    @Test func restoresSavedRegistration() {
        let storage = InMemoryNotifierSessionStore(
            registration: PushTokenRegistration(apnsToken: "aa", fcmToken: "f", registeredAt: Date(), uploadedAt: Date())
        )
        #expect(NotificationRegistrationStore(storage: storage).status == .uploaded)
    }

    @Test func recentNotificationsAreNewestFirstDedupedAndCapped() {
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), maxRecentNotifications: 3)
        func alert(_ id: String) -> PingerNotification {
            PingerNotification(id: id, title: id, body: "", receivedAt: Date())
        }

        store.record(alert("1"))
        store.record(alert("2"))
        store.record(alert("1"))
        #expect(store.recentNotifications.map(\.id) == ["1", "2"])

        store.record(alert("3"))
        store.record(alert("4"))
        #expect(store.recentNotifications.map(\.id) == ["4", "3", "1"])

        store.clearRecentNotifications()
        #expect(store.recentNotifications.isEmpty)
    }
}

/// A settable clock for tests.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(by seconds: TimeInterval) { lock.withLock { current += seconds } }
}
