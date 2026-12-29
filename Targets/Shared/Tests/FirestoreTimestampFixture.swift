import FirebaseFirestore
import Foundation

/// Builds a Firestore `Timestamp` without touching the network or `FirebaseApp`.
enum FirestoreTimestampFixture {
    static func make(_ date: Date) -> Any { Timestamp(date: date) }
}
