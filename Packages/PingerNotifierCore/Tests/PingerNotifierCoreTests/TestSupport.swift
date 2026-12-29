import Foundation
@testable import PingerNotifierCore

// MARK: - URLProtocol mock

/// Intercepts requests for a single test's `URLSession`. Each session gets a unique ID header
/// so tests can run in parallel without sharing handlers. No request reaches the network.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data?) throws -> (Int, Data)

    static let idHeader = "X-Mock-Session-ID"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func register(_ handler: @escaping Handler) -> String {
        let id = UUID().uuidString
        lock.withLock { handlers[id] = handler }
        return id
    }

    static func handler(for id: String) -> Handler? {
        lock.withLock { handlers[id] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: Self.idHeader),
              let handler = Self.handler(for: id)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let (status, data) = try handler(request, Self.body(of: request))
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json; charset=utf-8"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    /// `URLProtocol` sees POST bodies as a stream, not `httpBody`.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Builds a client whose requests go to `handler`.
func makeMockClient(
    now: @escaping @Sendable () -> Date = { Date() },
    handler: @escaping MockURLProtocol.Handler
) -> URLSessionPingerAPIClient {
    let id = MockURLProtocol.register(handler)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    configuration.httpAdditionalHeaders = [MockURLProtocol.idHeader: id]
    return URLSessionPingerAPIClient(session: URLSession(configuration: configuration), now: now)
}

func json(_ string: String) -> Data { Data(string.utf8) }

// MARK: - Scripted API client

/// An API client that returns scripted results, for view model tests.
actor ScriptedAPIClient: PingerAPIClientProtocol {
    enum StatusStep: Sendable {
        case status(ActivationStatus)
        case failure(PingerAPIError)
    }

    private var mintResults: [Result<LoginCodeSession, PingerAPIError>]
    private var statusSteps: [StatusStep]
    private(set) var mintCount = 0
    private(set) var statusCount = 0
    private(set) var pollTokens: [String] = []
    private(set) var platforms: [NotifierPlatform] = []

    init(mint: [Result<LoginCodeSession, PingerAPIError>], statuses: [StatusStep] = []) {
        self.mintResults = mint
        self.statusSteps = statuses
    }

    func mintLoginCode(platform: NotifierPlatform) async throws -> LoginCodeSession {
        mintCount += 1
        platforms.append(platform)
        let result = mintResults.count > 1 ? mintResults.removeFirst() : mintResults[0]
        return try result.get()
    }

    func activationStatus(pollToken: String) async throws -> ActivationStatus {
        statusCount += 1
        pollTokens.append(pollToken)
        // Repeat the last step once the script runs out.
        let step = statusSteps.count > 1 ? statusSteps.removeFirst() : (statusSteps.first ?? .status(.pending))
        switch step {
        case .status(let status): return status
        case .failure(let error): throw error
        }
    }
}

struct FailingAuthExchanger: AuthTokenExchanging {
    struct Failure: LocalizedError {
        var errorDescription: String? { "Sign in failed." }
    }
    func signIn(withCustomToken customToken: String, uid: String) async throws -> String { throw Failure() }
    func signOut() async throws {}
}

actor RecordingUploader: PushTokenUploading {
    private(set) var uploads: [(token: String, session: NotifierSession)] = []
    private(set) var deletes: [(token: String, session: NotifierSession)] = []
    var shouldFail = false

    func setShouldFail(_ value: Bool) { shouldFail = value }

    func upload(token: String, for session: NotifierSession) async throws {
        if shouldFail { throw PingerAPIError.transport("offline") }
        uploads.append((token, session))
    }

    func delete(token: String, for session: NotifierSession) async throws {
        deletes.append((token, session))
        if shouldFail { throw PingerAPIError.transport("offline") }
    }

    var count: Int { uploads.count }
}

/// An exchanger that persists its sign-in like Firebase Auth, for restore tests.
@MainActor
final class PersistingAuthExchanger: AuthTokenExchanging, @unchecked Sendable {
    var uid: String?
    private(set) var signOutCount = 0
    var events: [String] = []

    init(uid: String? = nil) { self.uid = uid }

    nonisolated var persistsSignIn: Bool { true }
    func currentUserID() -> String? { uid }

    nonisolated func signIn(withCustomToken customToken: String, uid: String) async throws -> String {
        await MainActor.run {
            self.uid = uid
            self.events.append("signIn")
        }
        return uid
    }

    nonisolated func signOut() async throws {
        await MainActor.run {
            self.uid = nil
            self.signOutCount += 1
            self.events.append("signOut")
        }
    }
}

/// Builds a push token uploader whose requests go to `handler`.
func makeMockUploader(
    idTokens: StubIDTokenProvider = StubIDTokenProvider(),
    platform: PushTokenPlatform = .ios,
    appVersion: String? = "0.1.0 (1)",
    label: String? = "Use Pinger (iPhone)",
    handler: @escaping MockURLProtocol.Handler
) -> URLSessionPushTokenUploader {
    let id = MockURLProtocol.register(handler)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    configuration.httpAdditionalHeaders = [MockURLProtocol.idHeader: id]
    return URLSessionPushTokenUploader(
        idTokenProvider: idTokens,
        platform: platform,
        appVersion: appVersion,
        label: label,
        session: URLSession(configuration: configuration)
    )
}

/// Returns `id-token-1`, then `id-token-2` after a forced refresh. Can be set to fail.
final class StubIDTokenProvider: IDTokenProviding, @unchecked Sendable {
    struct NoUser: Error {}
    private let lock = NSLock()
    private var refreshes = 0
    private var requests: [Bool] = []
    let fails: Bool

    init(fails: Bool = false) { self.fails = fails }

    func idToken(forceRefresh: Bool) async throws -> String {
        try lock.withLock {
            requests.append(forceRefresh)
            if fails { throw NoUser() }
            if forceRefresh { refreshes += 1 }
            return "id-token-\(refreshes + 1)"
        }
    }

    var forceRefreshFlags: [Bool] { lock.withLock { requests } }
}

func makeLoginCode(
    code: String = "ABC234",
    pollToken: String = "poll-token-1",
    mintedAt: Date = Date(),
    expiresIn: Int = 300
) -> LoginCodeSession {
    LoginCodeSession(
        userCode: code,
        userCodeFormatted: String(code.prefix(3)) + "-" + String(code.suffix(3)),
        pollToken: pollToken,
        expiresAt: mintedAt.addingTimeInterval(TimeInterval(expiresIn)),
        expiresInSeconds: expiresIn,
        activateURL: URL(string: "https://usepinger.com/activate")!,
        mintedAt: mintedAt
    )
}

/// Waits until `condition` is true or the timeout passes.
@MainActor
func waitUntil(
    timeout: Duration = .seconds(3),
    _ condition: @MainActor () async -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}
