import Foundation

// MARK: - JSONValue

/// A Sendable, Codable copy of a JSON-like value from a push payload.
public enum JSONValue: Codable, Sendable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    /// Converts a property-list value from `userInfo`. Unsupported values are described as strings.
    public init(any value: Any) {
        switch value {
        case let string as String:
            self = .string(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        case let array as [Any]:
            self = .array(array.map(JSONValue.init(any:)))
        case let dictionary as [AnyHashable: Any]:
            self = .object(JSONValue.object(from: dictionary))
        case is NSNull:
            self = .null
        default:
            self = .string(String(describing: value))
        }
    }

    static func object(from dictionary: [AnyHashable: Any]) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for (key, value) in dictionary {
            result[String(describing: key.base)] = JSONValue(any: value)
        }
        return result
    }

    /// A string for scalar values; `nil` for arrays, objects, and null.
    public var stringValue: String? {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            return value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        case .bool(let value):
            return value ? "true" : "false"
        case .array, .object, .null:
            return nil
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - Notification status

/// Whether a notification says a device went down or came back up.
public enum PingerNotificationStatus: String, Codable, Sendable, CaseIterable {
    case down
    case up
    case unknown

    /// Maps a payload value such as `down`, `offline`, `up`, or `recovered`.
    public init(payloadValue: String?) {
        switch payloadValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "down", "offline", "missed", "late":
            self = .down
        case "up", "online", "recovered", "back_up", "backup":
            self = .up
        default:
            self = .unknown
        }
    }

    /// Short label for lists.
    public var label: String {
        switch self {
        case .down: return "Down"
        case .up: return "Back up"
        case .unknown: return "Notification"
        }
    }

    /// SF Symbol name for the status.
    public var symbolName: String {
        switch self {
        case .down: return "exclamationmark.triangle.fill"
        case .up: return "checkmark.circle.fill"
        case .unknown: return "bell.fill"
        }
    }
}

// MARK: - PingerNotification

/// A notification received from Pinger via APNs.
///
/// Expected payload (custom keys are optional):
///
/// ```json
/// {
///   "aps": { "alert": { "title": "NAS is down", "body": "No ping for 10 minutes." } },
///   "alertId": "abc123",
///   "deviceName": "NAS",
///   "status": "down"
/// }
/// ```
public struct PingerNotification: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let body: String
    /// Name of the monitored device, if the payload includes it.
    public let deviceName: String?
    public let status: PingerNotificationStatus
    public let receivedAt: Date
    /// The full payload, for debugging and future fields.
    public let rawUserInfo: [String: JSONValue]

    public init(
        id: String,
        title: String,
        body: String,
        deviceName: String? = nil,
        status: PingerNotificationStatus = .unknown,
        receivedAt: Date,
        rawUserInfo: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.deviceName = deviceName
        self.status = status
        self.receivedAt = receivedAt
        self.rawUserInfo = rawUserInfo
    }

    /// Parses an APNs `userInfo` dictionary. Returns `nil` if it has no title or body.
    public init?(userInfo: [AnyHashable: Any], receivedAt: Date = Date()) {
        self.init(payload: JSONValue.object(from: userInfo), receivedAt: receivedAt)
    }

    /// Parses an already-converted payload. Returns `nil` if it has no title or body.
    public init?(payload: [String: JSONValue], receivedAt: Date = Date()) {
        let root = JSONValue.object(payload)
        var title: String?
        var body: String?

        if let alert = root["aps"]?["alert"] {
            switch alert {
            case .string(let text):
                body = text
            case .object:
                title = alert["title"]?.stringValue
                body = alert["body"]?.stringValue
            default:
                break
            }
        }
        title = Self.nonEmpty(title) ?? Self.firstString(in: root, keys: ["title"])
        body = Self.nonEmpty(body) ?? Self.firstString(in: root, keys: ["body", "message"])

        let deviceName = Self.firstString(in: root, keys: ["deviceName", "device_name", "device"])
        let status = PingerNotificationStatus(payloadValue: Self.firstString(in: root, keys: ["status", "state"]))

        guard title != nil || body != nil else { return nil }

        let id = Self.firstString(
            in: root,
            keys: ["alertId", "alert_id", "id", "gcm.message_id", "google.message_id"]
        ) ?? UUID().uuidString

        self.init(
            id: id,
            title: title ?? deviceName ?? "Pinger notification",
            body: body ?? "",
            deviceName: deviceName,
            status: status,
            receivedAt: receivedAt,
            rawUserInfo: payload
        )
    }

    // MARK: Formatting

    /// `NAS · Down`, or just the status label when the payload has no `deviceName`.
    public var subtitle: String {
        guard let deviceName else { return status.label }
        return "\(deviceName) · \(status.label)"
    }

    /// Relative time, e.g. `2 minutes ago`.
    public func relativeReceivedAt(relativeTo reference: Date = Date(), locale: Locale = .current) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: receivedAt, relativeTo: reference)
    }

    /// Absolute time, e.g. `Dec 21, 2026 at 4:20 PM`.
    public func formattedReceivedAt(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.locale = locale
        style.timeZone = timeZone
        return receivedAt.formatted(style)
    }

    // MARK: Helpers

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func firstString(in root: JSONValue, keys: [String]) -> String? {
        for key in keys {
            if let value = nonEmpty(root[key]?.stringValue) { return value }
        }
        return nil
    }
}
