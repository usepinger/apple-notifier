import Foundation
import Testing
@testable import PingerNotifierCore

@Suite("PingerAPIClient")
struct PingerAPIClientTests {
    static let mintBody = """
    {
      "ok": true,
      "userCode": "ABC234",
      "userCodeFormatted": "ABC-234",
      "pollToken": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
      "expiresAt": "2026-12-21T16:25:00.123Z",
      "expiresInSeconds": 300,
      "activateUrl": "https://usepinger.com/activate"
    }
    """

    // MARK: Mint

    @Test func mintSendsPlatformAndDecodesLoginCode() async throws {
        let mintedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let client = makeMockClient(now: { mintedAt }) { request, body in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://api.usepinger.com/v1/activate/mint")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent == ["platform": "ios"])
            return (201, json(Self.mintBody))
        }

        let session = try await client.mintLoginCode(platform: .ios)

        #expect(session.userCode == "ABC234")
        #expect(session.userCodeFormatted == "ABC-234")
        #expect(session.pollToken.count == 43)
        #expect(session.expiresInSeconds == 300)
        #expect(session.activateURL == URL(string: "https://usepinger.com/activate"))
        #expect(session.activateURLDisplay == "usepinger.com/activate")
        #expect(session.mintedAt == mintedAt)
        #expect(session.deadline == mintedAt.addingTimeInterval(300))
        let expected = ISO8601DateParser.date(from: "2026-12-21T16:25:00.123Z")
        #expect(session.expiresAt == expected)
    }

    @Test(arguments: NotifierPlatform.allCases)
    func mintSendsEachPlatform(platform: NotifierPlatform) async throws {
        let client = makeMockClient { _, body in
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent?["platform"] == platform.rawValue)
            return (201, json(Self.mintBody))
        }
        _ = try await client.mintLoginCode(platform: platform)
    }

    @Test func mintDecodesDatesWithoutFractionalSeconds() async throws {
        let body = Self.mintBody.replacingOccurrences(of: "16:25:00.123Z", with: "16:25:00Z")
        let client = makeMockClient { _, _ in (201, json(body)) }
        let session = try await client.mintLoginCode(platform: .ios)
        #expect(session.expiresAt == Date(timeIntervalSince1970: 1_797_870_300))
    }

    @Test func mintServerErrorUsesMessage() async {
        let client = makeMockClient { _, _ in
            (503, json(#"{ "ok": false, "error": "Could not allocate a Login Code. Please try again." }"#))
        }
        await #expect(throws: PingerAPIError.server(
            statusCode: 503,
            message: "Could not allocate a Login Code. Please try again."
        )) {
            try await client.mintLoginCode(platform: .ios)
        }
    }

    @Test func mintBadRequestIsNotTransient() async throws {
        let client = makeMockClient { _, _ in
            (400, json(#"{ "ok": false, "error": "\"platform\" must be a string." }"#))
        }
        do {
            _ = try await client.mintLoginCode(platform: .ios)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            #expect(error == .server(statusCode: 400, message: "\"platform\" must be a string."))
            #expect(!error.isTransient)
            #expect(error.errorDescription == "\"platform\" must be a string.")
        }
    }

    @Test func mintNonJSONErrorIsUnexpectedStatus() async {
        let client = makeMockClient { _, _ in (502, json("<html>Bad Gateway</html>")) }
        await #expect(throws: PingerAPIError.unexpectedStatusCode(502)) {
            try await client.mintLoginCode(platform: .ios)
        }
    }

    @Test func mintMalformedSuccessIsDecodingError() async throws {
        let client = makeMockClient { _, _ in (201, json(#"{ "ok": true }"#)) }
        do {
            _ = try await client.mintLoginCode(platform: .ios)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            guard case .decoding = error else {
                Issue.record("Expected decoding error, got \(error)")
                return
            }
        }
    }

    @Test func mintTransportErrorIsTransient() async throws {
        let client = makeMockClient { _, _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await client.mintLoginCode(platform: .ios)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            guard case .transport = error else {
                Issue.record("Expected transport error, got \(error)")
                return
            }
            #expect(error.isTransient)
            #expect(error.errorDescription == "Can't reach usepinger.com. Check your connection and try again.")
        }
    }

    // MARK: Status

    @Test func statusSendsBearerPollToken() async throws {
        let client = makeMockClient { request, _ in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.absoluteString == "https://api.usepinger.com/v1/activate/status")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer poll-123")
            return (200, json(#"{ "ok": true, "status": "pending" }"#))
        }
        let status = try await client.activationStatus(pollToken: "poll-123")
        #expect(status == .pending)
    }

    @Test func statusApproved() async throws {
        let client = makeMockClient { _, _ in
            (200, json(#"{ "ok": true, "status": "approved", "customToken": "custom.jwt.token", "uid": "user-1" }"#))
        }
        let status = try await client.activationStatus(pollToken: "t")
        #expect(status == .approved(ApprovedLogin(customToken: "custom.jwt.token", uid: "user-1")))
    }

    @Test func statusApprovedWithoutTokenIsInvalidResponse() async {
        let client = makeMockClient { _, _ in (200, json(#"{ "ok": true, "status": "approved" }"#)) }
        await #expect(throws: PingerAPIError.invalidResponse) {
            try await client.activationStatus(pollToken: "t")
        }
    }

    @Test func statusExpired() async throws {
        let client = makeMockClient { _, _ in (200, json(#"{ "ok": true, "status": "expired" }"#)) }
        #expect(try await client.activationStatus(pollToken: "t") == .expired)
    }

    @Test func statusUnknownValueIsInvalidResponse() async {
        let client = makeMockClient { _, _ in (200, json(#"{ "ok": true, "status": "claimed" }"#)) }
        await #expect(throws: PingerAPIError.invalidResponse) {
            try await client.activationStatus(pollToken: "t")
        }
    }

    @Test(arguments: [400, 404])
    func statusInvalid(code: Int) async throws {
        let message = "Unknown or expired login. Generate a new Login Code in the Pinger app."
        let client = makeMockClient { _, _ in
            (code, json(#"{ "ok": false, "status": "invalid", "error": "\#(message)" }"#))
        }
        do {
            _ = try await client.activationStatus(pollToken: "t")
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            #expect(error == .invalidLogin(message: message))
            #expect(!error.isTransient)
            #expect(error.errorDescription == message)
        }
    }

    @Test func statusSequencePendingApprovedExpiredInvalid() async throws {
        let responses: [(Int, String)] = [
            (200, #"{ "ok": true, "status": "pending" }"#),
            (200, #"{ "ok": true, "status": "approved", "customToken": "tok", "uid": "u1" }"#),
            (200, #"{ "ok": true, "status": "expired" }"#),
            (404, #"{ "ok": false, "status": "invalid", "error": "Unknown or expired login." }"#),
        ]
        let counter = Counter()
        let client = makeMockClient { _, _ in
            let (code, body) = responses[counter.next()]
            return (code, json(body))
        }

        #expect(try await client.activationStatus(pollToken: "t") == .pending)
        #expect(try await client.activationStatus(pollToken: "t") == .approved(ApprovedLogin(customToken: "tok", uid: "u1")))
        #expect(try await client.activationStatus(pollToken: "t") == .expired)
        await #expect(throws: PingerAPIError.invalidLogin(message: "Unknown or expired login.")) {
            try await client.activationStatus(pollToken: "t")
        }
    }

    @Test func statusServerErrorIsTransient() async throws {
        let client = makeMockClient { _, _ in (500, json(#"{ "ok": false, "error": "Internal error." }"#)) }
        do {
            _ = try await client.activationStatus(pollToken: "t")
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            #expect(error == .server(statusCode: 500, message: "Internal error."))
            #expect(error.isTransient)
        }
    }

    @Test func customBaseURL() async throws {
        let id = MockURLProtocol.register { request, _ in
            #expect(request.url?.absoluteString == "http://localhost:5001/v1/activate/status")
            return (200, json(#"{ "ok": true, "status": "pending" }"#))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        configuration.httpAdditionalHeaders = [MockURLProtocol.idHeader: id]
        let client = URLSessionPingerAPIClient(
            baseURL: URL(string: "http://localhost:5001/v1")!,
            session: URLSession(configuration: configuration)
        )
        #expect(try await client.activationStatus(pollToken: "t") == .pending)
    }
}

@Suite("ISO8601DateParser")
struct ISO8601DateParserTests {
    @Test func parsesFractionalAndWholeSeconds() {
        let whole = ISO8601DateParser.date(from: "2026-12-21T16:25:00Z")
        let fractional = ISO8601DateParser.date(from: "2026-12-21T16:25:00.500Z")
        #expect(whole == Date(timeIntervalSince1970: 1_797_870_300))
        #expect(fractional == Date(timeIntervalSince1970: 1_797_870_300.5))
    }

    @Test func parsesOffsets() {
        let date = ISO8601DateParser.date(from: "2026-12-21T11:25:00-05:00")
        #expect(date == Date(timeIntervalSince1970: 1_797_870_300))
    }

    @Test func rejectsGarbage() {
        #expect(ISO8601DateParser.date(from: "not a date") == nil)
        #expect(ISO8601DateParser.date(from: "") == nil)
    }
}

/// Thread-safe counter for sequenced mock responses.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int {
        lock.withLock {
            defer { value += 1 }
            return value
        }
    }
}
