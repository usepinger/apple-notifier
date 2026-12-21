import Foundation

/// User-facing text, kept in one place so it stays plain and on-brand.
/// See BRAND_VOICE.md in the main Pinger repo. Tests check this text for banned terms.
enum AppCopy {
    enum Login {
        static let title = "Log In"
        static let intro = "Use Pinger sends alerts from your Pinger clients to this iPhone."
        static let stepOne = "On any device, go to"
        static let stepTwo = "Sign in and enter this Login Code."
        static let stepThree = "Tap Log In. This screen updates on its own."
        static let codeLabel = "Login Code"
        static let copy = "Copy"
        static let copied = "Copied"
        static let logIn = "Log In"
        static let newCode = "New Login Code"
        static let tryAgain = "Try Again"
        static let gettingCode = "Getting a Login Code…"
        static let waiting = "Waiting for you to Log In on usepinger.com…"
        static let expired = "This Login Code expired. Get a new one to Log In."
        static let signingIn = "Logged in."
        static func expiresIn(_ countdown: String) -> String { "Expires in \(countdown)" }
    }

    enum Status {
        static let title = "Use Pinger"
        static let accountSection = "Account"
        static let signedIn = "Logged in"
        static let userID = "User ID"
        static let since = "Since"
        static let notificationsSection = "Notifications"
        static let permission = "Alerts"
        static let turnOn = "Turn On Notifications"
        static let openSettings = "Open Settings"
        static let deniedHelp = "Notifications are off. Turn them on in Settings to get alerts."
        static let pushRegistration = "Push registration"
        static let pushNotRegistered = "Not registered"
        static let pushRegistered = "Registered"
        static let pushUploaded = "Ready for alerts"
        static let pushFailed = "Failed"
        static let recentAlertsSection = "Recent Alerts"
        static let noAlertsTitle = "No alerts yet"
        static let noAlertsBody = "Alerts from your Pinger clients show up here."
        static let clearAlerts = "Clear"
        static let aboutSection = "About"
        static let aboutNote = "Use Pinger only receives alerts from your Pinger clients. It doesn't send pings. Set ping intervals on usepinger.com."
        static let website = "Open usepinger.com"
        static let signOut = "Sign Out"
    }

    static let websiteURL = URL(string: "https://usepinger.com")!

    /// Every string above, for tests.
    static var all: [String] {
        [
            Login.title, Login.intro, Login.stepOne, Login.stepTwo, Login.stepThree,
            Login.codeLabel, Login.copy, Login.copied, Login.logIn, Login.newCode,
            Login.tryAgain, Login.gettingCode, Login.waiting, Login.expired, Login.signingIn,
            Login.expiresIn("4:59"),
            Status.title, Status.accountSection, Status.signedIn, Status.userID, Status.since,
            Status.notificationsSection, Status.permission, Status.turnOn, Status.openSettings,
            Status.deniedHelp, Status.pushRegistration, Status.pushNotRegistered,
            Status.pushRegistered, Status.pushUploaded, Status.pushFailed,
            Status.recentAlertsSection, Status.noAlertsTitle, Status.noAlertsBody,
            Status.clearAlerts, Status.aboutSection, Status.aboutNote, Status.website,
            Status.signOut,
        ]
    }
}
