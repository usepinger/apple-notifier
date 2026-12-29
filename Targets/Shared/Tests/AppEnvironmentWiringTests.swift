import Foundation
import PingerNotifierCore
import PingerNotifierUI
import Testing
#if os(iOS)
@testable import UsePingeriOS
#else
@testable import UsePingerMacOS
#endif

/// Records what the fakes did, in order, across actors.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var events: [String] { lock.withLock { storage } }
    func append(_ event: String) { lock.withLock { storage.append(event) } }
}

/// Stands in for `URLSessionPushTokenUploader`: no network.
struct FakePushTokenUploader: PushTokenUploading {
    let log: EventLog

    func upload(token: String, for session: NotifierSession) async throws {
        log.append("POST \(token) \(session.uid)")
    }

    func delete(token: String, for session: NotifierSession) async throws {
        log.append("DELETE \(token) \(session.uid)")
    }
}

/// Stands in for `FirebaseAuthTokenExchanger`: persists its sign-in like Firebase Auth.
final class FakeFirebaseAuth: AuthTokenExchanging, @unchecked Sendable {
    let log: EventLog
    private let lock = NSLock()
    private var uid: String?

    init(log: EventLog, uid: String?) {
        self.log = log
        self.uid = uid
    }

    var persistsSignIn: Bool { true }
    @MainActor func currentUserID() -> String? { lock.withLock { uid } }

    func signIn(withCustomToken customToken: String, uid: String) async throws -> String {
        lock.withLock { self.uid = uid }
        log.append("signIn \(uid)")
        return uid
    }

    func signOut() async throws {
        lock.withLock { uid = nil }
        log.append("signOut")
    }
}

/// Records which owners were listened to and when each listener stopped.
final class LoggingDeviceListProvider: DeviceListProviding, @unchecked Sendable {
    let log: EventLog
    init(log: EventLog) { self.log = log }

    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error> {
        log.append("listen \(ownerID)")
        let log = self.log
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in log.append("stopListening \(ownerID)") }
        }
    }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<300 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// `AppEnvironment` with Firebase replaced by offline fakes (shared by the iOS and macOS bundles):
/// push token upload and delete, sign-out ordering, and notification tap routing.
@MainActor
@Suite("AppEnvironment wiring")
struct AppEnvironmentWiringTests {
    struct Harness {
        let environment: AppEnvironment
        let log: EventLog
        let defaults: UserDefaults
        let suite: String

        func tearDown() { defaults.removePersistentDomain(forName: suite) }
    }

    /// Signed in as `user-1` with a persisted (Firebase-style) sign-in and a saved session.
    func signedIn(firebaseUID: String? = "user-1") -> Harness {
        let suite = "AppEnvironmentWiringTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let session = NotifierSession(uid: "user-1", platform: .current, signedInAt: Date())
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)
        let log = EventLog()
        let environment = AppEnvironment(
            firebase: .configured(FirebasePlistInfo(googleAppID: "1:2:ios:3", projectID: "usepinger",
                                                    bundleID: Bundle.main.bundleIdentifier ?? "",
                                                    gcmSenderID: "2")),
            apiClient: PreviewPingerAPIClient(),
            defaults: defaults,
            authExchanger: FakeFirebaseAuth(log: log, uid: firebaseUID),
            pushTokenUploader: FakePushTokenUploader(log: log),
            deviceListProvider: LoggingDeviceListProvider(log: log)
        )
        return Harness(environment: environment, log: log, defaults: defaults, suite: suite)
    }

    @Test func fcmTokenIsUploadedForTheSignedInUser() async {
        let h = signedIn()
        defer { h.tearDown() }
        #expect(h.environment.registrationStore.canUpload)

        await h.environment.didRegisterForRemoteNotifications(deviceToken: Data([0x01, 0x02]))
        #expect(!h.log.events.contains { $0.hasPrefix("POST") }, "An APNs token alone is never uploaded")

        await h.environment.didReceiveFCMToken("fcm-1")
        #expect(h.log.events.filter { $0.hasPrefix("POST") } == ["POST fcm-1 user-1"])
        #expect(h.environment.registrationStore.status == .uploaded)
        #expect(h.environment.registrationStore.registration?.apnsToken == "0102")

        // Same token again: no second upload.
        await h.environment.didReceiveFCMToken("fcm-1")
        #expect(h.log.events.filter { $0.hasPrefix("POST") }.count == 1)

        // FCM refreshed the token: upload the new one.
        await h.environment.didReceiveFCMToken("fcm-2")
        #expect(h.log.events.filter { $0.hasPrefix("POST") } == ["POST fcm-1 user-1", "POST fcm-2 user-1"])
    }

    @Test func signOutDeletesTokenThenSignsOutThenStopsDeviceList() async {
        let h = signedIn()
        defer { h.tearDown() }
        await waitUntil { h.log.events.contains("listen user-1") }
        await h.environment.didReceiveFCMToken("fcm-1")

        await h.environment.activation.signOut()
        await waitUntil { h.log.events.contains("stopListening user-1") }

        let tail = h.log.events.filter { ["DELETE", "signOut", "stopListening"].contains(where: $0.hasPrefix) }
        #expect(tail == ["DELETE fcm-1 user-1", "signOut", "stopListening user-1"])
        #expect(!h.environment.activation.isSignedIn)
        #expect(h.environment.deviceList.state == .signedOut)
        // The token stays on the device, marked to upload again on the next Log In.
        #expect(h.environment.registrationStore.registration?.fcmToken == "fcm-1")
        #expect(h.environment.registrationStore.status == .registered)
    }

    @Test func noFirebaseUserOnLaunchMeansSignedOut() {
        let h = signedIn(firebaseUID: nil)
        defer { h.tearDown() }
        #expect(!h.environment.activation.isSignedIn)
        #expect(h.environment.deviceList.state == .signedOut)
        #expect(!h.log.events.contains { $0.hasPrefix("listen") })
    }

    @Test func firebaseSigningOutOnItsOwnReturnsToLogIn() async {
        let h = signedIn()
        defer { h.tearDown() }
        #expect(h.environment.activation.isSignedIn)
        #expect(h.environment.deviceList.ownerID == "user-1")

        h.environment.activation.authUserDidChange(uid: nil)
        #expect(!h.environment.activation.isSignedIn)
        await waitUntil { h.environment.deviceList.state == .signedOut }
        #expect(h.environment.deviceList.ownerID == nil)
        // Firebase already signed out, so no DELETE (it would have no ID token).
        #expect(!h.log.events.contains { $0.hasPrefix("DELETE") })
    }

    @Test func signedInEnvironmentNeverShowsDeveloperNote() {
        let h = signedIn()
        defer { h.tearDown() }
        #if DEBUG
        #expect(FirebaseDeveloperNote.text(status: h.environment.firebase, isConfigured: true) == nil)
        #endif
        #expect(h.environment.firebase.isConfigured)
    }

    // MARK: Notification routing

    @Test func navigationStartsOnDevices() {
        let navigation = AppNavigation()
        #expect(navigation.selectedTab == .devices)
        #expect(navigation.focusedDeviceDocumentID == nil)
        #expect(navigation.openMainWindow == nil)
    }

    @Test func receivingANotificationDoesNotChangeTabs() throws {
        let h = signedIn()
        defer { h.tearDown() }
        h.environment.navigation.selectedTab = .notifications
        let down = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "NAS is down"]], "deviceId": "doc-nas", "status": "down",
            "gcm.message_id": "0:1",
        ]))
        h.environment.record(down)
        #expect(h.environment.navigation.selectedTab == .notifications)
        #expect(h.environment.navigation.focusedDeviceDocumentID == nil)
        #expect(h.environment.registrationStore.recentNotifications.map(\.id) == [down.id])
    }

    @Test func tappingARecoveredNotificationFocusesItsDevice() throws {
        let h = signedIn()
        defer { h.tearDown() }
        h.environment.navigation.selectedTab = .notifications
        let up = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "NAS is back up"]], "deviceId": "doc-nas",
            "eventType": "device_recovered", "gcm.message_id": "0:2",
        ]))
        #expect(up.status == .up)
        h.environment.open(up)
        #expect(h.environment.navigation.selectedTab == .devices)
        #expect(h.environment.navigation.focusedDeviceDocumentID == "doc-nas")
    }

    @Test func showingAndThenTappingRecordsOnce() throws {
        let h = signedIn()
        defer { h.tearDown() }
        let payload: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "NAS is down"]], "deviceId": "doc-nas", "status": "down",
            "gcm.message_id": "0:3",
        ]
        let shown = try #require(PingerNotification(userInfo: payload, receivedAt: Date(timeIntervalSince1970: 10)))
        let tapped = try #require(PingerNotification(userInfo: payload, receivedAt: Date(timeIntervalSince1970: 20)))
        h.environment.record(shown)
        h.environment.open(tapped)
        #expect(h.environment.registrationStore.recentNotifications.count == 1)
    }

    @Test func tappingANotificationWithoutADeviceClearsFocus() throws {
        let h = signedIn()
        defer { h.tearDown() }
        h.environment.navigation.showDevices(focusing: "doc-old")
        let noDevice = try #require(PingerNotification(userInfo: ["aps": ["alert": "Something happened"]]))
        h.environment.open(noDevice)
        #expect(h.environment.navigation.selectedTab == .devices)
        #expect(h.environment.navigation.focusedDeviceDocumentID == nil)
    }
}
