import Foundation
import Observation

/// Drives Log In with a Login Code.
///
/// 1. ``startLogin()`` mints a Login Code (`POST /v1/activate/mint`).
/// 2. The user enters it at usepinger.com/activate and taps Log In.
/// 3. The view model polls `GET /v1/activate/status` until the code is approved or expires.
/// 4. On approval it exchanges the custom token (Firebase Auth `signIn(withCustomToken:)`),
///    saves a ``NotifierSession``, and uploads the FCM token through
///    ``NotificationRegistrationStore``.
@MainActor
@Observable
public final class ActivationViewModel {
    public enum State: Equatable, Sendable {
        case idle
        case minting
        case waitingForApproval(LoginCodeSession)
        case approved(ApprovedLogin)
        case expired
        case error(String)
    }

    public private(set) var state: State = .idle
    /// The signed-in session, restored from storage on launch.
    public private(set) var session: NotifierSession?
    public var isSignedIn: Bool { session != nil }
    public let pollInterval: Duration
    public let platform: NotifierPlatform

    @ObservationIgnored private let apiClient: any PingerAPIClientProtocol
    @ObservationIgnored private let sessionStore: any NotifierSessionStoring
    @ObservationIgnored private let authExchanger: any AuthTokenExchanging
    @ObservationIgnored private let registrationStore: NotificationRegistrationStore?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var loginTask: Task<Void, Never>?

    public init(
        apiClient: any PingerAPIClientProtocol,
        sessionStore: any NotifierSessionStoring,
        platform: NotifierPlatform = .current,
        authExchanger: any AuthTokenExchanging = PlaceholderAuthTokenExchanger(),
        registrationStore: NotificationRegistrationStore? = nil,
        pollInterval: Duration = .seconds(3),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.apiClient = apiClient
        self.sessionStore = sessionStore
        self.platform = platform
        self.authExchanger = authExchanger
        self.registrationStore = registrationStore
        self.pollInterval = pollInterval
        self.now = now
        self.session = Self.restoreSession(
            saved: sessionStore.loadSession(),
            authExchanger: authExchanger,
            sessionStore: sessionStore,
            platform: platform,
            now: now
        )
    }

    /// Picks the session to start with. When the exchanger persists its own sign-in (Firebase
    /// Auth), it wins: no Firebase user means signed out, and a Firebase user without a matching
    /// saved session gets a new one. Otherwise the saved session is used as is.
    private static func restoreSession(
        saved: NotifierSession?,
        authExchanger: any AuthTokenExchanging,
        sessionStore: any NotifierSessionStoring,
        platform: NotifierPlatform,
        now: () -> Date
    ) -> NotifierSession? {
        guard authExchanger.persistsSignIn else { return saved }
        guard let uid = authExchanger.currentUserID() else {
            if saved != nil { sessionStore.clearSession() }
            return nil
        }
        if let saved, saved.uid == uid { return saved }
        let restored = NotifierSession(uid: uid, platform: platform, signedInAt: now())
        sessionStore.saveSession(restored)
        return restored
    }

    /// The Login Code being shown, if any.
    public var loginCode: LoginCodeSession? {
        if case .waitingForApproval(let code) = state { return code }
        return nil
    }

    // MARK: Actions

    /// Mints a Login Code and starts polling. Cancels any Log In in progress.
    public func startLogin() {
        cancelTask()
        state = .minting
        loginTask = Task { [weak self] in
            await self?.runLogin()
        }
    }

    /// Replaces the current Login Code with a new one.
    public func refreshCode() {
        startLogin()
    }

    /// Stops minting or polling. A Login Code in progress returns to `.idle`.
    public func cancelPolling() {
        cancelTask()
        switch state {
        case .minting, .waitingForApproval:
            state = .idle
        case .idle, .approved, .expired, .error:
            break
        }
    }

    /// Removes this device's push token from the account (best effort, while the ID token is
    /// still valid), signs out of Firebase Auth, and clears the saved session.
    public func signOut() async {
        cancelPolling()
        if let session {
            await registrationStore?.unregister(for: session)
        }
        try? await authExchanger.signOut()
        clearLocalSession()
    }

    /// Call when the auth provider reports a change (Firebase Auth's state listener). If the
    /// provider signed the user out on its own (for example, the account was disabled or the
    /// sign-in was revoked), the local session is cleared too. Sign-ins are handled by Log In.
    public func authUserDidChange(uid: String?) {
        guard authExchanger.persistsSignIn, uid == nil, session != nil else { return }
        cancelPolling()
        clearLocalSession()
    }

    private func clearLocalSession() {
        sessionStore.clearSession()
        registrationStore?.markNeedsUpload()
        session = nil
        state = .idle
    }

    // MARK: Flow

    private func cancelTask() {
        loginTask?.cancel()
        loginTask = nil
    }

    private func runLogin() async {
        defer { finishTaskIfCurrent() }

        let code: LoginCodeSession
        do {
            code = try await apiClient.mintLoginCode(platform: platform)
        } catch {
            guard !Task.isCancelled else { return }
            state = .error(Self.message(for: error))
            return
        }
        guard !Task.isCancelled else { return }
        state = .waitingForApproval(code)
        await poll(code)
    }

    private func poll(_ code: LoginCodeSession) async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }
            if code.isExpired(at: now()) {
                state = .expired
                return
            }

            let status: ActivationStatus
            do {
                status = try await apiClient.activationStatus(pollToken: code.pollToken)
            } catch let error as PingerAPIError where error.isTransient {
                continue
            } catch {
                guard !Task.isCancelled else { return }
                state = .error(Self.message(for: error))
                return
            }
            guard !Task.isCancelled else { return }

            switch status {
            case .pending:
                continue
            case .expired:
                state = .expired
                return
            case .approved(let login):
                await complete(login)
                return
            }
        }
    }

    private func complete(_ login: ApprovedLogin) async {
        do {
            try await signIn(with: login)
        } catch {
            state = .error(Self.message(for: error))
        }
    }

    /// Signs in with a login approved some other way (QR code login), the same way an approved
    /// Login Code does: exchanges the custom token, saves the session, and uploads the FCM token.
    /// Stops any Login Code in progress. On failure, ``state`` is left as it was and the error
    /// is thrown so the caller can show it.
    public func completeLogin(_ login: ApprovedLogin) async throws {
        cancelTask()
        try await signIn(with: login)
    }

    private func signIn(with login: ApprovedLogin) async throws {
        let uid = try await authExchanger.signIn(withCustomToken: login.customToken, uid: login.uid)
        let newSession = NotifierSession(uid: uid, platform: platform, signedInAt: now())
        sessionStore.saveSession(newSession)
        session = newSession
        state = .approved(login)
        await registrationStore?.uploadIfNeeded(for: newSession)
    }

    private func finishTaskIfCurrent() {
        // Clear only if this task wasn't replaced by a newer startLogin().
        if !Task.isCancelled { loginTask = nil }
    }

    static func message(for error: any Error) -> String {
        if let description = (error as? LocalizedError)?.errorDescription, !description.isEmpty {
            return description
        }
        return "Something went wrong. Try again."
    }
}
