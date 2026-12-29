import Foundation
import Testing
@testable import PingerNotifierCore

@MainActor
@Suite("ActivationViewModel")
struct ActivationViewModelTests {
    let fastPoll: Duration = .milliseconds(5)

    func makeViewModel(
        api: ScriptedAPIClient,
        store: InMemoryNotifierSessionStore = InMemoryNotifierSessionStore(),
        authExchanger: any AuthTokenExchanging = PlaceholderAuthTokenExchanger(),
        registrationStore: NotificationRegistrationStore? = nil,
        pollInterval: Duration? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> ActivationViewModel {
        ActivationViewModel(
            apiClient: api,
            sessionStore: store,
            platform: .ios,
            authExchanger: authExchanger,
            registrationStore: registrationStore,
            pollInterval: pollInterval ?? fastPoll,
            now: now
        )
    }

    @Test func defaultPollIntervalIsThreeSeconds() {
        let viewModel = ActivationViewModel(
            apiClient: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            sessionStore: InMemoryNotifierSessionStore()
        )
        #expect(viewModel.pollInterval == .seconds(3))
        #expect(viewModel.state == .idle)
        #expect(!viewModel.isSignedIn)
    }

    @Test func startLoginMintsThenWaitsForApproval() async {
        let code = makeLoginCode()
        let api = ScriptedAPIClient(mint: [.success(code)], statuses: [.status(.pending)])
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()
        #expect(viewModel.state == .minting)

        #expect(await waitUntil { viewModel.state == .waitingForApproval(code) })
        #expect(viewModel.loginCode == code)
        #expect(await api.platforms == [.ios])

        // Keeps polling while pending.
        #expect(await waitUntil { await api.statusCount >= 3 })
        #expect(viewModel.state == .waitingForApproval(code))
        #expect(await api.pollTokens.allSatisfy { $0 == code.pollToken })
        viewModel.cancelPolling()
    }

    @Test func pendingThenApprovedSavesSession() async {
        let signedInAt = Date(timeIntervalSince1970: 1_800_000_000)
        let code = makeLoginCode(mintedAt: signedInAt)
        let login = ApprovedLogin(customToken: "custom-token", uid: "user-42")
        let api = ScriptedAPIClient(
            mint: [.success(code)],
            statuses: [.status(.pending), .status(.pending), .status(.approved(login))]
        )
        let store = InMemoryNotifierSessionStore()
        let viewModel = makeViewModel(api: api, store: store, now: { signedInAt })

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.state == .approved(login) })
        #expect(await api.statusCount == 3)
        let expected = NotifierSession(uid: "user-42", platform: .ios, signedInAt: signedInAt)
        #expect(viewModel.session == expected)
        #expect(viewModel.isSignedIn)
        #expect(store.loadSession() == expected)
    }

    @Test func serverExpiredMovesToExpired() async {
        let api = ScriptedAPIClient(
            mint: [.success(makeLoginCode())],
            statuses: [.status(.pending), .status(.expired)]
        )
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.state == .expired })
        #expect(viewModel.session == nil)
        let count = await api.statusCount
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await api.statusCount == count, "Polling should stop after expiry")
    }

    @Test func localDeadlineExpiresWithoutCallingStatus() async {
        let mintedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let code = makeLoginCode(mintedAt: mintedAt, expiresIn: 300)
        let api = ScriptedAPIClient(mint: [.success(code)])
        // The clock is already past the deadline.
        let viewModel = makeViewModel(api: api, now: { mintedAt.addingTimeInterval(301) })

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.state == .expired })
        #expect(await api.statusCount == 0)
    }

    @Test func invalidLoginShowsServerMessage() async {
        let message = "Unknown or expired login. Generate a new Login Code in the Pinger app."
        let api = ScriptedAPIClient(
            mint: [.success(makeLoginCode())],
            statuses: [.status(.pending), .failure(.invalidLogin(message: message))]
        )
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.state == .error(message) })
    }

    @Test func transientErrorsKeepPolling() async {
        let login = ApprovedLogin(customToken: "t", uid: "u")
        let api = ScriptedAPIClient(
            mint: [.success(makeLoginCode())],
            statuses: [
                .failure(.transport("offline")),
                .failure(.server(statusCode: 500, message: "Internal error.")),
                .status(.approved(login)),
            ]
        )
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.state == .approved(login) })
        #expect(await api.statusCount == 3)
    }

    @Test func mintFailureShowsError() async {
        let api = ScriptedAPIClient(mint: [.failure(.transport("offline"))])
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()

        #expect(await waitUntil {
            viewModel.state == .error("Can't reach usepinger.com. Check your connection and try again.")
        })
        #expect(await api.statusCount == 0)
    }

    @Test func cancelPollingStopsRequestsAndReturnsToIdle() async {
        let api = ScriptedAPIClient(mint: [.success(makeLoginCode())], statuses: [.status(.pending)])
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()
        #expect(await waitUntil { viewModel.loginCode != nil })
        #expect(await waitUntil { await api.statusCount >= 1 })

        viewModel.cancelPolling()
        #expect(viewModel.state == .idle)

        try? await Task.sleep(for: .milliseconds(30))
        let count = await api.statusCount
        try? await Task.sleep(for: .milliseconds(60))
        #expect(await api.statusCount == count, "No polls after cancel")
        #expect(viewModel.state == .idle)
    }

    @Test func cancelDuringMintReturnsToIdle() async {
        let api = ScriptedAPIClient(mint: [.success(makeLoginCode())])
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()
        viewModel.cancelPolling()

        #expect(viewModel.state == .idle)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(viewModel.state == .idle, "A cancelled mint must not show a Login Code")
    }

    @Test func refreshCodeReplacesLoginCode() async {
        let first = makeLoginCode(code: "ABC234", pollToken: "first")
        let second = makeLoginCode(code: "XYZ789", pollToken: "second")
        let api = ScriptedAPIClient(mint: [.success(first), .success(second)], statuses: [.status(.pending)])
        let viewModel = makeViewModel(api: api, pollInterval: .milliseconds(20))

        viewModel.startLogin()
        #expect(await waitUntil { viewModel.loginCode == first })

        viewModel.refreshCode()
        #expect(await waitUntil { viewModel.loginCode == second })
        #expect(await api.mintCount == 2)

        // Only the new poll token is used after refresh.
        try? await Task.sleep(for: .milliseconds(30))
        let tokensBefore = await api.pollTokens.count
        try? await Task.sleep(for: .milliseconds(80))
        let newTokens = await api.pollTokens.dropFirst(tokensBefore)
        #expect(!newTokens.isEmpty)
        #expect(newTokens.allSatisfy { $0 == "second" })
        viewModel.cancelPolling()
    }

    @Test func startLoginAfterExpiryMintsNewCode() async {
        let fresh = makeLoginCode(code: "NEW234", pollToken: "fresh")
        let api = ScriptedAPIClient(
            mint: [.success(makeLoginCode()), .success(fresh)],
            statuses: [.status(.expired), .status(.pending)]
        )
        let viewModel = makeViewModel(api: api)

        viewModel.startLogin()
        #expect(await waitUntil { viewModel.state == .expired })

        viewModel.startLogin()
        #expect(await waitUntil { viewModel.loginCode == fresh })
        viewModel.cancelPolling()
    }

    @Test func authExchangeFailureShowsError() async {
        let api = ScriptedAPIClient(
            mint: [.success(makeLoginCode())],
            statuses: [.status(.approved(ApprovedLogin(customToken: "t", uid: "u")))]
        )
        let store = InMemoryNotifierSessionStore()
        let viewModel = makeViewModel(api: api, store: store, authExchanger: FailingAuthExchanger())

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.state == .error("Sign in failed.") })
        #expect(store.loadSession() == nil)
        #expect(viewModel.session == nil)
    }

    @Test func restoresSavedSession() {
        let saved = NotifierSession(uid: "u1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: InMemoryNotifierSessionStore(session: saved)
        )
        #expect(viewModel.session == saved)
        #expect(viewModel.isSignedIn)
        #expect(viewModel.state == .idle)
    }

    @Test func signOutClearsSessionAndMarksTokenForUpload() async {
        let saved = NotifierSession(uid: "u1", platform: .ios, signedInAt: Date())
        let registration = PushTokenRegistration(apnsToken: "abcd", fcmToken: "fcm-1", registeredAt: Date(), uploadedAt: Date(), uploadedUID: "u1")
        let store = InMemoryNotifierSessionStore(session: saved, registration: registration)
        let uploader = RecordingUploader()
        let registrationStore = NotificationRegistrationStore(storage: store, uploader: uploader)
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            registrationStore: registrationStore
        )

        await viewModel.signOut()

        #expect(await uploader.deletes.map(\.token) == ["fcm-1"])
        #expect(await uploader.deletes.first?.session.uid == "u1")
        #expect(viewModel.session == nil)
        #expect(store.loadSession() == nil)
        #expect(viewModel.state == .idle)
        #expect(registrationStore.status == .registered)
        #expect(store.loadPushTokenRegistration()?.uploadedAt == nil)
    }

    @Test func signOutDeletesTokenBeforeAuthSignOut() async {
        let auth = PersistingAuthExchanger(uid: "u1")
        let store = InMemoryNotifierSessionStore(
            session: NotifierSession(uid: "u1", platform: .ios, signedInAt: Date()),
            registration: PushTokenRegistration(fcmToken: "fcm-1", registeredAt: Date())
        )
        let uploader = OrderRecordingUploader(auth: auth)
        let registrationStore = NotificationRegistrationStore(storage: store, uploader: uploader)
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            authExchanger: auth,
            registrationStore: registrationStore
        )

        await viewModel.signOut()

        #expect(auth.events == ["delete(signedIn)", "signOut"])
        #expect(auth.uid == nil)
        #expect(!viewModel.isSignedIn)
    }

    @Test func signOutStillSignsOutWhenDeleteFails() async {
        let auth = PersistingAuthExchanger(uid: "u1")
        let store = InMemoryNotifierSessionStore(
            session: NotifierSession(uid: "u1", platform: .ios, signedInAt: Date()),
            registration: PushTokenRegistration(fcmToken: "fcm-1", registeredAt: Date())
        )
        let uploader = RecordingUploader()
        await uploader.setShouldFail(true)
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            authExchanger: auth,
            registrationStore: NotificationRegistrationStore(storage: store, uploader: uploader)
        )

        await viewModel.signOut()

        #expect(auth.signOutCount == 1)
        #expect(!viewModel.isSignedIn)
    }

    @Test func approvalUploadsPendingPushToken() async {
        let store = InMemoryNotifierSessionStore(
            registration: PushTokenRegistration(apnsToken: "beef", fcmToken: "fcm-9", registeredAt: Date())
        )
        let uploader = RecordingUploader()
        let registrationStore = NotificationRegistrationStore(storage: store, uploader: uploader)
        let login = ApprovedLogin(customToken: "t", uid: "user-7")
        let api = ScriptedAPIClient(mint: [.success(makeLoginCode())], statuses: [.status(.approved(login))])
        let viewModel = makeViewModel(api: api, store: store, registrationStore: registrationStore)

        viewModel.startLogin()

        #expect(await waitUntil { registrationStore.status == .uploaded })
        let uploads = await uploader.uploads
        #expect(uploads.count == 1)
        #expect(uploads.first?.token == "fcm-9")
        #expect(uploads.first?.session.uid == "user-7")
    }

    // MARK: Restoring from a persisted sign-in (Firebase Auth)

    @Test func placeholderExchangerKeepsSavedSession() {
        let saved = NotifierSession(uid: "u1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: InMemoryNotifierSessionStore(session: saved),
            authExchanger: PlaceholderAuthTokenExchanger()
        )
        #expect(!PlaceholderAuthTokenExchanger().persistsSignIn)
        #expect(viewModel.session == saved)
    }

    @Test func persistedSignInMatchingSavedSessionIsKept() {
        let saved = NotifierSession(uid: "u1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: InMemoryNotifierSessionStore(session: saved),
            authExchanger: PersistingAuthExchanger(uid: "u1")
        )
        #expect(viewModel.session == saved)
    }

    @Test func persistedSignInWithoutSavedSessionIsRestored() {
        let store = InMemoryNotifierSessionStore()
        let now = Date(timeIntervalSince1970: 500)
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            authExchanger: PersistingAuthExchanger(uid: "firebase-user"),
            now: { now }
        )
        let expected = NotifierSession(uid: "firebase-user", platform: .ios, signedInAt: now)
        #expect(viewModel.session == expected)
        #expect(store.loadSession() == expected)
    }

    @Test func persistedSignInForOtherUserReplacesSavedSession() {
        let store = InMemoryNotifierSessionStore(
            session: NotifierSession(uid: "old", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
        )
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            authExchanger: PersistingAuthExchanger(uid: "new")
        )
        #expect(viewModel.session?.uid == "new")
        #expect(store.loadSession()?.uid == "new")
    }

    @Test func noPersistedSignInClearsSavedSession() {
        let store = InMemoryNotifierSessionStore(
            session: NotifierSession(uid: "u1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
        )
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            authExchanger: PersistingAuthExchanger(uid: nil)
        )
        #expect(viewModel.session == nil)
        #expect(store.loadSession() == nil)
    }

    @Test func authProviderSignOutClearsSession() {
        let store = InMemoryNotifierSessionStore(
            session: NotifierSession(uid: "u1", platform: .ios, signedInAt: Date())
        )
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: store,
            authExchanger: PersistingAuthExchanger(uid: "u1")
        )

        viewModel.authUserDidChange(uid: "u1")
        #expect(viewModel.isSignedIn)

        viewModel.authUserDidChange(uid: nil)
        #expect(!viewModel.isSignedIn)
        #expect(store.loadSession() == nil)
    }

    @Test func authChangesAreIgnoredWithPlaceholder() {
        let viewModel = makeViewModel(
            api: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            store: InMemoryNotifierSessionStore(session: NotifierSession(uid: "u1", platform: .ios, signedInAt: Date()))
        )
        viewModel.authUserDidChange(uid: nil)
        #expect(viewModel.isSignedIn)
    }

    @Test func approvalSignsInWithCustomToken() async {
        let auth = PersistingAuthExchanger(uid: nil)
        let store = InMemoryNotifierSessionStore()
        let login = ApprovedLogin(customToken: "custom", uid: "user-3")
        let api = ScriptedAPIClient(mint: [.success(makeLoginCode())], statuses: [.status(.approved(login))])
        let viewModel = makeViewModel(api: api, store: store, authExchanger: auth)

        viewModel.startLogin()

        #expect(await waitUntil { viewModel.isSignedIn })
        #expect(auth.events == ["signIn"])
        #expect(auth.uid == "user-3")
        #expect(store.loadSession()?.uid == "user-3")
    }
}

/// Records whether the auth exchanger was still signed in when the token was deleted.
actor OrderRecordingUploader: PushTokenUploading {
    let auth: PersistingAuthExchanger
    init(auth: PersistingAuthExchanger) { self.auth = auth }

    func upload(token: String, for session: NotifierSession) async throws {}

    func delete(token: String, for session: NotifierSession) async throws {
        let auth = self.auth
        await MainActor.run {
            auth.events.append(auth.uid == nil ? "delete(signedOut)" : "delete(signedIn)")
        }
    }
}

@Suite("LoginCodeSession")
struct LoginCodeSessionTests {
    @Test func countdownUsesDeviceClock() {
        let mintedAt = Date(timeIntervalSince1970: 1_000)
        let code = makeLoginCode(mintedAt: mintedAt, expiresIn: 300)
        #expect(code.secondsRemaining(at: mintedAt) == 300)
        #expect(code.secondsRemaining(at: mintedAt.addingTimeInterval(55.2)) == 245)
        #expect(code.secondsRemaining(at: mintedAt.addingTimeInterval(400)) == 0)
        #expect(!code.isExpired(at: mintedAt.addingTimeInterval(299)))
        #expect(code.isExpired(at: mintedAt.addingTimeInterval(300)))
    }

    @Test func formatsCountdown() {
        #expect(LoginCodeSession.formatCountdown(seconds: 300) == "5:00")
        #expect(LoginCodeSession.formatCountdown(seconds: 245) == "4:05")
        #expect(LoginCodeSession.formatCountdown(seconds: 9) == "0:09")
        #expect(LoginCodeSession.formatCountdown(seconds: -3) == "0:00")
    }

    @Test func currentPlatform() {
        #if os(macOS)
        #expect(NotifierPlatform.current == .macos)
        #elseif os(iOS)
        #expect(NotifierPlatform.current == .ios)
        #else
        #expect(NotifierPlatform.current == .other)
        #endif
    }
}
