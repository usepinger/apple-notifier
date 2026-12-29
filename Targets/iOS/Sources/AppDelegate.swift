import PingerNotifierCore
import PingerNotifierUI
import UIKit
import UserNotifications

/// Handles APNs registration and incoming notifications.
///
/// Firebase (when `GoogleService-Info.plist` is bundled) is configured by
/// `AppEnvironment.live()`. Swizzling is off, so the APNs token is passed to Firebase Messaging
/// in `didRegisterForRemoteNotificationsWithDeviceToken`.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let environment = AppEnvironment.live()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task {
            // Signed in with notifications allowed: refresh the APNs (and FCM) token every launch.
            await environment.permissions.refresh()
            environment.registerForPushIfReady()
        }
        return true
    }

    // MARK: APNs registration

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task {
            await environment.didRegisterForRemoteNotifications(deviceToken: deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        environment.registrationStore.didFailToRegisterForRemoteNotifications(
            message: error.localizedDescription
        )
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Show notifications while the app is open, and add them to the recent list.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        if let received = PingerNotification(userInfo: notification.request.content.userInfo, receivedAt: notification.date) {
            await record(received)
        }
        return [.banner, .list, .sound]
    }

    /// The user tapped a notification: record it and open the app on the device list.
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
    }
}
