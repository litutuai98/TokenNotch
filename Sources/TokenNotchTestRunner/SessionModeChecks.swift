import Foundation
import TokenNotchCore

func testSessionModes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let report = root.appendingPathComponent("report.json")
    let aggregator = QuotaAggregator(claudeProvider: ClaudeProvider(rateLimitsFileURL: report, projectsDirectoryURL: root),
        codexProvider: CodexProvider(sessionsRootURL: root),
        dailyTokenProvider: DailyTokenStatsProvider(claudeProjectsRoot: root, codexSessionsRoot: root))
    var rings = [ProviderKind.claude, .codex].map { RingItemConfig(id: $0.rawValue, kind: $0) }
    func read(_ configs: [RingItemConfig]) async -> [QuotaSnapshot] {
        await aggregator.refreshAll(settings: AppSettings(rings: configs))
    }
    let empty = await read(rings)
    try expect(empty.allSatisfy { !$0.status.isHealthyConnection && !$0.isLocalUsage }, "No session is offline")
    let stamp = ISO8601DateFormatter().string(from: Date())
    let rows = [
        #"{"timestamp":"\#(stamp)","payload":{"type":"token_count","rate_limits":null,"info":{"last_token_usage":{"input_tokens":5,"output_tokens":5}}}}"#,
        #"{"timestamp":"\#(stamp)","message":{"id":"a","usage":{"input_tokens":3,"output_tokens":7}}}"#
    ]
    let url = root.appendingPathComponent("sample.jsonl")
    try Data(rows.joined(separator:"\n").utf8).write(to:url)
    let local = await read(rings)
    for snap in local {
        try expect(snap.isLocalUsage && snap.lowestRemainingFraction == nil, "No invented quota for local tokens")
        let spec = snap.ringVisual(mapping: .outerWeeklyInnerFiveHour)
        try expectEqual(spec.mode, .activity)
        try expectEqual(spec.compactValueText, "10")
    }
    try Data(#"{"seven_day":{"used_percentage":20}}"#.utf8).write(to: report)
    let plan = #"{"timestamp":"\#(stamp)","payload":{"type":"token_count","rate_limits":{"secondary":{"used_percent":20}}}}"#
    try Data((rows + [plan]).joined(separator:"\n").utf8).write(to: url)
    let auto = await read(rings)
    try expect(auto.allSatisfy { !$0.isLocalUsage && $0.weeklyWindow?.remainingPercent == 80 && $0.weeklyTokens?.todayTokens == 10 }, "Prefer actual quota")
    for i in rings.indices { rings[i].sessionMode = .thirdParty }
    let forced = await read(rings)
    try expect(forced.allSatisfy { !$0.status.isHealthyConnection && $0.weeklyTokens?.todayTokens == 10 && $0.displayGroups.isEmpty }, "Missing API key cannot fall back to official plan")
    try expectEqual(try JSONDecoder().decode([RingItemConfig].self, from: JSONEncoder().encode(rings)), rings)
    for i in rings.indices { rings[i].sessionMode = .subscription }
    let sub = await read(rings)
    try expect(sub.allSatisfy { $0.weeklyWindow?.remainingPercent == 80 && $0.dailyRemaining == nil }, "Subscription ignores daily budget")
    try Data(rows.joined(separator:"\n").utf8).write(to:url)
    try FileManager.default.removeItem(at: report)
    let missing = await read(rings)
    try expect(missing.allSatisfy { !$0.status.isHealthyConnection && $0.weeklyTokens != nil }, "Explicit plan mode retains chart and explains missing quota")
}
