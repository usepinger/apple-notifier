import Foundation
import Testing
@testable import PingerNotifierCore

let validQRToken = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789-_AbCdE"

@Suite("QRLoginPayload")
struct QRLoginPayloadTests {
    @Test func validTokenLengthIs43() {
        #expect(validQRToken.count == 43)
    }

    @Test func parsesValidPayload() {
        #expect(QRLoginPayload.token(from: "pinger-login:v1:\(validQRToken)") == validQRToken)
        let allDashes = String(repeating: "-", count: 43)
        #expect(QRLoginPayload.token(from: "pinger-login:v1:\(allDashes)") == allDashes)
        let allUnderscores = String(repeating: "_", count: 43)
        #expect(QRLoginPayload.token(from: "pinger-login:v1:\(allUnderscores)") == allUnderscores)
    }

    @Test(arguments: [
        "pinger-logon:v1:\(validQRToken)",
        "Pinger-Login:v1:\(validQRToken)",
        "PINGER-LOGIN:V1:\(validQRToken)",
        "pinger:v1:\(validQRToken)",
        "login:v1:\(validQRToken)",
        validQRToken,
        "xpinger-login:v1:\(validQRToken)",
    ])
    func rejectsWrongPrefix(text: String) {
        #expect(QRLoginPayload.token(from: text) == nil)
    }

    @Test(arguments: [
        "pinger-login:v2:\(validQRToken)",
        "pinger-login:v0:\(validQRToken)",
        "pinger-login:V1:\(validQRToken)",
        "pinger-login::\(validQRToken)",
        "pinger-login:\(validQRToken)",
    ])
    func rejectsWrongVersion(text: String) {
        #expect(QRLoginPayload.token(from: text) == nil)
    }

    @Test(arguments: [0, 1, 42, 44, 64])
    func rejectsWrongLength(length: Int) {
        let token = String(repeating: "A", count: length)
        #expect(QRLoginPayload.token(from: "pinger-login:v1:\(token)") == nil)
    }

    @Test(arguments: ["=", "+", "/", ".", " ", "é", "😀", "\u{0}", ":"])
    func rejectsBadCharacters(bad: String) {
        let token = String(validQRToken.dropLast()) + bad
        #expect(QRLoginPayload.token(from: "pinger-login:v1:\(token)") == nil)
    }

    @Test(arguments: [
        " pinger-login:v1:\(validQRToken)",
        "pinger-login:v1:\(validQRToken) ",
        "pinger-login:v1:\(validQRToken)\n",
        "\tpinger-login:v1:\(validQRToken)",
        "pinger-login: v1:\(validQRToken)",
        "pinger-login:v1:\(validQRToken)?",
        "https://usepinger.com/pinger-login:v1:\(validQRToken)",
        "https://usepinger.com/qr?code=pinger-login:v1:\(validQRToken)",
        "https://usepinger.com/notifier-apps",
        "pinger-login:v1:\(validQRToken)pinger-login:v1:\(validQRToken)",
        "",
    ])
    func rejectsWhitespaceURLsAndExtraText(text: String) {
        #expect(QRLoginPayload.token(from: text) == nil)
    }
}

@Suite("QR login redeem client")
struct QRLoginRedeemClientTests {
    static let redeemedBody = #"{ "ok": true, "status": "redeemed", "customToken": "custom-1", "uid": "user-1" }"#

    @Test func redeemPostsTokenAndReturnsLogin() async throws {
        let client = makeMockClient { request, body in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://api.usepinger.com/v1/qr-login/redeem")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent == ["token": validQRToken])
            return (200, json(Self.redeemedBody))
        }

        let login = try await client.redeemQRLogin(token: validQRToken)
        #expect(login == ApprovedLogin(customToken: "custom-1", uid: "user-1"))
    }

    @Test func redeemURLHasNoTrailingSlash() async throws {
        let client = makeMockClient { request, _ in
            #expect(request.url?.absoluteString.hasSuffix("/") == false)
            return (200, json(Self.redeemedBody))
        }
        _ = try await client.redeemQRLogin(token: validQRToken)
    }

    @Test(arguments: [
        (400, #"{ "ok": false, "status": "invalid", "error": "Send the scanned QR token as {\"token\": \"...\"}." }"#, QRLoginError.invalid),
        (400, #"{ "ok": false, "status": "invalid", "error": "Malformed JSON body." }"#, QRLoginError.invalid),
        (404, #"{ "ok": false, "status": "invalid", "error": "This QR code isn't valid. Scan the code on usepinger.com again." }"#, QRLoginError.invalid),
        (409, #"{ "ok": false, "status": "used", "error": "This QR code has already been used. Scan the new code." }"#, QRLoginError.used),
        (410, #"{ "ok": false, "status": "expired", "error": "This QR code has expired. Scan the new code." }"#, QRLoginError.expired),
        (500, #"{ "ok": false, "error": "Internal error." }"#, QRLoginError.server(statusCode: 500)),
        (502, "<html>Bad gateway</html>", QRLoginError.server(statusCode: 502)),
    ])
    func redeemMapsErrorStatuses(status: Int, body: String, expected: QRLoginError) async {
        let client = makeMockClient { _, _ in (status, json(body)) }
        await #expect(throws: expected) {
            try await client.redeemQRLogin(token: validQRToken)
        }
    }

    @Test(arguments: [
        #"{ "ok": true, "status": "redeemed", "uid": "user-1" }"#,
        #"{ "ok": true, "status": "redeemed", "customToken": "", "uid": "user-1" }"#,
        #"{ "ok": true, "status": "redeemed", "customToken": "c" }"#,
        #"{ "ok": true, "status": "pending", "customToken": "c", "uid": "u" }"#,
        #"{ "ok": false, "status": "redeemed", "customToken": "c", "uid": "u" }"#,
        "not json",
    ])
    func redeemRejectsIncomplete200(body: String) async {
        let client = makeMockClient { _, _ in (200, json(body)) }
        await #expect(throws: QRLoginError.server(statusCode: 200)) {
            try await client.redeemQRLogin(token: validQRToken)
        }
    }

    @Test func networkFailureIsRetryable() async {
        let client = makeMockClient { _, _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await client.redeemQRLogin(token: validQRToken)
            Issue.record("Expected a network error")
        } catch let error as QRLoginError {
            guard case .network = error else {
                Issue.record("Expected .network, got \(error)")
                return
            }
            #expect(error.isRetryable)
            #expect(error.errorDescription == "Can't reach usepinger.com. Check your connection and try again.")
        } catch {
            Issue.record("Unexpected error \(error)")
        }
    }

    @Test func errorMessagesMatchEndpointsDoc() {
        #expect(QRLoginError.invalid.errorDescription == "This QR code isn't valid. Scan the code on usepinger.com again.")
        #expect(QRLoginError.used.errorDescription == "This QR code has already been used. Scan the new code.")
        #expect(QRLoginError.expired.errorDescription == "This QR code has expired. Scan the new code.")
        #expect(QRLoginError.server(statusCode: 500).errorDescription == "Something went wrong on usepinger.com. Scan the new code.")
        for error in [QRLoginError.invalid, .used, .expired, .server(statusCode: 500)] {
            #expect(!error.isRetryable)
        }
    }

    @Test func errorMessagesAvoidBannedTerms() {
        let errors: [QRLoginError] = [.invalid, .used, .expired, .server(statusCode: nil), .network("x")]
        let texts = errors.compactMap(\.errorDescription) + [QRLoginViewModel.notPingerCodeMessage]
        for text in texts {
            for phrase in ["alert", "device code", "device name", "device id"] {
                #expect(!text.lowercased().contains(phrase), "\"\(text)\" contains \"\(phrase)\"")
            }
        }
    }
}

// MARK: - View model

/// Returns scripted redeem results in order (the last one repeats) and records tokens.
actor ScriptedRedeemer: QRLoginRedeeming {
    private var results: [Result<ApprovedLogin, QRLoginError>]
    private(set) var tokens: [String] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var holds: Bool

    init(_ results: [Result<ApprovedLogin, QRLoginError>], holds: Bool = false) {
        self.results = results
        self.holds = holds
    }

    func redeemQRLogin(token: String) async throws -> ApprovedLogin {
        tokens.append(token)
        if holds {
            await withCheckedContinuation { gate = $0 }
        }
        let result = results.count > 1 ? results.removeFirst() : results[0]
        return try result.get()
    }

    /// Lets a held redeem finish.
    func release() {
        holds = false
        gate?.resume()
        gate = nil
    }

    var isHolding: Bool { gate != nil }
    var count: Int { tokens.count }
}

/// Fails the first sign-in, then succeeds.
actor FlakyAuthExchanger: AuthTokenExchanging {
    struct Offline: LocalizedError {
        var errorDescription: String? { "Network error." }
    }
    private(set) var attempts = 0

    func signIn(withCustomToken customToken: String, uid: String) async throws -> String {
        attempts += 1
        if attempts == 1 { throw Offline() }
        return uid
    }

    func signOut() async throws {}
}

final class QRTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date.addTimeInterval(seconds) } }
}

@MainActor
@Suite("QRLoginViewModel")
struct QRLoginViewModelTests {
    let login = ApprovedLogin(customToken: "custom-1", uid: "user-1")
    var payload: String { "pinger-login:v1:\(validQRToken)" }

    func makeActivation(
        store: InMemoryNotifierSessionStore = InMemoryNotifierSessionStore(),
        authExchanger: any AuthTokenExchanging = PlaceholderAuthTokenExchanger(),
        registrationStore: NotificationRegistrationStore? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> ActivationViewModel {
        ActivationViewModel(
            apiClient: ScriptedAPIClient(mint: [.success(makeLoginCode())]),
            sessionStore: store,
            platform: .ios,
            authExchanger: authExchanger,
            registrationStore: registrationStore,
            now: now
        )
    }

    @Test func startsScanning() {
        let viewModel = QRLoginViewModel(redeemer: ScriptedRedeemer([.success(login)]), activation: makeActivation())
        #expect(viewModel.state == .scanning)
        #expect(viewModel.message == nil)
        #expect(viewModel.isAcceptingScans)
    }

    @Test func validScanRedeemsAndSignsInLikeLoginCode() async {
        let signedInAt = Date(timeIntervalSince1970: 1_800_000_000)
        let store = InMemoryNotifierSessionStore(
            registration: PushTokenRegistration(apnsToken: "beef", fcmToken: "fcm-9", registeredAt: Date())
        )
        let uploader = RecordingUploader()
        let registrationStore = NotificationRegistrationStore(storage: store, uploader: uploader)
        let activation = makeActivation(store: store, registrationStore: registrationStore, now: { signedInAt })
        let redeemer = ScriptedRedeemer([.success(login)])
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: activation)

        viewModel.handleScan(payload)
        #expect(viewModel.state == .redeeming)
        #expect(!viewModel.isAcceptingScans)

        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(await redeemer.tokens == [validQRToken])
        let expected = NotifierSession(uid: "user-1", platform: .ios, signedInAt: signedInAt)
        #expect(activation.session == expected)
        #expect(activation.isSignedIn)
        #expect(activation.state == .approved(login))
        #expect(store.loadSession() == expected)
        #expect(viewModel.message == nil)
        // The FCM token is uploaded just like after a Login Code.
        #expect(await waitUntil { registrationStore.status == .uploaded })
        #expect(await uploader.uploads.first?.session.uid == "user-1")
    }

    @Test func persistingExchangerReceivesCustomToken() async {
        let auth = PersistingAuthExchanger()
        let activation = makeActivation(authExchanger: auth)
        let viewModel = QRLoginViewModel(redeemer: ScriptedRedeemer([.success(login)]), activation: activation)

        viewModel.handleScan(payload)

        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(auth.events == ["signIn"])
        #expect(auth.uid == "user-1")
    }

    @Test func scansAreIgnoredWhileRedeeming() async {
        let redeemer = ScriptedRedeemer([.success(login)], holds: true)
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: makeActivation())

        viewModel.handleScan(payload)
        #expect(await waitUntil { await redeemer.isHolding })
        for _ in 0..<5 { viewModel.handleScan(payload) }
        viewModel.handleScan("pinger-login:v1:" + String(repeating: "B", count: 43))
        viewModel.handleScan("not a pinger code")
        #expect(viewModel.state == .redeeming)
        #expect(viewModel.message == nil)

        await redeemer.release()
        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(await redeemer.count == 1)

        // Signed in: further scans do nothing.
        viewModel.handleScan(payload)
        #expect(viewModel.state == .signedIn)
        #expect(await redeemer.count == 1)
    }

    @Test func unrecognizedCodeShowsMessageAndKeepsScanning() async {
        let redeemer = ScriptedRedeemer([.success(login)])
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: makeActivation())

        viewModel.handleScan("https://example.com")

        #expect(viewModel.state == .scanning)
        #expect(viewModel.message == "That's not a Pinger login code.")
        #expect(await redeemer.count == 0)
    }

    @Test func sameUnrecognizedCodeIsDebounced() {
        let clock = QRTestClock()
        let viewModel = QRLoginViewModel(
            redeemer: ScriptedRedeemer([.success(login)]),
            activation: makeActivation(),
            debounceInterval: 2,
            now: { clock.now }
        )

        viewModel.handleScan("bad")
        #expect(viewModel.messageCount == 1)
        #expect(viewModel.message == QRLoginViewModel.notPingerCodeMessage)

        // The camera reports the same code every frame: no new message.
        for _ in 0..<30 {
            clock.advance(0.1)
            viewModel.handleScan("bad")
        }
        #expect(viewModel.messageCount == 1)

        // A different bad code counts again.
        viewModel.handleScan("other")
        #expect(viewModel.messageCount == 2)
        #expect(viewModel.message == QRLoginViewModel.notPingerCodeMessage)

        // The first code again, after the other one: not debounced.
        viewModel.handleScan("bad")
        #expect(viewModel.messageCount == 3)

        // The same code after a pause longer than the debounce interval counts again.
        clock.advance(2.5)
        viewModel.handleScan("bad")
        #expect(viewModel.messageCount == 4)
        #expect(viewModel.state == .scanning)
    }

    @Test(arguments: [QRLoginError.invalid, .used, .expired, .server(statusCode: 500)])
    func spentCodesKeepScanningWithMessage(error: QRLoginError) async {
        let redeemer = ScriptedRedeemer([.failure(error), .success(login)])
        let activation = makeActivation()
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: activation)

        viewModel.handleScan(payload)

        #expect(await waitUntil { viewModel.state == .scanning && viewModel.message != nil })
        #expect(viewModel.message == error.errorDescription)
        #expect(!activation.isSignedIn)

        // The old code is still in view: it isn't redeemed again.
        viewModel.handleScan(payload)
        #expect(viewModel.state == .scanning)
        #expect(await redeemer.count == 1)

        // The website shows a new code: it is redeemed.
        let newToken = String(repeating: "N", count: 43)
        viewModel.handleScan("pinger-login:v1:\(newToken)")
        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(await redeemer.tokens == [validQRToken, newToken])
        #expect(activation.isSignedIn)
    }

    @Test func networkFailureOffersRetryWithSameToken() async {
        let redeemer = ScriptedRedeemer([.failure(.network("offline")), .success(login)])
        let activation = makeActivation()
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: activation)

        viewModel.handleScan(payload)

        #expect(await waitUntil { viewModel.state == .failed })
        #expect(viewModel.message == QRLoginError.network("offline").errorDescription)
        #expect(!viewModel.isAcceptingScans)
        viewModel.handleScan(payload)
        #expect(await redeemer.count == 1)

        viewModel.retry()
        #expect(viewModel.state == .redeeming)
        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(await redeemer.tokens == [validQRToken, validQRToken])
        #expect(activation.isSignedIn)
    }

    @Test func scanAgainAfterNetworkFailure() async {
        let redeemer = ScriptedRedeemer([.failure(.network("offline")), .success(login)])
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: makeActivation())

        viewModel.handleScan(payload)
        #expect(await waitUntil { viewModel.state == .failed })

        viewModel.scanAgain()
        #expect(viewModel.state == .scanning)
        #expect(viewModel.message == nil)
        // A network failure doesn't spend the code, so it can be scanned again.
        viewModel.handleScan(payload)
        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(await redeemer.count == 2)
    }

    @Test func signInFailureRetriesSignInWithoutRedeemingAgain() async {
        let auth = FlakyAuthExchanger()
        let redeemer = ScriptedRedeemer([.success(login)])
        let activation = makeActivation(authExchanger: auth)
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: activation)

        viewModel.handleScan(payload)

        #expect(await waitUntil { viewModel.state == .failed })
        #expect(viewModel.message == "Network error.")
        #expect(!activation.isSignedIn)
        #expect(activation.state == .idle)

        viewModel.retry()
        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(await auth.attempts == 2)
        #expect(await redeemer.count == 1)
        #expect(activation.isSignedIn)
    }

    @Test func retryAndScanAgainDoNothingWhileScanning() async {
        let redeemer = ScriptedRedeemer([.success(login)])
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: makeActivation())
        viewModel.retry()
        viewModel.scanAgain()
        #expect(viewModel.state == .scanning)
        #expect(await redeemer.count == 0)
    }

    @Test func cancelStopsRedeemInFlight() async {
        let redeemer = ScriptedRedeemer([.success(login)], holds: true)
        let activation = makeActivation()
        let viewModel = QRLoginViewModel(redeemer: redeemer, activation: activation)

        viewModel.handleScan(payload)
        #expect(await waitUntil { await redeemer.isHolding })
        viewModel.cancel()
        #expect(viewModel.state == .scanning)

        await redeemer.release()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(viewModel.state == .scanning)
        #expect(!activation.isSignedIn)
    }

    @Test func completeLoginStopsLoginCodePolling() async {
        let code = makeLoginCode()
        let api = ScriptedAPIClient(mint: [.success(code)], statuses: [.status(.pending)])
        let activation = ActivationViewModel(
            apiClient: api,
            sessionStore: InMemoryNotifierSessionStore(),
            platform: .ios,
            pollInterval: .milliseconds(5)
        )
        activation.startLogin()
        #expect(await waitUntil { activation.loginCode != nil })

        let viewModel = QRLoginViewModel(redeemer: ScriptedRedeemer([.success(login)]), activation: activation)
        viewModel.handleScan(payload)
        #expect(await waitUntil { viewModel.state == .signedIn })
        #expect(activation.state == .approved(login))

        let polls = await api.statusCount
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await api.statusCount == polls)
        #expect(activation.state == .approved(login))
    }
}
