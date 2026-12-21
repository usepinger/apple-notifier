import PingerNotifierCore
import SwiftUI

/// The signed-in screen: account, notification permission, push registration, and recent alerts.
struct NotificationStatusView: View {
    let activation: ActivationViewModel
    let permissions: NotificationPermissionManager
    let registration: NotificationRegistrationStore

    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                accountSection
                notificationsSection
                alertsSection
                aboutSection

                Section {
                    Button(AppCopy.Status.signOut, role: .destructive) {
                        Task { await activation.signOut() }
                    }
                }
            }
            .navigationTitle(AppCopy.Status.title)
        }
    }

    // MARK: Sections

    private var accountSection: some View {
        Section(AppCopy.Status.accountSection) {
            LabeledContent(AppCopy.Status.signedIn) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if let session = activation.session {
                LabeledContent(AppCopy.Status.userID, value: session.uid)
                    .textSelection(.enabled)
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
        switch registration.status {
        case .notRegistered: return AppCopy.Status.pushNotRegistered
        case .registered: return AppCopy.Status.pushRegistered
        case .uploaded: return AppCopy.Status.pushUploaded
        case .failed: return AppCopy.Status.pushFailed
        }
    }

    private var alertsSection: some View {
        Section {
            if registration.recentAlerts.isEmpty {
                ContentUnavailableView(
                    AppCopy.Status.noAlertsTitle,
                    systemImage: "bell.slash",
                    description: Text(AppCopy.Status.noAlertsBody)
                )
            } else {
                ForEach(registration.recentAlerts) { alert in
                    AlertRow(alert: alert)
                }
            }
        } header: {
            HStack {
                Text(AppCopy.Status.recentAlertsSection)
                Spacer()
                if !registration.recentAlerts.isEmpty {
                    Button(AppCopy.Status.clearAlerts) { registration.clearRecentAlerts() }
                        .font(.footnote)
                        .textCase(nil)
                }
            }
        }
    }

    private var aboutSection: some View {
        Section(AppCopy.Status.aboutSection) {
            Text(AppCopy.Status.aboutNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Link(AppCopy.Status.website, destination: AppCopy.websiteURL)
        }
    }
}

private struct AlertRow: View {
    let alert: PingerAlert

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: alert.status.symbolName)
                .foregroundStyle(color)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(alert.title).font(.headline)
                if !alert.body.isEmpty {
                    Text(alert.body).font(.subheadline).foregroundStyle(.secondary)
                }
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("\(alert.subtitle) · \(alert.relativeReceivedAt(relativeTo: context.date))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch alert.status {
        case .down: return .red
        case .up: return .green
        case .unknown: return .accentColor
        }
    }
}

#if DEBUG
#Preview("Signed in") {
    let store = InMemoryNotifierSessionStore(
        session: NotifierSession(uid: "preview-user", platform: .ios, signedInAt: .now)
    )
    let registration = NotificationRegistrationStore(storage: store)
    registration.record(PingerAlert(
        id: "1", title: "NAS is down", body: "No ping for 10 minutes.",
        deviceName: "NAS", status: .down, receivedAt: .now.addingTimeInterval(-120)
    ))
    return NotificationStatusView(
        activation: .preview(store: store),
        permissions: NotificationPermissionManager(),
        registration: registration
    )
}
#endif
