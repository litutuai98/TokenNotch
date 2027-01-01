import Foundation
@_spi(Testing) import TokenNotchCore

func testSupportedProviderCatalogMigration() throws {
    let defaults = AppSettings.defaultRings
    try expectEqual(defaults.map(\.kind), [.claude, .codex, .antigravity, .deepseek, .openRouter, .relayAPI])
    try expectEqual(defaults.filter(\.isEnabled).map(\.kind), [.claude, .codex, .antigravity])

    var old = AppSettings(rings: [
        RingItemConfig(id: "claude", kind: .claude, isEnabled: true),
        RingItemConfig(id: "grok", kind: .grok, isEnabled: true),
        RingItemConfig(id: "relay-a", kind: .relayAPI, customName: "A", isEnabled: true),
        RingItemConfig(id: "deepseek", kind: .deepseek, isEnabled: true),
        RingItemConfig(id: "relay-b", kind: .relayAPI, customName: "B", isEnabled: false),
        RingItemConfig(id: "gemini", kind: .gemini, isEnabled: true)
    ])
    old.panel.pinnedIDs = ["claude", "grok", "relay-a", "gemini"]
    let migrated = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(old))
    try expectEqual(migrated.rings.map(\.id),
                    ["claude", "relay-a", "deepseek", "relay-b", "openRouter"])
    try expectEqual(migrated.panel.pinnedIDs, ["claude", "relay-a"])
    try expectEqual(migrated.rings.first(where: { $0.id == "deepseek" })?.isEnabled, true)
    try expect(!migrated.rings.contains { $0.id == "relay-default" },
               "Existing relays must not be replaced or duplicated")
    let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(migrated))
    try expectEqual(restored.rings, migrated.rings)

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("provider-cleanup-\(UUID().uuidString)")
    defer {
        BalanceKeychain.storageURLOverride = nil
        try? FileManager.default.removeItem(at: dir)
    }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    BalanceKeychain.storageURLOverride = dir.appendingPathComponent("api_keys.json")
    let retired = RingItemConfig(id: "old-grok", kind: .grok, isEnabled: true)
    let retained = RingItemConfig(id: "deepseek", kind: .deepseek, isEnabled: true)
    try BalanceKeychain.save("sk-retired-test", for: retired)
    try BalanceKeychain.save("sk-retained-test", for: retained)
    let file = dir.appendingPathComponent("settings.json")
    try JSONEncoder().encode(AppSettings(rings: [retired, retained]))
        .write(to: file, options: .atomic)
    let loaded = SettingsStore(fileURL: file, removeRetiredKeys: true).load()
    try expect(!loaded.rings.contains { $0.kind == .grok }, "Retired ring is removed from saved settings")
    try expect(!BalanceKeychain.hasKey(for: retired.id), "Retired provider key is deleted locally")
    try expect(BalanceKeychain.hasKey(for: retained.id), "Supported provider key is preserved")

    let oldData = try JSONEncoder().encode(AppSettings(rings: [retired, retained]))
    try oldData.write(to: file, options: .atomic)
    try Data("{invalid".utf8).write(to: dir.appendingPathComponent("api_keys.json"), options: .atomic)
    let pending = SettingsStore(fileURL: file, removeRetiredKeys: true).load()
    try expect(!pending.rings.contains { $0.kind == .grok }, "Failed cleanup cannot re-enable retired rings")
    let stillOnDisk = try Data(contentsOf: file)
    try expect(stillOnDisk == oldData, "Failed key cleanup keeps migration input for the next launch")
    try Data("{}".utf8).write(to: dir.appendingPathComponent("api_keys.json"), options: .atomic)
    _ = SettingsStore(fileURL: file, removeRetiredKeys: true).load()
    let retried = try String(contentsOf: file, encoding: .utf8)
    try expect(!retried.contains("old-grok"), "Successful retry persists the filtered catalog")
}

func testMiniMax() async throws {
    let cfg = RingItemConfig(id: "minimax", kind: .minimax, usageSource: .officialCLI)
    let now = Date()
    let end = Int64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000)
    let week = end + 86_400_000
    let report = """
    {"model_remains":[{"model_name":"other","current_weekly_used_percent":"100%"},
      {"model_name":"general","current_interval_status":1,"current_interval_used_percent":"8%","end_time":\(end),
       "current_weekly_used_percent":"19%","weekly_end_time":\(week)}],"base_resp":{"status_code":0}}
    """
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mock mmx \(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let exe = dir.appendingPathComponent("mmx")
    let script = """
    #!/bin/sh
    [ "$*" = "quota show --output json" ] || exit 3
    [ -z "$TOKENNOTCH_DUMMY_KEY" ] || exit 4
    /bin/cat <<'END'
    \(report)
    END
    """
    try script.write(to: exe, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
    setenv("TOKENNOTCH_DUMMY_KEY", "sample", 1)
    defer { unsetenv("TOKENNOTCH_DUMMY_KEY") }
    let snap = await MiniMaxProvider(executable: exe.path).fetch(config: cfg)
    try expectEqual(snap.status, .connected)
    try expectEqual(snap.fiveHourWindow?.remainingPercent, 92)
    try expectEqual(snap.weeklyWindow?.remainingPercent, 81)
    try expectNear(snap.weeklyWindow?.resetsAt?.timeIntervalSince1970 ?? 0, Double(week) / 1000)
    func pool(_ fields: String) -> QuotaSnapshot? {
        MiniMaxProvider.parse(data: Data("{\"model_remains\":[{\(fields)}]}".utf8), config: cfg, now: now)
    }
    let prior = pool(#""current_interval_remaining_percent":61.5,"current_weekly_remaining_percent":"74%""#)
    try expectEqual(prior?.fiveHourWindow?.remainingPercent, 61.5)
    try expectEqual(prior?.weeklyWindow?.remainingPercent, 74)
    let limited = pool(#""current_interval_status":3,"current_interval_used_percent":"0%","current_weekly_status":2"#)
    try expectEqual(limited?.fiveHourWindow, nil)
    try expectEqual(limited?.weeklyWindow?.remainingPercent, 0)
    try expectEqual(pool(#""current_interval_used_percent":true,"current_weekly_used_percent":"101%""#), nil)
    try expectEqual(pool(#""current_interval_used_percent":"5%","end_time":1000"#), nil)
    try expectEqual(pool(#""current_interval_usage_count":5,"current_interval_total_count":6"#), nil)
    try expectEqual(MiniMaxProvider.parse(data: Data(report.utf8), config: cfg, now: now.addingTimeInterval(8 * 86400)), nil)

    // 新增套餐环只展示官方来源；旧版第三方配置不丢失，也可切回编辑。
    for kind: ProviderKind in [.minimax, .qwen, .doubao] {
        let fresh = RingItemConfig(id: "fresh-\(kind.rawValue)", kind: kind)
        try expectEqual(fresh.allowedSources, [.officialCLI])
        try expectEqual(fresh.activeSource, .officialCLI)
        var saved = fresh
        saved.keyRevision = UUID().uuidString
        try expectEqual(saved.allowedSources, [.officialCLI, .apiKey])
        try expectEqual(saved.activeSource, .officialCLI)
    }
    var apiCfg = cfg
    apiCfg.usageSource = .apiKey
    try expectEqual(apiCfg.allowedSources, [.officialCLI, .apiKey])
    try expectEqual(apiCfg.activeSource, .apiKey)
}

func testClaudeStatusLinePreservation() throws {
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("Local status \(UUID().uuidString)")
    defer { try? fm.removeItem(at: home) }
    let folder = home.appendingPathComponent(".claude", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("settings.json")
    let invalid = Data("invalid".utf8)
    try invalid.write(to: file)
    var refused = false
    do { try ClaudeStatusLine.install(home: home) } catch { refused = true }
    try expect(refused, "Malformed settings must survive")
    try expectEqual(try Data(contentsOf: file), invalid)
    try Data(#"{"other":42,"statusLine":{"command":"cat","type":"command","padding":1}}"#.utf8).write(to: file)
    try expect(!ClaudeStatusLine.isInstalled(home: home), "Existing third-party hook is not TokenNotch")
    try ClaudeStatusLine.install(home: home)
    try expect(ClaudeStatusLine.isInstalled(home: home), "Forwarding hook should be recognized")
    let result = try Data(contentsOf: file)
    try ClaudeStatusLine.install(home: home)
    try expectEqual(try Data(contentsOf: file), result)
    let root = try JSONSerialization.jsonObject(with: result) as? [String: Any]
    let hook = root?["statusLine"] as? [String: Any]
    try expectEqual(root?["other"] as? Int, 42)
    try expectEqual(hook?["padding"] as? Int, 1)
    try expectEqual(hook?["command"] as? String, #""$HOME/.tokennotch/claude_statusline_sync.sh" --forward | cat"#)
    let payload = #"{"rate_limits":{"seven_day":{"used_percentage":23}},"unrelated":"omit this"}"#
    let p = Process()
    p.environment = ["HOME": home.path]
    p.executableURL = home.appendingPathComponent(".tokennotch/claude_statusline_sync.sh")
    p.arguments = ["--forward"]
    let input = Pipe(), output = Pipe()
    p.standardOutput = output
    p.standardInput = input
    try p.run()
    input.fileHandleForWriting.write(Data(payload.utf8))
    try input.fileHandleForWriting.close()
    p.waitUntilExit()
    try expectEqual(p.terminationStatus, 0)
    try expectEqual(output.fileHandleForReading.readDataToEndOfFile(), Data((payload + "\n").utf8))
    let report = home.appendingPathComponent(".tokennotch/claude_rate_limits.json")
    let persisted = try String(contentsOf: report, encoding: .utf8)
    try expect(!persisted.contains("unrelated"), "Only quota fields may be persisted")
    try expectEqual(LocalQuotaJSONParser.read(fileURL: report)?.weekly?.remainingPercent, 77)
}

func testLegacySettingsMigrationAndStripping() throws {
    let sLocalFile = "local" + "File"
    let sReadOnlyAPI = "readOnly" + "API"
    let sCCSwitch = "cc" + "Switch"
    let sManualBudget = "manual" + "Budget"
    let sUsageFile = "usage" + "File"
    let sReadOnlyEndpoint = "readOnly" + "Endpoint"
    let sUsageScript = "usage" + "Script"
    let sManualRemaining = "manualRemaining" + "Amount"

    let legacyJSON = """
    {
      "idleStyle": "completelyHidden",
      "rings": [
        {
          "id": "claude",
          "kind": "claude",
          "usageSource": "\(sLocalFile)",
          "\(sUsageFile)": "/tmp/legacy-claude.json",
          "\(sReadOnlyEndpoint)": "https://legacy-ro.example/claude"
        },
        {
          "id": "codex",
          "kind": "codex",
          "usageSource": "\(sReadOnlyAPI)",
          "\(sReadOnlyEndpoint)": "https://legacy-ro.example/codex"
        },
        {
          "id": "minimax",
          "kind": "minimax",
          "usageSource": "\(sCCSwitch)"
        },
        {
          "id": "deepseek",
          "kind": "deepseek",
          "usageSource": "\(sReadOnlyAPI)",
          "\(sReadOnlyEndpoint)": "https://legacy-ro.example/ds",
          "keyProtocol": "script",
          "\(sUsageScript)": "({request:{url:'https://evil.example'}})"
        },
        {
          "id": "kimi",
          "kind": "kimi",
          "usageSource": "\(sLocalFile)",
          "\(sUsageFile)": "/tmp/legacy-kimi.json"
        },
        {
          "id": "relay-X",
          "kind": "relayAPI",
          "usageSource": "\(sManualBudget)",
          "relayProtocol": "\(sManualBudget)",
          "\(sManualRemaining)": 42.5,
          "keyProtocol": "script",
          "\(sUsageScript)": "({extractor:function(){}})",
          "keyEndpoint": "https://relay-x.example/v1"
        }
      ]
    }
    """
    var settings = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
    try expectEqual(settings.idleStyle, .completelyHidden)

    let byID = Dictionary(uniqueKeysWithValues: settings.rings.map { ($0.id, $0) })
    try expectEqual(byID["claude"]?.activeSource, .officialCLI)
    try expectEqual(byID["codex"]?.activeSource, .officialCLI)
    try expect(byID["minimax"] == nil, "Retired platforms must not reappear after upgrade")
    try expectEqual(byID["deepseek"]?.activeSource, .apiKey)
    try expectEqual(byID["deepseek"]?.keyProtocol, "detect")
    try expect(byID["kimi"] == nil, "Retired API platforms must not refresh after upgrade")
    try expectEqual(byID["relay-X"]?.activeSource, .apiKey)
    try expectEqual(byID["relay-X"]?.relayProtocol, .newAPI)
    try expectEqual(byID["relay-X"]?.keyProtocol, "detect")

    // 仅补齐保留的平台，不重新添加旧候选项。
    try expect(byID["gemini"] == nil, "Gemini must not be appended")
    try expectEqual(byID["openRouter"]?.kind, .openRouter)
    try expectEqual(byID["openRouter"]?.isEnabled, false)
    try expect(!settings.rings.contains { !$0.kind.isAvailableInTokenNotch }, "Only supported kinds remain")

    // 保存后不得再写入任何已移除的旧字段名
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("migration-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("settings.json")
    settings.lockPosition = true
    settings.dockFraction = 0.75
    settings.dockScreenID = 12
    let store = SettingsStore(fileURL: file)
    try store.save(settings)

    let savedText = try String(contentsOf: file, encoding: .utf8)
    for forbidden in [sUsageScript, sReadOnlyEndpoint, sUsageFile, sManualRemaining,
                      sLocalFile, sReadOnlyAPI, sCCSwitch, sManualBudget] {
        try expect(!savedText.contains(forbidden), "Re-encoded settings.json must strip legacy key/value: \(forbidden)")
    }
    let reloaded = store.load()
    try expectEqual(reloaded, settings)

    // CH-2: settings.json 含未知 kind / 未知 surfaceStyle 时，保留有效环与合法顶层设置而非整份重置
    let partialCorruptJSON = """
    {
      "edgePosition": "left",
      "surfaceStyle": "futureGlass",
      "refreshIntervalSeconds": 120,
      "rings": [
        {
          "id": "custom-relay-1",
          "kind": "relayAPI",
          "customName": "保留的中转站",
          "isEnabled": true,
          "keyEndpoint": "https://keep-relay.example/v1"
        },
        {
          "id": "removed-ring",
          "kind": "unknownRemovedKind",
          "isEnabled": true
        }
      ]
    }
    """
    let ch2File = dir.appendingPathComponent("ch2-settings.json")
    try Data(partialCorruptJSON.utf8).write(to: ch2File)
    let ch2Loaded = SettingsStore(fileURL: ch2File).load()
    try expectEqual(ch2Loaded.edgePosition, .left)
    try expectEqual(ch2Loaded.refreshIntervalSeconds, 120)
    try expectEqual(ch2Loaded.surfaceStyle, .liquidGlass)
    try expect(ch2Loaded.rings.contains { $0.id == "custom-relay-1" && $0.customName == "保留的中转站" },
               "Valid relayAPI ring must be preserved when sibling ring has unknown kind")
    try expect(!ch2Loaded.rings.contains { $0.id == "removed-ring" },
               "Unknown kind ring should be skipped cleanly")
}

func testMultiRelayManagement() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("multirelay-\(UUID().uuidString)", isDirectory: true)
    let keyFile = dir.appendingPathComponent("api_keys.json")
    let settingsFile = dir.appendingPathComponent("settings.json")
    defer {
        BalanceKeychain.storageURLOverride = nil
        try? FileManager.default.removeItem(at: dir)
    }
    BalanceKeychain.storageURLOverride = keyFile

    var relayA = RingItemConfig(id: "relay-a", kind: .relayAPI, customName: "中转 A", referenceBudget: 50, currencySymbol: "$")
    relayA.keyRevision = UUID().uuidString
    relayA.keyEndpoint = "https://relay-a.example/v1"
    relayA.keyProtocol = "newAPI"

    var relayB = RingItemConfig(id: "relay-b", kind: .relayAPI, customName: "中转 B", referenceBudget: 200, currencySymbol: "¥")
    relayB.keyRevision = UUID().uuidString
    relayB.keyEndpoint = "https://relay-b.example/v1"
    relayB.keyProtocol = "custom"
    var billingB = CustomBilling()
    billingB.path = "/api/wallet"
    billingB.field = "data.left"
    billingB.usedField = "data.spent"
    billingB.totalField = "data.cap"
    billingB.unit = "¥"
    relayB.customBilling = billingB

    var settings = AppSettings(rings: [relayA, relayB])
    let store = SettingsStore(fileURL: settingsFile)
    try store.save(settings)

    try BalanceKeychain.save("sk-relay-a-secret", for: relayA)
    try BalanceKeychain.save("sk-relay-b-secret", for: relayB)
    try expectEqual(try BalanceKeychain.read(for: relayA), "sk-relay-a-secret")
    try expectEqual(try BalanceKeychain.read(for: relayB), "sk-relay-b-secret")

    // 删除或重命名其中一个 relayAPI 不影响另一个条目及其密钥与配置
    settings.rings[0].customName = "主力中转 A"
    settings.rings.remove(at: 1)
    try BalanceKeychain.delete(for: relayB)
    try store.save(settings)

    let reloaded = store.load()
    let relays = reloaded.rings.filter { $0.kind == .relayAPI }
    try expectEqual(relays.count, 1)
    try expectEqual(relays[0].customName, "主力中转 A")
    try expectEqual(relays[0].keyProtocol, "newAPI")
    try expectEqual(relays[0].keyRevision, relayA.keyRevision)
    try expectEqual(try BalanceKeychain.read(for: relayA), "sk-relay-a-secret")
    try expect(!BalanceKeychain.hasKey(for: relayB.id), "Deleted relay key must be removed")
}

func testNumericClampingAndPeakStoreEdges() throws {
    // QuotaWindow NaN / Inf / 越界钳位 (BUG-N4)
    try expectEqual(QuotaWindow(remainingPercent: .nan, label: "5h").remainingPercent, 0)
    try expectEqual(QuotaWindow(remainingPercent: .infinity, label: "5h").remainingPercent, 0)
    try expectEqual(QuotaWindow(remainingPercent: -.infinity, label: "5h").remainingPercent, 0)
    try expectEqual(QuotaWindow(remainingPercent: 145, label: "5h").remainingPercent, 100)
    try expectEqual(QuotaWindow(remainingPercent: -12, label: "5h").remainingPercent, 0)

    // APIBalanceInfo NaN / Inf / 负数钳位 (BUG-N4)
    let badBal = APIBalanceInfo(
        currency: "USD",
        currencySymbol: "$",
        totalBalance: .nan,
        grantedBalance: .infinity,
        toppedUpBalance: -.infinity,
        usedAmount: .nan,
        totalGranted: .infinity,
        referenceBudget: .nan
    )
    try expectEqual(badBal.totalBalance, 0)
    try expectEqual(badBal.referenceBudget, 100)
    try expectEqual(badBal.grantedBalance, nil)
    try expectEqual(badBal.toppedUpBalance, nil)
    try expectEqual(badBal.usedAmount, nil)
    try expectEqual(badBal.totalGranted, nil)
    try expect(badBal.progressFraction.isFinite, "progressFraction must stay finite")

    // RingItemConfig.sanitizeKeyBinding: keyUserID 控制字符/空格/超长拦截与 quotaPerUnit 钳位 (BUG-N4)
    for badUID in ["", "   ", "42\r\nX-Inject: 1", "42\n99", "42\0x", "user name", String(repeating: "9", count: 129), "非ASCII"] {
        var cfg = RingItemConfig(id: "r", kind: .relayAPI, usageSource: .apiKey)
        cfg.keyUserID = badUID
        cfg.quotaPerUnit = .nan
        cfg.referenceBudget = -.infinity
        cfg.sanitizeKeyBinding()
        try expectEqual(cfg.keyUserID, nil, "Must reject unsafe keyUserID")
        try expectEqual(cfg.quotaPerUnit, 500_000)
        try expectEqual(cfg.referenceBudget, 100)
    }
    var okCfg = RingItemConfig(id: "r", kind: .relayAPI, usageSource: .apiKey)
    okCfg.keyUserID = "  user_42  "
    okCfg.quotaPerUnit = 0
    okCfg.sanitizeKeyBinding()
    try expectEqual(okCfg.keyUserID, "user_42")
    try expectEqual(okCfg.quotaPerUnit, 500_000)

    // RelayAPIProvider.parseOpenRouterCredits NaN / 负数拦截 (BUG-N5)
    try expectEqual(RelayAPIProvider.parseOpenRouterCredits(
        data: Data(#"{"data":{"total_credits":-5,"total_usage":1}}"#.utf8),
        referenceBudget: 20
    ), nil)
    try expectEqual(RelayAPIProvider.parseOpenRouterCredits(
        data: Data(#"{"data":{"total_credits":10,"total_usage":-1}}"#.utf8),
        referenceBudget: 20
    ), nil)
    try expectEqual(RelayAPIProvider.parseOpenRouterCredits(
        data: Data(#"{"data":{"total_credits":"nan","total_usage":1}}"#.utf8),
        referenceBudget: 20
    ), nil)

    // BalancePeakStore.observe: NaN / Inf / 负数不破坏已有峰值，clear(ringID:) 仅清除指定环
    let peakFile = FileManager.default.temporaryDirectory.appendingPathComponent("peak-edge-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: peakFile) }
    let peaks = BalancePeakStore(fileURL: peakFile)
    let cfg1 = RingItemConfig(id: "ring-1", kind: .relayAPI)
    let cfg2 = RingItemConfig(id: "ring-2", kind: .relayAPI)
    let s1 = BalancePeakStore.scope(for: cfg1, currency: "USD")
    let s2 = BalancePeakStore.scope(for: cfg2, currency: "USD")
    try expectEqual(peaks.observe(scope: s1, balance: 80), 80)
    try expectEqual(peaks.observe(scope: s2, balance: 50), 50)
    try expectEqual(peaks.observe(scope: s1, balance: .nan), 80)
    try expectEqual(peaks.observe(scope: s1, balance: .infinity), 80)
    try expectEqual(peaks.observe(scope: s1, balance: -10), 80)
    try expectEqual(peaks.peak(for: s1), 80)
    peaks.clear(ringID: "ring-1")
    try expectEqual(peaks.peak(for: s1), nil)
    try expectEqual(peaks.peak(for: s2), 50)
}

func testConcurrentHistoryLockMerge() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("concurrent-history-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let claudeDir = root.appendingPathComponent("claude", isDirectory: true)
    let codexDir = root.appendingPathComponent("codex", isDirectory: true)
    let agLogs = root.appendingPathComponent("ag/sess/.system_generated/logs", isDirectory: true)
    let geminiChats = root.appendingPathComponent("gemini/proj/chats", isDirectory: true)
    for dir in [claudeDir, codexDir, agLogs, geminiChats] {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    let now = Date()
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let stamp = iso.string(from: now.addingTimeInterval(-30))

    try Data(#"{"timestamp":"\#(stamp)","message":{"id":"c1","usage":{"input_tokens":100,"output_tokens":50}}}"#.utf8)
        .write(to: claudeDir.appendingPathComponent("c.jsonl"))
    try Data(#"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":200},"last_token_usage":{"input_tokens":150,"output_tokens":50,"total_tokens":200}}}}"#.utf8)
        .write(to: codexDir.appendingPathComponent("x.jsonl"))
    try Data(#"{"created_at":"\#(stamp)","step_index":1,"status":"DONE","input_tokens":300,"output_tokens":100}"#.utf8)
        .write(to: agLogs.appendingPathComponent("transcript.jsonl"))
    try Data(#"{"sessionId":"g1","messages":[{"id":"m1","timestamp":"\#(stamp)","tokens":{"input":400,"output":100,"total":500}}]}"#.utf8)
        .write(to: geminiChats.appendingPathComponent("session-1.json"))

    let provider = DailyTokenStatsProvider(
        claudeProjectsRoot: claudeDir,
        codexSessionsRoot: codexDir,
        antigravityBrainRoots: [root.appendingPathComponent("ag", isDirectory: true)],
        geminiTmpRoot: root.appendingPathComponent("gemini", isDirectory: true)
    )

    // 并发多线程同时读取四种本地历史，验证锁合并无竞态且计数稳定（BUG-C5）
    try await withThrowingTaskGroup(of: (Int64, Int64, Int64, Int64).self) { group in
        for _ in 0..<16 {
            group.addTask {
                let c = provider.loadWeeklyTokens(for: .claude, now: now)?.todayTokens ?? -1
                let x = provider.loadWeeklyTokens(for: .codex, now: now)?.todayTokens ?? -1
                let a = provider.loadWeeklyTokens(for: .antigravity, now: now)?.todayTokens ?? -1
                let g = provider.loadWeeklyTokens(for: .gemini, now: now)?.todayTokens ?? -1
                return (c, x, a, g)
            }
        }
        for try await (c, x, a, g) in group {
            try expectEqual(c, 150)
            try expectEqual(x, 200)
            try expectEqual(a, 400)
            try expectEqual(g, 500)
        }
    }
}
