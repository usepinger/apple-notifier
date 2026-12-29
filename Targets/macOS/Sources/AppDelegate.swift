import AppKit
import PingerNotifierCore
import PingerNotifierUI
import UserNotifications

/// Handles APNs registration and incoming notifications. The macOS counterpart of the iOS
/// `AppDelegate`, attached with `@NSApplicationDelegateAdaptor`.
///
/// Firebase (when `GoogleService-Info.plist` is bundled) is configured by
/// `AppEnvironment.live()`. Swizzling is off, so the APNs token is passed to Firebase Messaging
/// in `didRegisterForRemoteNotificationsWithDeviceToken`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let environment = AppEnvironment.live()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task {
            // Signed in with notifications allowed: refresh the APNs (and FCM) token every launch.
            await environment.permissions.refresh()
            environment.registerForPushIfReady()
        }
    }

    /// The app keeps running with no window open; notifications are delivered by the system
    /// either way. Clicking the Dock icon brings the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: APNs registration

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task {
            await environment.didRegisterForRemoteNotifications(deviceToken: deviceToken)
        }
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        environment.registrationStore.didFailToRegisterForRemoteNotifications(
            message: error.localizedDescription
        )
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Show notifications while the app is frontmost, and add them to the recent list.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        if let received = PingerNotification(userInfo: notification.request.content.userInfo, receivedAt: notification.date) {
            await record(received)
        }
        return [.banner, .list, .sound]
    }

    /// The user clicked a notification: record it and bring the app forward on the device list.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let notification = response.notification
        let received = PingerNotification(userInfo: notification.request.content.userInfo, receivedAt: notification.date)
        await open(received)
    }

    private func record(_ notification: PingerNotification) {
        environment.record(notification)
    }

    private func open(_ notification: PingerNotification?) {
        environment.open(notification)
        NSApplication.shared.activate()
        environment.navigation.openMainWindow?()
    }
}
