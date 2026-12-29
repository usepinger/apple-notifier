import PingerNotifierCore
import UIKit

/// The `label` sent with this app's push token, shown on usepinger.com in the notifier list
/// until the owner renames it, e.g. `Use Pinger (iPhone)`.
enum NotifierLabel {
    @MainActor static var current: String {
        // UIDevice.name is the generic model name on iOS 16+ without a special entitlement.
        label(model: UIDevice.current.model)
    }

    static func label(model: String) -> String {
        PushTokenMetadata.label("Use Pinger (\(model))") ?? "Use Pinger"
    }
}
