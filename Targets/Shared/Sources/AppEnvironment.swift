import Foundation
import PingerNotifierCore
import PingerNotifierUI

/// Builds and owns the app's shared objects. Compiled into every app target
/// (Targets/Shared/Sources); `NotificationPermissionManager` and `NotifierLabel` come from the
/// target's own sources.
///
/// ``live()`` checks for `GoogleService-Info.plist`:
/// - Found: configures Firebase, signs in with Firebase Auth, and uploads the FCM token with
///   `POST /v1/push/tokens`.
/// - Missing: Log In uses ``PlaceholderAuthTokenExchanger`` and push tokens stay on the device.
@MainActor
final class AppEnvironment {
    let firebase: FirebaseConfigurationStatus
    let sessionStore: UserDefaultsNotifierSessionStore
    let registrationStore: NotificationRegistrationStore
    let activation: ActivationViewModel
    let permissions: NotificationPermissionManager

    private var firebaseServices: FirebaseServices?

    init(
        firebase: FirebaseConfigurationStatus = .missing,
        apiClient: any PingerAPIClientProtocol = URLSessionPingerAPIClient(),
        defaults: UserDefaults = .standard,
        authExchanger: any AuthTokenExchanging = PlaceholderAuthTokenExchanger(),
        pushTokenUploader: (any PushTokenUploading)? = nil,
        permissions: NotificationPermissionManager = NotificationPermissionManager()
    ) {
        let sessionStore = UserDefaultsNotifierSessionStore(defaults: defaults)
        let registrationStore = NotificationRegistrationStore(
            storage: sessionStore,
            uploader: pushTokenUploader
        )
        self.firebase = firebase
        self.sessionStore = sessionStore
        self.registrationStore = registrationStore
        self.permissions = permissions
        self.activation = ActivationViewModel(
            apiClient: apiClient,
            sessionStore: sessionStore,
            platform: .current,
            authExchanger: authExchanger,
            registrationStore: registrationStore
        )
    }

    /// The app's environment. Configures Firebase when `GoogleService-Info.plist` is bundled.
    static func live(bundle: Bundle = .main) -> AppEnvironment {
        let status = FirebaseConfigurationStatus.detect(in: bundle)
        guard status.isConfigured, FirebaseServices.configure(bundle: bundle) else {
            if case .invalid(let reason) = status {
                print("[UsePinger] Firebase not configured: \(reason)")
            }
            return AppEnvironment(firebase: status)
        }
        let environment = AppEnvironment(
            firebase: status,
            authExchanger: FirebaseAuthTokenExchanger(),
            pushTokenUploader: URLSessionPushTokenUploader(
                idTokenProvider: FirebaseIDTokenProvider(),
                platform: .current,
                appVersion: PushTokenMetadata.appVersion(bundle: bundle),
                label: NotifierLabel.current
            )
        )
        environment.firebaseServices = FirebaseServices(environment: environment)
        return environment
    }

    /// Whether this build signs in with Firebase Auth and uploads push tokens.
    var isFirebaseConfigured: Bool { firebaseServices != nil }

    // MARK: Push registration

    /// Registers with APNs when the user is signed in and notifications are allowed.
    /// Call on launch, after Log In, and after permission changes.
    func registerForPushIfReady() {
        guard activation.isSignedIn, permissions.status.allowsNotifications else { return }
        permissions.registerForRemoteNotifications()
    }

    /// Forward from the app delegate's `didRegisterForRemoteNotificationsWithDeviceToken`.
    func didRegisterForRemoteNotifications(deviceToken: Data) async {
        firebaseServices?.setAPNsToken(deviceToken)
        await registrationStore.didRegisterForRemoteNotifications(
            deviceToken: deviceToken,
            session: activation.session
        )
    }

    /// Called by Firebase Messaging on launch and whenever the FCM token changes.
    func didReceiveFCMToken(_ token: String) async {
        await registrationStore.didReceiveFCMToken(token, session: activation.session)
    }
}

#if DEBUG
/// Offline API client for SwiftUI previews and tests. Returns a fixed Login Code that stays pending.
struct PreviewPingerAPIClient: PingerAPIClientProtocol {
    func mintLoginCode(platform: NotifierPlatform) async throws -> LoginCodeSession {
        let now = Date()
        return LoginCodeSession(
            userCode: "ABC234",
            userCodeFormatted: "ABC-234",
            pollToken: "preview",
            expiresAt: now.addingTimeInterval(300),
            expiresInSeconds: 300,
            activateURL: AppCopy.activateURL,
            mintedAt: now
        )
    }

    func activationStatus(pollToken: String) async throws -> ActivationStatus {
        .pending
    }
}

extension ActivationViewModel {
    static func preview(store: InMemoryNotifierSessionStore = InMemoryNotifierSessionStore()) -> ActivationViewModel {
        ActivationViewModel(apiClient: PreviewPingerAPIClient(), sessionStore: store, platform: .current)
    }
}
#endif
