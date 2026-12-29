import PingerNotifierCore
import SwiftUI

/// The Login Code, a live countdown, and an optional Copy button.
///
/// Copying is platform-specific (UIPasteboard, NSPasteboard), so the target passes `onCopy`.
/// Pass `nil` on platforms without a pasteboard (watchOS, tvOS).
public struct LoginCodeCard: View {
    public let code: LoginCodeSession
    public let codeFont: Font
    public let onCopy: ((String) -> Void)?

    @State private var didCopy = false

    public init(
        code: LoginCodeSession,
        codeFont: Font = .system(size: 48, weight: .bold, design: .monospaced),
        onCopy: ((String) -> Void)? = nil
    ) {
        self.code = code
        self.codeFont = codeFont
        self.onCopy = onCopy
    }

    public var body: some View {
        VStack(spacing: 12) {
            Text(AppCopy.Login.codeLabel)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            codeText

            if let onCopy {
                Button {
                    onCopy(code.userCode)
                    didCopy = true
                } label: {
                    Label(
                        didCopy ? AppCopy.Login.copied : AppCopy.Login.copy,
                        systemImage: didCopy ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
            }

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
        .onChange(of: code.userCode) { didCopy = false }
    }

    @ViewBuilder
    private var codeText: some View {
        let text = Text(code.userCodeFormatted)
            .font(codeFont)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel(Self.spokenLabel(for: code.userCode))
        #if os(iOS) || os(macOS)
        text.textSelection(.enabled)
        #else
        text
        #endif
    }

    /// Reads the code one character at a time for VoiceOver.
    nonisolated public static func spokenLabel(for code: String) -> String {
        "\(AppCopy.Login.codeLabel) " + code.map(String.init).joined(separator: " ")
    }
}
