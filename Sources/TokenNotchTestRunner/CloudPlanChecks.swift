import Foundation
import TokenNotchCore

/// 注入临时命令验证真实参数、解析及错误处理，不运行用户安装的 bl / arkcli。
func testCloudPlans() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("mock cloud \(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let command = root.appendingPathComponent("quota-stub")

    func query(_ kind: ProviderKind, plan: String, arguments: String, json: String,
               exitCode: Int = 0, timeout: Bool = false) async throws -> QuotaSnapshot {
        let script = """
        #!/bin/sh
        [ "$*" = "\(arguments)" ] || exit 44
        \(timeout ? "exec /bin/sleep 3" : "")
        /bin/cat <<'PAYLOAD'
        \(json)
        PAYLOAD
        exit \(exitCode)
        """
        try script.write(to: command, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
        let provider = CloudPlanProvider(executable: command.path, timeout: timeout ? 0.15 : 3)
        var config = RingItemConfig(id: kind.rawValue, kind: kind)
        config.planID = plan
        return await provider.fetch(config: config)
    }

    let coding = "usage coding-plan --output json"
    let token = "usage token-plan --output json"
    let arkCoding = "usage plan --product coding-plan --format json"
    let arkAgent = "usage plan --product agent-plan --format json"
    let reset = Date(timeIntervalSince1970: 4_102_444_800)
    let bailian = try await query(.qwen, plan: "coding-plan", arguments: coding, json: """
    {"instanceType":"pro",
     "per5Hour":{"usedQuota":38,"totalQuota":100,"percentage":0.38,"resetTime":4102444800000},
     "perWeek":{"usedQuota":13,"totalQuota":100},
     "perBillMonth":{"percentage":1},
     "per1WeekPercentage":0.88}
    """)
    try expectEqual(bailian.status, .connected)
    try expectNear(bailian.fiveHourWindow?.remainingPercent ?? -1, 62)
    try expectEqual(bailian.fiveHourWindow?.resetsAt, reset)
    try expectNear(bailian.weeklyWindow?.remainingPercent ?? -1, 87)
    try expectEqual(bailian.monthlyWindow?.remainingPercent, 0)

    let personal = try await query(.qwen, plan: "token-plan", arguments: token, json: """
    {"hasQuotaData":true,"per5HourPercentage":0,"per1WeekPercentage":0.73,
     "per1WeekResetTime":4102444800000,"per1MonthPercentage":0.25,"perWeek":{"percentage":0.13}}
    """)
    try expectEqual(personal.fiveHourWindow?.remainingPercent, 100)
    try expectNear(personal.weeklyWindow?.remainingPercent ?? -1, 27)
    try expectEqual(personal.weeklyWindow?.resetsAt, reset)
    try expectEqual(personal.monthlyWindow?.remainingPercent, 75)

    let monthly = try await query(.qwen, plan: "token-plan", arguments: token,
                                  json: #"{"hasQuotaData":true,"per1MonthPercentage":0.9}"#)
    try expectEqual(monthly.status, .connected)
    try expect(monthly.fiveHourWindow == nil && monthly.weeklyWindow == nil, "Monthly must stay separate")
    try expectNear(monthly.monthlyWindow?.remainingPercent ?? -1, 10)
    let invalid = try await query(.qwen, plan: "coding-plan", arguments: coding, json: """
    {"per5Hour":{"percentage":0.33,"resetTime":1700000000000},
     "perWeek":{"percentage":true,"usedQuota":12,"totalQuota":100},
     "perBillMonth":{"usedQuota":5,"totalQuota":0,"percentage":0}}
    """)
    try expect(!invalid.status.isHealthyConnection, "Reject expired, boolean and zero-total windows")
    let empty = try await query(.qwen, plan: "token-plan", arguments: token,
                                json: #"{"hasQuotaData":false,"per5HourPercentage":0}"#)
    try expect(!empty.status.isHealthyConnection, "Missing data must not appear as 100%")

    let both = """
    {"viewer":{"user_name":"PRIVATE-SAMPLE"},
     "items":[
       {"product":"agent-plan","subscribed":true,"periods":[
         {"label":"5h","used":110,"total":125,"percent":88,"base_quota":100,"reward_quota":25},
         {"label":"weekly","percent":99,"reset_at":"2000-01-01T00:00:00+08:00"}]},
       {"product":"coding-plan","subscribed":true,"updated_at":1700000000000,"periods":[
         {"label":"session","percent":4.25,"reset_at":"2100-01-01T08:00:00+08:00"},
         {"label":"weekly","percent":0.56,"reset_at":"2100-01-01T00:00:00.500Z"},
         {"label":"monthly","percent":0}]}]}
    """
    let ark = try await query(.doubao, plan: "coding-plan", arguments: arkCoding, json: both)
    try expectEqual(ark.status, .connected)
    try expectNear(ark.fiveHourWindow?.remainingPercent ?? -1, 95.75)
    try expectEqual(ark.fiveHourWindow?.resetsAt, reset)
    try expectNear(ark.weeklyWindow?.remainingPercent ?? -1, 99.44)
    try expectEqual(ark.weeklyWindow?.resetsAt, reset.addingTimeInterval(0.5))
    try expect(ark.weeklyWindow?.recordedAt == nil, "Unspecified updated_at units must not invalidate the weekly plan")
    try expectEqual(ark.monthlyWindow?.remainingPercent, 100)
    try expect(!String(describing: ark).contains("PRIVATE-SAMPLE"), "Do not retain viewer identity")
    let agent = try await query(.doubao, plan: "agent-plan", arguments: arkAgent, json: both)
    try expectNear(agent.fiveHourWindow?.remainingPercent ?? -1, 12)
    try expect(agent.weeklyWindow == nil && agent.monthlyWindow == nil, "Never borrow another plan's quota")

    let now = reset.addingTimeInterval(-3_600)
    let modified = now.addingTimeInterval(-120)
    let arkData = Data(both.utf8)
    let blData = Data(#"{"perWeek":{"percentage":0.25,"resetTime":4102444800000}}"#.utf8)
    let localArk = CloudPlanProvider.parse(data: arkData, config: ark.config, now: now, recordedAt: modified)
    let localBl = CloudPlanProvider.parse(data: blData, config: bailian.config, now: now, recordedAt: modified)
    try expectEqual(localArk?.updatedAt, now)
    try expectEqual(localArk?.fiveHourWindow?.recordedAt, modified)
    try expectEqual(localArk?.weeklyWindow?.recordedAt, modified)
    try expectEqual(localArk?.monthlyWindow?.recordedAt, modified)
    try expectEqual(localBl?.weeklyWindow?.remainingPercent, 75)
    try expectEqual(localBl?.weeklyWindow?.recordedAt, modified)
    try expect(CloudPlanProvider.parse(data: arkData, config: bailian.config, now: now) == nil, "Reject Ark data for Bailian")
    try expect(CloudPlanProvider.parse(data: blData, config: ark.config, now: now) == nil, "Reject Bailian data for Ark")
    try expect(CloudPlanProvider.parse(data: blData, config: personal.config, now: now) == nil, "Reject a different plan")
    let expired = CloudPlanProvider.parse(data: blData, config: bailian.config, now: reset)
    try expect(expired?.status.isHealthyConnection == false, "Expired snapshots must not start a new cycle")

    for data in [
        #"{"items":[{"product":"coding-plan","subscribed":false,"periods":[{"label":"weekly","percent":20}]}]}"#,
        #"{"items":[{"product":"coding-plan","subscribed":true,"error":"PRIVATE-SAMPLE","periods":[{"label":"weekly","percent":20}]}]}"#,
        #"{"items":[{"product":"coding-plan","subscribed":true,"periods":[{"label":"weekly","percent":101},{"label":"session","percent":true}]}]}"#,
        #"{"items":[{"product":"agent-plan","subscribed":true,"periods":[{"label":"weekly","percent":20}]}]}"#,
        "PRIVATE-SAMPLE"
    ] {
        let failed = try await query(.doubao, plan: "coding-plan", arguments: arkCoding, json: data)
        try expect(!failed.status.isHealthyConnection, "Reject mismatched, unavailable, or invalid data")
        try expect(!String(describing: failed).contains("PRIVATE-SAMPLE"), "Do not include CLI diagnostics")
    }
    let auth = try await query(.qwen, plan: "coding-plan", arguments: coding, json: "login PRIVATE-SAMPLE", exitCode: 1)
    guard case .disconnected(let reason) = auth.status, reason.contains("bl auth login"), !reason.contains("PRIVATE-SAMPLE") else {
        throw TestFailure(description: "Expected sanitized authentication help")
    }
    let slow = try await query(.doubao, plan: "coding-plan", arguments: arkCoding, json: "{}", timeout: true)
    guard case .error(let message) = slow.status, message.contains("超时") else {
        throw TestFailure(description: "Expected a distinct timeout status")
    }
}
