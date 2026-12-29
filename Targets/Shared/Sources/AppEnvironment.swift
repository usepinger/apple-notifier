import Foundation
import Observation
import PingerNotifierCore
import PingerNotifierUI

/// Builds and owns the app's shared objects. Compiled into every app target
/// (Targets/Shared/Sources); `NotificationPermissionManager` and `NotifierLabel` come from the
/// target's own sources.
///
/// ``live()`` checks for `GoogleService-Info.plist`:
/// - Found: configures Firebase, signs in with Firebase Auth, uploads the FCM token with
///   `POST /v1/push/tokens`, and reads the device list from Firestore (database `pinger`).
/// - Missing: Log In uses ``PlaceholderAuthTokenExchanger``, push tokens stay on the device, and
///   the device list shows an explanation instead of devices.
@MainActor
final class AppEnvironment {
    let firebase: FirebaseConfigurationStatus
    let sessionStore: UserDefaultsNotifierSessionStore
    let registrationStore: NotificationRegistrationStore
    let activation: ActivationViewModel
    let permissions: NotificationPermissionManager
    /// The signed-in user's monitored devices (read-only). Follows ``ActivationViewModel/session``.
    let deviceList: DeviceListViewModel
    let navigation = AppNavigation()
    #if os(iOS)
    /// QR code login (iOS only): redeems scanned codes with `POST /v1/qr-login/redeem` on the
    /// same API host as Log In.
    let qrLoginRedeemer: any QRLoginRedeeming
    #endif

    private var firebaseServices: FirebaseServices?

    init(
        firebase: FirebaseConfigurationStatus = .missing,
        apiClient: any PingerAPIClientProtocol = URLSessionPingerAPIClient(),
        defaults: UserDefaults = .standard,
        authExchanger: any AuthTokenExchanging = PlaceholderAuthTokenExchanger(),
        pushTokenUploader: (any PushTokenUploading)? = nil,
        deviceListProvider: (any DeviceListProviding)? = nil,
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
        self.deviceList = DeviceListViewModel(provider: deviceListProvider)
        #if os(iOS)
        self.qrLoginRedeemer = (apiClient as? any QRLoginRedeeming) ?? URLSessionPingerAPIClient()
        #endif
        followSession()
    }

    /// Keeps the device list listening for the signed-in user, whatever signs them in or out
    /// (Log In, Sign Out, or Firebase Auth), and whether or not a window is open.
    private func followSession() {
        let uid = withObservationTracking {
            activation.session?.uid
        } onChange: { [weak self] in
            Task { @MainActor in self?.followSession() }
        }
        deviceList.setOwner(uid)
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
            ),
            deviceListProvider: FirestoreDeviceListProvider()
        )
        environment.firebaseServices = FirebaseServices(environment: environment)
        return environment
    }

    #if os(iOS)
    /// A new QR code login for one scanner session. It signs in through ``activation``, the
    /// same path as a Login Code.
    func makeQRLogin() -> QRLoginViewModel {
        QRLoginViewModel(redeemer: qrLoginRedeemer, activation: activation)
    }
    #endif

    /// Whether this build signs in with Firebase Auth and uploads push tokens.
    var isFirebaseConfigured: Bool { firebaseServices != nil }

    // MARK: Incoming notifications

    /// Adds a received notification to the recent list, naming its device from the device list
    /// when the payload has no `deviceName`.
    func record(_ notification: PingerNotification) {
        registrationStore.record(deviceList.resolvingDeviceName(notification))
    }

    /// The user tapped a notification: record it and show the device list.
    func open(_ notification: PingerNotification?) {
        if let notification { record(notification) }
        navigation.showDevices(focusing: notification?.isTest == false ? notification?.deviceDocumentID : nil)
    }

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

/// Which tab the signed-in screen shows. Tapping a notification switches to Devices.
@MainActor
@Observable
final class AppNavigation {
    enum Tab: Hashable, Sendable {
        case devices
        case notifications
    }

    var selectedTab: Tab = .devices
    /// The device to scroll to (`devices/{docId}`), set when a device notification is tapped.
    var focusedDeviceDocumentID: String?
    /// macOS: reopens the main window (set by the root view). `nil` on iOS.
    @ObservationIgnored var openMainWindow: (@MainActor () -> Void)?

    func showDevices(focusing documentID: String? = nil) {
        selectedTab = .devices
        focusedDeviceDocumentID = documentID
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

#if os(iOS)
/// Offline QR code redeemer for SwiftUI previews: every code is already used.
struct PreviewQRLoginRedeemer: QRLoginRedeeming {
    func redeemQRLogin(token: String) async throws -> ApprovedLogin {
        throw QRLoginError.used
    }
}
#endif

/// Offline device list for SwiftUI previews and tests: one device in each state.
struct PreviewDeviceListProvider: DeviceListProviding {
    static let devices: [MonitoredDevice] = {
        let now = Date()
        return [
            MonitoredDevice(
                documentID: "preview-nas", deviceID: "k7m2p9x4q3rt", name: "NAS", status: .down,
                lastPingAt: now.addingTimeInterval(-75 * 60), statusChangedAt: now.addingTimeInterval(-70 * 60),
                createdAt: now.addingTimeInterval(-3 * 86_400)
            ),
            MonitoredDevice(
                documentID: "preview-pi", deviceID: "a8c3d5f7g2h4", name: "Garage Pi", status: .up,
                notificationState: .paused, lastPingAt: now.addingTimeInterval(-90),
                upSince: now.addingTimeInterval(-(2 * 86_400 + 3_600)), createdAt: now.addingTimeInterval(-2 * 86_400)
            ),
            MonitoredDevice(
                documentID: "preview-new", deviceID: "z9y8x7w6v5u4", name: "Office printer", status: .pending,
                notificationState: .stopped, createdAt: now
            ),
        ]
    }()

    func devices(ownerID: String) -> AsyncThrowingStream<[MonitoredDevice], any Error> {
        AsyncThrowingStream { continuation in continuation.yield(Self.devices) }
    }
}

extension ActivationViewModel {
    static func preview(store: InMemoryNotifierSessionStore = InMemoryNotifierSessionStore()) -> ActivationViewModel {
        ActivationViewModel(apiClient: PreviewPingerAPIClient(), sessionStore: store, platform: .current)
    }
}
#endif
