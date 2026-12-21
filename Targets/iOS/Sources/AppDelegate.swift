import PingerNotifierCore
import UIKit
import UserNotifications

/// Handles APNs registration and incoming notifications.
///
/// Firebase setup (once `GoogleService-Info.plist` is added):
/// call `FirebaseApp.configure()` at the top of `didFinishLaunching`, set
/// `Messaging.messaging().apnsToken = deviceToken` in `didRegister...`, and forward
/// `messaging(_:didReceiveRegistrationToken:)` to
/// `registrationStore.didReceiveFCMToken(_:session:)`.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let environment = AppEnvironment()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task {
            // If notifications are already allowed, refresh the APNs token on every launch.
            await environment.permissions.refresh()
            if environment.permissions.status.allowsAlerts {
                environment.permissions.registerForRemoteNotifications()
            }
        }
        return true
    }

    // MARK: APNs registration

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task {
            await environment.registrationStore.didRegisterForRemoteNotifications(
                deviceToken: deviceToken,
                session: environment.activation.session
            )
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

    /// Show alerts while the app is open, and add them to the recent list.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        if let alert = PingerAlert(userInfo: notification.request.content.userInfo, receivedAt: notification.date) {
            await record(alert)
        }
        return [.banner, .list, .sound]
    }

    /// The user tapped a notification.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let notification = response.notification
        if let alert = PingerAlert(userInfo: notification.request.content.userInfo, receivedAt: notification.date) {
            await record(alert)
        }
    }

    private func record(_ alert: PingerAlert) {
        environment.registrationStore.record(alert)
    }
}
