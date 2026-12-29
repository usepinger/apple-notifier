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
        ("test", .test), ("something", .unknown), ("", .unknown),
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

    // MARK: Backend payloads (functions/src/push-notifications/fcm.ts)

    @Test func parsesBackendDeviceDownPayload() throws {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "NAS is down", "body": "NAS missed its ping window."], "sound": "default"],
            "deviceId": "doc-nas",
            "eventType": "device_down",
            "status": "down",
            "url": "/dashboard",
            "gcm.message_id": "0:1",
            "google.c.a.e": "1",
        ]
        let notification = try #require(PingerNotification(userInfo: userInfo, receivedAt: receivedAt))
        #expect(notification.id == "0:1")
        #expect(notification.title == "NAS is down")
        #expect(notification.body == "NAS missed its ping window.")
        #expect(notification.status == .down)
        #expect(notification.eventType == .deviceDown)
        #expect(notification.deviceDocumentID == "doc-nas")
        #expect(notification.url == "/dashboard")
        #expect(notification.deviceName == nil)
        #expect(!notification.isTest)
        #expect(notification.subtitle == "Down")
    }

    @Test func parsesBackendRecoveredPayload() throws {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "NAS is back up", "body": "NAS is pinging again."]],
            "deviceId": "doc-nas", "eventType": "device_recovered", "status": "up", "url": "/pwa",
        ]
        let notification = try #require(PingerNotification(userInfo: userInfo, receivedAt: receivedAt))
        #expect(notification.status == .up)
        #expect(notification.eventType == .deviceRecovered)
        #expect(notification.url == "/pwa")
    }

    @Test func eventTypeImpliesStatusWhenStatusMissing() throws {
        let down = try #require(PingerNotification(userInfo: ["aps": ["alert": "x"], "eventType": "device_down"]))
        #expect(down.status == .down)
        let up = try #require(PingerNotification(userInfo: ["aps": ["alert": "x"], "eventType": "device_recovered"]))
        #expect(up.status == .up)
        let unknown = try #require(PingerNotification(userInfo: ["aps": ["alert": "x"], "eventType": "other"]))
        #expect(unknown.status == .unknown)
        #expect(unknown.eventType == .unknown)
    }

    @Test func parsesTestNotification() throws {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "Pinger Test Notification",
                              "body": "Test notification sent at 11:27:05 AM CST via Use Pinger (iPhone)."]],
            "type": "test",
            "url": "/dashboard",
            "gcm.message_id": "0:2",
        ]
        let notification = try #require(PingerNotification(userInfo: userInfo, receivedAt: receivedAt))
        #expect(notification.isTest)
        #expect(notification.status == .test)
        #expect(notification.eventType == .test)
        #expect(notification.title == "Pinger Test Notification")
        #expect(notification.deviceDocumentID == nil)
        #expect(notification.subtitle == "Test notification")
        #expect(notification.status.label == "Test notification")
        // Never gets a device name.
        #expect(notification.resolvingDeviceName { _ in "NAS" }.deviceName == nil)
    }

    @Test func resolvingDeviceNameKeepsPayloadNameAndTitle() throws {
        let withName = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "NAS is down"]], "deviceId": "doc-nas", "deviceName": "NAS (payload)",
        ]))
        #expect(withName.resolvingDeviceName { _ in "Other" }.deviceName == "NAS (payload)")

        let withoutName = try #require(PingerNotification(userInfo: [
            "aps": ["alert": ["title": "NAS is down"]], "deviceId": "doc-nas", "status": "down",
        ], receivedAt: receivedAt))
        var looked: [String] = []
        let resolved = withoutName.resolvingDeviceName { id in looked.append(id); return "NAS" }
        #expect(looked == ["doc-nas"])
        #expect(resolved.deviceName == "NAS")
        #expect(resolved.title == "NAS is down")
        #expect(resolved.receivedAt == receivedAt)
        #expect(resolved.rawUserInfo == withoutName.rawUserInfo)
        #expect(withoutName.resolvingDeviceName { _ in nil }.deviceName == nil)
        #expect(withoutName.resolvingDeviceName { _ in "  " }.deviceName == nil)
    }
}
