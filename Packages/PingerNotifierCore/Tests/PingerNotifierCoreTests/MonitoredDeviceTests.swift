import Foundation
import Testing
@testable import PingerNotifierCore

/// Stands in for Firestore's `Timestamp`.
private struct FakeTimestamp: DeviceTimestampConvertible {
    let seconds: TimeInterval
    var deviceTimestampDate: Date { Date(timeIntervalSince1970: seconds) }
}

private func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

@Suite("MonitoredDevice decoding")
struct MonitoredDeviceDecodingTests {
    @Test func firestoreLocation() {
        #expect(PingerFirestore.databaseID == "pinger")
        #expect(PingerFirestore.devicesCollection == "devices")
        #expect(PingerFirestore.ownerField == "ownerId")
    }

    @Test func decodesWebsiteFields() {
        let fields: [String: Any] = [
            "ownerId": "user-1",
            "deviceId": "abc234defg56",
            "name": "NAS",
            "status": "up",
            "notificationState": "paused",
            "paused": true,
            "lastPingAt": FakeTimestamp(seconds: 1_800_000_300),
            "statusChangedAt": FakeTimestamp(seconds: 1_800_000_000),
            "upSince": Date(timeIntervalSince1970: 1_799_999_000),
            "createdAt": FakeTimestamp(seconds: 1_700_000_000),
            "lastActivity": ["type": "notifications_auto_resumed", "at": FakeTimestamp(seconds: 1_800_000_100)],
            "pingIntervalSeconds": 300,
        ]
        let device = MonitoredDevice(documentID: "doc-1", fields: fields)
        #expect(device.id == "doc-1")
        #expect(device.documentID == "doc-1")
        #expect(device.deviceID == "abc234defg56")
        #expect(device.name == "NAS")
        #expect(device.status == .up)
        // notificationState wins over the legacy boolean.
        #expect(device.notificationState == .paused)
        #expect(device.lastPingAt == Date(timeIntervalSince1970: 1_800_000_300))
        #expect(device.statusChangedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(device.upSince == Date(timeIntervalSince1970: 1_799_999_000))
        #expect(device.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(device.notificationsAutoResumedAt == Date(timeIntervalSince1970: 1_800_000_100))
    }

    @Test func fallbacksMatchWebsite() {
        let device = MonitoredDevice(documentID: "doc-2", fields: ["status": "weird", "lastPingAt": "not a date"])
        #expect(device.name == "Unnamed device")
        #expect(device.deviceID == "")
        #expect(device.status == .pending)
        #expect(device.notificationState == .on)
        #expect(device.lastPingAt == nil)
        #expect(device.notificationsAutoResumedAt == nil)
        #expect(MonitoredDevice(documentID: "d", fields: ["lastActivity": ["type": "other", "at": Date()]])
            .notificationsAutoResumedAt == nil)
    }

    @Test(arguments: [
        // (notificationState, paused, expected)
        ("on", false, DeviceNotificationState.on),
        ("paused", false, .paused),
        ("stopped", false, .stopped),
        ("stopped", true, .stopped),
        ("on", true, .on),
        ("", true, .stopped),
        ("bogus", false, .on),
    ])
    func resolvesNotificationState(stored: String, paused: Bool, expected: DeviceNotificationState) {
        var fields: [String: Any] = ["paused": paused]
        if !stored.isEmpty { fields["notificationState"] = stored }
        #expect(MonitoredDevice(documentID: "d", fields: fields).notificationState == expected)
    }

    @Test func legacyPausedBooleanReadsAsOff() {
        #expect(DeviceNotificationState.resolve(notificationState: nil, paused: true) == .stopped)
        #expect(DeviceNotificationState.resolve(notificationState: nil, paused: false) == .on)
        #expect(DeviceNotificationState.resolve(notificationState: nil, paused: nil) == .on)
        #expect(DeviceNotificationState.resolve(notificationState: nil, paused: "true") == .on)
        #expect(MonitoredDevice(documentID: "d", fields: ["paused": true]).notificationState.label == "Off")
    }

    @Test func labels() {
        #expect(DeviceNotificationState.on.label == "On")
        #expect(DeviceNotificationState.paused.label == "Paused")
        #expect(DeviceNotificationState.stopped.label == "Off")
        #expect(DeviceNotificationState.on.explanation == nil)
        #expect(DeviceNotificationState.paused.explanation?.contains("resume automatically") == true)
        #expect(DeviceNotificationState.stopped.explanation?.contains("usepinger.com") == true)
        #expect(MonitoredDeviceStatus.up.label == "Up")
        #expect(MonitoredDeviceStatus.down.label == "Down")
        #expect(MonitoredDeviceStatus.pending.label == "Pending")
        for text in DeviceNotificationState.allCases.flatMap({ [$0.label, $0.explanation ?? ""] })
            + MonitoredDeviceStatus.allCases.map(\.label) {
            #expect(!text.lowercased().contains("stop"))
            #expect(!text.lowercased().contains("alert"))
        }
    }

    @Test func sortsNewestFirstLikeTheWebsite() {
        let old = MonitoredDevice(documentID: "a", deviceID: "1", name: "Old", status: .up, createdAt: Date(timeIntervalSince1970: 1))
        let new = MonitoredDevice(documentID: "b", deviceID: "2", name: "New", status: .up, createdAt: Date(timeIntervalSince1970: 2))
        let undatedB = MonitoredDevice(documentID: "c", deviceID: "3", name: "beta", status: .up)
        let undatedA = MonitoredDevice(documentID: "d", deviceID: "4", name: "Alpha", status: .up)
        #expect(MonitoredDevice.sorted([undatedB, old, undatedA, new]).map(\.documentID) == ["b", "a", "d", "c"])
    }
}

@Suite("MonitoredDevice formatting")
struct MonitoredDeviceFormattingTests {
    let now = utc(2026, 12, 29, 12, 0)

    @Test func downDurationUsesLastPing() {
        let device = MonitoredDevice(
            documentID: "d", deviceID: "x", name: "NAS", status: .down,
            lastPingAt: now.addingTimeInterval(-(3_600 + 5 * 60 + 30)),
            statusChangedAt: now.addingTimeInterval(-60)
        )
        #expect(device.downSince == device.lastPingAt)
        #expect(device.downDurationLabel(now: now) == "1 hour 5 minutes")
        #expect(device.uptimeLabel(now: now) == nil)
    }

    @Test func downWithoutPingHasNoDuration() {
        let device = MonitoredDevice(documentID: "d", deviceID: "x", name: "NAS", status: .down)
        #expect(device.downDurationLabel(now: now) == nil)
    }

    @Test func uptimePrefersUpSinceThenStatusChangedAt() {
        let upSince = MonitoredDevice(
            documentID: "d", deviceID: "x", name: "NAS", status: .up,
            lastPingAt: now, statusChangedAt: utc(2026, 12, 1), upSince: utc(2026, 12, 28, 9, 30),
            createdAt: utc(2025, 1, 1)
        )
        #expect(upSince.uptimeLabel(now: now) == "1 day 2 hours 30 minutes")

        let statusChanged = MonitoredDevice(
            documentID: "d", deviceID: "x", name: "NAS", status: .up,
            lastPingAt: now, statusChangedAt: utc(2026, 11, 26, 11, 0), createdAt: utc(2025, 1, 1)
        )
        #expect(statusChanged.uptimeSince == utc(2026, 11, 26, 11, 0))
        #expect(statusChanged.uptimeLabel(now: now) == "1 month 3 days 1 hour")

        let createdOnly = MonitoredDevice(documentID: "d", deviceID: "x", name: "NAS", status: .up, createdAt: utc(2025, 10, 29, 12, 0))
        #expect(createdOnly.uptimeLabel(now: now) == "1 year 2 months")

        let pingOnly = MonitoredDevice(documentID: "d", deviceID: "x", name: "NAS", status: .up, lastPingAt: now.addingTimeInterval(-30))
        #expect(pingOnly.uptimeLabel(now: now) == "less than a minute")
    }

    @Test func pendingHasNeitherDurationAndNoPings() {
        let device = MonitoredDevice(documentID: "d", deviceID: "x", name: "New", status: .pending, createdAt: now)
        #expect(device.downDurationLabel(now: now) == nil)
        #expect(device.uptimeLabel(now: now) == nil)
        #expect(device.formattedLastPing() == nil)
    }

    @Test func formatsLastPing() {
        let device = MonitoredDevice(documentID: "d", deviceID: "x", name: "NAS", status: .up, lastPingAt: utc(2026, 12, 29, 16, 20))
        let text = device.formattedLastPing(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        #expect(text?.contains("Dec 29, 2026") == true)
        #expect(text?.contains("4:20") == true)
    }

    static let durationCases: [(Double, String)] = [
        (0, "less than a minute"), (59, "less than a minute"), (-500, "less than a minute"),
        (60, "1 minute"), (779, "12 minutes"), (3_600, "1 hour"), (3_900, "1 hour 5 minutes"),
        (7_200, "2 hours"), (86_400, "1 day"), (183_600 + 2_400, "2 days 3 hours"),
        (Double.infinity, "less than a minute"), (Double.nan, "less than a minute"),
    ]

    @Test(arguments: durationCases)
    func durationWords(seconds: Double, expected: String) {
        #expect(DurationFormatting.durationWords(seconds) == expected)
    }

    @Test func uptimeCalendarMonths() {
        // Jan 31 + 1 month is Feb 28 (non-leap), so Jan 31 -> Mar 1 is 1 month 1 day.
        #expect(DurationFormatting.uptimeWords(from: utc(2026, 1, 31), to: utc(2026, 3, 1)) == "1 month 1 day")
        // Leap year: Jan 31 + 1 month is Feb 29.
        #expect(DurationFormatting.uptimeWords(from: utc(2028, 1, 31), to: utc(2028, 2, 29)) == "1 month")
        #expect(DurationFormatting.uptimeWords(from: utc(2024, 2, 29), to: utc(2025, 2, 28)) == "1 year")
        #expect(DurationFormatting.uptimeWords(from: utc(2025, 1, 2, 3, 4), to: utc(2026, 3, 5, 7, 9))
            == "1 year 2 months 3 days 4 hours 5 minutes")
        // Day of month later in the start: step back a month.
        #expect(DurationFormatting.uptimeWords(from: utc(2026, 1, 20), to: utc(2026, 2, 10)) == "21 days")
        #expect(DurationFormatting.uptimeParts(from: utc(2026, 1, 2), to: utc(2026, 1, 1)) == ["less than a minute"])
        #expect(DurationFormatting.uptimeParts(from: utc(2026, 1, 1), to: utc(2026, 1, 1, 0, 45)) == ["45 minutes"])
    }
}
