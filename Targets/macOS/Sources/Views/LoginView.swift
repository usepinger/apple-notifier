import AppKit
import PingerNotifierCore
import PingerNotifierUI
import SwiftUI

/// Shows a Login Code the user enters at usepinger.com/activate.
struct LoginView: View {
    let viewModel: ActivationViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(AppCopy.Login.title)
                    .font(.largeTitle.weight(.bold))

                Text(AppCopy.Login.intro(deviceNoun: AppCopy.defaultDeviceNoun))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                content
            }
            .padding(32)
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onDisappear { viewModel.cancelPolling() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle:
            primaryButton(AppCopy.Login.logIn) { viewModel.startLogin() }

        case .minting:
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(AppCopy.Login.gettingCode)
            }
            .foregroundStyle(.secondary)

        case .waitingForApproval(let code):
            waiting(code)

        case .approved:
            Label(AppCopy.Login.signingIn, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)

        case .expired:
            message(AppCopy.Login.expired, systemImage: "clock.badge.exclamationmark")
            primaryButton(AppCopy.Login.newCode) { viewModel.refreshCode() }

        case .error(let text):
            message(text, systemImage: "exclamationmark.triangle")
            primaryButton(AppCopy.Login.tryAgain) { viewModel.startLogin() }
        }
    }

    // MARK: Waiting

    private func waiting(_ code: LoginCodeSession) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            steps(code)

            LoginCodeCard(code: code) { userCode in
                Self.copyToPasteboard(userCode)
            }

            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(AppCopy.Login.waiting)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button(AppCopy.Login.newCode) { viewModel.refreshCode() }
                .buttonStyle(.link)
        }
    }

    private func steps(_ code: LoginCodeSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            step(1) {
                HStack(spacing: 4) {
                    Text(AppCopy.Login.stepOne)
                    // Link opens in the default browser.
                    Link(code.activateURLDisplay, destination: code.activateURL)
                        .fontWeight(.semibold)
                }
            }
            step(2) { Text(AppCopy.Login.stepTwo) }
            step(3) { Text(AppCopy.Login.stepThree) }
        }
    }

    private func step<Content: View>(_ number: Int, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number).")
                .font(.body.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    // MARK: Pieces

    static func copyToPasteboard(_ text: String, pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
    }

    private func message(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .foregroundStyle(.secondary)
    }
}

#if DEBUG
#Preview("Idle") {
    LoginView(viewModel: .preview())
        .frame(width: 520, height: 680)
}
#endif
