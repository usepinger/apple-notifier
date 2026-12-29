import PingerNotifierCore
import PingerNotifierUI
import SwiftUI

/// The signed-in screen: account, notification permission, push registration, and recent notifications.
struct NotificationStatusView: View {
    let activation: ActivationViewModel
    let permissions: NotificationPermissionManager
    let registration: NotificationRegistrationStore

    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            accountSection
            notificationsSection
            RecentNotificationsSection(
                notifications: registration.recentNotifications,
                onClear: { registration.clearRecentNotifications() }
            )
            AboutSection()

            Section {
                HStack {
                    Spacer()
                    Button(AppCopy.Status.signOut, role: .destructive) {
                        Task { await activation.signOut() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Sections

    private var accountSection: some View {
        Section(AppCopy.Status.accountSection) {
            LabeledContent(AppCopy.Status.signedIn) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if let session = activation.session {
                LabeledContent(AppCopy.Status.userID) {
                    Text(session.uid).textSelection(.enabled)
                }
                LabeledContent(AppCopy.Status.since) {
                    Text(session.signedInAt, format: .dateTime.month().day().year())
                }
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            LabeledContent(AppCopy.Status.permission, value: permissions.status.label)

            switch permissions.status {
            case .notDetermined:
                Button(AppCopy.Status.turnOn) {
                    Task { await permissions.requestAuthorization() }
                }
            case .denied:
                Button(AppCopy.Status.openSettings) {
                    if let url = permissions.settingsURL { openURL(url) }
                }
            case .unknown, .authorized, .provisional, .ephemeral:
                EmptyView()
            }

            LabeledContent(AppCopy.Status.pushRegistration, value: pushStatusLabel)
        } header: {
            Text(AppCopy.Status.notificationsSection)
        } footer: {
            if permissions.status == .denied {
                Text(AppCopy.Status.deniedHelp)
            } else if case .failed(let message) = registration.status {
                Text(message)
            } else if let error = permissions.lastError {
                Text(error)
            }
        }
    }

    private var pushStatusLabel: String {
        Self.pushStatusLabel(registration.status)
    }

    static func pushStatusLabel(_ status: NotificationRegistrationStore.Status) -> String {
        switch status {
        case .notRegistered: return AppCopy.Status.pushNotRegistered
        case .registered: return AppCopy.Status.pushRegistered
        case .uploaded: return AppCopy.Status.pushUploaded
        case .failed: return AppCopy.Status.pushFailed
        }
    }
}

#if DEBUG
#Preview("Signed in") {
    let store = InMemoryNotifierSessionStore(
        session: NotifierSession(uid: "preview-user", platform: .macos, signedInAt: .now)
    )
    let registration = NotificationRegistrationStore(storage: store)
    registration.record(PingerNotification(
        id: "1", title: "NAS is down", body: "No ping for 10 minutes.",
        deviceName: "NAS", status: .down, receivedAt: .now.addingTimeInterval(-120)
    ))
    return NotificationStatusView(
        activation: .preview(store: store),
        permissions: NotificationPermissionManager(),
        registration: registration
    )
    .frame(width: 520, height: 680)
}
#endif
