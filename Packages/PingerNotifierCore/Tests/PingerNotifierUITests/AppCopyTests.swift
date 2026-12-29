import Foundation
import PingerNotifierCore
import Testing
@testable import PingerNotifierUI

@Suite("AppCopy")
struct AppCopyTests {
    /// Banned in user-facing copy. "alert" covers "alerts".
    static let bannedPhrases = ["alert", "device code", "device name", "api key", "hubitat", "stop"]

    @Test func copyAvoidsBannedTerms() {
        for text in AppCopy.all {
            for phrase in Self.bannedPhrases {
                #expect(!text.lowercased().contains(phrase), "\"\(text)\" contains \"\(phrase)\"")
            }
            #expect(!containsWord("Pro", in: text), "\"\(text)\" says Pro; use Basic")
        }
    }

    @Test func copyUsesProductTerms() {
        #expect(AppCopy.Login.codeLabel == "Login Code")
        #expect(AppCopy.Login.logIn == "Log In")
        #expect(AppCopy.Login.intro(deviceNoun: "iPhone").contains("this iPhone"))
        #expect(AppCopy.Login.intro(deviceNoun: "iPad").contains("this iPad"))
        #expect(AppCopy.Login.intro().contains("Pinger clients"))
        #expect(AppCopy.Status.aboutNote.contains("notifier"))
        #expect(AppCopy.Status.aboutNote.contains("Pinger clients"))
        #expect(AppCopy.Status.aboutNote.contains("usepinger.com"))
        #expect(AppCopy.Status.recentNotificationsSection == "Recent Notifications")
        #expect(AppCopy.Status.noNotificationsTitle == "No notifications yet")
        #expect(AppCopy.Status.pushUploaded == "Ready for notifications")
    }

    @Test func websiteLinksToDashboard() {
        #expect(AppCopy.websiteURL.absoluteString == "https://usepinger.com/dashboard")
        #expect(AppCopy.activateURL.absoluteString == "https://usepinger.com/activate")
        #expect(AppCopy.Status.website.contains("usepinger.com"))
    }

    @Test func defaultDeviceNounMatchesPlatform() {
        #if os(macOS)
        #expect(AppCopy.defaultDeviceNoun == "Mac")
        #elseif os(iOS)
        #expect(AppCopy.defaultDeviceNoun == "iPhone")
        #endif
    }

    @Test func permissionLabelsUseOnOff() {
        #expect(NotificationPermissionStatus.authorized.label == "On")
        #expect(NotificationPermissionStatus.denied.label == "Off")
        #expect(NotificationPermissionStatus(.authorized).allowsNotifications)
        #expect(NotificationPermissionStatus(.provisional).allowsNotifications)
        #expect(!NotificationPermissionStatus(.denied).allowsNotifications)
        #expect(!NotificationPermissionStatus(.notDetermined).allowsNotifications)
    }

    @Test func notificationStatusLabelsAvoidBannedTerms() {
        for status in PingerNotificationStatus.allCases {
            #expect(!status.label.lowercased().contains("alert"))
        }
    }

    @Test func spokenLoginCodeLabel() {
        #expect(LoginCodeCard.spokenLabel(for: "ABC234") == "Login Code A B C 2 3 4")
    }

    @Test func deviceListCopy() {
        #expect(AppCopy.Devices.deviceID == "Device ID")
        #expect(AppCopy.Devices.notifications == "Notifications")
        #expect(AppCopy.Devices.emptyTitle == "No devices yet")
        #expect(AppCopy.Devices.sectionFooter.contains("Pinger clients"))
        #expect(AppCopy.Devices.sectionFooter.contains("usepinger.com"))
        #expect(AppCopy.Devices.addOnWebsite.contains("usepinger.com"))
        #expect(AppCopy.Devices.manageOnWebsite.contains("usepinger.com"))
        #expect(AppCopy.all.contains("Off"))
        #expect(AppCopy.all.contains("Paused"))
        #expect(AppCopy.all.contains("Pending"))
        // No masking or ping interval controls in copy.
        for text in AppCopy.all {
            for phrase in ["reveal", "hide", "mask"] {
                #expect(!text.lowercased().contains(phrase), "\"\(text)\" contains \"\(phrase)\"")
            }
        }
    }

    private func containsWord(_ word: String, in text: String) -> Bool {
        text.split(whereSeparator: { !$0.isLetter }).contains { $0 == Substring(word) }
    }
}
