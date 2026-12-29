import Foundation
import Testing
@testable import PingerNotifierCore

@Suite("URLSessionPushTokenUploader")
struct PushTokenUploaderTests {
    let session = NotifierSession(uid: "user-1", platform: .ios, signedInAt: Date(timeIntervalSince1970: 0))
    static let tokenId = String(repeating: "a", count: 64)

    func object(_ body: Data?) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any])
    }

    // MARK: POST

    @Test func postSendsTokenPlatformVersionAndLabel() async throws {
        let uploader = makeMockUploader { request, body in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://api.usepinger.com/v1/push/tokens")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer id-token-1")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let sent = try object(body)
            #expect(Set(sent.keys) == ["token", "platform", "appVersion", "label"])
            #expect(sent["token"] as? String == "fcm-token-1")
            #expect(sent["platform"] as? String == "ios")
            #expect(sent["appVersion"] as? String == "0.1.0 (1)")
            #expect(sent["label"] as? String == "Use Pinger (iPhone)")
            return (201, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","created":true}"#))
        }

        let result = try await uploader.register(token: "fcm-token-1")

        #expect(result == PushTokenRegisterResult(tokenId: Self.tokenId, created: true))
    }

    @Test func postExistingTokenReturnsNotCreated() async throws {
        let uploader = makeMockUploader { _, _ in
            (200, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","created":false}"#))
        }
        let result = try await uploader.register(token: "fcm-token-1")
        #expect(!result.created)
    }

    @Test(arguments: PushTokenPlatform.allCases)
    func postSendsEachPlatform(platform: PushTokenPlatform) async throws {
        let uploader = makeMockUploader(platform: platform) { _, body in
            let sent = try object(body)
            #expect(sent["platform"] as? String == platform.rawValue)
            return (201, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","created":true}"#))
        }
        try await uploader.upload(token: "t", for: session)
    }

    @Test func macOSPlatformValue() {
        #expect(PushTokenPlatform.macos.rawValue == "macos")
        #expect(PushTokenPlatform.ios.rawValue == "ios")
        #if os(macOS)
        #expect(PushTokenPlatform.current == .macos)
        #endif
    }

    @Test func postOmitsMissingLabelAndVersion() async throws {
        let uploader = makeMockUploader(appVersion: "  ", label: "🙂🙂") { _, body in
            let sent = try object(body)
            #expect(Set(sent.keys) == ["token", "platform"])
            return (201, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","created":true}"#))
        }
        #expect(uploader.label == nil)
        #expect(uploader.appVersion == nil)
        try await uploader.upload(token: "t", for: session)
    }

    @Test func postSanitizesLabel() {
        let uploader = URLSessionPushTokenUploader(
            idTokenProvider: StubIDTokenProvider(),
            label: "Use Pinger (Mark’s   MacBook Pro 🚀)"
        )
        #expect(uploader.label == "Use Pinger (Mark's MacBook Pro )")
    }

    @Test func trimsTokenAndRejectsInvalidWithoutRequest() async throws {
        let uploader = makeMockUploader { _, body in
            let sent = try object(body)
            #expect(sent["token"] as? String == "abc")
            return (201, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","created":true}"#))
        }
        try await uploader.upload(token: "  abc\n", for: session)

        let never = makeMockUploader { _, _ in
            Issue.record("Invalid tokens must not be sent")
            return (500, Data())
        }
        for bad in ["", "   ", "a b", String(repeating: "x", count: 4097)] {
            await #expect(throws: PingerAPIError.invalidPushToken) {
                try await never.upload(token: bad, for: session)
            }
        }
    }

    // MARK: Auth header

    @Test func unauthorizedRetriesOnceWithRefreshedIDToken() async throws {
        let attempts = AttemptCounter()
        let idTokens = StubIDTokenProvider()
        let uploader = makeMockUploader(idTokens: idTokens) { request, _ in
            let attempt = attempts.next()
            if attempt == 1 {
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer id-token-1")
                return (401, json(#"{"ok":false,"error":"Your sign-in is invalid or expired. Sign in again."}"#))
            }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer id-token-2")
            return (201, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","created":true}"#))
        }

        try await uploader.upload(token: "t", for: session)

        #expect(attempts.value == 2)
        #expect(idTokens.forceRefreshFlags == [false, true])
    }

    @Test func repeatedUnauthorizedThrowsServerMessage() async {
        let attempts = AttemptCounter()
        let uploader = makeMockUploader { _, _ in
            _ = attempts.next()
            return (401, json(#"{"ok":false,"error":"Your sign-in is invalid or expired. Sign in again."}"#))
        }
        await #expect(throws: PingerAPIError.server(statusCode: 401, message: "Your sign-in is invalid or expired. Sign in again.")) {
            try await uploader.upload(token: "t", for: session)
        }
        #expect(attempts.value == 2)
    }

    @Test func missingFirebaseUserThrowsNotSignedInWithoutRequest() async {
        let uploader = makeMockUploader(idTokens: StubIDTokenProvider(fails: true)) { _, _ in
            Issue.record("No request without an ID token")
            return (500, Data())
        }
        await #expect(throws: PingerAPIError.notSignedIn) {
            try await uploader.upload(token: "t", for: session)
        }
        #expect(PingerAPIError.notSignedIn.errorDescription?.contains("Log In") == true)
        #expect(!PingerAPIError.notSignedIn.isTransient)
    }

    // MARK: Errors

    @Test func badRequestUsesServerMessage() async {
        let message = #"\"label\" must be a string of at most 64 letters, digits, spaces, or ( ) . , ' + / - characters."#
        let uploader = makeMockUploader { _, _ in
            (400, json(#"{"ok":false,"error":"\#(message)"}"#))
        }
        do {
            try await uploader.upload(token: "t", for: session)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            guard case .server(400, let text) = error else {
                Issue.record("Unexpected \(error)")
                return
            }
            #expect(text.hasPrefix("\"label\""))
            #expect(!error.isTransient)
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    @Test func serverErrorIsTransient() async {
        let uploader = makeMockUploader { _, _ in (500, json(#"{"ok":false,"error":"Internal error."}"#)) }
        do {
            try await uploader.upload(token: "t", for: session)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            #expect(error == .server(statusCode: 500, message: "Internal error."))
            #expect(error.isTransient)
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    @Test func nonJSONErrorIsUnexpectedStatus() async {
        let uploader = makeMockUploader { _, _ in (502, Data("<html>".utf8)) }
        await #expect(throws: PingerAPIError.unexpectedStatusCode(502)) {
            try await uploader.upload(token: "t", for: session)
        }
    }

    @Test func okFalseSuccessIsInvalidResponse() async {
        let uploader = makeMockUploader { _, _ in (200, json(#"{"ok":false}"#)) }
        await #expect(throws: PingerAPIError.invalidResponse) {
            try await uploader.upload(token: "t", for: session)
        }
    }

    @Test func malformedSuccessIsDecodingError() async {
        let uploader = makeMockUploader { _, _ in (201, json("[]")) }
        do {
            try await uploader.upload(token: "t", for: session)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            guard case .decoding = error else {
                Issue.record("Unexpected \(error)")
                return
            }
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    @Test func transportErrorIsTransient() async {
        let uploader = makeMockUploader { _, _ in throw URLError(.notConnectedToInternet) }
        do {
            try await uploader.upload(token: "t", for: session)
            Issue.record("Expected an error")
        } catch let error as PingerAPIError {
            guard case .transport = error else {
                Issue.record("Unexpected \(error)")
                return
            }
            #expect(error.isTransient)
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    // MARK: DELETE

    @Test func deleteSendsOnlyTokenWithBearer() async throws {
        let uploader = makeMockUploader { request, body in
            #expect(request.httpMethod == "DELETE")
            #expect(request.url?.absoluteString == "https://api.usepinger.com/v1/push/tokens")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer id-token-1")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let sent = try object(body)
            #expect(Set(sent.keys) == ["token"])
            #expect(sent["token"] as? String == "fcm-token-1")
            return (200, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","deleted":true}"#))
        }
        #expect(try await uploader.remove(token: "fcm-token-1"))
    }

    @Test func deleteUnknownTokenIsNotAnError() async throws {
        let uploader = makeMockUploader { _, _ in
            (200, json(#"{"ok":true,"tokenId":"\#(Self.tokenId)","deleted":false}"#))
        }
        #expect(try await uploader.remove(token: "fcm-token-1") == false)
        try await uploader.delete(token: "fcm-token-1", for: session)
    }

    @Test func deleteFailureThrows() async {
        let uploader = makeMockUploader { _, _ in (500, json(#"{"ok":false,"error":"Internal error."}"#)) }
        await #expect(throws: PingerAPIError.self) {
            try await uploader.delete(token: "t", for: session)
        }
    }

    // MARK: Request building

    @Test func makeRequestUsesCustomBaseURLAndTimeout() throws {
        let uploader = URLSessionPushTokenUploader(
            idTokenProvider: StubIDTokenProvider(),
            baseURL: URL(string: "http://localhost:5001/v1")!,
            timeout: 7
        )
        let request = try uploader.makeRequest(method: "POST", body: PushTokenDeleteBody(token: "x"), idToken: "abc")
        #expect(request.url?.absoluteString == "http://localhost:5001/v1/push/tokens")
        #expect(request.timeoutInterval == 7)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }
}

@Suite("PushTokenMetadata")
struct PushTokenMetadataTests {
    /// The backend's LABEL_PATTERN, `^[\p{L}\p{N} ().,'+/-]+$`, checked per scalar.
    func backendAccepts(_ label: String) -> Bool {
        let allowed: Set<Unicode.Scalar> = [" ", "(", ")", ".", ",", "'", "+", "/", "-"]
        let pattern = label.unicodeScalars.allSatisfy { scalar in
            if allowed.contains(scalar) { return true }
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                return true
            default:
                return false
            }
        }
        return !label.isEmpty && pattern && label.utf16.count <= 64
            && label == label.trimmingCharacters(in: .whitespaces) && !label.contains("  ")
    }

    @Test(arguments: [
        ("Use Pinger (iPhone)", "Use Pinger (iPhone)"),
        ("Use Pinger (Mark’s MacBook Pro)", "Use Pinger (Mark's MacBook Pro)"),
        ("  Kitchen\t\niPad  ", "Kitchen iPad"),
        ("José’s Mac mini", "José's Mac mini"),
        ("Mac_Studio — Office", "Mac-Studio - Office"),
        ("Café 🚀 Mac!", "Café Mac"),
        ("東京のMac", "東京のMac"),
    ])
    func sanitizesLabel(raw: String, expected: String) {
        let label = PushTokenMetadata.label(raw)
        #expect(label == expected)
        #expect(backendAccepts(label ?? ""))
    }

    @Test func decomposedAccentsArePrecomposed() {
        let decomposed = "Jose\u{0301}"
        let label = PushTokenMetadata.label(decomposed)
        #expect(label == "José")
        #expect(label?.unicodeScalars.count == 4)
    }

    @Test func emptyOrInvalidLabelIsNil() {
        #expect(PushTokenMetadata.label("") == nil)
        #expect(PushTokenMetadata.label("   ") == nil)
        #expect(PushTokenMetadata.label("🙂🙂!") == nil)
    }

    @Test func labelIsCappedAt64UTF16Units() {
        let long = PushTokenMetadata.label(String(repeating: "a", count: 80))
        #expect(long?.utf16.count == 64)

        // Astral-plane letters count as two UTF-16 units in JavaScript.
        let astral = PushTokenMetadata.label(String(repeating: "\u{20000}", count: 40))
        #expect(astral?.utf16.count == 64)
        #expect(astral.map(backendAccepts) == true)

        // Truncation never leaves a trailing space.
        let spaced = PushTokenMetadata.label(String(repeating: "a", count: 63) + " bcd")
        #expect(spaced == String(repeating: "a", count: 63))
    }

    @Test func appVersion() {
        #expect(PushTokenMetadata.appVersion(" 1.2.0 ") == "1.2.0")
        #expect(PushTokenMetadata.appVersion("") == nil)
        #expect(PushTokenMetadata.appVersion(nil) == nil)
        #expect(PushTokenMetadata.appVersion(String(repeating: "9", count: 70))?.count == 64)
    }
}

@Suite("FirebaseConfigurationStatus")
struct FirebaseConfigurationStatusTests {
    func plist(_ values: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    let valid: [String: Any] = [
        "GOOGLE_APP_ID": "1:1234567890:ios:abcdef",
        "API_KEY": "AIzaTestOnlyNotARealKey",
        "GCM_SENDER_ID": "1234567890",
        "PROJECT_ID": "usepinger-test",
        "BUNDLE_ID": "com.usepinger.notifier",
        "IS_GCM_ENABLED": true,
    ]

    @Test func missingPlistFallsBack() {
        #expect(FirebaseConfigurationStatus.detect(plistURL: nil, bundleIdentifier: "x") == .missing)
        #expect(!FirebaseConfigurationStatus.missing.isConfigured)
    }

    @Test func testBundleHasNoPlist() {
        // The package's own bundles never contain GoogleService-Info.plist.
        #expect(!FirebaseConfigurationStatus.detect(in: .main).isConfigured)
    }

    @Test func unreadableFileIsInvalid() {
        let url = URL(fileURLWithPath: "/nonexistent/GoogleService-Info.plist")
        guard case .invalid = FirebaseConfigurationStatus.detect(plistURL: url, bundleIdentifier: nil) else {
            Issue.record("Expected invalid")
            return
        }
    }

    @Test func validPlistIsConfigured() throws {
        let status = FirebaseConfigurationStatus.detect(plistData: try plist(valid), bundleIdentifier: "com.usepinger.notifier")
        #expect(status == .configured(FirebasePlistInfo(
            googleAppID: "1:1234567890:ios:abcdef",
            projectID: "usepinger-test",
            bundleID: "com.usepinger.notifier",
            gcmSenderID: "1234567890"
        )))
        #expect(status.isConfigured)
    }

    @Test func missingKeysAreInvalid() throws {
        var values = valid
        values["API_KEY"] = ""
        values.removeValue(forKey: "GOOGLE_APP_ID")
        let status = FirebaseConfigurationStatus.detect(plistData: try plist(values), bundleIdentifier: nil)
        guard case .invalid(let reason) = status else {
            Issue.record("Expected invalid, got \(status)")
            return
        }
        #expect(reason.contains("GOOGLE_APP_ID"))
        #expect(reason.contains("API_KEY"))
    }

    @Test func placeholderValuesAreInvalid() throws {
        var values = valid
        values["API_KEY"] = "REPLACE_WITH_API_KEY"
        let status = FirebaseConfigurationStatus.detect(plistData: try plist(values), bundleIdentifier: nil)
        #expect(status == .invalid(reason: "GoogleService-Info.plist still has the example placeholder values."))
    }

    @Test func wrongBundleIDIsInvalid() throws {
        let status = FirebaseConfigurationStatus.detect(
            plistData: try plist(valid),
            bundleIdentifier: "com.usepinger.notifier.macos"
        )
        guard case .invalid(let reason) = status else {
            Issue.record("Expected invalid")
            return
        }
        #expect(reason.contains("com.usepinger.notifier.macos"))
    }

    @Test func garbageIsInvalid() {
        guard case .invalid = FirebaseConfigurationStatus.detect(plistData: Data("nope".utf8), bundleIdentifier: nil) else {
            Issue.record("Expected invalid")
            return
        }
    }

    @Test func committedExamplesAreDetectedAsPlaceholders() throws {
        // Targets/<platform>/Firebase/GoogleService-Info.example.plist must never count as configured.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for (platform, bundleID) in [("iOS", "com.usepinger.notifier"), ("macOS", "com.usepinger.notifier.macos")] {
            let url = root.appending(path: "Targets/\(platform)/Firebase/GoogleService-Info.example.plist")
            let status = FirebaseConfigurationStatus.detect(plistURL: url, bundleIdentifier: bundleID)
            #expect(status == .invalid(reason: "GoogleService-Info.plist still has the example placeholder values."),
                    "\(platform): \(status)")
        }
    }
}

/// A thread-safe counter for mock handlers.
final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
    var value: Int { lock.withLock { count } }
}
