import PingerNotifierCore
import SwiftUI

/// The read-only device list as `List`/`Form` sections: one section per monitored device, or an
/// empty state. Nothing here edits a device; management happens on usepinger.com.
public struct DeviceListSections: View {
    public let viewModel: DeviceListViewModel

    public init(viewModel: DeviceListViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        switch viewModel.state {
        case .loaded(let devices) where !devices.isEmpty:
            ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                Section {
                    DeviceRow(device: device)
                } header: {
                    if index == 0 { Text(AppCopy.Devices.sectionHeader) }
                } footer: {
                    if index == devices.count - 1 { footer }
                }
                .id(device.id)
            }

        case .loaded:
            Section {
                DeviceListEmptyState(
                    title: AppCopy.Devices.emptyTitle,
                    systemImage: "sensor",
                    message: AppCopy.Devices.emptyBody,
                    linkTitle: AppCopy.Devices.addOnWebsite
                )
            }

        case .loading:
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(AppCopy.Devices.loading).foregroundStyle(.secondary)
                }
            }

        case .notConfigured:
            Section {
                DeviceListEmptyState(
                    title: AppCopy.Devices.notConfiguredTitle,
                    systemImage: "icloud.slash",
                    message: AppCopy.Devices.notConfiguredBody,
                    linkTitle: AppCopy.Devices.manageOnWebsite
                )
            }

        case .signedOut:
            Section {
                Text(AppCopy.Devices.signedOutBody).foregroundStyle(.secondary)
            }

        case .failed(let message):
            Section {
                DeviceListEmptyState(
                    title: AppCopy.Devices.failedTitle,
                    systemImage: "exclamationmark.icloud",
                    message: message,
                    linkTitle: AppCopy.Devices.manageOnWebsite
                )
                Button(AppCopy.Devices.tryAgain) { viewModel.retry() }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppCopy.Devices.sectionFooter)
            #if !os(tvOS)
            Link(AppCopy.Devices.manageOnWebsite, destination: AppCopy.websiteURL)
            #endif
        }
    }
}

/// An explanation with a link to the dashboard (opens in the default browser).
public struct DeviceListEmptyState: View {
    let title: String
    let systemImage: String
    let message: String
    let linkTitle: String

    public init(title: String, systemImage: String, message: String, linkTitle: String) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.linkTitle = linkTitle
    }

    public var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            #if !os(tvOS)
            Link(linkTitle, destination: AppCopy.websiteURL)
            #endif
        }
        .accessibilityIdentifier("device-list-empty-state")
    }
}

/// One monitored device: name and status, last ping, Down or Uptime, Device ID in plain text,
/// and its notification state (On / Paused / Off). Read-only.
public struct DeviceRow: View {
    public let device: MonitoredDevice

    public init(device: MonitoredDevice) {
        self.device = device
    }

    public var body: some View {
        // Down and Uptime tick once a minute, like the website's cards.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(device.name)
                        .font(.headline)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    DeviceStatusBadge(status: device.status)
                }
                LabeledContent(AppCopy.Devices.lastPing, value: device.formattedLastPing() ?? AppCopy.Devices.noPingsYet)
                if let down = device.downDurationLabel(now: context.date) {
                    LabeledContent(AppCopy.Devices.down) {
                        Text(down).foregroundStyle(.red)
                    }
                }
                if let uptime = device.uptimeLabel(now: context.date) {
                    LabeledContent(AppCopy.Devices.uptime, value: uptime)
                }
                LabeledContent(AppCopy.Devices.deviceID) {
                    deviceIDText
                }
                LabeledContent(AppCopy.Devices.notifications) {
                    Text(device.notificationState.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(device.notificationState.tint)
                }
                if let note = notificationNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
        .accessibilityElement(children: .contain)
    }

    /// Plain text: never masked, no reveal or hide.
    @ViewBuilder
    private var deviceIDText: some View {
        let text = Text(device.deviceID).font(.body.monospaced())
        #if os(iOS) || os(macOS)
        text.textSelection(.enabled)
        #else
        text
        #endif
    }

    private var notificationNote: String? {
        if let explanation = device.notificationState.explanation { return explanation }
        if device.notificationState == .on, let at = device.notificationsAutoResumedAt {
            return AppCopy.Devices.autoResumed(at: DurationFormatting.localTime(at))
        }
        return nil
    }
}

/// Up / Down / Pending, colored like the website's badge.
public struct DeviceStatusBadge: View {
    public let status: MonitoredDeviceStatus

    public init(status: MonitoredDeviceStatus) {
        self.status = status
    }

    public var body: some View {
        Label(status.label, systemImage: status.symbolName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(status.tint)
            .accessibilityLabel("\(AppCopy.Devices.status): \(status.label)")
    }
}

extension MonitoredDeviceStatus {
    public var tint: Color {
        switch self {
        case .up: return .green
        case .down: return .red
        case .pending: return .secondary
        }
    }
}

extension DeviceNotificationState {
    /// On green, Paused orange, Off red, like the website's control.
    public var tint: Color {
        switch self {
        case .on: return .green
        case .paused: return .orange
        case .stopped: return .red
        }
    }
}
