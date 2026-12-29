import Foundation
import PingerNotifierCore
import PingerNotifierUI
import Testing
@testable import UsePingeriOS

/// An offline API client that also redeems QR codes, like `URLSessionPingerAPIClient`.
private struct StubQRAPIClient: PingerAPIClientProtocol, QRLoginRedeeming {
    let result: Result<ApprovedLogin, QRLoginError>

    func mintLoginCode(platform: NotifierPlatform) async throws -> LoginCodeSession {
        try await PreviewPingerAPIClient().mintLoginCode(platform: platform)
    }

    func activationStatus(pollToken: String) async throws -> ActivationStatus { .pending }

    func redeemQRLogin(token: String) async throws -> ApprovedLogin { try result.get() }
}

@MainActor
@Suite("UsePingeriOS QR code login")
struct QRLoginWiringTests {
    let payload = "pinger-login:v1:" + String(repeating: "Q", count: 43)

    func makeDefaults() -> (UserDefaults, String) {
        let suite = "QRLoginWiringTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func cameraUsageDescriptionIsInIOSInfoPlist() {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String
        #expect(text == AppCopy.QRLogin.cameraUsage)
        #expect(text == "Pinger uses the camera to scan the QR code shown on usepinger.com so you can log in.")
    }

    @Test func defaultRedeemerUsesTheLogInAPIHost() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = AppEnvironment(defaults: defaults)
        let client = environment.qrLoginRedeemer as? URLSessionPingerAPIClient
        #expect(client?.baseURL.absoluteString == "https://api.usepinger.com/v1")
    }

    @Test func redeemerFollowsTheInjectedAPIClient() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let custom = URLSessionPingerAPIClient(baseURL: URL(string: "https://staging.example.com/v1")!)
        let environment = AppEnvironment(apiClient: custom, defaults: defaults)
        let client = environment.qrLoginRedeemer as? URLSessionPingerAPIClient
        #expect(client?.baseURL == custom.baseURL)
    }

    @Test func qrLoginSignsInThroughActivation() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let login = ApprovedLogin(customToken: "custom-1", uid: "user-qr")
        let environment = AppEnvironment(apiClient: StubQRAPIClient(result: .success(login)), defaults: defaults)
        let qrLogin = environment.makeQRLogin()

        qrLogin.handleScan(payload)
        for _ in 0..<300 where qrLogin.state != .signedIn {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(qrLogin.state == .signedIn)
        #expect(environment.activation.isSignedIn)
        #expect(environment.activation.session?.uid == "user-qr")
        #expect(environment.activation.session?.platform == .ios)
        #expect(UserDefaultsNotifierSessionStore(defaults: defaults).loadSession()?.uid == "user-qr")
        // The device list follows the new session, as after a Login Code.
        for _ in 0..<100 where environment.deviceList.ownerID != "user-qr" {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(environment.deviceList.ownerID == "user-qr")
    }

    @Test func usedCodeKeepsScanningSignedOut() async {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let environment = AppEnvironment(apiClient: StubQRAPIClient(result: .failure(.used)), defaults: defaults)
        let qrLogin = environment.makeQRLogin()

        qrLogin.handleScan(payload)
        for _ in 0..<300 where qrLogin.message == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(qrLogin.state == .scanning)
        #expect(qrLogin.message == "This QR code has already been used. Scan the new code.")
        #expect(!environment.activation.isSignedIn)
    }

    @Test func qrCopyUsesProductTerms() {
        let banned = ["alert", "device code", "device name", "device id", "api key", "stop"]
        for text in AppCopy.QRLogin.all {
            for phrase in banned {
                #expect(!text.lowercased().contains(phrase), "\"\(text)\" contains \"\(phrase)\"")
            }
        }
        #expect(AppCopy.all.contains(AppCopy.QRLogin.button))
        #expect(AppCopy.QRLogin.button == "Log in with QR code")
        #expect(AppCopy.QRLogin.cameraDeniedBody.contains("Login Code"))
        #expect(AppCopy.QRLogin.openSettings == "Open Settings")
    }

    @Test func notifierAppsLinkHasNoTrailingSlash() {
        #expect(AppCopy.notifierAppsURL.absoluteString == "https://usepinger.com/notifier-apps")
    }

    @Test func cameraAccessIsUnavailableInTheSimulator() async {
        #if targetEnvironment(simulator)
        #expect(await CameraAccess.resolve() == .unavailable)
        #endif
    }
}
