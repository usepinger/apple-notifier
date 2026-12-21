import PingerNotifierCore
import SwiftUI
import UIKit

/// Shows a Login Code the user enters at usepinger.com/activate.
struct LoginView: View {
    let viewModel: ActivationViewModel
    @State private var didCopy = false

    private static let fallbackActivateURL = URL(string: "https://usepinger.com/activate")!

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(AppCopy.Login.intro)
                        .font(.body)
                        .foregroundStyle(.secondary)

                    content
                }
                .padding(24)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(AppCopy.Login.title)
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
                ProgressView()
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

            VStack(spacing: 12) {
                Text(AppCopy.Login.codeLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(code.userCodeFormatted)
                    .font(.system(size: 48, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityLabel(spelledOut(code.userCode))

                Button {
                    UIPasteboard.general.string = code.userCode
                    didCopy = true
                } label: {
                    Label(
                        didCopy ? AppCopy.Login.copied : AppCopy.Login.copy,
                        systemImage: didCopy ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(AppCopy.Login.expiresIn(
                        LoginCodeSession.formatCountdown(seconds: code.secondsRemaining(at: context.date))
                    ))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 16))

            HStack(spacing: 12) {
                ProgressView()
                Text(AppCopy.Login.waiting)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button(AppCopy.Login.newCode) {
                didCopy = false
                viewModel.refreshCode()
            }
            .buttonStyle(.borderless)
        }
        .onChange(of: code.userCode) { didCopy = false }
    }

    private func steps(_ code: LoginCodeSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            step(1) {
                HStack(spacing: 4) {
                    Text(AppCopy.Login.stepOne)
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

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private func message(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .foregroundStyle(.secondary)
    }

    /// Reads the code one character at a time for VoiceOver.
    private func spelledOut(_ code: String) -> String {
        "\(AppCopy.Login.codeLabel) " + code.map(String.init).joined(separator: " ")
    }
}

#if DEBUG
#Preview("Idle") {
    LoginView(viewModel: .preview())
}
#endif
