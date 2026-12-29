import AppKit
import Foundation
import PingerNotifierCore
import PingerNotifierUI
import Testing
@testable import UsePingerMacOS

@MainActor
@Suite("UsePingerMacOS wiring")
struct UsePingerMacOSTests {
    func makeDefaults() -> (UserDefaults, String) {
        let suite = "UsePingerMacOSTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func hostAppIdentity() {
        #expect(Bundle.main.bundleIdentifier == "com.usepinger.notifier.macos")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Use Pinger")
    }

    @Test func noCameraAccessOnMac() {
        // QR code login is iOS only: the Mac app never asks for the camera.
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") == nil)
    }

    @Test func testBundleIdentifier() {
        let bundle = Bundle(for: BundleToken.self)
        #expect(bundle.bundleIdentifier == "com.usepinger.notifier.macos.tests")
    }

    @Test func appKeepsRunningWithNoWindow() {
        // Closing the window shouldn't quit the notifier; the Dock icon reopens it.
        #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared) == false)
    }

    @Test func environmentStartsSignedOutForMacOS() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)

        #expect(environment.activation.state == .idle)
        #expect(environment.activation.platform == .macos)
        #expect(NotifierPlatform.current == .macos)
        #expect(environment.activation.pollInterval == .seconds(3))
        #expect(!environment.activation.isSignedIn)
        #expect(environment.registrationStore.status == .notRegistered)
    }

    @Test func environmentRestoresSavedSession() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let session = NotifierSession(uid: "user-1", platform: .macos, signedInAt: Date(timeIntervalSince1970: 0))
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)

        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)
        #expect(environment.activation.session == session)
        #expect(environment.activation.isSignedIn)
    }

    @Test func defaultAPIClientUsesProductionBaseURL() {
        #expect(URLSessionPingerAPIClient().baseURL.absoluteString == "https://api.usepinger.com/v1")
    }

    @Test func loginFlowMintsForMacOSAndReachesWaiting() async throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let client = RecordingAPIClient()
        let environment = AppEnvironment(apiClient: client, defaults: defaults)
        environment.activation.startLogin()
        for _ in 0..<200 where environment.activation.loginCode == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(environment.activation.loginCode?.userCodeFormatted == "ABC-234")
        #expect(await client.mintedPlatforms == [.macos])
        environment.activation.cancelPolling()
        #expect(environment.activation.state == .idle)
    }

    @Test func permissionStatusMapping() {
        #expect(NotificationPermissionManager.Status(.authorized).allowsNotifications)
        #expect(NotificationPermissionManager.Status(.provisional).allowsNotifications)
        #expect(!NotificationPermissionManager.Status(.denied).allowsNotifications)
        #expect(!NotificationPermissionManager.Status(.notDetermined).allowsNotifications)
        #expect(NotificationPermissionManager.Status(.authorized).label == "On")
        #expect(NotificationPermissionManager.Status(.denied).label == "Off")
    }

    @Test func notificationSettingsURLOpensSystemSettings() throws {
        let url = try #require(NotificationPermissionManager.settingsURL(bundleIdentifier: "com.usepinger.notifier.macos"))
        #expect(url.scheme == "x-apple.systempreferences")
        #expect(url.absoluteString.contains("com.apple.Notifications-Settings.extension"))
        #expect(url.absoluteString.contains("id=com.usepinger.notifier.macos"))
        #expect(NotificationPermissionManager().settingsURL != nil)
    }

    @Test func pushStatusLabels() {
        #expect(NotificationStatusView.pushStatusLabel(.notRegistered) == "Not registered")
        #expect(NotificationStatusView.pushStatusLabel(.registered) == "Registered")
        #expect(NotificationStatusView.pushStatusLabel(.uploaded) == "Ready for notifications")
        #expect(NotificationStatusView.pushStatusLabel(.failed("x")) == "Failed")
    }

    @Test func copyToPasteboardWritesLoginCode() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("UsePingerMacOSTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        LoginView.copyToPasteboard("ABC234", pasteboard: pasteboard)
        #expect(pasteboard.string(forType: .string) == "ABC234")
    }

    @Test func windowHasSensibleMinimumSize() {
        #expect(MainWindow.minSize.width >= 400)
        #expect(MainWindow.minSize.height >= 480)
        #expect(MainWindow.defaultSize.width >= MainWindow.minSize.width)
        #expect(MainWindow.defaultSize.height >= MainWindow.minSize.height)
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
        #expect(AppCopy.defaultDeviceNoun == "Mac")
        #expect(AppCopy.Login.codeLabel == "Login Code")
        #expect(AppCopy.Login.logIn == "Log In")
        #expect(AppCopy.Login.intro().contains("this Mac"))
        #expect(AppCopy.Status.aboutNote.contains("Pinger clients"))
        #expect(AppCopy.Status.aboutNote.contains("usepinger.com"))
        #expect(AppCopy.Status.recentNotificationsSection == "Recent Notifications")
        #expect(AppCopy.Status.noNotificationsTitle == "No notifications yet")
        #expect(AppCopy.Status.pushUploaded == "Ready for notifications")
        #expect(AppCopy.Status.openSettings == "Open System Settings")
        #expect(AppCopy.Status.deniedHelp.contains("System Settings"))
    }

    @Test func websiteLinkPointsToDashboard() {
        #expect(AppCopy.websiteURL.absoluteString == "https://usepinger.com/dashboard")
        #expect(AppCopy.Status.website == "Open usepinger.com")
    }

    @Test func pushTokenLabelUsesComputerName() {
        #expect(NotifierLabel.label(computerName: "Mark’s MacBook Pro") == "Use Pinger (Mark's MacBook Pro)")
        #expect(NotifierLabel.label(computerName: nil) == "Use Pinger (Mac)")
        #expect(NotifierLabel.label(computerName: "🚀") == "Use Pinger (Mac)")
        let long = NotifierLabel.label(computerName: String(repeating: "Studio ", count: 20))
        #expect(long.utf16.count <= 64)
        #expect(long.hasSuffix(")"))
        #expect(!long.contains(" )"))
    }

    @Test func macOSPlatformValues() {
        #expect(NotifierPlatform.current == .macos)
        #expect(PushTokenPlatform.current == .macos)
        #expect(PushTokenPlatform.current.rawValue == "macos")
    }

    @Test func pushTokenLabelCollapsesWhitespace() {
        #expect(NotifierLabel.label(computerName: "  Office   Mac mini ") == "Use Pinger (Office Mac mini)")
        #expect(NotifierLabel.label(computerName: "") == "Use Pinger (Mac)")
    }

    @Test func settingsURLWithoutBundleIDStillOpensNotifications() {
        let url = NotificationPermissionManager.settingsURL(bundleIdentifier: nil)
        #expect(url?.absoluteString.contains("com.apple.Notifications-Settings.extension") == true)
    }

    private func containsWord(_ word: String, in text: String) -> Bool {
        text.split(whereSeparator: { !$0.isLetter }).contains { $0 == Substring(word) }
    }
}

/// Records the platform sent to mint, then stays pending.
private actor RecordingAPIClient: PingerAPIClientProtocol {
    private(set) var mintedPlatforms: [NotifierPlatform] = []

    func mintLoginCode(platform: NotifierPlatform) async throws -> LoginCodeSession {
        mintedPlatforms.append(platform)
        return try await PreviewPingerAPIClient().mintLoginCode(platform: platform)
    }

    func activationStatus(pollToken: String) async throws -> ActivationStatus {
        .pending
    }
}

private final class BundleToken {}
