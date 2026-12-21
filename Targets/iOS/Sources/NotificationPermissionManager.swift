import Observation
import UIKit
import UserNotifications

/// Wraps `UNUserNotificationCenter` authorization for SwiftUI.
@MainActor
@Observable
final class NotificationPermissionManager {
    enum Status: Equatable, Sendable {
        case unknown
        case notDetermined
        case denied
        case authorized
        case provisional
        case ephemeral

        init(_ status: UNAuthorizationStatus) {
            switch status {
            case .notDetermined: self = .notDetermined
            case .denied: self = .denied
            case .authorized: self = .authorized
            case .provisional: self = .provisional
            case .ephemeral: self = .ephemeral
            @unknown default: self = .unknown
            }
        }

        var allowsAlerts: Bool {
            switch self {
            case .authorized, .provisional, .ephemeral: return true
            case .unknown, .notDetermined, .denied: return false
            }
        }

        var label: String {
            switch self {
            case .unknown: return "Checking"
            case .notDetermined: return "Not turned on"
            case .denied: return "Off"
            case .authorized: return "On"
            case .provisional: return "Delivered quietly"
            case .ephemeral: return "On for now"
            }
        }
    }

    private(set) var status: Status = .unknown
    private(set) var lastError: String?

    /// Fetches the current status. Call on launch and when the app becomes active.
    func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        status = Status(settings.authorizationStatus)
    }

    /// Shows the system prompt, then registers for push if allowed.
    func requestAuthorization() async {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            lastError = nil
            await refresh()
            if granted {
                registerForRemoteNotifications()
            }
        } catch {
            lastError = error.localizedDescription
            await refresh()
        }
    }

    /// Asks APNs for a device token. The result arrives in `AppDelegate`.
    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// This app's notification settings in the Settings app.
    var settingsURL: URL? {
        URL(string: UIApplication.openNotificationSettingsURLString)
    }
}
