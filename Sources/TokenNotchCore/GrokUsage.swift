import Foundation

/// 仅读取已有的 xAI 团队预付账本和按 unit_type 分组的日用量响应。
/// https://docs.grok.com/developers/rest-api-reference/management/billing
public enum GrokUsage {
    private typealias Object = [String: Any]

    /// 支持独立的 prepaid/balance、usage 响应，或 { "balance": {...}, "usage": {...} }。
    public static func parse(data: Data, config: RingItemConfig, now: Date) -> QuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
        let amount = balance(root["balance"] as? Object ?? root)
        let hasUsage = root["usage"] != nil || root["timeSeries"] != nil
        let summary = hasUsage ? history(root["usage"] as? Object ?? root, now: now) : nil

        guard let amount else {
            guard let summary else { return nil }
            return QuotaSnapshot(id: config.id, config: config,
                                 status: .disconnected(reason: "仅有团队用量，未提供 xAI 预付余额"),
                                 weeklyTokens: summary, updatedAt: now, sourceNote: "xAI 团队文本 Token")
        }

        let info = APIBalanceInfo(currency: "USD", currencySymbol: "$", totalBalance: amount,
                                  referenceBudget: config.referenceBudget)
        let note: String
        if !hasUsage { note = "xAI 团队预付余额" }
        else if summary == nil { note = "xAI 预付余额 · 用量数据不可用" }
        else { note = "xAI 团队预付余额 · 文本 Token" }
        return QuotaSnapshot(id: config.id, config: config, status: .connected,
                             apiBalance: info, weeklyTokens: summary, updatedAt: now, sourceNote: note)
    }

    private static func balance(_ response: Object) -> Double? {
        guard response["error"] == nil, let total = response["total"] as? Object else { return nil }
        let cents: Int64?
        if let value = total["val"] as? String { cents = Int64(value) }
        else if let value = total["val"] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
            cents = Int64(value.stringValue)
        } else { return nil }
        guard let cents else { return nil }
        // 预付账本以负的美元分记入充值，正数不应取绝对值当作可用余额。
        return max(0, -Double(cents) / 100)
    }

    private struct Counts {
        var input: Int64 = 0
        var cached: Int64 = 0
        var output: Int64 = 0
    }

    private static func history(_ response: Object, now: Date) -> WeeklyTokenSummary? {
        guard response["error"] == nil else { return nil }
        if let limit = response["limitReached"] {
            guard let flag = limit as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(),
                  !flag.boolValue else { return nil }
        }
        guard let series = response["timeSeries"] as? [Object] else { return nil }

        let days = DailyTokenStatsProvider.recentSevenDayKeys(now: now)
        let iso = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = .current
        format.timeZone = .current
        format.dateFormat = "yyyy-MM-dd"

        var daily: [String: Counts] = [:]
        var weekTotal: Int64 = 0
        for row in series {
            // 忽略其他计费单位，例如图片数量、音频时长及费用。Prompt text tokens 已排除缓存。
            let bucket: WritableKeyPath<Counts, Int64>
            switch (row["group"] as? [String])?.first?.lowercased() {
            case "prompt text tokens": bucket = \.input
            case "cached prompt text tokens": bucket = \.cached
            case "completion text tokens", "reasoning text tokens": bucket = \.output
            default: continue
            }
            guard let points = row["dataPoints"] as? [Object] else { return nil }
            for point in points {
                guard let stamp = point["timestamp"] as? String,
                      let date = iso.date(from: stamp) ?? fractional.date(from: stamp) else { return nil }
                let key = format.string(from: date)
                guard days.contains(where: { $0.dayKey == key }) else { continue }
                guard let values = point["values"] as? [NSNumber], values.count == 1,
                      let value = values.first, CFGetTypeID(value) != CFBooleanGetTypeID(),
                      let count = Int64(value.stringValue) ?? Int64(exactly: value.doubleValue), count >= 0,
                      count <= Int64.max - weekTotal else { return nil }
                daily[key, default: Counts()][keyPath: bucket] += count
                weekTotal += count
            }
        }
        // 明确返回空序列时补零。未知单位、已过期或不完整的数据不能解释为零消耗。
        guard series.isEmpty || !daily.isEmpty else { return nil }
        return WeeklyTokenSummary(days: days.map { day in
            let value = daily[day.dayKey] ?? Counts()
            return DailyTokenBucket(dayKey: day.dayKey, shortLabel: day.shortLabel, fullDateLabel: day.fullDateLabel,
                                    inputTokens: value.input, outputTokens: value.output, cachedTokens: value.cached,
                                    totalTokens: value.input + value.output + value.cached)
        })
    }
}
