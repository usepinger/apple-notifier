import PingerNotifierCore
import SwiftUI

#if DEBUG
/// DEBUG-only banner explaining that Firebase is off. Never shown in Release builds.
struct FirebaseDeveloperNote: View {
    let environment: AppEnvironment

    var body: some View {
        if let text = Self.text(status: environment.firebase, isConfigured: environment.isFirebaseConfigured) {
            Label(text, systemImage: "wrench.and.screwdriver")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.15))
                .accessibilityIdentifier("firebase-developer-note")
        }
    }

    /// `nil` when Firebase is configured.
    static func text(status: FirebaseConfigurationStatus, isConfigured: Bool) -> String? {
        let fallback = "Log In uses the placeholder sign-in and push tokens aren't uploaded. See README: Firebase setup."
        switch status {
        case .configured:
            return isConfigured ? nil : "Developer note: Firebase rejected GoogleService-Info.plist. \(fallback)"
        case .missing:
            return "Developer note: no GoogleService-Info.plist in this build, so Firebase is off. \(fallback)"
        case .invalid(let reason):
            return "Developer note: Firebase is off. \(reason) \(fallback)"
        }
    }
}
#endif
