import FirebaseFirestore
import Foundation
import PingerNotifierCore

/// Reads the signed-in user's devices live from Firestore, the way the website does
/// (`subscribeToUserDevices` in src/lib/devices.ts): collection `devices`, `ownerId == uid`, in
/// the named database `pinger` (not `(default)`).
///
/// Read-only: this type only adds a snapshot listener. The notifier never writes devices.
/// Sorting (newest first) happens in ``DeviceListViewModel``, so no composite index is needed.
struct FirestoreDeviceListProvider: DeviceListProviding {
    /// Only call after `FirebaseApp.configure`.
    static func firestore() -> Firestore {
        Firestore.firestore(database: PingerFirestore.databaseID)
    }

    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error> {
        AsyncThrowingStream { continuation in
            let query = Self.firestore()
                .collection(PingerFirestore.devicesCollection)
                .whereField(PingerFirestore.ownerField, isEqualTo: ownerID)
            let registration = query.addSnapshotListener { snapshot, error in
                if let error {
                    continuation.finish(throwing: error)
                    return
                }
                guard let snapshot else { return }
                // Pending server timestamps read as the local estimate rather than null.
                let devices = snapshot.documents.map { document in
                    MonitoredDevice(documentID: document.documentID, fields: document.data(with: .estimate))
                }
                continuation.yield(devices)
            }
            let box = ListenerBox(registration)
            continuation.onTermination = { _ in box.remove() }
        }
    }
}

/// Lets the `@Sendable` termination handler remove the listener. `remove()` is thread-safe.
private final class ListenerBox: @unchecked Sendable {
    private let registration: any ListenerRegistration
    init(_ registration: any ListenerRegistration) { self.registration = registration }
    func remove() { registration.remove() }
}

extension Timestamp: @retroactive DeviceTimestampConvertible {
    public var deviceTimestampDate: Date { dateValue() }
}
