import Observation
import PingerNotifierUI
import UIKit
import UserNotifications

/// Wraps `UNUserNotificationCenter` authorization for SwiftUI.
@MainActor
@Observable
final class NotificationPermissionManager {
    /// Shared with the other platforms; see PingerNotifierUI.
    typealias Status = NotificationPermissionStatus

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
