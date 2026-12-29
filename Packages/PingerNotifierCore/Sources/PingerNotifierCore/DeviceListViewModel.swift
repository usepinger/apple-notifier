import Foundation
import Observation

/// Streams the signed-in user's monitored devices. Read-only: there is no write API.
///
/// The apps use `FirestoreDeviceListProvider` (Targets/Shared/Sources/Firebase), a snapshot
/// listener on `devices where ownerId == uid` in the `pinger` database. Tests use fakes.
public protocol DeviceListProviding: Sendable {
    /// Every snapshot of `ownerID`'s devices, in any order, until the stream is cancelled.
    /// Finishing with an error stops updates; ``DeviceListViewModel`` shows it with Try Again.
    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error>
}

/// The device list's state for the signed-in screen.
@MainActor
@Observable
public final class DeviceListViewModel {
    public enum State: Equatable, Sendable {
        /// Firebase isn't configured in this build, so devices can't be read.
        case notConfigured
        /// No signed-in user.
        case signedOut
        /// Waiting for the first snapshot.
        case loading
        /// The latest snapshot, sorted newest first. May be empty.
        case loaded([MonitoredDevice])
        /// The listener failed. `message` is user-facing.
        case failed(String)
    }

    public private(set) var state: State
    public private(set) var ownerID: String?

    @ObservationIgnored private let provider: (any DeviceListProviding)?
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    /// Devices from the last snapshot, kept while reloading so notification names still resolve.
    @ObservationIgnored private var lastDevices: [MonitoredDevice] = []

    public init(provider: (any DeviceListProviding)?) {
        self.provider = provider
        self.state = provider == nil ? .notConfigured : .signedOut
    }

    public var isConfigured: Bool { provider != nil }

    /// Loaded devices, or the last ones loaded before an error or reload.
    public var devices: [MonitoredDevice] {
        if case .loaded(let devices) = state { return devices }
        return lastDevices
    }

    /// Starts (or stops, for `nil`) listening for `ownerID`'s devices. Same owner: no-op.
    public func setOwner(_ ownerID: String?) {
        guard ownerID != self.ownerID else { return }
        self.ownerID = ownerID
        lastDevices = []
        listen()
    }

    /// Restarts the listener after an error.
    public func retry() {
        listen()
    }

    public func stop() {
        listenTask?.cancel()
        listenTask = nil
    }

    private func listen() {
        stop()
        guard let provider else {
            state = .notConfigured
            return
        }
        guard let ownerID else {
            state = .signedOut
            return
        }
        state = .loading
        let stream = provider.devices(ownerID: ownerID)
        listenTask = Task { [weak self] in
            do {
                for try await devices in stream {
                    guard let self, !Task.isCancelled, self.ownerID == ownerID else { return }
                    self.apply(devices)
                }
            } catch {
                guard let self, !Task.isCancelled, self.ownerID == ownerID else { return }
                self.state = .failed(Self.message(for: error))
            }
        }
    }

    private func apply(_ devices: [MonitoredDevice]) {
        let sorted = MonitoredDevice.sorted(devices)
        lastDevices = sorted
        state = .loaded(sorted)
    }

    // MARK: Lookup

    /// The device a push payload's `deviceId` refers to. The backend sends the Firestore
    /// document ID; the Device ID field is checked too, in case a payload ever sends that.
    public func device(matching payloadDeviceID: String?) -> MonitoredDevice? {
        guard let payloadDeviceID, !payloadDeviceID.isEmpty else { return nil }
        return devices.first { $0.documentID == payloadDeviceID }
            ?? devices.first { $0.deviceID == payloadDeviceID }
    }

    /// `notification` with its device name filled in from the list, when the payload has none.
    public func resolvingDeviceName(_ notification: PingerNotification) -> PingerNotification {
        notification.resolvingDeviceName { self.device(matching: $0)?.name }
    }

    nonisolated static func message(for error: any Error) -> String {
        let nsError = error as NSError
        // FIRFirestoreErrorCodePermissionDenied = 7, FIRFirestoreErrorCodeUnauthenticated = 16.
        if nsError.domain == "FIRFirestoreErrorDomain", nsError.code == 7 || nsError.code == 16 {
            return "Use Pinger isn't allowed to read your devices. Sign out and Log In again."
        }
        let description = nsError.localizedDescription
        return description.isEmpty ? "Your devices couldn't load." : description
    }
}
