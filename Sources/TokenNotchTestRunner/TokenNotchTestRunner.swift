import Foundation
import TokenNotchCore

final class MockHTTPFetcher: HTTPFetching, @unchecked Sendable {
    let handler: (URLRequest) throws -> (Data, Int)
    init(handler: @escaping (URLRequest) throws -> (Data, Int)) { self.handler = handler }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, code) = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, response)
    }
}

private func weeklySnapshot(_ remaining: Double, at time: Date, reset: Date?, secondary: Double? = nil) -> QuotaSnapshot {
    let config = RingItemConfig(id: "test-ring", kind: .antigravity)
    func group(_ id: String, value: Double) -> QuotaGroup {
        QuotaGroup(id: id, title: id, fiveHourWindow: QuotaWindow(remainingPercent: 1, label: "5h"),
                   weeklyWindow: QuotaWindow(remainingPercent: value, resetsAt: reset, label: "week"))
    }
    var groups = [group("ag-gemini", value: remaining)]
    if let secondary { groups.append(group("ag-third-party", value: secondary)) }
    return QuotaSnapshot(id: config.id, config: config, status: .connected, groups: groups, updatedAt: time)
}

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private struct DelayedQuotaProvider: QuotaProvider {
    let delay: Duration

    func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        try? await Task.sleep(for: delay)
        return QuotaSnapshot(id: config.id, config: config, status: .connected,
                             weeklyWindow: QuotaWindow(remainingPercent: 71, label: "周额度"))
    }
}

@MainActor
private final class RefreshProgress {
    var indices: [Int] = []
}

private func withMockAgyHistory(_ test: (DailyTokenStatsProvider, URL, URL) throws -> Void) throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("mock-history-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let roots = ["app", "cli"].map { base.appendingPathComponent($0) }
    let logs = roots.map { $0.appendingPathComponent("session/.system_generated/logs") }
    for folder in logs { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
    try test(DailyTokenStatsProvider(antigravityBrainRoots: roots), logs[0], logs[1])
}

/// 用临时可执行文件验证 Process 的真实参数、退出状态和管道，不接触本机 agy。
func fetchMockAgy(
    _ script: String?,
    fallback: String? = nil,
    timeout: TimeInterval = 3,
    groupID: String? = nil
) async throws -> QuotaSnapshot {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent("mock agy \(UUID().uuidString)")
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }
    let executable = directory.appendingPathComponent("agy")
    let quota = directory.appendingPathComponent("quota.json")
    if let script {
        try ("#!/bin/sh\n" + script + "\n").write(to: executable, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }
    try fallback?.write(to: quota, atomically: true, encoding: .utf8)
    let provider = AntigravityProvider(quotaFileURL: quota, cliSearchPaths: [executable.path], timeout: timeout)
    return await provider.fetch(config: RingItemConfig(id: "antigravity", kind: .antigravity,
                                                       antigravityGroupID: groupID))
}

func expect(_ condition: Bool, _ message: String, file: String = #fileID, line: Int = #line) throws {
    if !condition {
        throw TestFailure(description: "[\(file):\(line)] \(message)")
    }
}

func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
    if a != b {
        throw TestFailure(description: "[\(file):\(line)] Expected \(a) == \(b). \(message)")
    }
}

func expectNear(_ a: Double, _ b: Double, tol: Double = 0.001, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
    if abs(a - b) > tol {
        throw TestFailure(description: "[\(file):\(line)] Expected \(a) ≈ \(b) (±\(tol)). \(message)")
    }
}

@main
struct TokenNotchTestRunner {
    static func main() async {
        // 显式指定时才访问本机日志或 CLI。常规测试不需要账号、网络或用户的额度文件。
        if CommandLine.arguments.contains("--check-antigravity-history") {
            guard let summary = DailyTokenStatsProvider().loadWeeklyTokens(for: .antigravity) else {
                print("近 7 天没有可用的 Antigravity 本机 Token 记录")
                exit(1)
            }
            print("本地日期\t输入\t输出\t缓存读取\t合计")
            for day in summary.days {
                print("\(day.dayKey)\t\(day.inputTokens)\t\(day.outputTokens)\t\(day.cachedTokens)\t\(day.totalTokens)")
            }
            print("近 7 天合计 \(summary.weekTotalTokens)")
            return
        }
        if CommandLine.arguments.contains("--check-codex-plan") {
            let snapshot = await CodexProvider().fetch(config: RingItemConfig(id: "codex", kind: .codex))
            guard let weekly = snapshot.weeklyWindow, let reset = weekly.resetsAt,
                  let plan = WeeklyPlanStore().plans(for: snapshot).values.first else {
                print("等待 Codex 写入有效的本周额度和重置时间")
                exit(1)
            }
            print("Codex 剩余 \(weekly.remainingPercent)% · 重置 \(ISO8601DateFormatter().string(from: reset))")
            print(L10n.weeklyPlanLine(plan, lang: .zhHans))
            print(L10n.weeklyPlanHelp(plan, lang: .zhHans))
            return
        }
        if CommandLine.arguments.contains("--check-antigravity") {
            let config = RingItemConfig(id: "antigravity", kind: .antigravity)
            let snapshot = await AntigravityProvider().fetch(config: config)
            guard snapshot.status == .connected, !snapshot.groups.isEmpty else {
                print("Antigravity CLI did not return any groups: \(snapshot.status)")
                exit(1)
            }
            let formatter = ISO8601DateFormatter()
            for group in snapshot.groups {
                for window in [group.fiveHourWindow, group.weeklyWindow].compactMap({ $0 }) {
                    let reset = window.resetsAt.map(formatter.string(from:)) ?? "—"
                    print("\(group.title) · \(window.label) · \(Int(window.remainingPercent.rounded()))% · \(reset)")
                }
            }
            return
        }
        var passed = 0
        var failed = 0

        func run(_ name: String, _ block: () async throws -> Void) async {
            do {
                try await block()
                passed += 1
                print("  [PASS] \(name)")
            } catch {
                failed += 1
                print("  [FAIL] \(name): \(error)")
            }
        }

        print("Running TokenNotchCore tests...")

        await run("testDoubaoDesktopSplit") { try await testDoubaoDesktopSplit() }

        await run("testDualRingOuterInnerMappingSwap") {
            let cfg = RingItemConfig(id: "claude", kind: .claude)
            let snap = QuotaSnapshot(
                id: "claude",
                config: cfg,
                status: .connected,
                fiveHourWindow: QuotaWindow(remainingPercent: 60, label: "5小时额度"),
                weeklyWindow: QuotaWindow(remainingPercent: 85, label: "周额度")
            )

            let outerWeekly = snap.ringVisual(mapping: .outerWeeklyInnerFiveHour)
            try expectEqual(outerWeekly.mode, .dual)
            try expectNear(outerWeekly.outerFraction, 0.85)
            try expectNear(outerWeekly.innerFraction ?? -1, 0.60)
            try expectEqual(outerWeekly.outerLabel, "周额度")
            try expectEqual(outerWeekly.innerLabel, "5小时")
            try expectEqual(outerWeekly.compactValueText, "85% · 60%")

            let outerFiveHour = snap.ringVisual(mapping: .outerFiveHourInnerWeekly)
            try expectEqual(outerFiveHour.mode, .dual)
            try expectNear(outerFiveHour.outerFraction, 0.60)
            try expectNear(outerFiveHour.innerFraction ?? -1, 0.85)
            try expectEqual(outerFiveHour.outerLabel, "5小时")
            try expectEqual(outerFiveHour.innerLabel, "周额度")
            try expectEqual(outerFiveHour.compactValueText, "60% · 85%")
        }

        await run("testSingleWindowFallsBackToSingleRing") {
            let cfg = RingItemConfig(id: "codex", kind: .codex)
            let snap = QuotaSnapshot(
                id: "codex",
                config: cfg,
                status: .connected,
                fiveHourWindow: QuotaWindow(remainingPercent: 72, label: "5小时额度"),
                weeklyWindow: nil
            )
            let spec = snap.ringVisual(mapping: .outerWeeklyInnerFiveHour)
            try expectEqual(spec.mode, .single)
            try expectNear(spec.outerFraction, 0.72)
            try expect(spec.innerFraction == nil, "Single window should have nil innerFraction")
            try expectEqual(spec.compactValueText, "72%")
        }

        await run("testCodexJSONLParsing") {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let future5h = Int(now.timeIntervalSince1970) + 7200
            let futureWeek = Int(now.timeIntervalSince1970) + 259200
            let jsonl = """
            {"type":"session_meta","payload":{"id":"abc"}}
            {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42.5,"window_minutes":300,"resets_at":\(future5h)},"secondary":{"used_percent":18.0,"window_minutes":10080,"resets_at":\(futureWeek)}}}}
            """
            let parsed = CodexProvider.parseRateLimitsFromJSONLString(jsonl, now: now)
            try expect(parsed != nil, "Expected parsed Codex rate limits")
            try expectNear(parsed?.fiveHour?.remainingPercent ?? -1, 57.5, tol: 0.01)
            try expectNear(parsed?.weekly?.remainingPercent ?? -1, 82.0, tol: 0.01)
            try expectEqual(parsed?.fiveHour?.resetsAt, Date(timeIntervalSince1970: TimeInterval(future5h)))
        }

        await run("testExpiredSnapshotWaitsForNewPeriod") {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let expired = Int(now.timeIntervalSince1970) - 600
            let jsonl = """
            {"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":90.0,"window_minutes":300,"resets_at":\(expired)}}}}
            """
            let parsed = CodexProvider.parseRateLimitsFromJSONLString(jsonl, now: now)
            try expect(parsed == nil, "An expired reading cannot confirm full quota")
            let old = Data(#"{"weekly":{"remaining_percent":4,"resets_at":\#(expired)},"five_hour":{"remaining_percent":12}}"#.utf8)
            let local = LocalQuotaJSONParser.parse(data: old, now: now)
            try expect(local?.weekly == nil, "Drop only expired windows")
            try expectEqual(local?.fiveHour?.remainingPercent, 12)
        }

        await run("testLocalClaudeStatusLineJSONParsing") {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let reset5h = Int(now.timeIntervalSince1970) + 3600
            let json = """
            {
              "rate_limits": {
                "five_hour": { "used_percentage": 35, "resets_at": \(reset5h) },
                "seven_day": { "used_percentage": 12 }
              }
            }
            """.data(using: .utf8)!
            let parsed = LocalQuotaJSONParser.parse(data: json, now: now)
            try expectNear(parsed?.fiveHour?.remainingPercent ?? -1, 65.0, tol: 0.01)
            try expectNear(parsed?.weekly?.remainingPercent ?? -1, 88.0, tol: 0.01)
        }

        await run("testDeepSeekBalanceFetchAndParse") {
            let responseJSON = """
            {
              "is_available": true,
              "balance_infos": [
                { "currency": "CNY", "total_balance": "42.50", "granted_balance": "2.50", "topped_up_balance": "40.00" }
              ]
            }
            """.data(using: .utf8)!
            let key = "sk-ds-test-" + UUID().uuidString
            let fetcher = MockHTTPFetcher { req in
                try expectEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
                try expectEqual(req.value(forHTTPHeaderField: "Cookie"), nil)
                try expectEqual(req.url?.absoluteString, "https://api.deepseek.com/user/balance")
                try expectEqual(req.httpMethod, "GET")
                return (responseJSON, 200)
            }
            let cfg = RingItemConfig(id: "deepseek", kind: .deepseek, usageSource: .apiKey)
            let snap = await KeyBalanceProvider.fetch(config: cfg, key: key, fetcher: fetcher)
            try expectEqual(snap.status, .connected)
            try expectEqual(snap.apiBalance?.formattedBalance, "¥42.50")
            try expectNear(snap.apiBalance?.progressFraction ?? -1, 0.425)
            let spec = snap.ringVisual(mapping: .outerWeeklyInnerFiveHour)
            try expectEqual(spec.mode, .single)
            try expectEqual(spec.compactValueText, "¥42.50")
        }

        await run("testNewAPITokenUsageParsing") {
            let responseJSON = """
            {
              "code": true,
              "data": {
                "total_granted": 10000000,
                "total_used": 2500000,
                "total_available": 7500000,
                "unlimited_quota": false
              }
            }
            """.data(using: .utf8)!
            let fetcher = MockHTTPFetcher { req in
                try expect(req.url?.absoluteString.hasSuffix("/api/usage/token") == true, "Expected /api/usage/token")
                return (responseJSON, 200)
            }
            var cfg = RingItemConfig(
                id: "relay-1",
                kind: .relayAPI,
                customName: "我的中转",
                referenceBudget: 20,
                currencySymbol: "$",
                relayProtocol: .newAPI,
                quotaPerUnit: 500_000,
                usageSource: .apiKey
            )
            cfg.keyEndpoint = "https://relay.example.com/v1"
            cfg.keyProtocol = "newAPI"
            let snap = await KeyBalanceProvider.fetch(config: cfg, key: "sk-relay-test", fetcher: fetcher)
            try expectEqual(snap.status, .connected)
            try expectNear(snap.apiBalance?.totalBalance ?? -1, 15.0)
            try expectNear(snap.apiBalance?.progressFraction ?? -1, 0.75)
            try expectEqual(snap.apiBalance?.formattedBalance, "$15.00")
        }

        await run("testSingleMergedBillingReport") {
            let sub = Data(#"{"hard_limit_usd":50}"#.utf8)
            let usage = Data(#"{"total_usage":1250}"#.utf8)
            let parsed = RelayAPIProvider.parseOpenAIBilling(
                subscriptionData: sub,
                usageData: usage,
                currencySymbol: "$",
                referenceBudget: 100
            )
            try expectEqual(parsed?.formattedBalance, "$37.50")
            try expect(
                RelayAPIProvider.parseOpenAIBilling(
                    subscriptionData: sub,
                    usageData: nil,
                    currencySymbol: "$",
                    referenceBudget: 100
                ) == nil,
                "An absent usage balance must not show as an unspent budget"
            )
        }

        await run("testNewAPIIntegerCodeAndRejectEmptyError") {
            let intCodeJSON = #"{"code": 200, "data": {"total_granted": 5000000, "total_used": 1000000, "total_available": 4000000}}"#.data(using: .utf8)!
            let parsed = RelayAPIProvider.parseNewAPITokenUsage(data: intCodeJSON, quotaPerUnit: 500_000, currencySymbol: "$", referenceBudget: 10)
            try expect(parsed != nil, "Should accept integer code: 200")
            try expectNear(parsed?.totalBalance ?? -1, 8.0)

            let falseCodeJSON = #"{"code": false, "data": {}}"#.data(using: .utf8)!
            let rejected1 = RelayAPIProvider.parseNewAPITokenUsage(data: falseCodeJSON, quotaPerUnit: 500_000, currencySymbol: "$", referenceBudget: 10)
            try expect(rejected1 == nil, "Should reject code: false")

            let emptyDataJSON = #"{"code": true, "data": {}}"#.data(using: .utf8)!
            let rejected2 = RelayAPIProvider.parseNewAPITokenUsage(data: emptyDataJSON, quotaPerUnit: 500_000, currencySymbol: "$", referenceBudget: 10)
            try expect(rejected2 == nil, "Should reject empty data object")
        }

        await run("testCloudPlans") { try await testCloudPlans() }
        await run("testGrok") { try await testGrok() }
        await run("testGrokBuildCLI") { try await testGrokBuildCLI() }
        await run("testPanelDocking") { try testPanelDocking() }
        await run("testDragPreviewBounds") { try testDragPreviewBounds() }
        await run("testFloatingPanelMotion") { try testFloatingPanelMotion() }
        await run("testGrabbedRingAcrossDisplays") { try testGrabbedRingAcrossDisplays() }
        await run("testQuotaForecasts") { try testQuotaForecasts() }
        await run("testPanelAnchorOnShortScreens") { try testPanelAnchorOnShortScreens() }
        await run("testPanelPreferencesMigration") { try testPanelPreferencesMigration() }
        await run("testPinnedRingsAndPrivacy") { try testPinnedRingsAndPrivacy() }
        await run("testDensityAndDragAnchors") { try testDensityAndDragAnchors() }
        await run("testLongestIndicatorFits") { try testLongestIndicatorFits() }
        await run("testMiniMax") { try await testMiniMax() }
        await run("testClaudeStatusLinePreservation") { try testClaudeStatusLinePreservation() }
        await run("testGemini") { try await testGemini() }
        await run("testLegacySettingsMigrationAndStripping") { try testLegacySettingsMigrationAndStripping() }
        await run("testSupportedProviderCatalogMigration") { try testSupportedProviderCatalogMigration() }
        await run("testMultiRelayManagement") { try testMultiRelayManagement() }
        await run("testNumericClampingAndPeakStoreEdges") { try testNumericClampingAndPeakStoreEdges() }
        await run("testConcurrentHistoryLockMerge") { try await testConcurrentHistoryLockMerge() }

        await run("testSettingsForwardCompatibleDecoding") {
            // 模拟旧版本缺失部分字段的 settings.json
            let partialJSON = #"{"edgePosition": "left"}"#.data(using: .utf8)!
            let decoded = try JSONDecoder().decode(AppSettings.self, from: partialJSON)
            try expectEqual(decoded.edgePosition, .left)
            try expectEqual(decoded.idleStyle, .thinIndicatorBar)
            try expectEqual(decoded.rings.count, AppSettings.defaultRings.count)
            try expectEqual(decoded.ringAppearance, RingAppearance())
            try expectEqual(decoded.effectiveRefreshSeconds, 60)
            try expectEqual(AppSettings(refreshIntervalSeconds: 5).effectiveRefreshSeconds, 30)
        }

        await run("testQuotaDisplayAndRemainingWarning") {
            var appearance = RingAppearance()
            try expectEqual(appearance.display, .remaining)
            try expectNear(appearance.display.fraction(0.23), 0.23)
            try expectEqual(appearance.display.percent(0.23), 23)
            appearance.display = .used
            appearance.alertBelow = 23
            try expectNear(appearance.display.fraction(0.23), 0.77)
            try expectEqual(appearance.display.percent(0.23), 77)
            try expectEqual(appearance.displayMode(for: .antigravity), .used)
            try expectEqual(appearance.displayMode(for: .deepseek), .remaining)
            try expectEqual(appearance.displayMode(for: .relayAPI), .remaining)
            try expect(appearance.isLow(0.2299), "Use unrounded remaining quota for warnings")
            try expect(!appearance.isLow(0.23) && !appearance.isLow(0.98), "Threshold is exclusive")
            try expectEqual(appearance.formattedPercent(0.2299, mode: .remaining), "<23%")
            try expectEqual(appearance.formattedPercent(0.2299, mode: .used), ">77%")
            try expectEqual(appearance.formattedPercent(0.23, mode: .used), "77%")
            appearance.alertBelow = 0
            try expect(!appearance.isLow(0), "Zero disables the warning")
        }

        await run("testPartialRingAppearanceSettings") {
            let data = Data(#"{"ringAppearance":{"palette":"unknown","showsValue":false,"alertBelow":150}}"#.utf8)
            let settings = try JSONDecoder().decode(AppSettings.self, from: data)
            try expectEqual(settings.ringAppearance.palette, .sunset)
            try expectEqual(settings.ringAppearance.display, .remaining)
            try expectEqual(settings.ringAppearance.alertBelow, 100)
            try expectEqual(settings.ringAppearance.showsValue, false)
        }

        await run("testSettingsPersistenceRoundTrip") {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokennotch_test_\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: tempURL) }
            let store = SettingsStore(fileURL: tempURL)
            var settings = AppSettings()
            settings.edgePosition = .right
            settings.idleStyle = .thinIndicatorBar
            settings.ringMapping = .outerFiveHourInnerWeekly
            settings.ringAppearance.palette = .iris
            settings.ringAppearance.display = .used
            settings.ringAppearance.showsValue = false
            settings.ringAppearance.alertBelow = 14
            settings.demoModeEnabled = true
            try store.save(settings)
            let loaded = store.load()
            try expectEqual(loaded, settings)
        }

        await run("testDefaultSettingsHaveThreePrimaryRings") {
            let settings = AppSettings()
            let enabledIDs = settings.rings.filter(\.isEnabled).map(\.id)
            try expectEqual(enabledIDs, ["claude", "codex", "antigravity"])
            try expectEqual(settings.edgePosition, .top)
            try expectEqual(settings.idleStyle, .thinIndicatorBar)
        }

        await run("testAgyUsageTextParsing") {
            let sampleOutput = """
            \u{001B}[1mAntigravity Quota\u{001B}[0m
            5-hour quota: 89% remaining
            Weekly quota: 97% remaining
            """
            let parsed = AntigravityProvider.parseAgyUsageOutput(sampleOutput)
            try expect(parsed != nil, "Should parse agy usage output")
            try expectNear(parsed?.fiveHour?.remainingPercent ?? -1, 89.0, tol: 0.01)
            try expectNear(parsed?.weekly?.remainingPercent ?? -1, 97.0, tol: 0.01)

            let usedOutput = """
            5h limit: 25% used
            7-day limit: 10% used
            """
            let parsedUsed = AntigravityProvider.parseAgyUsageOutput(usedOutput)
            try expectNear(parsedUsed?.fiveHour?.remainingPercent ?? -1, 75.0, tol: 0.01)
            try expectNear(parsedUsed?.weekly?.remainingPercent ?? -1, 90.0, tol: 0.01)
        }

        await run("testAgyOfficialUsageOutput") {
            let table = """
            Gemini Models\tWeekly Limit Remaining\t83%\t2030-01-05T08:30:14Z
            Gemini Models\tFive Hour Limit Remaining\t94%\t2030-01-01T08:20:04Z
            Claude and GPT models\tWeekly Limit Remaining\t100%\t
            Claude and GPT models\tFive Hour Limit Remaining\t100%\t
            """
            let parsed = AntigravityProvider.parseAgyUsageOutput(table)
            try expectNear(parsed?.fiveHour?.remainingPercent ?? -1, 94)
            try expectNear(parsed?.weekly?.remainingPercent ?? -1, 83)
            try expectEqual(parsed?.fiveHour?.resetsAt, ISO8601DateFormatter().date(from: "2030-01-01T08:20:04Z"))
        }

        await run("testAgyDoesNotCombineDifferentModelGroups") {
            let table = """
            Claude and GPT models\tWeekly Limit Remaining\t60%\t
            Gemini Models\t5-hour Limit Remaining\t0%\t
            """
            let parsed = AntigravityProvider.parseAgyUsageOutput(table)
            try expectNear(parsed?.fiveHour?.remainingPercent ?? -1, 0)
            try expect(parsed?.weekly == nil, "No Gemini weekly limit was reported")
        }

        await run("testAgyDiscoveryAndRealisticJSON") {
            try expectEqual(AntigravityProvider.defaultCLISearchPaths.first,
                            FileManager.default.homeDirectoryForCurrentUser.path + "/.gemini/bin/agy")
            let script = #"""
            [ "$*" = "usage --json" ] && [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] || exit 1
            /bin/cat <<'JSON'
            {
              "status": "SUCCESS", "usage": {"total_tokens": 0},
              "response": "Gemini Models\tWeekly Limit Remaining\t83%\t",
              "command": {"name": "usage", "data": {"groups": [
                {"name": "Claude and GPT models", "buckets": [
                  {"id": "3p-5h", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"},
                  {"id": "3p-weekly", "remaining_fraction": 0}]},
                {"name": "Gemini Models", "buckets": [
                  {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.82637, "reset_time": "2030-01-05T08:30:14Z"},
                  {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.93621, "reset_time": "2030-01-01T08:20:04.500Z"}]}
              ]}}
            }
            JSON
            """#
            let main = try await fetchMockAgy(script, fallback: #"{"weekly":{"remaining_percent":20}}"#)
            try expectEqual(main.status, .connected)
            try expectEqual(main.groups.map(\.id), ["ag-gemini", "ag-third-party"])
            try expectNear(main.weeklyWindow?.remainingPercent ?? -1, 82.637)
            try expectNear(main.fiveHourWindow?.remainingPercent ?? -1, 93.621)
            let reset = ISO8601DateFormatter().date(from: "2030-01-01T08:20:04Z")?.addingTimeInterval(0.5)
            try expectEqual(main.fiveHourWindow?.resetsAt, reset)
            try expectEqual(main.weeklyWindow?.resetsAt, ISO8601DateFormatter().date(from: "2030-01-05T08:30:14Z"))
            try expectEqual(main.ringVisual(mapping: .outerWeeklyInnerFiveHour).compactValueText, "83% · 94%")
            let other = try await fetchMockAgy(script, groupID: "ag-third-party")
            try expectEqual(other.groups.map(\.id), ["ag-third-party", "ag-gemini"])
            try expectNear(other.weeklyWindow?.remainingPercent ?? -1, 0)
            try expectNear(other.fiveHourWindow?.remainingPercent ?? -1, 100)
            try expect(other.fiveHourWindow?.resetsAt == nil, "Epoch does not indicate a real reset")
            try expectEqual(other.ringVisual(mapping: .outerWeeklyInnerFiveHour).compactValueText, "0% · 100%")
        }

        await run("testAgyJSONRejectsErrorsCountsAndInvalidFractions") {
            for raw in [
                #"{"status":"ERROR","response":"Weekly limit 92%"}"#,
                #"{"status":"SUCCESS","usage":{"total_tokens":125}}"#,
                #"{"command":{"data":{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_count":250},{"window":"5h","remaining_fraction":true}]}]}}}"#,
                #"{"command":{"data":{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_fraction":-0.5},{"window":"5h","remaining_fraction":7}]}]}}}"#
            ] {
                try expect(AntigravityProvider.parseAgyUsageOutput(raw) == nil, "Invalid quota returned a window")
            }
            let table = #"{"status":"SUCCESS","response":"Gemini Models\tFive Hour Limit Remaining\t76%\t2030-01-01T08:10:00Z\n"}"#
            let parsed = AntigravityProvider.parseAgyUsageOutput(table)
            try expectNear(parsed?.fiveHour?.remainingPercent ?? -1, 76)
            try expect(parsed?.weekly == nil, "Single-window output cannot imply a weekly quota")
        }

        await run("testAgyLegacyFlagAndLargeStderr") {
            let snap = try await fetchMockAgy(#"""
            if [ "$2" = "--json" ]; then echo "unknown flag: --json" >&2; exit 2; fi
            [ "$*" = "usage" ] || exit 3
            /usr/bin/head -c 98304 /dev/zero >&2
            echo 'Five Hour Limit Remaining 38%'
            """#)
            try expectEqual(snap.status, .connected)
            try expectNear(snap.fiveHourWindow?.remainingPercent ?? -1, 38)
            try expectEqual(snap.ringVisual(mapping: .outerWeeklyInnerFiveHour).mode, .single)
        }

        await run("testAgyAccessErrorsTimeoutAndLocalFallback") {
            let missing = try await fetchMockAgy(nil)
            guard case .disconnected(let missingReason) = missing.status else { throw TestFailure(description: "Missing CLI") }
            let login = try await fetchMockAgy("echo 'please sign in example@invalid.test' >&2; exit 1")
            guard case .disconnected(let hint) = login.status else { throw TestFailure(description: "Login required") }
            try expect(hint.contains("登录") && !hint.contains("@") && hint != missingReason, "Show a safe login hint")
            let malformed = try await fetchMockAgy("echo 'bad data'")
            guard case .error = malformed.status else { throw TestFailure(description: "Unrecognized CLI output") }
            let timeout = try await fetchMockAgy("exec /bin/sleep 4", timeout: 0.15)
            guard case .error(let message) = timeout.status, message.contains("超时") else {
                throw TestFailure(description: "Should report timeout distinctly")
            }
            let local = try await fetchMockAgy("exit 1", fallback: #"{"weekly":{"remaining_percent":33}}"#)
            try expectEqual(local.status, .connected)
            try expectNear(local.weeklyWindow?.remainingPercent ?? -1, 33)
            try expect(local.groups.isEmpty, "Do not label local windows as CLI groups")
        }

        await run("testAgyIgnoresCountdownAndStartupNoise") {
            let text = "Weekly limit: 82% remaining, resets in 5h"
            let quota = AntigravityProvider.parseAgyUsageOutput(text)
            try expectNear(quota?.weekly?.remainingPercent ?? -1, 82)
            try expect(quota?.fiveHour == nil, "Reset duration is not a quota window")
            let preamble = #"{"status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t82%\t","note":"used some of a 5-hour limit"}"#
            let wrapped = AntigravityProvider.parseAgyUsageOutput("CLI update available\n" + preamble)
            try expectNear(wrapped?.weekly?.remainingPercent ?? -1, 82)
            try expect(wrapped?.fiveHour == nil, "Do not parse a JSON description as a quota")
        }

        await run("testSlowAgyDoesNotBlockCodex") {
            let unused = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let aggregator = QuotaAggregator(
                codexProvider: DelayedQuotaProvider(delay: .zero),
                antigravityProvider: DelayedQuotaProvider(delay: .milliseconds(200)),
                dailyTokenProvider: DailyTokenStatsProvider(codexSessionsRoot: unused, antigravityBrainRoots: [])
            )
            let settings = AppSettings(rings: [
                RingItemConfig(id: "antigravity", kind: .antigravity),
                RingItemConfig(id: "codex", kind: .codex)
            ])
            let progress = await MainActor.run { RefreshProgress() }
            let snapshots = await aggregator.refreshAll(settings: settings,
                onQuota: { index, _ in progress.indices.append(index) },
                onSnapshot: { index, _ in progress.indices.append(index + 10) })
            let arrival = await MainActor.run { progress.indices }
            try expectEqual(arrival, [1, 11, 0, 10], "Each quota must arrive before its history and independent of the slow CLI")
            try expectEqual(snapshots.map(\.id), ["antigravity", "codex"])
        }

        await run("testAgyPreferredGroupPersistenceAndFallback") {
            let old = Data(#"{"id":"antigravity","kind":"antigravity"}"#.utf8)
            var ring = try JSONDecoder().decode(RingItemConfig.self, from: old)
            try expect(ring.antigravityGroupID == nil, "Old settings choose Gemini automatically")
            ring.antigravityGroupID = "ag-third-party"
            let restored = try JSONDecoder().decode(RingItemConfig.self, from: JSONEncoder().encode(ring))
            let demo = QuotaAggregator.demoSnapshot(for: restored)
            try expectEqual(demo.groups.first?.id, ring.antigravityGroupID)
            try expectNear(demo.fiveHourWindow?.remainingPercent ?? -1, 100)
            ring.antigravityGroupID = "missing"
            try expectEqual(QuotaAggregator.demoSnapshot(for: ring).groups.first?.id, "ag-gemini")
        }

        await run("testAgyLocalCalendarWindowAndMidnight") {
            try withMockAgyHistory { provider, folder, _ in
                let calendar = Calendar.current
                let midnight = calendar.startOfDay(for: Date())
                let first = calendar.date(byAdding: .day, value: -6, to: midnight)!
                let now = midnight.addingTimeInterval(3600)
                let iso = ISO8601DateFormatter()
                func row(_ date: Date, _ count: Int) -> String {
                    #"{"created_at":"\#(iso.string(from: date))","input_tokens":\#(count)}"#
                }
                let lines = [
                    row(first.addingTimeInterval(-1), 1000), row(first, 1),
                    row(midnight.addingTimeInterval(-1), 2), row(midnight, 3),
                    row(now, 4), row(now.addingTimeInterval(1), 1000)
                ]
                try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("transcript.jsonl"),
                                                        atomically: true, encoding: .utf8)
                let summary = provider.loadWeeklyTokens(for: .antigravity, now: now)
                try expectEqual(summary?.days.map(\.totalTokens), [1, 0, 0, 0, 0, 2, 7])
                try expectEqual(summary?.weekTotalTokens, 10)
            }
        }

        await run("testAgyHistoryMirrorsRewindAndRefresh") {
            try withMockAgyHistory { provider, app, cli in
                let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
                let iso = ISO8601DateFormatter()
                iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let timestamp = iso.string(from: now.addingTimeInterval(-0.5))
                let row = #"{"type":"PLANNER_RESPONSE","created_at":"\#(timestamp)","step_index":1,"status":"DONE","input_tokens":5,"cache_read_tokens":70,"output_tokens":7,"thinking_tokens":3}"#
                let short = app.appendingPathComponent("transcript.jsonl")
                for file in [short, app.appendingPathComponent("transcript_full.jsonl"), cli.appendingPathComponent("transcript.jsonl")] {
                    try (row + "\n").write(to: file, atomically: true, encoding: .utf8)
                }
                let summary = provider.loadWeeklyTokens(for: .antigravity, now: now)
                try expectEqual(summary?.todayTokens, 82)
                try expectEqual(provider.loadWeeklyTokens(for: .antigravity, now: now), summary)
                let next = #"{"type":"CHECKPOINT","created_at":"\#(iso.string(from: now))","step_index":1,"output_tokens":8}"#
                let handle = try FileHandle(forWritingTo: short)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data((next + "\n").utf8))
                try handle.close()
                let updated = provider.loadWeeklyTokens(for: .antigravity, now: now)
                try expectEqual(updated?.todayTokens, 90)
                try expectEqual(updated?.days.last?.inputTokens, 5)
                try expectEqual(updated?.days.last?.outputTokens, 15)
                try expectEqual(updated?.days.last?.cachedTokens, 70)
            }
        }

        await run("testAgyIncompleteRowsAndFullTranscriptFallback") {
            try withMockAgyHistory { provider, folder, _ in
                let now = Date()
                let time = ISO8601DateFormatter().string(from: now)
                let short = folder.appendingPathComponent("transcript.jsonl")
                let full = folder.appendingPathComponent("transcript_full.jsonl")
                let bad = """
                {"created_at":"\(time)","status":"ACTIVE","input_tokens":999}
                {"created_at":"\(time)","input_tokens":-5}
                {"created_at":"\(time)","cache_read_tokens":0}
                {"created_at":"bad date","output_tokens":8}
                {"input_tokens":
                """
                try bad.write(to: short, atomically: true, encoding: .utf8)
                try expect(provider.loadWeeklyTokens(for: .antigravity, now: now) == nil, "No usable rows")
                let valid = #"{"created_at":"\#(time)","cache_read_tokens":17}"#
                try valid.write(to: full, atomically: true, encoding: .utf8)
                try expectEqual(provider.loadWeeklyTokens(for: .antigravity, now: now)?.todayTokens, 17)
                try FileManager.default.removeItem(at: short)
                try expectEqual(provider.loadWeeklyTokens(for: .antigravity, now: now)?.weekTotalTokens, 17)
            }
        }

        // 只在临时目录中生成稀疏日志，逐 MiB 加换行，避免单条占用 81 MiB。
        func withLargeSessionLog(
            _ kind: ProviderKind, _ test: (URL, String, () -> WeeklyTokenSummary?) throws -> Void
        ) throws {
            let fm = FileManager.default
            let base = fm.temporaryDirectory.appendingPathComponent("mock-sessions-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: base) }
            let codex = base.appendingPathComponent("sessions")
            let claude = base.appendingPathComponent("projects")
            let directory = (kind == .codex ? codex : claude).appendingPathComponent("nested")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("session.jsonl")
            try Data().write(to: file)
            do {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                for mib in 1...81 {
                    try handle.seek(toOffset: UInt64(mib) << 20)
                    try handle.write(contentsOf: Data([0x0a]))
                }
            }
            let provider = DailyTokenStatsProvider(claudeProjectsRoot: claude, codexSessionsRoot: codex, antigravityBrainRoots: [])
            let now = Date()
            try test(file, ISO8601DateFormatter().string(from: now)) {
                provider.loadWeeklyTokens(for: kind, now: now)
            }
        }

        func appendSessionData(_ text: String, to file: URL) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }

        await run("testCodexLargeLogAppendTruncateAndReplace") {
            try withLargeSessionLog(.codex) { file, stamp, read in
                func row(_ input: Int, running: Int) -> String {
                    #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(running)},"last_token_usage":{"input_tokens":\#(input),"cached_input_tokens":3,"output_tokens":4,"total_tokens":\#(input + 4)}}}}"# + "\n"
                }
                let first = row(16, running: 20)
                try appendSessionData(first, to: file)
                let original = read()
                try expectEqual(original?.todayTokens, 20)
                try expectEqual(read(), original)

                // 跨刷新去重，并覆盖扫描时下一行只写了一半的情况。
                let next = row(26, running: 50)
                try appendSessionData(first + String(next.prefix(80)), to: file)
                try expectEqual(read(), original)
                try appendSessionData(String(next.dropFirst(80)), to: file)
                let updated = read()
                try expectEqual(updated?.weekTotalTokens, 50)
                try expectEqual(updated?.days.last?.inputTokens, 36)
                try expectEqual(updated?.days.last?.outputTokens, 8)
                try expectEqual(updated?.days.last?.cachedTokens, 6)

                try row(33, running: 37).write(to: file, atomically: false, encoding: .utf8)
                try expectEqual(read()?.todayTokens, 37)
                try row(45, running: 49).write(to: file, atomically: true, encoding: .utf8)
                try expectEqual(read()?.todayTokens, 49)
            }
        }

        await run("testClaudeLargeLogDeduplicatesAcrossCachedAndNewFiles") {
            try withLargeSessionLog(.claude) { file, stamp, read in
                func row(_ id: String, input: Int) -> String {
                    #"{"timestamp":"\#(stamp)","message":{"id":"\#(id)","usage":{"input_tokens":\#(input),"output_tokens":2,"cache_creation_input_tokens":3,"cache_read_input_tokens":5}}}"# + "\n"
                }
                let first = row("msg_1", input: 11)
                try appendSessionData(first, to: file)
                let original = read()
                try expectEqual(original?.todayTokens, 21)
                try expectEqual(read(), original)

                let copy = file.deletingLastPathComponent().appendingPathComponent("copy.jsonl")
                try (first + row("msg_2", input: 22)).write(to: copy, atomically: true, encoding: .utf8)
                let merged = read()
                try expectEqual(merged?.weekTotalTokens, 53)
                try expectEqual(merged?.days.last?.cachedTokens, 16)
                try FileManager.default.removeItem(at: file)
                try expectEqual(read(), merged)
                try appendSessionData(first + row("msg_3", input: 1), to: copy)
                try expectEqual(read()?.todayTokens, 64)
                try FileManager.default.removeItem(at: copy)
                try expect(read() == nil, "Deleted logs must not leave stale usage")
            }
        }

        await run("testDualDetection") { try await testDualDetection() }
        await run("testSessionModes") { try await testSessionModes() }
        await run("testKeychainBinding") { try testKeychainBinding() }
        await run("testCustomBilling") { try await testCustomBilling() }
        await run("testKeyBalance") { try await testKeyBalance() }
        await run("testKeyRouting") { try await testKeyRouting() }
        await run("testHourlyUsage") { try testHourlyUsage() }
        await run("testDailyTokenParsingAndDeduplication") {
            let now = Date(timeIntervalSince1970: 1_800_000_000) // fixed anchor
            let dayMetas = DailyTokenStatsProvider.recentSevenDayKeys(now: now)
            let todayKey = dayMetas.last!.dayKey
            let validKeys = Set(dayMetas.map(\.dayKey))

            let isoFmt = ISO8601DateFormatter()
            isoFmt.formatOptions = [.withInternetDateTime]
            let todayISO = isoFmt.string(from: now)

            // 1) Codex 去重测试：两条连续相同 total_token_usage.total_tokens 只计一次
            let codexJSONL = """
            {"timestamp":"\(todayISO)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":5000},"last_token_usage":{"input_tokens":4000,"cached_input_tokens":3000,"output_tokens":1000,"total_tokens":5000}}}}
            {"timestamp":"\(todayISO)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":5000},"last_token_usage":{"input_tokens":4000,"cached_input_tokens":3000,"output_tokens":1000,"total_tokens":5000}}}}
            {"timestamp":"\(todayISO)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":8000},"last_token_usage":{"input_tokens":2000,"cached_input_tokens":500,"output_tokens":1000,"total_tokens":3000}}}}
            """
            var codexAccum: [String: (input: Int64, output: Int64, cached: Int64, total: Int64)] = [:]
            DailyTokenStatsProvider.accumulateCodexJSONL(content: codexJSONL, fallbackDate: now, validKeys: validKeys, into: &codexAccum)
            try expectEqual(codexAccum[todayKey]?.total, 8000)
            try expectEqual(codexAccum[todayKey]?.cached, 3500)
            try expectEqual(codexAccum[todayKey]?.output, 2000)

            // 2) Claude Code 按 message.id 去重测试
            let claudeJSONL = """
            {"timestamp":"\(todayISO)","message":{"id":"msg_1","usage":{"input_tokens":1000,"output_tokens":200,"cache_creation_input_tokens":500,"cache_read_input_tokens":3000}}}
            {"timestamp":"\(todayISO)","message":{"id":"msg_1","usage":{"input_tokens":1000,"output_tokens":200,"cache_creation_input_tokens":500,"cache_read_input_tokens":3000}}}
            {"timestamp":"\(todayISO)","message":{"id":"msg_2","usage":{"input_tokens":500,"output_tokens":300,"cache_creation_input_tokens":0,"cache_read_input_tokens":1000}}}
            """
            var claudeAccum: [String: (input: Int64, output: Int64, cached: Int64, total: Int64)] = [:]
            var seen: Set<String> = []
            DailyTokenStatsProvider.accumulateClaudeJSONL(content: claudeJSONL, validKeys: validKeys, seenMessageIDs: &seen, into: &claudeAccum)
            try expectEqual(claudeAccum[todayKey]?.total, 6500)
            try expectEqual(WeeklyTokenSummary.formatTokenCount(382_800_000), "382.8M")
            try expectEqual(WeeklyTokenSummary.formatTokenCount(14_200), "14.2K")
        }

        let start = Date(timeIntervalSince1970: 1_800_003_167)
        let day = WeeklyQuotaPlan.dayLength
        let reset = start.addingTimeInterval(day * 7)

        await run("testResetDay2PercentHasRoomInDailyPlan") {
            let store = WeeklyPlanStore()
            let sample = weeklySnapshot(98, at: start.addingTimeInterval(1800), reset: reset)
            guard let plan = store.plans(for: sample)["ag-gemini"] else { throw TestFailure(description: "Missing day 1") }
            try expectEqual(plan.day, 1)
            try expectEqual(plan.dayEndsAt, start.addingTimeInterval(day))
            try expectNear(plan.allocation, 100 / 7)
            try expectNear(plan.leftInPlan ?? -1, 100 / 7 - 2)
            try expectNear(plan.targetRemainingFraction ?? -1, 6 / 7)
            try expectEqual(plan.usedThisDay, 2)
            try expectEqual(plan.previousDayUsed, nil)
            try expect(!RingAppearance().isLow(0.98), "The weekly planning guide must not trigger a low quota warning")
            let line = L10n.weeklyPlanLine(plan, lang: .zhHans)
            try expect(line.contains("14.3%") && line.contains("12.3%") && !line.contains("透支"), line)
            try expect(L10n.weeklyPlanLine(plan, lang: .en).contains("Day 1"), "English daily plan missing")
        }

        await run("testRebalanceAfter24HoursAndPersistByGroup") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("plan.json")
            let store = WeeklyPlanStore(fileURL: file)
            _ = store.plans(for: weeklySnapshot(80, at: start.addingTimeInterval(3600), reset: reset, secondary: 94))
            let closing = weeklySnapshot(80, at: start.addingTimeInterval(day - 5), reset: reset, secondary: 94)
            let first = store.plans(for: closing)
            try expectEqual(first["ag-gemini"]?.leftInPlan, 0)
            if let plan = first["ag-gemini"] {
                try expect(L10n.weeklyPlanLine(plan, lang: .zhHans).contains("多用 5.7%"), "Exceeding a plan is not a new account limit")
            }
            try expectEqual(first["ag-gemini"]?.day, 1)
            let reopened = WeeklyPlanStore(fileURL: file)
            let second = reopened.plans(for: weeklySnapshot(79, at: start.addingTimeInterval(day), reset: reset, secondary: 92))
            try expectEqual(second["ag-gemini"]?.day, 2)
            try expectNear(second["ag-gemini"]?.allocation ?? -1, 80 / 6)
            try expectNear(second["ag-gemini"]?.leftInPlan ?? -1, 80 / 6 - 1)
            try expectEqual(second["ag-gemini"]?.previousDayUsed, 20)
            try expectEqual(second["ag-third-party"]?.previousDayUsed, 6)
            try expectNear(second["ag-third-party"]?.allocation ?? -1, 94 / 6)
            let later = reopened.plans(for: weeklySnapshot(70, at: start.addingTimeInterval(2 * day - 60), reset: reset))
            try expectNear(later["ag-gemini"]?.allocation ?? -1, 80 / 6)
            let third = reopened.plans(for: weeklySnapshot(65, at: start.addingTimeInterval(2 * day + 60), reset: reset))
            try expectEqual(third["ag-gemini"]?.previousDayUsed, 10)
            try expectEqual(third["ag-gemini"]?.completedDayAverage, 15)
            try expectEqual(third["ag-gemini"]?.allocation, 14)
            try expectEqual(third["ag-gemini"]?.leftInPlan, 9)
            try expectNear(third["ag-gemini"]?.targetRemainingFraction ?? -1, 0.56)
        }

        await run("testCodexRecheckingOldLogsDoesNotInventAClosingBalance") {
            let store = WeeklyPlanStore()
            let cfg = RingItemConfig(id: "codex", kind: .codex)
            func sample(_ remaining: Int, recordedAt: Date, refreshedAt: Date) throws -> QuotaSnapshot {
                let stamp = ISO8601DateFormatter().string(from: recordedAt)
                let raw = #"{"timestamp":"\#(stamp)","payload":{"rate_limits":{"secondary":{"used_percent":\#(100 - remaining),"resets_at":\#(Int(reset.timeIntervalSince1970))}}}}"#
                let parsed = CodexProvider.parseRateLimitsFromJSONLString(raw, now: refreshedAt, fileDate: refreshedAt)
                try expectEqual(parsed?.weekly?.recordedAt, recordedAt)
                return QuotaSnapshot(id: cfg.id, config: cfg, status: .connected, weeklyWindow: parsed?.weekly, updatedAt: refreshedAt)
            }
            let closingTime = start.addingTimeInterval(day - 30)
            let next = start.addingTimeInterval(day + 300)
            let stale = try sample(81, recordedAt: start.addingTimeInterval(7200), refreshedAt: closingTime)
            _ = store.plans(for: stale)
            let today = try sample(78, recordedAt: next, refreshedAt: next)
            try expectEqual(store.plans(for: today).values.first?.isEstimate, true)
            let freshStore = WeeklyPlanStore()
            let fresh = try sample(80, recordedAt: closingTime, refreshedAt: next)
            let beforeTodayPlan = freshStore.plans(for: fresh).values.first
            try expectEqual(beforeTodayPlan?.isEstimate, true)
            // 换日后尚未产生当日新会话时，仍应画出基于最近已知余量的估算白线（80% - 80%/6）
            try expectNear(beforeTodayPlan?.targetRemainingFraction ?? -1, (80.0 - 80.0 / 6.0) / 100.0)
            let observed = freshStore.plans(for: today).values.first
            try expectEqual(observed?.openingPercent, 80)
            try expectEqual(observed?.usedThisDay, 2)
            try expectEqual(observed?.previousDayUsed, 20)
        }

        await run("testMissingDataAndNewCycleNeverCarryAnOldBudget") {
            let store = WeeklyPlanStore()
            let unknown = weeklySnapshot(50, at: start, reset: nil)
            try expect(store.plans(for: unknown).isEmpty, "Only the weekly window with known reset should be planned")
            try expect(store.plans(for: weeklySnapshot(1, at: start.addingTimeInterval(-1), reset: reset)).isEmpty, "Outside window")
            _ = store.plans(for: weeklySnapshot(77, at: start, reset: reset))
            let gap = store.plans(for: weeklySnapshot(72, at: start.addingTimeInterval(day + 10), reset: reset))
            try expectEqual(gap["ag-gemini"]?.isEstimate, true)
            try expectEqual(gap["ag-gemini"]?.allocation, 12)
            try expectNear(gap["ag-gemini"]?.targetRemainingFraction ?? -1, 0.60)
            let later = store.plans(for: weeklySnapshot(55, at: start.addingTimeInterval(day + 80), reset: reset))
            try expectNear(later["ag-gemini"]?.targetRemainingFraction ?? -1, 0.60)
            try expectEqual(gap["ag-gemini"]?.usedThisDay, nil)
            _ = store.plans(for: weeklySnapshot(8, at: reset.addingTimeInterval(-day - 5), reset: reset))
            let last = store.plans(for: weeklySnapshot(5, at: reset.addingTimeInterval(-5), reset: reset))
            try expectEqual(last["ag-gemini"]?.day, 7)
            try expectEqual(last["ag-gemini"]?.leftInPlan, 5)
            try expectEqual(last["ag-gemini"]?.targetRemainingFraction, 0)
            try expect(store.plans(for: weeklySnapshot(5, at: reset, reset: reset)).isEmpty, "Stale snapshot at reset")
            let restart = store.plans(for: weeklySnapshot(98, at: reset, reset: reset.addingTimeInterval(day * 7)))
            try expectEqual(restart["ag-gemini"]?.day, 1)
            try expectEqual(restart["ag-gemini"]?.previousDayUsed, nil)
            try expectNear(restart["ag-gemini"]?.allocation ?? -1, 100 / 7)
        }

        await run("testQuotaUsageProjectionSafeAndExhaustion") {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let fiveHours: TimeInterval = 5 * 3600

            // 1) 过了一半时间（剩 50% 时间）剩 70% 额度 -> 比匀速少用 20.0 个百分点，预计重置前还剩 40%
            let safeWin = QuotaWindow(remainingPercent: 70, resetsAt: now.addingTimeInterval(2.5 * 3600), label: "5小时额度")
            let safeProj = safeWin.project(windowDuration: fiveHours, now: now)
            try expect(safeProj != nil, "Safe projection should exist")
            try expectEqual(safeProj?.isOverdraft, false)
            try expectEqual(safeProj?.inlinePaceTag, "比匀速少用 20.0 个百分点")
            try expectEqual(safeProj?.willExhaustBeforeReset, false)
            try expectNear(safeProj?.projectedRemainingAtReset ?? -1, 40.0, tol: 0.1)

            // 2) 5h 窗口还剩 2小时29分（49.67% 时间），当前剩 49% -> 比匀速多用 0.7 个百分点
            let overdraftWin = QuotaWindow(remainingPercent: 49, resetsAt: now.addingTimeInterval(149 * 60), label: "5小时额度")
            let overdraftProj = overdraftWin.project(windowDuration: fiveHours, now: now)
            try expect(overdraftProj != nil, "Overdraft projection should exist")
            try expectEqual(overdraftProj?.isOverdraft, true)
            try expectEqual(overdraftProj?.inlinePaceTag, "比匀速多用 0.7 个百分点")
            try expectEqual(overdraftProj?.willExhaustBeforeReset, true)

            // 3) 窗口刚开始（只过了 2 分钟）-> 返回 nil，避免噪声误报
            let earlyWin = QuotaWindow(remainingPercent: 95, resetsAt: now.addingTimeInterval(fiveHours - 120), label: "5小时额度")
            try expect(earlyWin.project(windowDuration: fiveHours, now: now) == nil, "Too early in window should return nil")
        }

        await run("testBilingualLocalization") {
            let projOver = QuotaProjection(paceDeltaPercent: -0.7, projectedRemainingAtReset: 0, willExhaustBeforeReset: true, secondsUntilExhaustion: 1800)
            try expectEqual(L10n.paceTag(for: projOver, lang: .zhHans), "比匀速多用 0.7 个百分点")
            try expectEqual(L10n.paceTag(for: projOver, lang: .en), "0.7 pp above pace")
            let projSafe = QuotaProjection(paceDeltaPercent: 17.1, projectedRemainingAtReset: 40, willExhaustBeforeReset: false, secondsUntilExhaustion: nil)
            try expectEqual(L10n.paceTag(for: projSafe, lang: .zhHans), "比匀速少用 17.1 个百分点")
            try expectEqual(L10n.paceTag(for: projSafe, lang: .en), "17.1 pp below pace")

            let relayDefault = RingItemConfig(id: "relay-default", kind: .relayAPI, customName: "中转站 API")
            let relaySecond = RingItemConfig(id: "relay-2", kind: .relayAPI, customName: "中转站 2")
            try expectEqual(L10n.ringDisplayName(relayDefault, lang: .en), "Relay API")
            try expectEqual(L10n.ringDisplayName(relaySecond, lang: .en), "Relay 2")
            try expectEqual(L10n.sourceNote("API · 账户余额", lang: .en), "API · Account balance")
            try expectEqual(L10n.sourceNote("API · 令牌额度 · New-API", lang: .en), "API · Token quota · New-API")
            try expectEqual(L10n.statusMessage("请在「用量来源」填写并保存 API Key", lang: .en), "Enter and save an API key in Data Sources.")
            try expectEqual(L10n.statusMessage("请填写有效的 API 地址", lang: .en), "Enter a valid API URL.")
            try expectEqual(L10n.statusMessage("余额接口暂时不可用（HTTP 502）", lang: .en), "Balance API temporarily unavailable (HTTP 502).")
        }

        print("Results: \(passed) passed, \(failed) failed.")
        if failed > 0 {
            exit(1)
        }
    }
}
