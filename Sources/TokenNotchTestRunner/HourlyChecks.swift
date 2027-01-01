import Foundation
import TokenNotchCore

func testHourlyUsage() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("hourly-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let codex = base.appendingPathComponent("codex")
    let claude = base.appendingPathComponent("claude")
    let brain = base.appendingPathComponent("brain")
    let logs = brain.appendingPathComponent("session/.system_generated/logs")
    for folder in [codex, claude, logs] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }

    let calendar = Calendar.current
    let start = calendar.startOfDay(for: Date())
    let now = calendar.date(bySettingHour: 12, minute: 30, second: 0, of: start)!
    let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: start)!
    let timestamps = [start.addingTimeInterval(-1), start, nine.addingTimeInterval(-1), nine, now, now.addingTimeInterval(1)]
    let iso = ISO8601DateFormatter()
    var codexRows = "", claudeRows = "", agyRows = ""
    for (i, time) in timestamps.enumerated() {
        let stamp = iso.string(from: time)
        let codexRow = #"{"timestamp":"\#(stamp)","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":7,"cached_input_tokens":2,"output_tokens":3},"total_token_usage":{"total_tokens":\#(10 * (i + 1))}}}}"#
        let claudeRow = #"{"timestamp":"\#(stamp)","message":{"id":"msg\#(i)","usage":{"input_tokens":5,"cache_read_input_tokens":1,"cache_creation_input_tokens":1,"output_tokens":3}}}"#
        let agyRow = #"{"created_at":"\#(stamp)","status":"DONE","step_index":\#(i),"input_tokens":5,"output_tokens":3,"cache_read_tokens":2}"#
        for _ in 0..<2 {
            codexRows += codexRow + "\n"
            claudeRows += claudeRow + "\n"
            agyRows += agyRow + "\n"
        }
    }
    try Data(codexRows.utf8).write(to: codex.appendingPathComponent("a.jsonl"))
    try Data(claudeRows.utf8).write(to: claude.appendingPathComponent("b.jsonl"))
    try Data(agyRows.utf8).write(to: logs.appendingPathComponent("transcript.jsonl"))
    let provider = DailyTokenStatsProvider(claudeProjectsRoot: claude, codexSessionsRoot: codex, antigravityBrainRoots: [brain])
    for kind: ProviderKind in [.codex, .claude, .antigravity] {
        guard let summary = provider.loadWeeklyTokens(for: kind, now: now) else {
            throw TestFailure(description: "Missing hourly summary for \(kind)")
        }
        try expectEqual(summary.weekTotalTokens, 50)
        try expectEqual(summary.todayTokens, 40)
        let hours = summary.todayHours
        try expectEqual(hours.count, 24)
        try expectEqual(Set(hours.map(\.id)).count, 24)
        try expectEqual(hours[9].shortLabel, "09")
        try expectEqual(hours[9].fullDateLabel, "09:00–10:00")
        try expectEqual(hours[23].fullDateLabel, "23:00–24:00")
        try expectEqual(hours[8].totalTokens, 10)
        try expectEqual(hours[9].totalTokens, 10)
        try expectEqual(hours[12].totalTokens, 10)
        try expectEqual(hours[13].totalTokens, 0)
        let demo = WeeklyTokenSummary.demo(for: kind, now: now)
        for result in [summary, demo] {
            for key: KeyPath<DailyTokenBucket, Int64> in [\.totalTokens, \.inputTokens, \.outputTokens, \.cachedTokens] {
                try expectEqual(result.todayHours.reduce(0) { $0 + $1[keyPath: key] }, result.days.last![keyPath: key])
            }
        }
        // 同一份缓存随查询时刻推进，跨午夜不再把昨天的小时留在今天。
        try expectEqual(provider.loadWeeklyTokens(for: kind, now: now.addingTimeInterval(2))?.todayHours[12].totalTokens, 20)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start)!
        let next = provider.loadWeeklyTokens(for: kind, now: tomorrow)
        try expectEqual(next?.todayTokens, 0)
        try expectEqual(next?.todayHours.count, 24)
        try expectEqual(next?.weekTotalTokens, 60)
        try expect(WeeklyTokenSummary(days: summary.days).todayHours.isEmpty, "Daily-only data must not invent hours")
    }
}
