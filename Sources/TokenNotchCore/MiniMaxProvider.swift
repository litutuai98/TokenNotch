import Foundation

/// 从 MiniMax CLI 读取套餐窗口，不接受、查找或传入用户密钥。
public final class MiniMaxProvider: QuotaProvider {
    private let executable: String?
    private let timeout: TimeInterval

    public init(executable: String? = nil, timeout: TimeInterval = 10) {
        self.executable = executable
        self.timeout = timeout
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        func failure(_ status: QuotaStatus) -> QuotaSnapshot {
            QuotaSnapshot(id: config.id, config: config, status: status)
        }
        guard let path = executable ?? QuotaCLI.resolve("mmx"),
              FileManager.default.isExecutableFile(atPath: path) else {
            return failure(.disconnected(reason: "未找到 mmx，请安装并登录 MiniMax 官方 CLI"))
        }
        do {
            let result = try await QuotaCLI(executable: path, timeout: timeout)
                .run(arguments: ["quota", "show", "--output", "json"])
            guard result.status == 0 else {
                return failure(.disconnected(reason: "无法查询 MiniMax 套餐，请检查 mmx 登录状态和套餐权限"))
            }
            return Self.parse(data: Data(result.stdout.utf8), config: config, now: Date())
                ?? failure(.error(message: "mmx 未返回有效的套餐额度，请检查版本和套餐"))
        } catch QuotaCLI.Failure.timedOut {
            return failure(.error(message: "MiniMax 查询超时，请稍后刷新"))
        } catch {
            return failure(.error(message: "无法读取 MiniMax CLI 的结果"))
        }
    }

    public static func parse(data: Data, config: RingItemConfig, now: Date, recordedAt: Date? = nil) -> QuotaSnapshot? {
        typealias Object = [String: Any]
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object,
              root["error"] == nil, let pools = root["model_remains"] as? [Object],
              let pool = pools.first(where: { $0["model_name"] as? String == "general" }) ?? pools.first
        else { return nil }
        if let response = root["base_resp"] as? Object, UsageNumber.value(response["status_code"]) != 0 { return nil }

        func percentage(_ raw: Any?) -> Double? {
            var value = raw
            if let s = raw as? String, s.last == "%" { value = String(s.dropLast()) }
            guard let p = UsageNumber.value(value), (0...100).contains(p) else { return nil }
            return p
        }

        func window(_ prefix: String, _ endKey: String, _ label: String) -> QuotaWindow? {
            let statusKey = prefix + "_status"
            let status = UsageNumber.value(pool[statusKey])
            guard pool[statusKey] == nil || status == 1 || status == 2 else { return nil }
            var reset: Date?
            if let raw = pool[endKey], !(raw is NSNull) {
                guard let milliseconds = UsageNumber.value(raw), milliseconds > 0 else { return nil }
                guard let date = UsageTimestamp.unix(milliseconds / 1000), date > now else { return nil }
                reset = date
            }
            let remaining: Double
            if status == 2 {
                remaining = 0
            } else if let used = percentage(pool[prefix + "_used_percent"]) {
                remaining = 100 - used
            } else if let available = percentage(pool[prefix + "_remaining_percent"]) {
                remaining = available
            } else {
                // 老版本的 usage_count 可能指已用或剩余，仅有计数时不推测。
                return nil
            }
            return QuotaWindow(remainingPercent: remaining, resetsAt: reset, label: label, recordedAt: recordedAt)
        }

        let five = window("current_interval", "end_time", "5小时额度")
        let week = window("current_weekly", "weekly_end_time", "周额度")
        guard five != nil || week != nil else { return nil }
        return QuotaSnapshot(id: config.id, config: config, status: .connected, fiveHourWindow: five,
                             weeklyWindow: week, updatedAt: now, sourceNote: "MiniMax 套餐")
    }
}
