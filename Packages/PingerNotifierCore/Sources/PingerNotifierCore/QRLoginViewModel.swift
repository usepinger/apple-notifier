import Foundation
import Observation

/// Drives QR code login after the camera reads a code. Platform-neutral; only the iOS app
/// has a scanner and shows it.
///
/// 1. The scanner passes every decoded QR string to ``handleScan(_:)``.
/// 2. A Pinger login payload is redeemed (`POST /v1/qr-login/redeem`). Other text shows
///    "That's not a Pinger login code" (once per code, not on every camera frame) and
///    scanning continues.
/// 3. The custom token signs in through ``ActivationViewModel/completeLogin(_:)``, the same
///    path as a Login Code: Firebase Auth, saved session, FCM token upload.
///
/// Scans are ignored while a redeem is in flight. Invalid, used, and expired codes keep
/// scanning with a message; network failures offer Try Again.
@MainActor
@Observable
public final class QRLoginViewModel {
    public enum State: Equatable, Sendable {
        /// Looking for a code. ``message`` may explain why the last code didn't work.
        case scanning
        /// A Pinger code was scanned; redeeming and signing in.
        case redeeming
        /// The request failed in a way that retrying might fix. Offer ``retry()`` and ``scanAgain()``.
        case failed
        /// Signed in. Stop the camera and close the scanner.
        case signedIn
    }

    nonisolated public static let notPingerCodeMessage = "That's not a Pinger login code."

    public private(set) var state: State = .scanning
    /// Status text for the scanner screen, or `nil`.
    public private(set) var message: String?
    /// Goes up by one each time a scan produces a new message (for a haptic or a VoiceOver
    /// announcement). The same unrecognized code held in view counts once.
    public private(set) var messageCount = 0

    /// How long the same unrecognized code stays quiet before it can show its message again.
    public let debounceInterval: TimeInterval

    @ObservationIgnored private let redeemer: any QRLoginRedeeming
    @ObservationIgnored private let activation: ActivationViewModel
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingRetry: PendingRetry?
    /// Tokens the server already turned down (invalid, used, expired). The camera keeps seeing
    /// the old code until the website shows a new one, so these are skipped silently.
    @ObservationIgnored private var rejectedTokens: Set<String> = []
    @ObservationIgnored private var lastUnrecognized: (text: String, at: Date)?

    private enum PendingRetry {
        case redeem(token: String)
        case signIn(ApprovedLogin)
    }

    public init(
        redeemer: any QRLoginRedeeming,
        activation: ActivationViewModel,
        debounceInterval: TimeInterval = 2,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.redeemer = redeemer
        self.activation = activation
        self.debounceInterval = debounceInterval
        self.now = now
    }

    /// Whether the scanner should pass codes along. `false` while redeeming, after a failure,
    /// and once signed in.
    public var isAcceptingScans: Bool { state == .scanning }

    // MARK: Actions

    /// Handles one decoded QR string from the camera.
    public func handleScan(_ text: String) {
        guard state == .scanning else { return }

        guard let token = QRLoginPayload.token(from: text) else {
            let date = now()
            if let last = lastUnrecognized, last.text == text,
               date.timeIntervalSince(last.at) < debounceInterval {
                // Same code still in view: stay quiet, and keep it quiet while it stays.
                lastUnrecognized = (text, date)
                return
            }
            lastUnrecognized = (text, date)
            show(Self.notPingerCodeMessage)
            return
        }
        guard !rejectedTokens.contains(token) else { return }
        run(.redeem(token: token))
    }

    /// After a network failure: tries the same code again.
    public func retry() {
        guard state == .failed, let pendingRetry else { return }
        run(pendingRetry)
    }

    /// After a failure: goes back to scanning for a new code.
    public func scanAgain() {
        guard state == .failed else { return }
        pendingRetry = nil
        message = nil
        state = .scanning
    }

    /// Stops any redeem in progress (the scanner was closed).
    public func cancel() {
        task?.cancel()
        task = nil
        pendingRetry = nil
        if state != .signedIn {
            state = .scanning
            message = nil
        }
    }

    // MARK: Flow

    private func run(_ step: PendingRetry) {
        task?.cancel()
        pendingRetry = nil
        state = .redeeming
        message = nil
        task = Task { [weak self] in
            await self?.perform(step)
        }
    }

    private func perform(_ step: PendingRetry) async {
        let login: ApprovedLogin
        switch step {
        case .signIn(let approved):
            login = approved
        case .redeem(let token):
            do {
                login = try await redeemer.redeemQRLogin(token: token)
            } catch let error as QRLoginError {
                guard !Task.isCancelled else { return }
                if error.isRetryable {
                    fail(error.errorDescription, retry: .redeem(token: token))
                } else {
                    // Spent or unknown: keep scanning for the next code.
                    rejectedTokens.insert(token)
                    show(error.errorDescription)
                    state = .scanning
                }
                return
            } catch {
                guard !Task.isCancelled else { return }
                fail(QRLoginError.server(statusCode: nil).errorDescription, retry: .redeem(token: token))
                return
            }
        }
        guard !Task.isCancelled else { return }

        do {
            try await activation.completeLogin(login)
        } catch {
            guard !Task.isCancelled else { return }
            // The QR token is spent, but the custom token stays valid for a while, so retry
            // the sign-in itself.
            fail(ActivationViewModel.message(for: error), retry: .signIn(login))
            return
        }
        task = nil
        message = nil
        state = .signedIn
    }

    private func fail(_ text: String?, retry: PendingRetry) {
        pendingRetry = retry
        show(text)
        state = .failed
    }

    private func show(_ text: String?) {
        message = text
        messageCount += 1
    }
}
