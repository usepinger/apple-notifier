import Foundation
import PingerNotifierCore
import PingerNotifierUI

/// Builds and owns the app's shared objects.
///
/// When Firebase is added, pass a Firebase Auth `AuthTokenExchanging` and a
/// `PushTokenUploading` implementation here. Nothing else changes.
@MainActor
final class AppEnvironment {
    let sessionStore: UserDefaultsNotifierSessionStore
    let registrationStore: NotificationRegistrationStore
    let activation: ActivationViewModel
    let permissions: NotificationPermissionManager

    init(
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
        self.sessionStore = sessionStore
        self.registrationStore = registrationStore
        self.permissions = permissions
        self.activation = ActivationViewModel(
            apiClient: apiClient,
            sessionStore: sessionStore,
            platform: .macos,
            authExchanger: authExchanger,
            registrationStore: registrationStore
        )
    }
}

#if DEBUG
/// Offline API client for SwiftUI previews. Returns a fixed Login Code that stays pending.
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
        ActivationViewModel(apiClient: PreviewPingerAPIClient(), sessionStore: store, platform: .macos)
    }
}
#endif
