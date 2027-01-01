import Foundation

/// 统一网络请求抽象，便于测试隔离
public protocol HTTPFetching: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public enum QuotaHTTPConstants {
    public static let byteLimit = 1_048_576
}

enum UsageTimestamp {
    static func unix(_ seconds: TimeInterval) -> Date? {
        guard (0...253_402_300_799).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func seconds(_ date: Date?, from now: Date) -> Int? {
        guard let date, unix(date.timeIntervalSince1970) != nil else { return nil }
        return Int(exactly: date.timeIntervalSince(now).rounded(.towardZero))
    }
}

enum UsageNumber {
    static func value(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue.isFinite { return number.doubleValue }
        if let string = raw as? String, let n = Double(string), n.isFinite { return n }
        return nil
    }
}

public protocol QuotaProvider: Sendable {
    func fetch(config: RingItemConfig) async -> QuotaSnapshot
}

/// 通用本地额度 JSON 解析器（兼容 Claude statusLine JSON 与 ~/.tokennotch/*.json）
public enum LocalQuotaJSONParser {
    public struct ParsedWindows: Equatable, Sendable {
        public let fiveHour: QuotaWindow?
        public let weekly: QuotaWindow?
        public let monthly: QuotaWindow?
        public let note: String?
    }

    public static func read(fileURL: URL, now: Date = Date()) -> ParsedWindows? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let modified = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return parse(data: data, now: now, recordedAt: modified)
    }

    public static func parse(data: Data, now: Date = Date(), recordedAt: Date? = nil) -> ParsedWindows? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        // 支持两种结构：
        // 1) Claude Code statusLine 嵌套结构: { "rate_limits": { "five_hour": { "used_percentage": 22, "resets_at": ... }, "seven_day": { ... } } }
        // 2) 扁平结构: { "five_hour": { "remaining_percent": 78, "resets_at": ... }, "weekly": { ... } }
        let container = (root["rate_limits"] as? [String: Any]) ?? root

        let fiveHourDict = (container["five_hour"] as? [String: Any])
            ?? (container["fiveHour"] as? [String: Any])
            ?? (container["primary"] as? [String: Any])

        let weeklyDict = (container["seven_day"] as? [String: Any])
            ?? (container["weekly"] as? [String: Any])
            ?? (container["secondary"] as? [String: Any])

        let fiveHour = fiveHourDict.flatMap { parseWindow($0, label: "5小时额度", now: now, recordedAt: recordedAt) }
        let weekly = weeklyDict.flatMap { parseWindow($0, label: "周额度", now: now, recordedAt: recordedAt) }

        let monthly = (container["monthly"] as? [String: Any]).flatMap {
            parseWindow($0, label: "月额度", now: now, recordedAt: recordedAt)
        }
        if fiveHour == nil && weekly == nil && monthly == nil {
            return nil
        }

        let note = root["note"] as? String
        return ParsedWindows(fiveHour: fiveHour, weekly: weekly, monthly: monthly, note: note)
    }

    private static func parseWindow(_ dict: [String: Any], label: String, now: Date, recordedAt: Date?) -> QuotaWindow? {
        let remaining: Double?
        if let rem = doubleValue(dict["remaining_percent"] ?? dict["remaining_percentage"] ?? dict["remainingPercent"]) {
            remaining = rem
        } else if let used = doubleValue(dict["used_percentage"] ?? dict["used_percent"] ?? dict["usedPercent"]) {
            remaining = 100.0 - used
        } else {
            remaining = nil
        }

        guard let finalRemaining = remaining, (0...100).contains(finalRemaining) else { return nil }
        let rawReset = dict["resets_at"] ?? dict["resetsAt"]
        let resetsAt = parseDate(rawReset)
        if let rawReset, !(rawReset is NSNull), resetsAt == nil { return nil }

        // 已结束周期的本地快照不代表新周期的剩余量。
        if let resetsAt, resetsAt <= now { return nil }

        return QuotaWindow(remainingPercent: finalRemaining, resetsAt: resetsAt, label: label, recordedAt: recordedAt)
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        UsageNumber.value(raw)
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        if let epoch = doubleValue(raw) {
            // 兼容毫秒与秒时间戳
            return UsageTimestamp.unix(epoch > 10_000_000_000 ? epoch / 1000.0 : epoch)
        }
        if let iso = raw as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = formatter.date(from: iso) { return d }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: iso)
        }
        return nil
    }
}
