import Foundation

// MARK: - Firestore location

/// Where the website keeps devices. Mirrors `shared/firestore.json` and `src/lib/devices.ts` in
/// the usepinger.com repo.
public enum PingerFirestore {
    /// Pinger's named Firestore Enterprise database. It is **not** `(default)`, so every client
    /// must pass this ID (`Firestore.firestore(database:)`).
    public static let databaseID = "pinger"
    /// `devices/{docId}`: one document per monitored device, read-only to this app.
    public static let devicesCollection = "devices"
    /// Field the owner query filters on (`where ownerId == uid`, as `firestore.rules` requires).
    public static let ownerField = "ownerId"
}

// MARK: - Timestamps

/// A value that can be read as a `Date`. `Date` conforms here; the app target makes Firestore's
/// `Timestamp` conform, so decoding works without Firebase in this package.
public protocol DeviceTimestampConvertible {
    var deviceTimestampDate: Date { get }
}

extension Date: DeviceTimestampConvertible {
    public var deviceTimestampDate: Date { self }
}

// MARK: - Status

/// `devices/{docId}.status`: `pending` (no ping yet), `up`, or `down`.
/// Anything else reads as `pending`, like `asStatus` on the website.
public enum MonitoredDeviceStatus: String, Codable, Sendable, CaseIterable {
    case pending
    case up
    case down

    public init(storedValue: Any?) {
        switch storedValue as? String {
        case "up": self = .up
        case "down": self = .down
        default: self = .pending
        }
    }

    /// The website's badge text: Up, Down, or Pending.
    public var label: String {
        switch self {
        case .up: return "Up"
        case .down: return "Down"
        case .pending: return "Pending"
        }
    }

    public var symbolName: String {
        switch self {
        case .up: return "checkmark.circle.fill"
        case .down: return "exclamationmark.triangle.fill"
        case .pending: return "clock"
        }
    }
}

// MARK: - Notification state

/// `devices/{docId}.notificationState`. Shown as On / Paused / Off; the stored value for Off is
/// `stopped`. Changed only on usepinger.com, never in this app.
public enum DeviceNotificationState: String, Codable, Sendable, CaseIterable {
    case on
    case paused
    case stopped

    /// Mirrors `resolveNotificationState` on the website: a valid `notificationState` wins;
    /// otherwise the legacy boolean `paused == true` reads as Off (`stopped`), else On.
    public static func resolve(notificationState: Any?, paused: Any?) -> DeviceNotificationState {
        if let raw = notificationState as? String, let state = DeviceNotificationState(rawValue: raw) {
            return state
        }
        return (paused as? Bool) == true ? .stopped : .on
    }

    /// On, Paused, or Off.
    public var label: String {
        switch self {
        case .on: return "On"
        case .paused: return "Paused"
        case .stopped: return "Off"
        }
    }

    /// One line explaining Paused or Off, matching the website's notification state control.
    public var explanation: String? {
        switch self {
        case .on: return nil
        case .paused: return "Notifications will resume automatically when the device comes back up."
        case .stopped: return "Notifications are off until you turn them back on at usepinger.com."
        }
    }
}

// MARK: - MonitoredDevice

/// A device the signed-in user monitors: a Pinger client that sends pings on a timer. This app
/// is a notifier; it only reads these documents and never writes them.
public struct MonitoredDevice: Identifiable, Sendable, Equatable, Hashable {
    /// The permanent Firestore document ID (`devices/{docId}`). Push payloads call this `deviceId`.
    public let documentID: String
    /// The rotatable Device ID the Pinger client sends with each ping. Shown as plain text.
    public let deviceID: String
    public let name: String
    public let status: MonitoredDeviceStatus
    public let notificationState: DeviceNotificationState
    public let lastPingAt: Date?
    public let statusChangedAt: Date?
    /// When the current up stretch began. Written by the backend; may be missing on older devices.
    public let upSince: Date?
    public let createdAt: Date?
    /// When paused notifications switched back to On after the device came back up, if that's
    /// the latest activity note.
    public let notificationsAutoResumedAt: Date?

    public var id: String { documentID }

    public static let unnamedDeviceName = "Unnamed device"

    public init(
        documentID: String,
        deviceID: String,
        name: String,
        status: MonitoredDeviceStatus,
        notificationState: DeviceNotificationState = .on,
        lastPingAt: Date? = nil,
        statusChangedAt: Date? = nil,
        upSince: Date? = nil,
        createdAt: Date? = nil,
        notificationsAutoResumedAt: Date? = nil
    ) {
        self.documentID = documentID
        self.deviceID = deviceID
        self.name = name
        self.status = status
        self.notificationState = notificationState
        self.lastPingAt = lastPingAt
        self.statusChangedAt = statusChangedAt
        self.upSince = upSince
        self.createdAt = createdAt
        self.notificationsAutoResumedAt = notificationsAutoResumedAt
    }

    /// Decodes a `devices/{docId}` document's fields, with the same fallbacks as `toDevice` on the
    /// website. Timestamps may be `Date` or any ``DeviceTimestampConvertible`` (Firestore `Timestamp`).
    public init(documentID: String, fields: [String: Any]) {
        func date(_ key: String) -> Date? { Self.date(fields[key]) }
        let activity = fields["lastActivity"] as? [String: Any]
        let autoResumedAt = (activity?["type"] as? String) == "notifications_auto_resumed"
            ? Self.date(activity?["at"]) : nil

        self.init(
            documentID: documentID,
            deviceID: fields["deviceId"] as? String ?? "",
            name: (fields["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Self.unnamedDeviceName,
            status: MonitoredDeviceStatus(storedValue: fields["status"]),
            notificationState: .resolve(notificationState: fields["notificationState"], paused: fields["paused"]),
            lastPingAt: date("lastPingAt"),
            statusChangedAt: date("statusChangedAt"),
            upSince: date("upSince"),
            createdAt: date("createdAt"),
            notificationsAutoResumedAt: autoResumedAt
        )
    }

    private static func date(_ value: Any?) -> Date? {
        guard let date = (value as? any DeviceTimestampConvertible)?.deviceTimestampDate,
              date.timeIntervalSince1970.isFinite
        else { return nil }
        return date
    }

    /// Newest first by `createdAt`, like the website's `orderBy("createdAt", "desc")`. Devices
    /// without `createdAt` go last, by name. Sorting here means the query needs no composite index.
    public static func sorted(_ devices: [MonitoredDevice]) -> [MonitoredDevice] {
        devices.sorted { a, b in
            switch (a.createdAt, b.createdAt) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                let order = a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.documentID < b.documentID : order == .orderedAscending
            }
        }
    }

    // MARK: Down and Uptime

    /// When a down device last pinged, or `nil` unless it is down and has pinged. The website
    /// shows the time since then as "Down" (`downSince` in src/lib/duration.ts).
    public var downSince: Date? {
        status == .down ? lastPingAt : nil
    }

    /// When an up device's current up stretch began, or `nil` unless it is up. Reads `upSince`,
    /// then `statusChangedAt`, `createdAt`, and `lastPingAt` (`uptimeSince` on the website).
    public var uptimeSince: Date? {
        guard status == .up else { return nil }
        return upSince ?? statusChangedAt ?? createdAt ?? lastPingAt
    }

    /// "12 minutes", "1 hour 5 minutes", … or `nil` when the device isn't down.
    public func downDurationLabel(now: Date = Date()) -> String? {
        downSince.map { DurationFormatting.durationWords(now.timeIntervalSince($0)) }
    }

    /// "3 days 4 hours 12 minutes", … or `nil` when the device isn't up.
    public func uptimeLabel(now: Date = Date()) -> String? {
        uptimeSince.map { DurationFormatting.uptimeWords(from: $0, to: now) }
    }

    /// Last ping as a medium date and short time (the website's `formatLocalTime`), or `nil`.
    public func formattedLastPing(locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        lastPingAt.map { DurationFormatting.localTime($0, locale: locale, timeZone: timeZone) }
    }
}

// MARK: - Duration formatting

/// Ports of `formatDurationWords` and `formatUptimeParts` from src/lib/duration.ts.
/// Both round down and treat negative or invalid input (clock skew) as zero.
public enum DurationFormatting {
    public static let lessThanAMinute = "less than a minute"

    private static func unit(_ count: Int, _ singular: String) -> String {
        "\(count) \(singular)\(count == 1 ? "" : "s")"
    }

    /// The Down time: the two largest units, zero units left out. "less than a minute",
    /// "1 minute", "1 hour 5 minutes", "2 days 3 hours", "3 days".
    public static func durationWords(_ seconds: TimeInterval) -> String {
        let totalMinutes = seconds.isFinite ? Int(max(0, seconds) / 60) : 0
        if totalMinutes < 1 { return lessThanAMinute }
        let totalHours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if totalHours < 1 { return unit(minutes, "minute") }
        let days = totalHours / 24
        let hours = totalHours % 24
        if days < 1 {
            return minutes > 0 ? "\(unit(hours, "hour")) \(unit(minutes, "minute"))" : unit(hours, "hour")
        }
        return hours > 0 ? "\(unit(days, "day")) \(unit(hours, "hour"))" : unit(days, "day")
    }

    /// The Uptime as every non-zero unit from years down to minutes, e.g.
    /// ["1 year", "2 months", "3 days", "4 hours", "5 minutes"]. Years and months are calendar
    /// units in UTC (Jan 31 + 1 month is Feb 28/29); days, hours, and minutes are fixed lengths.
    public static func uptimeParts(from start: Date, to end: Date) -> [String] {
        let startS = start.timeIntervalSince1970
        let endS = end.timeIntervalSince1970
        guard startS.isFinite, endS.isFinite, endS - startS >= 60 else { return [lessThanAMinute] }

        let startParts = utcCalendar.dateComponents([.year, .month], from: start)
        let endParts = utcCalendar.dateComponents([.year, .month], from: end)
        var totalMonths = (endParts.year! - startParts.year!) * 12 + (endParts.month! - startParts.month!)
        while totalMonths > 0 && addCalendarMonths(start, totalMonths) > end { totalMonths -= 1 }
        totalMonths = max(0, totalMonths)

        var rest = end.timeIntervalSince(addCalendarMonths(start, totalMonths))
        let days = Int(rest / 86_400)
        rest -= Double(days) * 86_400
        let hours = Int(rest / 3_600)
        rest -= Double(hours) * 3_600
        let minutes = Int(rest / 60)

        var parts: [String] = []
        let years = totalMonths / 12
        let months = totalMonths % 12
        if years > 0 { parts.append(unit(years, "year")) }
        if months > 0 { parts.append(unit(months, "month")) }
        if days > 0 { parts.append(unit(days, "day")) }
        if hours > 0 { parts.append(unit(hours, "hour")) }
        if minutes > 0 { parts.append(unit(minutes, "minute")) }
        return parts.isEmpty ? [lessThanAMinute] : parts
    }

    /// ``uptimeParts(from:to:)`` joined with spaces.
    public static func uptimeWords(from start: Date, to end: Date) -> String {
        uptimeParts(from: start, to: end).joined(separator: " ")
    }

    /// Medium date and short time, e.g. `Dec 29, 2026 at 4:20 PM`.
    public static func localTime(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.locale = locale
        style.timeZone = timeZone
        return date.formatted(style)
    }

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// `start` moved forward by whole calendar months in UTC, day of month clamped to the target
    /// month's last day, time of day kept.
    static func addCalendarMonths(_ start: Date, _ months: Int) -> Date {
        let calendar = utcCalendar
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        let startOfDay = calendar.startOfDay(for: start)
        let timeOfDay = start.timeIntervalSince(startOfDay)
        let monthIndex = (parts.month! - 1) + months
        let year = parts.year! + Int((Double(monthIndex) / 12).rounded(.down))
        let month = ((monthIndex % 12) + 12) % 12 + 1
        let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let lastDay = calendar.range(of: .day, in: .month, for: firstOfMonth)!.count
        let day = calendar.date(from: DateComponents(year: year, month: month, day: min(parts.day!, lastDay)))!
        return day.addingTimeInterval(timeOfDay)
    }
}
