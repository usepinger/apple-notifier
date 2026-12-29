import UserNotifications

/// The system notification permission, shared by every platform.
///
/// Each app target owns its own permission manager (it needs UIApplication or NSApplication
/// to register for push); this type is just the status and its label.
public enum NotificationPermissionStatus: Equatable, Sendable {
    case unknown
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral

    public init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        case .authorized: self = .authorized
        case .provisional: self = .provisional
        #if os(iOS)
        case .ephemeral: self = .ephemeral
        #endif
        @unknown default: self = .unknown
        }
    }

    /// Whether the app can show notifications.
    public var allowsNotifications: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral: return true
        case .unknown, .notDetermined, .denied: return false
        }
    }

    public var label: String {
        switch self {
        case .unknown: return AppCopy.Permission.checking
        case .notDetermined: return AppCopy.Permission.notTurnedOn
        case .denied: return AppCopy.Permission.off
        case .authorized: return AppCopy.Permission.on
        case .provisional: return AppCopy.Permission.deliveredQuietly
        case .ephemeral: return AppCopy.Permission.onForNow
        }
    }
}
