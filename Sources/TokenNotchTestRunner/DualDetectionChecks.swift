import Foundation
import TokenNotchCore

func testDualDetection() async throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("dual-mode-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let root = home.appendingPathComponent("sessions")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let provider = CodexProvider(sessionsRootURL: root)
    let now = Date()
    let iso = ISO8601DateFormatter()
    let before = iso.string(from: now.addingTimeInterval(-90))
    let after = iso.string(from: now.addingTimeInterval(-20))
    let quota = #"{"timestamp":"\#(before)","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":24}}}}"#
    let api = #"{"timestamp":"\#(after)","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":23}},"rate_limits":null}}"#
    let blank = #"{"payload":{"type":"token_count","info":null,"rate_limits":null}}"#
    try expectEqual(CodexProvider.parseRateLimitsFromJSONLString(quota + "\n" + blank)?.fiveHour?.remainingPercent, 76)
    try expect(CodexProvider.parseRateLimitsFromJSONLString(quota + "\n" + api) == nil, "New null overrides quota")
    var config = RingItemConfig(id: "codex", kind: .codex)
    try Data(api.utf8).write(to: root.appendingPathComponent("relay.jsonl"))
    let file = root.appendingPathComponent("subscription.jsonl")
    try Data(quota.utf8).write(to: file)
    let auto = await provider.fetch(config: config)
    try expect(!auto.status.isHealthyConnection, "A touched old subscription file cannot win over a newer relay event")
    config.sessionMode = .subscription
    let sub = await provider.fetch(config: config)
    try expectEqual(sub.fiveHourWindow?.remainingPercent, 76)
    config.sessionMode = .automatic
    try Data(quota.replacingOccurrences(of: before, with: iso.string(from: now)).utf8).write(to: file)
    let back = await provider.fetch(config: config)
    try expectEqual(back.fiveHourWindow?.remainingPercent, 76)

    try ClaudeStatusLine.install(home: home)
    let report = home.appendingPathComponent(".tokennotch/claude_rate_limits.json")
    func sync(_ text: String) throws {
        let process = Process()
        process.environment = ["HOME": home.path]
        process.executableURL = home.appendingPathComponent(".tokennotch/claude_statusline_sync.sh")
        process.arguments = ["--forward"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(text.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        try expectEqual(process.terminationStatus, 0)
        try expectEqual(output.fileHandleForReading.readDataToEndOfFile(), Data((text + "\n").utf8))
    }
    let official = #"{"rate_limits":{"seven_day":{"used_percentage":12}}}"#
    try sync(official)
    try sync(#"{"truncated":"#)
    try expectEqual(LocalQuotaJSONParser.read(fileURL: report)?.weekly?.remainingPercent, 88)
    for payload in [#"{"model":{"id":"relay"}}"#, #"{"rate_limits":null,"model":{"id":"relay"}}"#] {
        try sync(payload)
        try expect(LocalQuotaJSONParser.read(fileURL: report) == nil, "Claude relay should clear stale weekly limits")
        try sync(official)
        try expectEqual(LocalQuotaJSONParser.read(fileURL: report)?.weekly?.remainingPercent, 88)
    }
}
