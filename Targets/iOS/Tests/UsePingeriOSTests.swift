import Foundation
import PingerNotifierCore
import PingerNotifierUI
import Testing
import UIKit
@testable import UsePingeriOS

@MainActor
@Suite("UsePingeriOS wiring")
struct UsePingeriOSTests {
    func makeDefaults() -> (UserDefaults, String) {
        let suite = "UsePingeriOSTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func hostAppIdentity() {
        #expect(Bundle.main.bundleIdentifier == "com.usepinger.notifier")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Use Pinger")
    }

    @Test func testBundleIdentifier() {
        let bundle = Bundle(for: BundleToken.self)
        #expect(bundle.bundleIdentifier == "com.usepinger.notifier.tests")
    }

    @Test func environmentStartsSignedOutForIOS() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)

        #expect(environment.activation.state == .idle)
        #expect(environment.activation.platform == .ios)
        #expect(environment.activation.pollInterval == .seconds(3))
        #expect(!environment.activation.isSignedIn)
        #expect(environment.registrationStore.status == .notRegistered)
    }

    @Test func environmentRestoresSavedSession() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = NotifierSession(uid: "user-1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)

        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)
        #expect(environment.activation.session == session)
    }

    @Test func defaultAPIClientUsesProductionBaseURL() {
        #expect(URLSessionPingerAPIClient().baseURL.absoluteString == "https://api.usepinger.com/v1")
    }

    @Test func loginFlowReachesWaitingWithPreviewClient() async throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)
        environment.activation.startLogin()
        for _ in 0..<200 where environment.activation.loginCode == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(environment.activation.loginCode?.userCodeFormatted == "ABC-234")
        environment.activation.cancelPolling()
        #expect(environment.activation.state == .idle)
    }

    @Test func permissionStatusMapping() {
        #expect(NotificationPermissionManager.Status(.authorized).allowsNotifications)
        #expect(NotificationPermissionManager.Status(.provisional).allowsNotifications)
        #expect(!NotificationPermissionManager.Status(.denied).allowsNotifications)
        #expect(!NotificationPermissionManager.Status(.notDetermined).allowsNotifications)
        #expect(NotificationPermissionManager.Status(.denied).label == "Off")
    }

    @Test func notificationSettingsURLExists() {
        #expect(NotificationPermissionManager().settingsURL != nil)
    }

    @Test func copyUsesProductTerms() {
        // "alert" also covers "alerts"; this app only ever says "notification".
        let bannedPhrases = ["alert", "device code", "device name", "api key", "hubitat", "stop"]
        for text in AppCopy.all {
            for phrase in bannedPhrases {
                #expect(!text.lowercased().contains(phrase), "\"\(text)\" contains \"\(phrase)\"")
            }
            #expect(!containsWord("Pro", in: text), "\"\(text)\" says Pro; use Basic")
        }
        #expect(AppCopy.Login.codeLabel == "Login Code")
        #expect(AppCopy.Login.logIn == "Log In")
        #expect(AppCopy.Login.intro().contains("this iPhone"))
        #expect(AppCopy.Status.aboutNote.contains("Pinger clients"))
        #expect(AppCopy.Status.aboutNote.contains("usepinger.com"))
        #expect(AppCopy.Status.recentNotificationsSection == "Recent Notifications")
        #expect(AppCopy.Status.noNotificationsTitle == "No notifications yet")
        #expect(AppCopy.Status.pushUploaded == "Ready for notifications")
        #expect(AppCopy.Status.deniedHelp.contains("Settings"))
    }

    @Test func websiteLinkPointsToDashboard() {
        #expect(AppCopy.websiteURL.absoluteString == "https://usepinger.com/dashboard")
        #expect(AppCopy.Status.website == "Open usepinger.com")
    }

    @Test func pushTokenLabelNamesTheModel() {
        #expect(NotifierLabel.label(model: "iPhone") == "Use Pinger (iPhone)")
        #expect(NotifierLabel.label(model: "iPad") == "Use Pinger (iPad)")
    }

    @Test func pushStatusLabels() {
        #expect(NotificationStatusView.pushStatusLabel(.notRegistered) == "Not registered")
        #expect(NotificationStatusView.pushStatusLabel(.registered) == "Registered")
        #expect(NotificationStatusView.pushStatusLabel(.uploaded) == "Ready for notifications")
        #expect(NotificationStatusView.pushStatusLabel(.failed("x")) == "Failed")
    }

    @Test func notificationSettingsURLIsThisAppsNotificationSettings() {
        #expect(NotificationPermissionManager().settingsURL?.absoluteString == UIApplication.openNotificationSettingsURLString)
    }

    @Test func ephemeralPermissionAllowsNotifications() {
        #expect(NotificationPermissionManager.Status(.ephemeral) == .ephemeral)
        #expect(NotificationPermissionManager.Status(.ephemeral).allowsNotifications)
        #expect(NotificationPermissionManager.Status(.ephemeral).label == "On for now")
    }

    @Test func iOSPlatformAndCopy() {
        #expect(NotifierPlatform.current == .ios)
        #expect(PushTokenPlatform.current == .ios)
        #expect(AppCopy.Status.openSettings == "Open Settings")
        #expect(NotifierLabel.label(model: "iPod touch") == "Use Pinger (iPod touch)")
    }

    private func containsWord(_ word: String, in text: String) -> Bool {
        text.split(whereSeparator: { !$0.isLetter }).contains { $0 == Substring(word) }
    }
}

private final class BundleToken {}
