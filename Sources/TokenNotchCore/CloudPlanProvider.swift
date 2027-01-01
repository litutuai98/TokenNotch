import Foundation

/// 百炼和火山方舟的个人订阅额度。只执行官方查询子命令，控制台身份由 CLI 管理。
public final class CloudPlanProvider: QuotaProvider {
    private typealias Object = [String: Any]
    private let executable: String?
    private let timeout: TimeInterval

    public init(executable: String? = nil, timeout: TimeInterval = 10) {
        self.executable = executable
        self.timeout = timeout
    }

    private enum Plan {
        case bailianCoding, bailianToken, arkCoding, arkAgent

        init?(_ config: RingItemConfig) {
            switch (config.kind, config.planCode) {
            case (.qwen, "coding-plan"): self = .bailianCoding
            case (.qwen, "token-plan"): self = .bailianToken
            case (.doubao, "coding-plan"): self = .arkCoding
            case (.doubao, "agent-plan"): self = .arkAgent
            default: return nil
            }
        }

        var binary: String { self == .bailianCoding || self == .bailianToken ? "bl" : "arkcli" }
        var login: String { binary == "bl" ? "bl auth login --oauth" : "arkcli auth login" }

        var arguments: [String] {
            switch self {
            case .bailianCoding: return ["usage", "coding-plan", "--output", "json"]
            case .bailianToken: return ["usage", "token-plan", "--output", "json"]
            case .arkCoding: return ["usage", "plan", "--product", "coding-plan", "--format", "json"]
            case .arkAgent: return ["usage", "plan", "--product", "agent-plan", "--format", "json"]
            }
        }

        var title: String {
            switch self {
            case .bailianCoding: return "百炼 · Coding Plan"
            case .bailianToken: return "百炼 · Token Plan"
            case .arkCoding: return "火山方舟 · Coding Plan"
            case .arkAgent: return "火山方舟 · Agent Plan"
            }
        }
    }

    private struct Windows {
        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?
        var monthly: QuotaWindow?
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        func failure(_ status: QuotaStatus) -> QuotaSnapshot {
            QuotaSnapshot(id: config.id, config: config, status: status)
        }
        guard let plan = Plan(config) else {
            return failure(.disconnected(reason: "请选择支持的套餐"))
        }
        guard let path = executable ?? QuotaCLI.resolve(plan.binary),
              FileManager.default.isExecutableFile(atPath: path) else {
            return failure(.disconnected(reason: "未找到 \(plan.binary)，请安装对应的官方 CLI 后运行 \(plan.login)"))
        }

        do {
            let output = try await QuotaCLI(executable: path, timeout: timeout).run(arguments: plan.arguments)
            guard output.status == 0 else {
                // 失败信息可能包含账号、访问链接或密钥，只用来选择固定提示。
                let diagnostic = (output.stderr + output.stdout).lowercased()
                if ["login", "sign in", "授权", "登录", "unauthenticated", "401"].contains(where: diagnostic.contains) {
                    return failure(.disconnected(reason: "请在终端运行 \(plan.login) 后刷新"))
                }
                return failure(.error(message: "\(plan.binary) 查询失败，请检查登录、权限及 CLI 版本"))
            }
            return Self.parse(data: Data(output.stdout.utf8), config: config, now: Date())
                ?? failure(.error(message: "\(plan.binary) 未返回有效数据，请检查 \(plan.title) 订阅"))
        } catch QuotaCLI.Failure.timedOut {
            return failure(.error(message: "\(plan.binary) 查询超时，请检查网络后刷新"))
        } catch {
            return failure(.error(message: "无法读取 \(plan.binary) 的查询结果，请检查 CLI 安装和权限"))
        }
    }

    /// CLI、本地文件和只读地址共用同一格式。无法识别时留给通用解析器处理。
    public static func parse(data: Data, config: RingItemConfig, now: Date, recordedAt: Date? = nil) -> QuotaSnapshot? {
        guard let plan = Plan(config),
              let root = try? JSONSerialization.jsonObject(with: data) as? Object,
              !hasError(root) else { return nil }
        func unavailable(_ reason: String) -> QuotaSnapshot {
            QuotaSnapshot(id: config.id, config: config, status: .disconnected(reason: reason), updatedAt: now)
        }
        let windows: Windows
        switch plan {
        case .bailianCoding, .bailianToken:
            let keys = plan == .bailianCoding
                ? ["per5Hour", "perWeek", "perBillMonth"]
                : ["hasQuotaData", "per5HourPercentage", "per1WeekPercentage", "per1MonthPercentage"]
            guard keys.contains(where: { root[$0] != nil }) else { return nil }
            windows = bailian(root, plan: plan, now: now, recordedAt: recordedAt)
        case .arkCoding, .arkAgent:
            // 多个套餐可能同时生效，绝不跨 product 拼接窗口或记录 viewer 身份字段。
            guard let items = root["items"] as? [Object],
                  let item = items.first(where: { $0["product"] as? String == config.planCode }) else { return nil }
            guard !hasError(item), boolean(item["subscribed"]) == true else {
                return unavailable("\(plan.title) 暂不可用，请检查订阅及查询权限")
            }
            windows = ark(item, plan: plan, now: now, recordedAt: recordedAt)
        }
        guard windows.fiveHour != nil || windows.weekly != nil || windows.monthly != nil else {
            return unavailable("\(plan.title) 暂无有效额度，请核对套餐或稍后刷新")
        }
        return QuotaSnapshot(id: config.id, config: config, status: .connected,
                             fiveHourWindow: windows.fiveHour, weeklyWindow: windows.weekly,
                             monthlyWindow: windows.monthly, updatedAt: now, sourceNote: plan.title)
    }

    /// 百炼 percentage 表示已用比例（0…1），时间为 Unix 毫秒。两个套餐的 JSON 结构不同。
    private static func bailian(_ data: Object, plan: Plan, now: Date, recordedAt: Date?) -> Windows {
        let token = plan == .bailianToken
        if token, let available = data["hasQuotaData"], boolean(available) != true { return Windows() }
        func window(_ key: String, _ label: String) -> QuotaWindow? {
            let row = data[key] as? Object
            let ratio = token ? number(data[key + "Percentage"]) : codingRatio(row)
            guard let ratio, (0...1).contains(ratio) else { return nil }
            let reset = token ? data[key + "ResetTime"] : row?["resetTime"]
            let date = number(reset).flatMap { UsageTimestamp.unix($0 / 1000) }
            if let reset, !(reset is NSNull), date == nil { return nil }
            if let date, date <= now { return nil }
            return QuotaWindow(remainingPercent: 100 - 100 * ratio, resetsAt: date, label: label, recordedAt: recordedAt)
        }
        return Windows(fiveHour: window("per5Hour", "5小时额度"),
                       weekly: window(token ? "per1Week" : "perWeek", "周额度"),
                       monthly: window(token ? "per1Month" : "perBillMonth", "月额度"))
    }

    /// 火山 percent 为实际已用百分数（0…100），小于 1 仍是百分数。reset_at 为 RFC 3339。
    private static func ark(_ item: Object, plan: Plan, now: Date, recordedAt: Date?) -> Windows {
        let periods = item["periods"] as? [Object] ?? []
        // updated_at 没有明确的单位与窗口语义。优先用文件修改时间，在线查询按本次采样时间规划。
        func window(_ key: String, _ label: String) -> QuotaWindow? {
            guard let period = periods.first(where: { $0["label"] as? String == key }),
                  let used = number(period["percent"]), (0...100).contains(used) else { return nil }
            var reset: Date?
            if let raw = period["reset_at"], !(raw is NSNull) {
                guard let value = raw as? String else { return nil }
                let formatter = ISO8601DateFormatter()
                if value.contains(".") { formatter.formatOptions.insert(.withFractionalSeconds) }
                guard let date = formatter.date(from: value), date > now else { return nil }
                reset = date
            }
            return QuotaWindow(remainingPercent: 100 - used, resetsAt: reset, label: label, recordedAt: recordedAt)
        }
        return Windows(fiveHour: window(plan == .arkCoding ? "session" : "5h", "5小时额度"),
                       weekly: window("weekly", "周额度"), monthly: window("monthly", "月额度"))
    }

    private static func codingRatio(_ row: Object?) -> Double? {
        if let total = row?["totalQuota"], (number(total) ?? 0) <= 0 { return nil }
        if let ratio = row?["percentage"] { return number(ratio) }
        guard let used = number(row?["usedQuota"]), let total = number(row?["totalQuota"]), total > 0 else { return nil }
        return used / total
    }

    private static func number(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    private static func boolean(_ raw: Any?) -> Bool? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }

    private static func hasError(_ data: Object) -> Bool {
        guard let error = data["error"], !(error is NSNull) else { return false }
        return error as? String != ""
    }
}
