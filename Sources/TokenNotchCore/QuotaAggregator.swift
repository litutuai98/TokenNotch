import Foundation

/// 聚合所有已启用圆环的数据刷新与演示预览
public final class QuotaAggregator: @unchecked Sendable {
    private let claudeProvider: QuotaProvider
    private let codexProvider: QuotaProvider
    private let antigravityProvider: QuotaProvider
    private let geminiProvider: QuotaProvider
    private let cloudPlanProvider: QuotaProvider
    private let miniMaxProvider: QuotaProvider
    private let grokBuildProvider: QuotaProvider
    private let doubaoDesktopProvider: QuotaProvider
    private let keyProvider: QuotaProvider
    private let dailyTokenProvider: DailyTokenStatsProvider

    public init(
        claudeProvider: QuotaProvider = ClaudeProvider(),
        codexProvider: QuotaProvider = CodexProvider(),
        antigravityProvider: QuotaProvider = AntigravityProvider(),
        geminiProvider: QuotaProvider? = nil,
        cloudPlanProvider: QuotaProvider = CloudPlanProvider(),
        miniMaxProvider: QuotaProvider = MiniMaxProvider(),
        grokBuildProvider: QuotaProvider = GrokBuildProvider(),
        doubaoDesktopProvider: QuotaProvider = DoubaoDesktopProvider(),
        keyProvider: QuotaProvider = StoredBalanceProvider(),
        dailyTokenProvider: DailyTokenStatsProvider = DailyTokenStatsProvider()
    ) {
        self.claudeProvider = claudeProvider
        self.codexProvider = codexProvider
        self.antigravityProvider = antigravityProvider
        self.geminiProvider = geminiProvider ?? GeminiProvider(dailyTokenProvider: dailyTokenProvider)
        self.cloudPlanProvider = cloudPlanProvider
        self.miniMaxProvider = miniMaxProvider
        self.grokBuildProvider = grokBuildProvider
        self.doubaoDesktopProvider = doubaoDesktopProvider
        self.keyProvider = keyProvider
        self.dailyTokenProvider = dailyTokenProvider
    }

    /// 每个来源完成后立即交付该位置的结果，慢速 CLI 不阻塞已就绪的圆环。
    public func refreshAll(
        settings: AppSettings,
        onQuota: (@MainActor @Sendable (Int, QuotaSnapshot) -> Void)? = nil,
        onSnapshot: (@MainActor @Sendable (Int, QuotaSnapshot) -> Void)? = nil
    ) async -> [QuotaSnapshot] {
        let enabledRings = settings.rings.filter(\.isEnabled)
        if settings.demoModeEnabled {
            let snapshots = enabledRings.map { Self.demoSnapshot(for: $0) }
            for (index, snapshot) in snapshots.enumerated() {
                await onSnapshot?(index, snapshot)
            }
            return snapshots
        }

        return await withTaskGroup(of: (Int, QuotaSnapshot).self) { group in
            for (index, ring) in enabledRings.enumerated() {
                group.addTask { [self] in
                    if ring.activeSource == .apiKey {
                        var result = await self.keyProvider.fetch(config: ring)
                        if ring.kind.supportsSessionMode && !Task.isCancelled {
                            await onQuota?(index, result)
                            result.weeklyTokens = self.dailyTokenProvider.loadWeeklyTokens(for: ring.kind)
                        }
                        return (index, result)
                    }
                    let provider = self.provider(for: ring)
                    var snap = await provider.fetch(config: ring)
                    // GeminiProvider 已在 fetch 中直接读取本地会话统计并处理空状态文案，无需再次覆盖。
                    if ring.kind != .gemini, ring.kind.hasLocalHistory, !Task.isCancelled {
                        // 自动模式下先完成来源判断，避免用临时的未连接状态覆盖本地读数。
                        let fallback = ring.kind.supportsSessionMode && ring.sessionMode == .automatic &&
                            snap.displayGroups.isEmpty
                        if !fallback { await onQuota?(index, snap) }
                        if !Task.isCancelled {
                            let tokens = self.dailyTokenProvider.loadWeeklyTokens(for: ring.kind)
                            if fallback {
                                snap = .localUsage(ring, tokens: tokens, at: snap.updatedAt)
                            } else {
                                snap.weeklyTokens = tokens
                            }
                        }
                    }
                    return (index, snap)
                }
            }

            var ordered = Array<QuotaSnapshot?>(repeating: nil, count: enabledRings.count)
            for await (index, snap) in group {
                ordered[index] = snap
                if !Task.isCancelled { await onSnapshot?(index, snap) }
            }
            return ordered.compactMap { $0 }
        }
    }

    private func provider(for config: RingItemConfig) -> QuotaProvider {
        switch config.kind {
        case .claude: return claudeProvider
        case .codex: return codexProvider
        case .antigravity: return antigravityProvider
        case .gemini: return geminiProvider
        case .qwen, .doubao: return cloudPlanProvider
        case .doubaoDesktop: return doubaoDesktopProvider
        case .minimax: return miniMaxProvider
        case .grokBuild: return grokBuildProvider
        case .deepseek, .relayAPI, .grok, .kimi, .openRouter: return keyProvider
        }
    }

    /// 计算所有已连接圆环的最低剩余比例（用于极细提示线的健康态配色）
    public static func lowestRemainingFraction(in snapshots: [QuotaSnapshot]) -> Double? {
        snapshots.compactMap(\.lowestRemainingFraction).min()
    }

    /// 演示预览数据：方便用户在未配完所有接口前直接验证双环、单环、悬停和配色
    public static func demoSnapshot(for config: RingItemConfig, now: Date = Date()) -> QuotaSnapshot {
        if config.kind.supportsSessionMode && config.sessionMode == .thirdParty {
            return QuotaSnapshot(id: config.id, config: config, status: .connected,
                apiBalance: APIBalanceInfo(currency: "USD", currencySymbol: "$", totalBalance: 62, referenceBudget: 100),
                weeklyTokens: .demo(for: config.kind, now: now), updatedAt: now, sourceNote: "演示预览数据")
        }
        switch config.kind {
        case .claude:
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                fiveHourWindow: QuotaWindow(
                    remainingPercent: 64,
                    resetsAt: now.addingTimeInterval(2 * 3600 + 25 * 60),
                    label: "5小时额度"
                ),
                weeklyWindow: QuotaWindow(
                    remainingPercent: 82,
                    resetsAt: now.addingTimeInterval(3 * 86400 + 4 * 3600),
                    label: "周额度"
                ),
                weeklyTokens: WeeklyTokenSummary.demo(for: .claude, now: now),
                updatedAt: now,
                sourceNote: "演示预览数据"
            )
        case .codex:
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                fiveHourWindow: QuotaWindow(
                    remainingPercent: 92,
                    resetsAt: now.addingTimeInterval(4 * 3600 + 10 * 60),
                    label: "5小时额度"
                ),
                weeklyWindow: QuotaWindow(
                    remainingPercent: 78,
                    resetsAt: now.addingTimeInterval(5 * 86400),
                    label: "周额度"
                ),
                weeklyTokens: WeeklyTokenSummary.demo(for: .codex, now: now),
                updatedAt: now,
                sourceNote: "演示预览数据"
            )
        case .antigravity:
            let gemini5h = QuotaWindow(
                remainingPercent: 72,
                resetsAt: now.addingTimeInterval(3 * 3600 + 5 * 60),
                label: "5小时额度"
            )
            let geminiWeek = QuotaWindow(
                remainingPercent: 92,
                resetsAt: now.addingTimeInterval(4 * 86400 + 21 * 3600),
                label: "周额度"
            )
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                fiveHourWindow: gemini5h,
                weeklyWindow: geminiWeek,
                groups: [
                    QuotaGroup(
                        id: "ag-gemini",
                        title: "Gemini 模型",
                        fiveHourWindow: gemini5h,
                        weeklyWindow: geminiWeek
                    ),
                    QuotaGroup(
                        id: "ag-third-party",
                        title: "Claude 和 GPT 模型",
                        fiveHourWindow: QuotaWindow(remainingPercent: 100, resetsAt: nil, label: "5小时额度"),
                        weeklyWindow: QuotaWindow(remainingPercent: 100, resetsAt: nil, label: "周额度")
                    )
                ],
                weeklyTokens: WeeklyTokenSummary.demo(for: .antigravity, now: now),
                updatedAt: now,
                sourceNote: "演示预览数据"
            )
        case .gemini:
            return QuotaSnapshot.localUsage(
                config,
                tokens: WeeklyTokenSummary.demo(for: .gemini, now: now),
                at: now,
                sourceNote: "演示预览数据"
            )
        case .grokBuild, .minimax, .qwen, .doubao:
            return QuotaSnapshot(id: config.id, config: config, status: .connected,
                fiveHourWindow: config.kind == .grokBuild ? nil : QuotaWindow(remainingPercent: 53, resetsAt: now.addingTimeInterval(3600), label: "5小时额度"),
                weeklyWindow: QuotaWindow(remainingPercent: 74, resetsAt: now.addingTimeInterval(4 * 86400), label: "周额度"),
                monthlyWindow: (config.kind == .minimax || config.kind == .grokBuild) ? nil : QuotaWindow(remainingPercent: 83, resetsAt: now.addingTimeInterval(12 * 86400), label: "月额度"),
                updatedAt: now, sourceNote: "演示预览数据")
        case .doubaoDesktop:
            return QuotaSnapshot(id: config.id, config: config,
                status: .disconnected(reason: "豆包工作桌面版可在官方「订阅与额度管理」查看额度，TokenNotch 暂未自动读取"),
                updatedAt: now)
        case .deepseek, .kimi:
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                apiBalance: APIBalanceInfo(
                    currency: "CNY",
                    currencySymbol: "¥",
                    totalBalance: 42.50,
                    grantedBalance: 2.50,
                    toppedUpBalance: 40.00,
                    referenceBudget: config.referenceBudget
                ),
                updatedAt: now,
                sourceNote: "演示预览数据"
            )
        case .grok, .openRouter, .relayAPI:
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                apiBalance: APIBalanceInfo(
                    currency: config.currencySymbol == "¥" ? "CNY" : "USD",
                    currencySymbol: config.currencySymbol,
                    totalBalance: config.referenceBudget * 0.62,
                    usedAmount: config.referenceBudget * 0.38,
                    totalGranted: config.referenceBudget,
                    referenceBudget: config.referenceBudget
                ),
                updatedAt: now,
                sourceNote: "演示预览数据"
            )
        }
    }
}
