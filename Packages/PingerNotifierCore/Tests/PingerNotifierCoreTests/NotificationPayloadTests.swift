import Foundation
import Testing
@testable import PingerNotifierCore

@Suite("NotificationPayload")
struct NotificationPayloadTests {
    let receivedAt = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func parsesAlertDictionaryAndCustomKeys() throws {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "NAS is down", "body": "No ping for 10 minutes."], "sound": "default"],
            "alertId": "alert-1",
            "deviceName": "NAS",
            "status": "down",
        ]
        let alert = try #require(PingerNotification(userInfo: userInfo, receivedAt: receivedAt))

        #expect(alert.id == "alert-1")
        #expect(alert.title == "NAS is down")
        #expect(alert.body == "No ping for 10 minutes.")
        #expect(alert.deviceName == "NAS")
        #expect(alert.status == .down)
        #expect(alert.receivedAt == receivedAt)
        #expect(alert.subtitle == "NAS · Down")
        #expect(alert.rawUserInfo["deviceName"] == .string("NAS"))
        #expect(alert.rawUserInfo["aps"]?["sound"] == .string("default"))
    }

    @Test func parsesStringAlert() throws {
        let alert = try #require(PingerNotification(userInfo: ["aps": ["alert": "Garage Pi is back up"]], receivedAt: receivedAt))
        #expect(alert.title == "Pinger notification")
        #expect(alert.body == "Garage Pi is back up")
        #expect(alert.status == .unknown)
        #expect(alert.subtitle == "Notification")
        #expect(!alert.id.isEmpty)
    }

    @Test func fallsBackToTopLevelFieldsAndFCMMessageID() throws {
        let userInfo: [AnyHashable: Any] = [
            "title": "Backup box is down",
            "body": "Last ping 15 minutes ago.",
            "device_name": "Backup box",
            "state": "offline",
            "gcm.message_id": "0:12345",
        ]
        let alert = try #require(PingerNotification(userInfo: userInfo, receivedAt: receivedAt))
        #expect(alert.id == "0:12345")
        #expect(alert.title == "Backup box is down")
        #expect(alert.deviceName == "Backup box")
        #expect(alert.status == .down)
    }

    @Test func usesDeviceNameWhenTitleMissing() throws {
        let alert = try #require(PingerNotification(
            userInfo: ["aps": ["alert": ["body": "Back up."]], "deviceName": "NAS", "status": "up"],
            receivedAt: receivedAt
        ))
        #expect(alert.title == "NAS")
        #expect(alert.status == .up)
        #expect(alert.subtitle == "NAS · Back up")
    }

    @Test func returnsNilWithoutTitleOrBody() {
        #expect(PingerNotification(userInfo: ["aps": ["content-available": 1]]) == nil)
        #expect(PingerNotification(userInfo: [:]) == nil)
        #expect(PingerNotification(userInfo: ["aps": ["alert": ["title": "  "]]]) == nil)
    }

    @Test func numericIDsBecomeStrings() throws {
        let alert = try #require(PingerNotification(userInfo: ["aps": ["alert": "x"], "id": 42], receivedAt: receivedAt))
        #expect(alert.id == "42")
        #expect(alert.rawUserInfo["id"] == .number(42))
    }

    @Test(arguments: [
        ("down", PingerNotificationStatus.down), ("OFFLINE", .down), ("missed", .down),
        ("up", .up), ("Recovered", .up), ("online", .up),
        ("something", .unknown), ("", .unknown),
    ])
    func mapsStatus(value: String, expected: PingerNotificationStatus) {
        #expect(PingerNotificationStatus(payloadValue: value) == expected)
    }

    @Test func statusLabelsAndSymbols() {
        #expect(PingerNotificationStatus.down.label == "Down")
        #expect(PingerNotificationStatus.up.label == "Back up")
        #expect(PingerNotificationStatus.down.symbolName == "exclamationmark.triangle.fill")
        #expect(PingerNotificationStatus.allCases.allSatisfy { !$0.symbolName.isEmpty })
    }

    @Test func convertsBooleansAndNesting() {
        let value = JSONValue(any: ["flag": true, "count": 3, "list": ["a", NSNull()]] as [String: Any])
        #expect(value["flag"] == .bool(true))
        #expect(value["count"] == .number(3))
        #expect(value["list"] == .array([.string("a"), .null]))
        #expect(JSONValue.number(3.5).stringValue == "3.5")
        #expect(JSONValue.bool(false).stringValue == "false")
        #expect(JSONValue.null.stringValue == nil)
    }

    @Test func alertRoundTripsThroughCodable() throws {
        let alert = try #require(PingerNotification(
            userInfo: ["aps": ["alert": ["title": "T", "body": "B"]], "deviceName": "NAS", "n": 1.5, "b": false],
            receivedAt: receivedAt
        ))
        let data = try JSONEncoder().encode(alert)
        let decoded = try JSONDecoder().decode(PingerNotification.self, from: data)
        #expect(decoded == alert)
    }

    @Test func formatsTimes() {
        let alert = PingerNotification(id: "1", title: "T", body: "B", receivedAt: receivedAt)
        let english = Locale(identifier: "en_US")
        #expect(alert.relativeReceivedAt(relativeTo: receivedAt.addingTimeInterval(120), locale: english) == "2 minutes ago")
        let absolute = alert.formattedReceivedAt(locale: english, timeZone: TimeZone(identifier: "UTC")!)
        #expect(absolute.contains("2027"))
        #expect(absolute.contains("Jan 15"))
    }
}
