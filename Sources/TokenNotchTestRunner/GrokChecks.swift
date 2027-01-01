import Foundation
import TokenNotchCore

/// 使用内存中的 xAI 账本和日用量样例验证解析，完全离线。
func testGrok() async throws {
    let config = RingItemConfig(id: "grok", kind: .grok, referenceBudget: 20)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: now)
    let iso = ISO8601DateFormatter()
    iso.formatOptions.insert(.withFractionalSeconds)

    func parse(_ object: [String: Any]) throws -> QuotaSnapshot? {
        let data = try JSONSerialization.data(withJSONObject: object)
        return GrokUsage.parse(data: data, config: config, now: now)
    }

    func row(_ unit: String, _ count: Any, offset: Int = 0) -> [String: Any] {
        let day = calendar.date(byAdding: .day, value: offset, to: today)!
        let point: [String: Any] = ["timestamp": iso.string(from: day), "values": [count]]
        return ["group": [unit, "Chat grok"], "dataPoints": [point]]
    }

    let prepaid = ["total": ["val": "-1250"]]
    let balance = try parse(prepaid)
    try expectEqual(balance?.status, .connected)
    try expectEqual(balance?.apiBalance?.currency, "USD")
    try expectEqual(balance?.apiBalance?.totalBalance, 12.5, "xAI 负美元分代表可用余额")
    try expectEqual(balance?.apiBalance?.progressFraction, 0.625)
    try expect(balance?.weeklyTokens == nil, "余额本身不能推算 Token 用量")
    try expectEqual(parse(["total": ["val": 500]])?.apiBalance?.totalBalance, 0, "欠款不能算作余额")
    try expect(parse(["total": ["val": false]]) == nil, "布尔值不能作为金额")
    try expect(parse(["total": ["val": "1.25"]]) == nil, "美元分只接受整数")

    let rows = [row("Prompt text tokens", 100), row("Cached prompt text tokens", 20),
                row("Completion text tokens", 10), row("Reasoning text tokens", 5),
                row("Images", 99), row("Prompt text tokens", 4, offset: -6),
                row("Prompt text tokens", 500, offset: -7)]
    let usage: [String: Any] = ["timeSeries": rows, "limitReached": false]
    let combined = try parse(["balance": prepaid, "usage": usage])
    try expectEqual(combined?.apiBalance?.totalBalance, 12.5)
    try expectEqual(combined?.weeklyTokens?.days.map(\.totalTokens), [4, 0, 0, 0, 0, 0, 135])
    try expectEqual(combined?.weeklyTokens?.weekTotalTokens, 139)
    try expectEqual(combined?.weeklyTokens?.days.last?.cachedTokens, 20)
    try expectEqual(combined?.weeklyTokens?.days.last?.outputTokens, 15)

    let usageOnly = try parse(usage)
    if case .disconnected = usageOnly?.status {} else {
        try expect(false, "只有用量时应提示缺少余额")
    }
    try expect(usageOnly?.apiBalance == nil, "不能从 Token 反推余额")
    try expectEqual(usageOnly?.weeklyTokens, combined?.weeklyTokens)
    try expectEqual(parse(["timeSeries": []])?.weeklyTokens?.weekTotalTokens, 0)
    try expect(parse(["timeSeries": [], "error": ["code": 403]]) == nil, "无权限不能算作零消耗")
    try expect(parse(["timeSeries": [row("Images", 9)]]) == nil, "不能把非文本单位显示成零消耗")
    try expect(parse(["timeSeries": [row("Prompt text tokens", 1.25)]]) == nil, "Token 数不能含小数")
    try expect(parse(["timeSeries": [row("Prompt text tokens", Int64.max),
                                    row("Completion text tokens", 1)]]) == nil, "超出整数范围时不显示用量")
    let incomplete: [String: Any] = ["timeSeries": rows, "limitReached": true]
    let partial = try parse(["balance": prepaid, "usage": incomplete])
    try expectEqual(partial?.apiBalance?.totalBalance, 12.5, "用量被截断时仍保留有效余额")
    try expect(partial?.weeklyTokens == nil, "不能把被截断的数据呈现为完整用量")
}
