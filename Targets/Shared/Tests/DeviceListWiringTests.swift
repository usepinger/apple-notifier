import Foundation
import PingerNotifierCore
import PingerNotifierUI
import Testing
#if os(iOS)
@testable import UsePingeriOS
#else
@testable import UsePingerMacOS
#endif

/// A provider whose snapshots the test sends by hand.
private final class ManualDeviceListProvider: DeviceListProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<[MonitoredDevice], any Error>.Continuation?
    private(set) var owners: [String] = []

    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error> {
        AsyncThrowingStream { continuation in
            lock.withLock {
                owners.append(ownerID)
                self.continuation = continuation
            }
        }
    }

    func send(_ devices: [MonitoredDevice]) {
        _ = lock.withLock { continuation }?.yield(devices)
    }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<300 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// Shared by the iOS and macOS test bundles: device list wiring and notification handling.
@MainActor
@Suite("Device list wiring")
struct DeviceListWiringTests {
    let nas = MonitoredDevice(documentID: "doc-nas", deviceID: "k7m2p9x4q3rt", name: "NAS", status: .down,
                              lastPingAt: Date(timeIntervalSinceNow: -600), createdAt: Date(timeIntervalSince1970: 1))

    func makeDefaults() -> (UserDefaults, String) {
        let suite = "DeviceListWiringTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func signedInEnvironment(provider: (any DeviceListProviding)?) -> (AppEnvironment, UserDefaults, String) {
        let (defaults, suite) = makeDefaults()
        let session = NotifierSession(uid: "user-1", platform: .current, signedInAt: Date())
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)
        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults, deviceListProvider: provider)
        return (environment, defaults, suite)
    }

    @Test func withoutFirebaseTheListExplainsInsteadOfCrashing() {
        let environment = AppEnvironment.live()
        #expect(environment.deviceList.state == .notConfigured)
        #expect(!environment.deviceList.isConfigured)
        #expect(AppCopy.Devices.notConfiguredBody.contains("usepinger.com"))
    }

    @Test func listFollowsTheSignedInUser() async {
        let provider = ManualDeviceListProvider()
        let (environment, defaults, suite) = signedInEnvironment(provider: provider)
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(environment.deviceList.ownerID == "user-1")
        #expect(environment.deviceList.state == .loading)
        provider.send([nas])
        await waitUntil { environment.deviceList.devices == [nas] }
        #expect(environment.deviceList.state == .loaded([nas]))

        await environment.activation.signOut()
        await waitUntil { environment.deviceList.state == .signedOut }
        #expect(environment.deviceList.ownerID == nil)
        #expect(environment.deviceList.devices.isEmpty)
    }

    @Test func emptyAccountShowsEmptyState() async {
        let provider = ManualDeviceListProvider()
        let (environment, defaults, suite) = signedInEnvironment(provider: provider)
        defer { defaults.removePersistentDomain(forName: suite) }
        provider.send([])
        await waitUntil { environment.deviceList.state == .loaded([]) }
        #expect(environment.deviceList.state == .loaded([]))
        #expect(AppCopy.Devices.emptyTitle == "No devices yet")
    }

    @Test func recordedNotificationsGetDeviceNameFromList() async throws {
        let provider = ManualDeviceListProvider()
        let (environment, defaults, suite) = signedInEnvironment(provider: provider)
        defer { defaults.removePersistentDomain(forName: suite) }
        provider.send([nas])
        await waitUntil { !environment.deviceList.devices.isEmpty }

        let down = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "NAS is down", "body": "NAS missed its ping window."]],
            "deviceId": "doc-nas", "eventType": "device_down", "status": "down", "url": "/dashboard",
            "gcm.message_id": "0:1",
        ]))
        environment.record(down)

        let recorded = try #require(environment.registrationStore.recentNotifications.first)
        #expect(recorded.deviceName == "NAS")
        #expect(recorded.title == "NAS is down")
        #expect(recorded.status == .down)
        #expect(recorded.subtitle == "NAS · Down")
    }

    @Test func testNotificationsAreRecordedAsTests() throws {
        let (environment, defaults, suite) = signedInEnvironment(provider: nil)
        defer { defaults.removePersistentDomain(forName: suite) }
        let test = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "Pinger Test Notification", "body": "Test notification sent at 11:27:05 AM UTC."]],
            "type": "test", "url": "/dashboard",
        ]))
        environment.record(test)
        let recorded = try #require(environment.registrationStore.recentNotifications.first)
        #expect(recorded.isTest)
        #expect(recorded.subtitle == "Test notification")
        #expect(recorded.deviceName == nil)
    }

    @Test func tappingANotificationOpensTheDeviceList() throws {
        let (environment, defaults, suite) = signedInEnvironment(provider: nil)
        defer { defaults.removePersistentDomain(forName: suite) }
        environment.navigation.selectedTab = .notifications

        let down = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "NAS is down"]], "deviceId": "doc-nas", "status": "down",
        ]))
        environment.open(down)
        #expect(environment.navigation.selectedTab == .devices)
        #expect(environment.navigation.focusedDeviceDocumentID == "doc-nas")
        #expect(environment.registrationStore.recentNotifications.first?.id == down.id)

        environment.navigation.selectedTab = .notifications
        environment.open(nil)
        #expect(environment.navigation.selectedTab == .devices)
        #expect(environment.navigation.focusedDeviceDocumentID == nil)

        let test = try #require(PingerNotification(userInfo: ["aps": ["alert": "Test"], "type": "test"]))
        environment.open(test)
        #expect(environment.navigation.focusedDeviceDocumentID == nil)
    }

    @Test func previewProviderCoversEveryStatusAndNotificationState() {
        let devices = PreviewDeviceListProvider.devices
        #expect(Set(devices.map(\.status)) == Set(MonitoredDeviceStatus.allCases))
        #expect(Set(devices.map(\.notificationState)) == Set(DeviceNotificationState.allCases))
        #expect(devices.first { $0.notificationState == .stopped }?.notificationState.label == "Off")
    }

    @Test func firestoreDatabaseIsNamedPinger() {
        #expect(PingerFirestore.databaseID == "pinger")
        #expect(PingerFirestore.databaseID != "(default)")
    }

    @Test func timestampConvertsToDate() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let device = MonitoredDevice(documentID: "d", fields: ["lastPingAt": FirestoreTimestampFixture.make(date)])
        #expect(device.lastPingAt == date)
    }
}
