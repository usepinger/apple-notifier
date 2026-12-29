import AppKit
import Observation
import PingerNotifierUI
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
        NSApplication.shared.registerForRemoteNotifications()
    }

    /// This app's page in System Settings > Notifications.
    var settingsURL: URL? {
        Self.settingsURL(bundleIdentifier: Bundle.main.bundleIdentifier)
    }

    static func settingsURL(bundleIdentifier: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "x-apple.systempreferences"
        components.path = "com.apple.Notifications-Settings.extension"
        if let bundleIdentifier {
            components.queryItems = [URLQueryItem(name: "id", value: bundleIdentifier)]
        }
        return components.url
    }
}
