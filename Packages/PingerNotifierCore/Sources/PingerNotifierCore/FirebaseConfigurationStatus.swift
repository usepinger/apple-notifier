import Foundation

/// Whether the app bundle has a usable `GoogleService-Info.plist`.
///
/// `GoogleService-Info.plist` is gitignored. Without it the apps still build and run: Log In uses
/// ``PlaceholderAuthTokenExchanger`` and push tokens are kept on the device but not uploaded.
/// `FirebaseApp.configure()` is only called when this is ``configured(_:)``, because Firebase
/// raises an exception for a missing or invalid file.
public enum FirebaseConfigurationStatus: Sendable, Equatable {
    case configured(FirebasePlistInfo)
    /// No `GoogleService-Info.plist` in the bundle.
    case missing
    /// The file exists but can't be used. `reason` is developer-facing.
    case invalid(reason: String)

    public static let resourceName = "GoogleService-Info"

    public var isConfigured: Bool {
        if case .configured = self { return true }
        return false
    }

    /// Checks `bundle` for `GoogleService-Info.plist`.
    public static func detect(in bundle: Bundle = .main) -> FirebaseConfigurationStatus {
        detect(plistURL: bundle.url(forResource: resourceName, withExtension: "plist"),
               bundleIdentifier: bundle.bundleIdentifier)
    }

    /// Checks the plist at `plistURL`. `bundleIdentifier`, when given, must match `BUNDLE_ID`.
    public static func detect(plistURL: URL?, bundleIdentifier: String?) -> FirebaseConfigurationStatus {
        guard let plistURL else { return .missing }
        guard let data = try? Data(contentsOf: plistURL) else {
            return .invalid(reason: "GoogleService-Info.plist can't be read.")
        }
        return detect(plistData: data, bundleIdentifier: bundleIdentifier)
    }

    public static func detect(plistData data: Data, bundleIdentifier: String?) -> FirebaseConfigurationStatus {
        guard let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let plist = object as? [String: Any]
        else {
            return .invalid(reason: "GoogleService-Info.plist isn't a valid property list.")
        }
        func value(_ key: String) -> String? {
            guard let text = (plist[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { return nil }
            return text
        }
        let required = ["GOOGLE_APP_ID", "API_KEY", "GCM_SENDER_ID", "PROJECT_ID", "BUNDLE_ID"]
        let missing = required.filter { value($0) == nil }
        guard missing.isEmpty else {
            return .invalid(reason: "GoogleService-Info.plist is missing \(missing.joined(separator: ", ")).")
        }
        let info = FirebasePlistInfo(
            googleAppID: value("GOOGLE_APP_ID")!,
            projectID: value("PROJECT_ID")!,
            bundleID: value("BUNDLE_ID")!,
            gcmSenderID: value("GCM_SENDER_ID")!
        )
        if required.contains(where: { isPlaceholder(value($0)!) }) {
            return .invalid(reason: "GoogleService-Info.plist still has the example placeholder values.")
        }
        if let bundleIdentifier, bundleIdentifier != info.bundleID {
            return .invalid(
                reason: "GoogleService-Info.plist is for \(info.bundleID), but this app is \(bundleIdentifier)."
            )
        }
        return .configured(info)
    }

    /// Values in GoogleService-Info.example.plist start with `REPLACE_WITH_`.
    static func isPlaceholder(_ value: String) -> Bool {
        value.uppercased().hasPrefix("REPLACE_WITH_")
    }
}

/// The non-secret identifiers from `GoogleService-Info.plist`.
public struct FirebasePlistInfo: Sendable, Equatable {
    public let googleAppID: String
    public let projectID: String
    public let bundleID: String
    public let gcmSenderID: String

    public init(googleAppID: String, projectID: String, bundleID: String, gcmSenderID: String) {
        self.googleAppID = googleAppID
        self.projectID = projectID
        self.bundleID = bundleID
        self.gcmSenderID = gcmSenderID
    }
}
