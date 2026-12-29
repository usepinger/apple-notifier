import Foundation
import Testing
@testable import PingerNotifierCore

/// A provider whose snapshots the test pushes by hand.
final class ControlledDeviceListProvider: DeviceListProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [String: AsyncThrowingStream<[MonitoredDevice], any Error>.Continuation] = [:]
    private(set) var requestedOwners: [String] = []
    private(set) var terminatedOwners: [String] = []

    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error> {
        AsyncThrowingStream { continuation in
            lock.withLock {
                requestedOwners.append(ownerID)
                continuations[ownerID] = continuation
            }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock { self.terminatedOwners.append(ownerID) }
            }
        }
    }

    func send(_ devices: [MonitoredDevice], to owner: String) {
        _ = lock.withLock { continuations[owner] }?.yield(devices)
    }

    func fail(_ owner: String, _ error: any Error) {
        lock.withLock { continuations[owner] }?.finish(throwing: error)
    }
}

/// Yields one snapshot, then finishes without an error.
struct FiniteDeviceListProvider: DeviceListProviding {
    let snapshot: [MonitoredDevice]

    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(snapshot)
            continuation.finish()
        }
    }
}

@MainActor
func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<300 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
@Suite("DeviceListViewModel")
struct DeviceListViewModelTests {
    let nas = MonitoredDevice(documentID: "doc-nas", deviceID: "nas234567890", name: "NAS", status: .down,
                              createdAt: Date(timeIntervalSince1970: 1))
    let pi = MonitoredDevice(documentID: "doc-pi", deviceID: "pi2345678901", name: "Garage Pi", status: .up,
                             createdAt: Date(timeIntervalSince1970: 2))

    @Test func withoutProviderIsNotConfigured() {
        let model = DeviceListViewModel(provider: nil)
        #expect(model.state == .notConfigured)
        #expect(!model.isConfigured)
        model.setOwner("user-1")
        #expect(model.state == .notConfigured)
        #expect(model.devices.isEmpty)
    }

    @Test func loadsSnapshotsSortedAndLive() async {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        #expect(model.state == .signedOut)

        model.setOwner("user-1")
        #expect(model.state == .loading)
        await waitUntil { provider.requestedOwners == ["user-1"] }

        provider.send([nas, pi], to: "user-1")
        await waitUntil { model.state != .loading }
        #expect(model.state == .loaded([pi, nas]))

        provider.send([], to: "user-1")
        await waitUntil { model.devices.isEmpty }
        #expect(model.state == .loaded([]))

        // Same owner again: no new listener.
        model.setOwner("user-1")
        #expect(provider.requestedOwners == ["user-1"])
    }

    @Test func signOutStopsTheListener() async {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        provider.send([nas], to: "user-1")
        await waitUntil { model.devices == [nas] }

        model.setOwner(nil)
        #expect(model.state == .signedOut)
        #expect(model.devices.isEmpty)
        await waitUntil { provider.terminatedOwners == ["user-1"] }
        #expect(provider.terminatedOwners == ["user-1"])
    }

    @Test func errorKeepsLastDevicesForLookupAndRetries() async {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        provider.send([nas], to: "user-1")
        await waitUntil { model.devices == [nas] }

        provider.fail("user-1", NSError(domain: "FIRFirestoreErrorDomain", code: 7))
        await waitUntil { if case .failed = model.state { true } else { false } }
        #expect(model.state == .failed("Use Pinger isn't allowed to read your devices. Sign out and Log In again."))
        #expect(model.device(matching: "doc-nas") == nas)

        model.retry()
        #expect(model.state == .loading)
        await waitUntil { provider.requestedOwners.count == 2 }
        provider.send([pi], to: "user-1")
        await waitUntil { model.devices == [pi] }
        #expect(model.state == .loaded([pi]))
    }

    @Test func matchesPayloadDeviceIDByDocumentIDThenDeviceID() async {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        provider.send([nas, pi], to: "user-1")
        await waitUntil { model.devices.count == 2 }

        #expect(model.device(matching: "doc-pi")?.name == "Garage Pi")
        #expect(model.device(matching: "nas234567890")?.name == "NAS")
        #expect(model.device(matching: "missing") == nil)
        #expect(model.device(matching: nil) == nil)
        #expect(model.device(matching: "") == nil)
    }

    @Test func fillsDeviceNameOnNotificationsAndKeepsTitle() async throws {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        provider.send([nas], to: "user-1")
        await waitUntil { model.devices.count == 1 }

        let payload: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "NAS is down", "body": "NAS missed its ping window."]],
            "deviceId": "doc-nas", "eventType": "device_down", "status": "down", "url": "/dashboard",
        ]
        let received = try #require(PingerNotification(userInfo: payload))
        #expect(received.deviceName == nil)
        let resolved = model.resolvingDeviceName(received)
        #expect(resolved.deviceName == "NAS")
        #expect(resolved.title == "NAS is down")
        #expect(resolved.body == "NAS missed its ping window.")
        #expect(resolved.subtitle == "NAS · Down")
        #expect(resolved.id == received.id)

        // Unknown device: unchanged, title still names it.
        let other = try #require(PingerNotification(userInfo: payload.merging(["deviceId": "gone"]) { $1 }))
        #expect(model.resolvingDeviceName(other).deviceName == nil)
        #expect(model.resolvingDeviceName(other).title == "NAS is down")
    }

    @Test func switchingUserIgnoresTheOldListener() async {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        provider.send([nas], to: "user-1")
        await waitUntil { model.devices == [nas] }

        model.setOwner("user-2")
        #expect(model.ownerID == "user-2")
        #expect(model.state == .loading)
        // The previous user's devices are gone, even for notification name lookup.
        #expect(model.devices.isEmpty)
        #expect(model.device(matching: "doc-nas") == nil)
        await waitUntil { provider.terminatedOwners == ["user-1"] }
        #expect(provider.terminatedOwners == ["user-1"])

        // A late snapshot for user-1 never reaches user-2's list.
        provider.send([nas, pi], to: "user-1")
        provider.send([pi], to: "user-2")
        await waitUntil { model.state != .loading }
        #expect(model.state == .loaded([pi]))
        #expect(provider.requestedOwners == ["user-1", "user-2"])
    }

    @Test func streamEndingWithoutErrorKeepsTheLastSnapshot() async {
        let provider = FiniteDeviceListProvider(snapshot: [nas])
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        await waitUntil { model.state != .loading }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(model.state == .loaded([nas]))
    }

    @Test func stopKeepsTheCurrentState() async {
        let provider = ControlledDeviceListProvider()
        let model = DeviceListViewModel(provider: provider)
        model.setOwner("user-1")
        provider.send([nas], to: "user-1")
        await waitUntil { model.devices == [nas] }

        model.stop()
        await waitUntil { provider.terminatedOwners == ["user-1"] }
        provider.send([pi], to: "user-1")
        try? await Task.sleep(for: .milliseconds(20))
        #expect(model.state == .loaded([nas]))
        #expect(model.ownerID == "user-1")
    }

    @Test func emptyErrorDescriptionFallsBack() {
        struct Silent: LocalizedError { var errorDescription: String? { "" } }
        #expect(DeviceListViewModel.message(for: Silent()) == "Your devices couldn't load.")
        // Other Firestore codes show the system description, not the permission message.
        let unavailable = NSError(domain: "FIRFirestoreErrorDomain", code: 14,
                                  userInfo: [NSLocalizedDescriptionKey: "Service unavailable."])
        #expect(DeviceListViewModel.message(for: unavailable) == "Service unavailable.")
    }

    @Test func errorMessages() {
        #expect(DeviceListViewModel.message(for: NSError(domain: "FIRFirestoreErrorDomain", code: 16)).contains("Log In"))
        let offline = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "The client is offline."])
        #expect(DeviceListViewModel.message(for: offline) == "The client is offline.")
    }
}
