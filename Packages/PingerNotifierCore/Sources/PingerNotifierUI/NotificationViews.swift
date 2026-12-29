import PingerNotifierCore
import SwiftUI

/// One received notification: status icon, title, body, device, and relative time.
public struct NotificationRow: View {
    public let notification: PingerNotification

    public init(notification: PingerNotification) {
        self.notification = notification
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: notification.status.symbolName)
                .foregroundStyle(notification.status.tint)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(notification.title).font(.headline)
                if !notification.body.isEmpty {
                    Text(notification.body).font(.subheadline).foregroundStyle(.secondary)
                }
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("\(notification.subtitle) · \(notification.relativeReceivedAt(relativeTo: context.date))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

extension PingerNotificationStatus {
    /// Icon color for the status.
    public var tint: Color {
        switch self {
        case .down: return .red
        case .up: return .green
        case .test, .unknown: return .accentColor
        }
    }
}

/// A list section of recent notifications with a Clear button, or an empty state.
public struct RecentNotificationsSection: View {
    public let notifications: [PingerNotification]
    public let onClear: () -> Void

    public init(notifications: [PingerNotification], onClear: @escaping () -> Void) {
        self.notifications = notifications
        self.onClear = onClear
    }

    public var body: some View {
        Section {
            if notifications.isEmpty {
                ContentUnavailableView(
                    AppCopy.Status.noNotificationsTitle,
                    systemImage: "bell.slash",
                    description: Text(AppCopy.Status.noNotificationsBody)
                )
            } else {
                ForEach(notifications) { notification in
                    NotificationRow(notification: notification)
                }
            }
        } header: {
            HStack {
                Text(AppCopy.Status.recentNotificationsSection)
                Spacer()
                if !notifications.isEmpty {
                    Button(AppCopy.Status.clearNotifications, action: onClear)
                        .font(.footnote)
                        .textCase(nil)
                        .accessibilityLabel(AppCopy.Status.clearNotificationsAccessibility)
                }
            }
        }
    }
}

/// The About section: what the app is, and a link to the dashboard on usepinger.com.
/// `Link` opens in the default browser.
public struct AboutSection: View {
    public init() {}

    public var body: some View {
        Section(AppCopy.Status.aboutSection) {
            Text(AppCopy.Status.aboutNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
            #if !os(tvOS)
            // tvOS has no browser; the note above already names usepinger.com.
            Link(AppCopy.Status.website, destination: AppCopy.websiteURL)
            #endif
        }
    }
}
