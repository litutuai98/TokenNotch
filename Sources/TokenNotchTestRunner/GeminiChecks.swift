import Foundation
import TokenNotchCore

private final class StubKeyBalanceProvider: QuotaProvider, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calledIDs: [String] = []
    func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        lock.withLock { calledIDs.append(config.id) }
        return QuotaSnapshot(
            id: config.id,
            config: config,
            status: .connected,
            apiBalance: APIBalanceInfo(
                currency: "USD",
                currencySymbol: "$",
                totalBalance: 18.5,
                referenceBudget: config.referenceBudget
            ),
            sourceNote: "Stub Key Balance"
        )
    }
    func calls() -> [String] { lock.withLock { calledIDs } }
}

func testGemini() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("gemini-checks-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)

    // 1. ProviderKind.gemini 属性与 AppSettings 默认环配置
    try expectEqual(ProviderKind.gemini.defaultName, "Gemini")
    try expectEqual(ProviderKind.gemini.shortBadge, "GM")
    try expectEqual(ProviderKind.gemini.symbolName, "diamond")
    try expect(ProviderKind.gemini.isSubscription, "Gemini is a subscription/CLI platform")
    try expect(ProviderKind.gemini.supportsSessionMode, "Gemini supports session modes")
    try expect(ProviderKind.gemini.supportsBalanceKey, "Gemini supports third-party API key")
    try expect(ProviderKind.gemini.hasLocalHistory, "Gemini has passive local token history")
    try expect(AppSettings.additionalRings.allSatisfy { $0.kind.isAvailableInTokenNotch },
               "Retired Gemini ring must not be added to new installs")

    let oauthFile = root.appendingPathComponent("oauth_creds.json")
    let tmpRoot = root.appendingPathComponent("tmp", isDirectory: true)
    let desktopApp = root.appendingPathComponent("Gemini.app", isDirectory: true)
    let unusedDir = root.appendingPathComponent("unused", isDirectory: true)
    let statsProvider = DailyTokenStatsProvider(
        claudeProjectsRoot: unusedDir,
        codexSessionsRoot: unusedDir,
        antigravityBrainRoots: [],
        geminiTmpRoot: tmpRoot
    )
    let geminiProvider = GeminiProvider(
        oauthCredsURL: oauthFile,
        tmpRootURL: tmpRoot,
        desktopAppURLs: [desktopApp],
        dailyTokenProvider: statsProvider
    )

    // 2. 空状态（既无 oauth_creds.json 也无 tmp 目录）
    let baseCfg = RingItemConfig(id: "gemini", kind: .gemini)
    let missingSnap = await geminiProvider.fetch(config: baseCfg)
    try expectEqual(missingSnap.status, .disconnected(reason: "未检测到 Gemini CLI 本地会话记录"))

    // 桌面版存在不等于 Gemini CLI 已有可读会话；只按官方 bundle ID 识别。
    let appContents = desktopApp.appendingPathComponent("Contents", isDirectory: true)
    try fm.createDirectory(at: appContents, withIntermediateDirectories: true)
    let appInfo = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": "com.google.GeminiMacOS", "CFBundlePackageType": "APPL"],
        format: .xml,
        options: 0
    )
    try appInfo.write(to: appContents.appendingPathComponent("Info.plist"))
    try expectEqual(Bundle(url: desktopApp)?.bundleIdentifier, "com.google.GeminiMacOS")
    let desktopSnap = await geminiProvider.fetch(config: baseCfg)
    try expectEqual(desktopSnap.status, .disconnected(reason: "已找到 Gemini 桌面版；可在官方「设置 → Usage limits」查看额度，TokenNotch 暂未自动读取"))

    // 3. 已初始化（oauth_creds.json 存在但尚无会话记录）
    try Data("{}".utf8).write(to: oauthFile)
    let initSnap = await geminiProvider.fetch(config: baseCfg)
    try expectEqual(initSnap.status, .disconnected(reason: "已在 Gemini CLI 登录/初始化，等待会话产生 Token 记录"))

    // 4. 被动解析 ~/.gemini/tmp/*/chats/session-*.json 与 .jsonl，同时忽略 Antigravity 目录
    let agDummyChats = tmpRoot.appendingPathComponent("antigravity/chats", isDirectory: true)
    try fm.createDirectory(at: agDummyChats, withIntermediateDirectories: true)
    let agBrainDummy = tmpRoot.appendingPathComponent("antigravity-ide/brain/abc/.system_generated/logs", isDirectory: true)
    try fm.createDirectory(at: agBrainDummy, withIntermediateDirectories: true)

    let now = Date()
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let stamp = iso.string(from: now.addingTimeInterval(-60))

    // 放在 antigravity* 目录下的会话必须被 GeminiTokenHistory 严格忽略
    let ignoredSession = """
    {"sessionId":"ag-ignore","messages":[{"id":"m1","timestamp":"\(stamp)","tokens":{"input":99999,"output":99999,"total":199998}}]}
    """
    try Data(ignoredSession.utf8).write(to: agDummyChats.appendingPathComponent("session-ignored.json"))
    try Data(ignoredSession.utf8).write(to: agBrainDummy.appendingPathComponent("transcript.jsonl"))

    let chatsDir = tmpRoot.appendingPathComponent("proj-alpha/chats", isDirectory: true)
    try fm.createDirectory(at: chatsDir, withIntermediateDirectories: true)

    // session-1.json: 含 messages[]，input=1000(含cached=400), output=200, thoughts=50, tool=50, total=1300
    // 并包含重复 message id 以验证去重
    let jsonSession = """
    {
      "sessionId": "sess-1",
      "lastUpdated": "\(stamp)",
      "messages": [
        {
          "id": "msg-a",
          "timestamp": "\(stamp)",
          "tokens": {"input": 1000, "output": 200, "cached": 400, "thoughts": 50, "tool": 50, "total": 1300}
        },
        {
          "id": "msg-a",
          "timestamp": "\(stamp)",
          "tokens": {"input": 1000, "output": 200, "cached": 400, "thoughts": 50, "tool": 50, "total": 1300}
        }
      ]
    }
    """
    try Data(jsonSession.utf8).write(to: chatsDir.appendingPathComponent("session-1.json"))

    // session-2.jsonl: 行格式 + 去重
    let jsonlSession = """
    {"sessionId":"sess-2"}
    {"id":"msg-b","timestamp":"\(stamp)","tokens":{"input":300,"output":100,"cached":100,"thoughts":0,"tool":0,"total":500}}
    {"id":"msg-b","timestamp":"\(stamp)","tokens":{"input":300,"output":100,"cached":100,"thoughts":0,"tool":0,"total":500}}
    {"timestamp":"\(stamp)","message":{"id":"msg-c","tokens":{"input":200,"output":50,"cached":50}}}
    """
    try Data(jsonlSession.utf8).write(to: chatsDir.appendingPathComponent("session-2.jsonl"))

    // 非 session- 前缀文件不应被解析
    try Data(ignoredSession.utf8).write(to: chatsDir.appendingPathComponent("other-log.json"))

    let summary = statsProvider.loadWeeklyTokens(for: .gemini, now: now)
    // sess-1: input=600, output=300, cached=400, total=1300
    // sess-2 msg-b: input=300, output=100, cached=100, total=500
    // sess-2 msg-c: input=200, output=50, cached=50, total=300
    // 总计: input=1100, output=450, cached=550, total=2100
    try expectEqual(summary?.todayTokens, 2100)
    try expectEqual(summary?.weekTotalTokens, 2100)
    try expectEqual(summary?.days.last?.inputTokens, 1100)
    try expectEqual(summary?.days.last?.outputTokens, 450)
    try expectEqual(summary?.days.last?.cachedTokens, 550)
    try expectEqual(summary?.todayHours.count, 24)
    try expectEqual(summary?.todayHours.reduce(Int64(0)) { $0 + $1.totalTokens }, 2100)

    // 5. GeminiProvider 在 .automatic 和 .subscription 下均返回 localUsage（而非 .disconnected）
    for mode in [SessionMode.automatic, .subscription] {
        var cfg = baseCfg
        cfg.sessionMode = mode
        let snap = await geminiProvider.fetch(config: cfg)
        try expect(snap.status.isHealthyConnection, "Gemini in \(mode) with active logs must be connected")
        try expect(snap.isLocalUsage, "Gemini local logs should set isLocalUsage")
        try expectEqual(snap.weeklyTokens?.todayTokens, 2100)
        try expectEqual(snap.sourceNote, "来自 Gemini CLI 本地会话")
    }

    // 6. QuotaAggregator 路由：.automatic / .subscription -> GeminiProvider；.thirdParty -> KeyProvider（并保留 weeklyTokens）
    let keyStub = StubKeyBalanceProvider()
    let aggregator = QuotaAggregator(
        geminiProvider: geminiProvider,
        keyProvider: keyStub,
        dailyTokenProvider: statsProvider
    )

    var autoCfg = baseCfg
    autoCfg.sessionMode = .automatic
    var subCfg = baseCfg
    subCfg.id = "gemini-sub"
    subCfg.sessionMode = .subscription
    var tpCfg = baseCfg
    tpCfg.id = "gemini-3p"
    tpCfg.sessionMode = .thirdParty

    let results = await aggregator.refreshAll(settings: AppSettings(rings: [autoCfg, subCfg, tpCfg]))
    try expectEqual(results.count, 3)
    try expect(results[0].isLocalUsage && results[0].weeklyTokens?.todayTokens == 2100, "Automatic mode uses local Gemini logs")
    try expect(results[1].isLocalUsage && results[1].weeklyTokens?.todayTokens == 2100, "Subscription mode preserves Gemini local logs")
    try expectEqual(results[2].apiBalance?.totalBalance, 18.5)
    try expectEqual(results[2].weeklyTokens?.todayTokens, 2100)
    try expectEqual(keyStub.calls(), ["gemini-3p"])

    // 7. demoSnapshot(for:) 在 .automatic/.subscription 与 .thirdParty 下正确返回
    let demoAuto = QuotaAggregator.demoSnapshot(for: autoCfg, now: now)
    try expect(demoAuto.isLocalUsage, "Gemini demo in automatic mode should be localUsage")
    try expect((demoAuto.weeklyTokens?.weekTotalTokens ?? 0) > 0, "Gemini demo should include 7-day token summary")
    try expectEqual(demoAuto.sourceNote, "演示预览数据")

    let demoSub = QuotaAggregator.demoSnapshot(for: subCfg, now: now)
    try expect(demoSub.isLocalUsage, "Gemini demo in subscription mode should be localUsage")

    let demo3p = QuotaAggregator.demoSnapshot(for: tpCfg, now: now)
    try expectEqual(demo3p.apiBalance?.currency, "USD")
    try expectEqual(demo3p.apiBalance?.currencySymbol, "$")
    try expectEqual(demo3p.sourceNote, "演示预览数据")

    // CH-1 & CH-7: 极大数值饱和相加不崩溃 + messages 数组含 null 元素时仍统计有效消息
    let edgeTmp = root.appendingPathComponent("edge-tmp", isDirectory: true)
    let edgeChats = edgeTmp.appendingPathComponent("proj-edge/chats", isDirectory: true)
    try fm.createDirectory(at: edgeChats, withIntermediateDirectories: true)
    let edgeStats = DailyTokenStatsProvider(
        claudeProjectsRoot: unusedDir,
        codexSessionsRoot: unusedDir,
        antigravityBrainRoots: [],
        geminiTmpRoot: edgeTmp
    )

    let nullMsgJSON = """
    {
      "sessionId": "sess-null",
      "messages": [
        null,
        {
          "id": "m1",
          "timestamp": "\(stamp)",
          "tokens": {"input": 100, "output": 50, "total": 150}
        }
      ]
    }
    """
    try Data(nullMsgJSON.utf8).write(to: edgeChats.appendingPathComponent("session-null.json"))
    let nullSummary = edgeStats.loadWeeklyTokens(for: .gemini, now: now)
    try expectEqual(nullSummary?.todayTokens, 150)

    let hugeEvents = (0..<6).map { i in
        #"{"id":"huge-\#(i)","timestamp":"\#(stamp)","tokens":{"input":1e30,"output":10}}"#
    }.joined(separator: ",\n")
    let hugeJSON = """
    {
      "sessionId": "sess-huge",
      "messages": [
        \(hugeEvents)
      ]
    }
    """
    try Data(hugeJSON.utf8).write(to: edgeChats.appendingPathComponent("session-huge.json"))
    let hugeSummary = edgeStats.loadWeeklyTokens(for: .gemini, now: now)
    try expect((hugeSummary?.todayTokens ?? 0) > 0, "Saturating summation must handle huge 1e30 token counts without SIGTRAP")
}
