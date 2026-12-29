import FirebaseAuth
import FirebaseCore
import FirebaseMessaging
import Foundation
import PingerNotifierCore

/// Firebase glue shared by the iOS and macOS apps. Only created when
/// `GoogleService-Info.plist` is bundled (see ``AppEnvironment/live(bundle:)``).
///
/// - Watches Firebase Auth so a sign-out Firebase makes on its own (account disabled, sign-in
///   revoked) clears the local session.
/// - Receives FCM registration tokens (on launch and on every refresh) and hands them to the
///   registration store, which uploads them with `POST /v1/push/tokens`.
///
/// Method swizzling is off (`FirebaseAppDelegateProxyEnabled` is `NO` in Info.plist), so the app
/// delegate passes the APNs token in with ``setAPNsToken(_:)``.
@MainActor
final class FirebaseServices {
    private let messagingDelegate: MessagingTokenForwarder
    private var authListener: AuthStateDidChangeListenerHandle?

    /// Calls `FirebaseApp.configure(options:)` with the bundled plist. Returns `false` if
    /// Firebase rejects it. Safe to call more than once.
    static func configure(bundle: Bundle) -> Bool {
        if FirebaseApp.app() != nil { return true }
        guard let path = bundle.path(forResource: FirebaseConfigurationStatus.resourceName, ofType: "plist"),
              let options = FirebaseOptions(contentsOfFile: path)
        else { return false }
        FirebaseApp.configure(options: options)
        return FirebaseApp.app() != nil
    }

    init(environment: AppEnvironment) {
        messagingDelegate = MessagingTokenForwarder { [weak environment] token in
            await environment?.didReceiveFCMToken(token)
        }
        Messaging.messaging().delegate = messagingDelegate

        authListener = Auth.auth().addStateDidChangeListener { [weak environment] _, user in
            let uid = user?.uid
            MainActor.assumeIsolated {
                environment?.activation.authUserDidChange(uid: uid)
            }
        }
    }

    func setAPNsToken(_ deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }
}

/// `MessagingDelegate` that forwards FCM tokens to the main actor.
final class MessagingTokenForwarder: NSObject, MessagingDelegate, Sendable {
    private let onToken: @MainActor @Sendable (String) async -> Void

    init(onToken: @escaping @MainActor @Sendable (String) async -> Void) {
        self.onToken = onToken
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, !fcmToken.isEmpty else { return }
        let onToken = self.onToken
        Task { @MainActor in await onToken(fcmToken) }
    }
}

/// Signs in to Firebase Auth with the custom token from an approved Login Code.
struct FirebaseAuthTokenExchanger: AuthTokenExchanging {
    var persistsSignIn: Bool { true }

    @MainActor func currentUserID() -> String? {
        Auth.auth().currentUser?.uid
    }

    func signIn(withCustomToken customToken: String, uid: String) async throws -> String {
        let result = try await Auth.auth().signIn(withCustomToken: customToken)
        return result.user.uid
    }

    func signOut() async throws {
        try Auth.auth().signOut()
    }
}

/// The signed-in Firebase user's ID token, for `Authorization: Bearer` on `/v1/push/tokens`.
struct FirebaseIDTokenProvider: IDTokenProviding {
    func idToken(forceRefresh: Bool) async throws -> String {
        guard let user = Auth.auth().currentUser else { throw PingerAPIError.notSignedIn }
        return try await user.getIDTokenResult(forcingRefresh: forceRefresh).token
    }
}
