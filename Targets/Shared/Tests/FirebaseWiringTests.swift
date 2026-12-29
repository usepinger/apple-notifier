import Foundation
import PingerNotifierCore
import PingerNotifierUI
import Testing
#if os(iOS)
@testable import UsePingeriOS
#else
@testable import UsePingerMacOS
#endif

/// Shared by the iOS and macOS test bundles (Targets/Shared/Tests). The test host is built
/// without GoogleService-Info.plist, so these cover the no-Firebase fallback.
@MainActor
@Suite("Firebase wiring")
struct FirebaseWiringTests {
    func makeDefaults() -> (UserDefaults, String) {
        let suite = "FirebaseWiringTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func hostAppHasNoFirebasePlist() {
        #expect(Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") == nil)
        #expect(FirebaseConfigurationStatus.detect(in: .main) == .missing)
    }

    @Test func liveEnvironmentFallsBackWithoutFirebase() {
        // Must not call FirebaseApp.configure() (which raises without a plist).
        let environment = AppEnvironment.live()
        #expect(environment.firebase == .missing)
        #expect(!environment.isFirebaseConfigured)
        #expect(!environment.registrationStore.canUpload)
        #expect(environment.activation.platform == NotifierPlatform.current)
    }

    @Test func fallbackLogInUsesPlaceholderAndKeepsSavedSession() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = NotifierSession(uid: "user-1", platform: .current, signedInAt: Date(timeIntervalSince1970: 0))
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)

        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)

        #expect(environment.activation.session == session)
    }

    @Test func fallbackKeepsPushTokensLocal() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = NotifierSession(uid: "user-1", platform: .current, signedInAt: Date())
        UserDefaultsNotifierSessionStore(defaults: defaults).saveSession(session)
        let environment = AppEnvironment(apiClient: PreviewPingerAPIClient(), defaults: defaults)

        await environment.didRegisterForRemoteNotifications(deviceToken: Data([0xab, 0xcd]))

        #expect(environment.registrationStore.registration?.apnsToken == "abcd")
        #expect(environment.registrationStore.status == .registered)
    }

    @Test func swizzlingIsOff() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "FirebaseAppDelegateProxyEnabled") as? Bool == false)
    }

    @Test func infoPlistKeepsMarketingVersion() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "0.1.0")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "1")
        #expect(PushTokenMetadata.appVersion(bundle: .main) == "0.1.0 (1)")
    }

    @Test func notifierLabelPassesBackendRules() {
        let label = NotifierLabel.current
        #expect(label.hasPrefix("Use Pinger ("))
        #expect(label.hasSuffix(")"))
        #expect(PushTokenMetadata.label(label) == label)
        #expect(label.utf16.count <= 64)
    }

    #if DEBUG
    @Test func developerNoteOnlyWhenFirebaseIsOff() {
        let info = FirebasePlistInfo(googleAppID: "a", projectID: "p", bundleID: "b", gcmSenderID: "g")
        #expect(FirebaseDeveloperNote.text(status: .configured(info), isConfigured: true) == nil)
        let notes = [
            FirebaseDeveloperNote.text(status: .missing, isConfigured: false),
            FirebaseDeveloperNote.text(status: .invalid(reason: "GoogleService-Info.plist is missing API_KEY."), isConfigured: false),
            FirebaseDeveloperNote.text(status: .configured(info), isConfigured: false),
        ]
        for note in notes {
            #expect(note != nil)
            let text = note
            #expect(text?.contains("GoogleService-Info.plist") == true)
            for banned in ["alert", "device code", "stop"] {
                #expect(text?.lowercased().contains(banned) == false)
            }
        }
    }
    #endif
}
