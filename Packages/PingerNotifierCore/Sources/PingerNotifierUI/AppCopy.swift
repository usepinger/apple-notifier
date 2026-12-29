import Foundation
import PingerNotifierCore

/// User-facing text for every Apple notifier app, kept in one place so it stays plain and on-brand.
/// See BRAND_VOICE.md in the main Pinger repo. Tests check this text for banned terms.
///
/// Terms: this app is a *notifier*. It receives *notifications* when a *Pinger client*
/// (the thing that sends pings on a timer) misses a ping window. Never say "alert".
public enum AppCopy {
    /// What to call this device in copy, e.g. "iPhone". Targets can pass a more specific
    /// noun (iOS passes "iPad" on iPad).
    public static var defaultDeviceNoun: String {
        #if os(macOS)
        return "Mac"
        #elseif os(watchOS)
        return "Apple Watch"
        #elseif os(tvOS)
        return "Apple TV"
        #else
        return "iPhone"
        #endif
    }

    public enum Login {
        public static let title = "Log In"
        public static func intro(deviceNoun: String = AppCopy.defaultDeviceNoun) -> String {
            "Use Pinger sends a notification to this \(deviceNoun) when one of your Pinger clients misses a ping window."
        }
        public static let stepOne = "On any device, go to"
        public static let stepTwo = "Sign in and enter this Login Code."
        public static let stepThree = "Tap Log In. This screen updates on its own."
        public static let codeLabel = "Login Code"
        public static let copy = "Copy"
        public static let copied = "Copied"
        public static let logIn = "Log In"
        public static let newCode = "New Login Code"
        public static let tryAgain = "Try Again"
        public static let gettingCode = "Getting a Login Code…"
        public static let waiting = "Waiting for you to Log In on usepinger.com…"
        public static let expired = "This Login Code expired. Get a new one to Log In."
        public static let signingIn = "Logged in."
        public static func expiresIn(_ countdown: String) -> String { "Expires in \(countdown)" }
    }

    #if os(iOS)
    /// QR code login. iOS only: no other target has a scanner or a camera permission.
    public enum QRLogin {
        public static let button = "Log in with QR code"
        public static let divider = "or"
        public static let title = "Scan QR Code"
        public static let instructions = "On usepinger.com, open Notifier apps and tap Log in with QR code. Then point your camera at the code."
        public static let websiteLink = "Open usepinger.com/notifier-apps"
        public static let cancel = "Cancel"
        public static let signingIn = "Logging in…"
        public static let tryAgain = "Try Again"
        public static let scanAgain = "Scan Again"
        public static let cameraDeniedTitle = "Camera access is off"
        public static let cameraDeniedBody = "To scan the QR code, turn on Camera for Use Pinger in Settings. You can also cancel and Log In with a Login Code."
        public static let openSettings = "Open Settings"
        public static let noCameraTitle = "Camera unavailable"
        public static let noCameraBody = "This device can't scan a QR code right now. Cancel and Log In with a Login Code instead."
        /// Same text as `NSCameraUsageDescription` in Targets/iOS/Info.plist.
        public static let cameraUsage = "Pinger uses the camera to scan the QR code shown on usepinger.com so you can log in."

        public static var all: [String] {
            [
                button, divider, title, instructions, websiteLink, cancel, signingIn, tryAgain,
                scanAgain, cameraDeniedTitle, cameraDeniedBody, openSettings, noCameraTitle,
                noCameraBody, cameraUsage,
            ]
        }
    }

    /// Where the QR code is shown. Opens in the default browser.
    public static let notifierAppsURL = URL(string: "https://usepinger.com/notifier-apps")!
    #endif

    public enum Status {
        public static let title = "Use Pinger"
        public static let accountSection = "Account"
        public static let signedIn = "Logged in"
        public static let userID = "User ID"
        public static let since = "Since"
        public static let notificationsSection = "Notifications"
        public static let permission = "Permission"
        public static let turnOn = "Turn On Notifications"
        #if os(macOS)
        public static let openSettings = "Open System Settings"
        public static let deniedHelp = "Notifications are off for Use Pinger. Turn them on in System Settings."
        #else
        public static let openSettings = "Open Settings"
        public static let deniedHelp = "Notifications are off for Use Pinger. Turn them on in Settings."
        #endif
        public static let pushRegistration = "Push registration"
        public static let pushNotRegistered = "Not registered"
        public static let pushRegistered = "Registered"
        public static let pushUploaded = "Ready for notifications"
        public static let pushFailed = "Failed"
        public static let recentNotificationsSection = "Recent Notifications"
        public static let noNotificationsTitle = "No notifications yet"
        public static let noNotificationsBody = "When a Pinger client misses a ping window, its notification shows up here."
        public static let clearNotifications = "Clear"
        public static let clearNotificationsAccessibility = "Clear recent notifications"
        public static let aboutSection = "About"
        public static let aboutNote = "Use Pinger is a notifier. It receives notifications when one of your Pinger clients misses a ping window. It doesn't send pings. Set ping intervals and manage devices on usepinger.com."
        public static let website = "Open usepinger.com"
        public static let signOut = "Sign Out"
    }

    /// The read-only device list. Devices are Pinger clients being monitored; this app is the
    /// notifier that receives their notifications.
    public enum Devices {
        public static let title = "Devices"
        public static let tab = "Devices"
        public static let notificationsTab = "Notifications"
        public static let sectionHeader = "Monitored Devices"
        public static let sectionFooter = "These Pinger clients send pings on a timer. When one misses its ping window, Use Pinger sends a notification to this app. Manage devices and ping intervals on usepinger.com."
        public static let lastPing = "Last ping"
        public static let noPingsYet = "No pings yet"
        public static let status = "Status"
        public static let down = "Down"
        public static let uptime = "Uptime"
        public static let deviceID = "Device ID"
        public static let notifications = "Notifications"
        public static let autoResumed = "Notifications resumed automatically when the device came back up"
        public static let manageOnWebsite = "Manage devices on usepinger.com"
        public static let loading = "Loading devices…"
        public static let emptyTitle = "No devices yet"
        public static let emptyBody = "Add a device on usepinger.com. Its Pinger client sends pings, and Use Pinger sends a notification here when one is missed."
        public static let addOnWebsite = "Add devices on usepinger.com"
        public static let notConfiguredTitle = "Device list unavailable"
        public static let notConfiguredBody = "This build isn't connected to Firebase, so your devices can't load here. You can still see them on usepinger.com."
        public static let failedTitle = "Devices couldn't load"
        public static let tryAgain = "Try Again"
        public static let signedOutBody = "Log In to see your devices."

        public static func autoResumed(at time: String) -> String { "\(autoResumed) · \(time)" }
    }

    /// Labels for the system notification permission.
    public enum Permission {
        public static let checking = "Checking"
        public static let notTurnedOn = "Not turned on"
        public static let off = "Off"
        public static let on = "On"
        public static let deliveredQuietly = "Delivered quietly"
        public static let onForNow = "On for now"
    }

    /// Device add/manage lives on the website. Opens in the default browser.
    public static let websiteURL = URL(string: "https://usepinger.com/dashboard")!
    /// Where the user enters a Login Code, if the mint response doesn't include one.
    public static let activateURL = URL(string: "https://usepinger.com/activate")!

    /// Every string above, for tests.
    public static var all: [String] {
        platformStrings + [
            Login.title, Login.intro(), Login.intro(deviceNoun: "iPad"), Login.stepOne,
            Login.stepTwo, Login.stepThree, Login.codeLabel, Login.copy, Login.copied,
            Login.logIn, Login.newCode, Login.tryAgain, Login.gettingCode, Login.waiting,
            Login.expired, Login.signingIn, Login.expiresIn("4:59"),
            Status.title, Status.accountSection, Status.signedIn, Status.userID, Status.since,
            Status.notificationsSection, Status.permission, Status.turnOn, Status.openSettings,
            Status.deniedHelp, Status.pushRegistration, Status.pushNotRegistered,
            Status.pushRegistered, Status.pushUploaded, Status.pushFailed,
            Status.recentNotificationsSection, Status.noNotificationsTitle,
            Status.noNotificationsBody, Status.clearNotifications,
            Status.clearNotificationsAccessibility, Status.aboutSection, Status.aboutNote,
            Status.website, Status.signOut,
            Permission.checking, Permission.notTurnedOn, Permission.off, Permission.on,
            Permission.deliveredQuietly, Permission.onForNow,
            Devices.title, Devices.tab, Devices.notificationsTab, Devices.sectionHeader,
            Devices.sectionFooter, Devices.lastPing, Devices.noPingsYet, Devices.status,
            Devices.down, Devices.uptime, Devices.deviceID, Devices.notifications,
            Devices.autoResumed, Devices.autoResumed(at: "Dec 29, 2026 at 4:20 PM"),
            Devices.manageOnWebsite, Devices.loading, Devices.emptyTitle, Devices.emptyBody,
            Devices.addOnWebsite, Devices.notConfiguredTitle, Devices.notConfiguredBody,
            Devices.failedTitle, Devices.tryAgain, Devices.signedOutBody,
        ]
        + MonitoredDeviceStatus.allCases.map(\.label)
        + DeviceNotificationState.allCases.map(\.label)
        + DeviceNotificationState.allCases.compactMap(\.explanation)
        + PingerNotificationStatus.allCases.map(\.label)
    }

    private static var platformStrings: [String] {
        #if os(iOS)
        return QRLogin.all
        #else
        return []
        #endif
    }
}
