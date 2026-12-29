import Foundation
import PingerNotifierCore
import SystemConfiguration

/// The `label` sent with this app's push token, shown on usepinger.com in the notifier list
/// until the owner renames it, e.g. `Use Pinger (Office Mac mini)`.
enum NotifierLabel {
    static var current: String {
        label(computerName: SCDynamicStoreCopyComputerName(nil, nil) as String?)
    }

    /// Sanitized for the backend's `label` rules; falls back to `Use Pinger (Mac)`.
    static func label(computerName: String?) -> String {
        var name = computerName.flatMap(PushTokenMetadata.label) ?? "Mac"
        // Shorten the name, not the closing parenthesis, to fit the 64-character limit.
        while "Use Pinger (\(name))".utf16.count > PushTokenMetadata.maxLength {
            name.removeLast()
            name = name.trimmingCharacters(in: .whitespaces)
        }
        return PushTokenMetadata.label("Use Pinger (\(name))") ?? "Use Pinger (Mac)"
    }
}
