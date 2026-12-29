import PingerNotifierCore
import PingerNotifierUI
import SwiftUI
import UIKit

/// Full-screen QR code scanner for QR code login. iOS only.
///
/// The camera fills the screen. The panel at the bottom has a fixed layout: the status line
/// reserves its lines and the Try Again row keeps its height when hidden, so messages never
/// move or resize anything.
struct QRLoginScannerView: View {
    let qrLogin: QRLoginViewModel
    let onClose: () -> Void

    @State private var camera: CameraAccess = .checking

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch camera {
            case .checking:
                EmptyView()
            case .authorized:
                scanner
            case .denied:
                cameraProblem(
                    title: AppCopy.QRLogin.cameraDeniedTitle,
                    body: AppCopy.QRLogin.cameraDeniedBody,
                    systemImage: "camera.fill",
                    showsSettings: true
                )
            case .unavailable:
                cameraProblem(
                    title: AppCopy.QRLogin.noCameraTitle,
                    body: AppCopy.QRLogin.noCameraBody,
                    systemImage: "video.slash",
                    showsSettings: false
                )
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .environment(\.colorScheme, .dark)
        .task { camera = await CameraAccess.resolve() }
        .onChange(of: qrLogin.state) { _, state in
            if state == .signedIn {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onClose()
            }
        }
        .onChange(of: qrLogin.messageCount) {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        .onDisappear { qrLogin.cancel() }
    }

    // MARK: Scanner

    private var scanner: some View {
        ZStack {
            QRCodeCameraView(
                isRunning: qrLogin.state != .signedIn,
                onCode: { qrLogin.handleScan($0) },
                onUnavailable: { camera = .unavailable }
            )
            .ignoresSafeArea()
            .accessibilityHidden(true)

            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(.white.opacity(0.9), lineWidth: 3)
                .frame(width: 240, height: 240)
                .accessibilityHidden(true)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { panel }
    }

    private var panel: some View {
        VStack(spacing: 16) {
            Text(AppCopy.QRLogin.instructions)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Link(AppCopy.QRLogin.websiteLink, destination: AppCopy.notifierAppsURL)
                .font(.subheadline.weight(.semibold))

            status

            HStack(spacing: 12) {
                Button(AppCopy.QRLogin.scanAgain) { qrLogin.scanAgain() }
                    .buttonStyle(.bordered)
                Button(AppCopy.QRLogin.tryAgain) { qrLogin.retry() }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            // Always laid out so showing it never moves anything.
            .opacity(qrLogin.state == .failed ? 1 : 0)
            .disabled(qrLogin.state != .failed)
            .accessibilityHidden(qrLogin.state != .failed)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.75))
    }

    /// One fixed-height line area: the spinner while logging in, otherwise the latest message.
    private var status: some View {
        ZStack {
            Text(qrLogin.state == .redeeming ? "" : (qrLogin.message ?? ""))
                .font(.footnote.weight(.medium))
                .multilineTextAlignment(.center)
                .lineLimit(3, reservesSpace: true)
                .foregroundStyle(qrLogin.state == .failed ? .orange : .white)

            HStack(spacing: 8) {
                ProgressView()
                Text(AppCopy.QRLogin.signingIn).font(.footnote.weight(.medium))
            }
            .opacity(qrLogin.state == .redeeming ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Camera problems

    private func cameraProblem(title: String, body: String, systemImage: String, showsSettings: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(body)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if showsSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                Button(AppCopy.QRLogin.openSettings) { UIApplication.shared.open(url) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(maxWidth: 420)
    }

    // MARK: Top bar

    private var topBar: some View {
        ZStack {
            Text(AppCopy.QRLogin.title)
                .font(.headline)
            HStack {
                Button(AppCopy.QRLogin.cancel) {
                    qrLogin.cancel()
                    onClose()
                }
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.black.opacity(0.75))
    }
}
