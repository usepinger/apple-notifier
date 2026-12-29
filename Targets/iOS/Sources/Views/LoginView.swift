import PingerNotifierCore
import PingerNotifierUI
import SwiftUI
import UIKit

/// Shows a Login Code the user enters at usepinger.com/activate, or opens the QR code
/// scanner (iOS only) to log in with the code shown on usepinger.com.
struct LoginView: View {
    let viewModel: ActivationViewModel
    /// Builds the view model for one QR code scanner session.
    let makeQRLogin: @MainActor () -> QRLoginViewModel

    @State private var qrLogin: QRLoginViewModel?

    private var deviceNoun: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text(AppCopy.Login.intro(deviceNoun: deviceNoun))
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
        // A full-screen cover also triggers onDisappear here, so this must not close the
        // scanner. No Login Code is in progress while the scanner is open.
        .onDisappear { viewModel.cancelPolling() }
        .fullScreenCover(isPresented: isScanning) {
            if let qrLogin {
                QRLoginScannerView(qrLogin: qrLogin) { self.qrLogin = nil }
            }
        }
    }

    private var isScanning: Binding<Bool> {
        Binding(
            get: { qrLogin != nil },
            set: { if !$0 { qrLogin = nil } }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle:
            primaryButton(AppCopy.Login.logIn) { viewModel.startLogin() }
            qrLoginOption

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
            qrLoginOption

        case .error(let text):
            message(text, systemImage: "exclamationmark.triangle")
            primaryButton(AppCopy.Login.tryAgain) { viewModel.startLogin() }
            qrLoginOption
        }
    }

    // MARK: QR code

    /// "or" and the Log in with QR code button, shown whenever no Login Code is in progress.
    private var qrLoginOption: some View {
        VStack(spacing: 24) {
            HStack(spacing: 12) {
                VStack { Divider() }
                Text(AppCopy.QRLogin.divider)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                VStack { Divider() }
            }
            .accessibilityHidden(true)

            Button {
                qrLogin = makeQRLogin()
            } label: {
                Label(AppCopy.QRLogin.button, systemImage: "qrcode.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    // MARK: Waiting

    private func waiting(_ code: LoginCodeSession) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            steps(code)

            LoginCodeCard(code: code) { userCode in
                UIPasteboard.general.string = userCode
            }

            HStack(spacing: 12) {
                ProgressView()
                Text(AppCopy.Login.waiting)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button(AppCopy.Login.newCode) { viewModel.refreshCode() }
                .buttonStyle(.borderless)
        }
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
}

#if DEBUG
#Preview("Idle") {
    let activation = ActivationViewModel.preview()
    LoginView(viewModel: activation) {
        QRLoginViewModel(redeemer: PreviewQRLoginRedeemer(), activation: activation)
    }
}
#endif
