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

        #expect(store.status == .registered)
        #expect(store.registration?.apnsToken == "deadbeef")
        #expect(storage.loadPushTokenRegistration()?.apnsToken == "deadbeef")
        #expect(await uploader.count == 0)
    }

    @Test func uploadsTokenWithSessionOnce() async {
        let storage = InMemoryNotifierSessionStore()
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: storage, uploader: uploader)

        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)
        #expect(store.status == .uploaded)
        #expect(storage.loadPushTokenRegistration()?.isUploaded == true)

        // Same token again: no second upload.
        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)
        #expect(await uploader.count == 1)

        // New token: uploads again.
        await store.didRegisterForRemoteNotifications(deviceToken: Data([0x01]), session: session)
        #expect(await uploader.count == 2)
        #expect(store.registration?.apnsToken == "01")
    }

    @Test func fcmTokenTriggersReupload() async {
        let uploader = RecordingUploader()
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)
        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)

        await store.didReceiveFCMToken("fcm-1", session: session)

        #expect(await uploader.count == 2)
        #expect(store.registration?.fcmToken == "fcm-1")
        #expect(store.status == .uploaded)
    }

    @Test func uploadFailureIsReported() async {
        let uploader = RecordingUploader()
        await uploader.setShouldFail(true)
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore(), uploader: uploader)

        await store.didRegisterForRemoteNotifications(deviceToken: token, session: session)

        guard case .failed = store.status else {
            Issue.record("Expected failed, got \(store.status)")
            return
        }
        #expect(store.registration?.uploadedAt == nil)
    }

    @Test func registrationFailureIsReported() {
        let store = NotificationRegistrationStore(storage: InMemoryNotifierSessionStore())
        store.didFailToRegisterForRemoteNotifications(message: "No aps-environment entitlement.")
        #expect(store.status == .failed("No aps-environment entitlement."))
    }

    @Test func restoresSavedRegistration() {
        let storage = InMemoryNotifierSessionStore(
            registration: PushTokenRegistration(apnsToken: "aa", registeredAt: Date(), uploadedAt: Date())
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
