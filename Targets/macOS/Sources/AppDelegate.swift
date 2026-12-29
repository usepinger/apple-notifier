import AppKit
import PingerNotifierCore
import PingerNotifierUI
import UserNotifications

/// Handles APNs registration and incoming notifications. The macOS counterpart of the iOS
/// `AppDelegate`, attached with `@NSApplicationDelegateAdaptor`.
///
/// Firebase setup (once `GoogleService-Info.plist` is added):
/// call `FirebaseApp.configure()` at the top of `applicationDidFinishLaunching`, set
/// `Messaging.messaging().apnsToken = deviceToken` in `didRegister...`, and forward
/// `messaging(_:didReceiveRegistrationToken:)` to
/// `registrationStore.didReceiveFCMToken(_:session:)`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let environment = AppEnvironment()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task {
            // If notifications are already allowed, refresh the APNs token on every launch.
            await environment.permissions.refresh()
            if environment.permissions.status.allowsNotifications {
                environment.permissions.registerForRemoteNotifications()
            }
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
            await environment.registrationStore.didRegisterForRemoteNotifications(
                deviceToken: deviceToken,
                session: environment.activation.session
            )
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

    /// The user clicked a notification.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let notification = response.notification
        if let received = PingerNotification(userInfo: notification.request.content.userInfo, receivedAt: notification.date) {
            await record(received)
        }
        await NSApplication.shared.activate()
    }

    private func record(_ notification: PingerNotification) {
        environment.registrationStore.record(notification)
    }
}
