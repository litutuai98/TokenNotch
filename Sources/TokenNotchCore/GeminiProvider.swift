import Foundation

/// 被动读取 Gemini CLI 本地会话统计（~/.gemini/tmp/*/chats/session-*.json*）与凭据初始化状态。
/// 不探测任何未公开内部 HTTP 接口。
public final class GeminiProvider: QuotaProvider {
    private let oauthCredsURL: URL
    private let tmpRootURL: URL
    private let desktopAppURLs: [URL]
    private let dailyTokenProvider: DailyTokenStatsProvider

    public init(
        oauthCredsURL: URL? = nil,
        tmpRootURL: URL? = nil,
        desktopAppURLs: [URL]? = nil,
        dailyTokenProvider: DailyTokenStatsProvider? = nil
    ) {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let resolvedTmpRoot = tmpRootURL ?? home.appendingPathComponent(".gemini/tmp", isDirectory: true)
        self.oauthCredsURL = oauthCredsURL ?? home.appendingPathComponent(".gemini/oauth_creds.json")
        self.tmpRootURL = resolvedTmpRoot
        self.desktopAppURLs = desktopAppURLs ?? [
            URL(fileURLWithPath: "/Applications/Gemini.app"),
            home.appendingPathComponent("Applications/Gemini.app")
        ]
        self.dailyTokenProvider = dailyTokenProvider ?? DailyTokenStatsProvider(geminiTmpRoot: resolvedTmpRoot)
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        let now = Date()
        if let summary = dailyTokenProvider.loadWeeklyTokens(for: .gemini, now: now) {
            return QuotaSnapshot.localUsage(config, tokens: summary, at: now, sourceNote: "来自 Gemini CLI 本地会话")
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: oauthCredsURL.path) {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .disconnected(reason: "已在 Gemini CLI 登录/初始化，等待会话产生 Token 记录"),
                updatedAt: now
            )
        }

        // Gemini 桌面应用与 Gemini CLI 是不同的数据源。只核对应用包标识，
        // 不读取桌面应用的登录信息，也不请求未公开的配额接口。
        if desktopAppURLs.contains(where: { Bundle(url: $0)?.bundleIdentifier == "com.google.GeminiMacOS" }) {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .disconnected(reason: "已找到 Gemini 桌面版；可在官方「设置 → Usage limits」查看额度，TokenNotch 暂未自动读取"),
                updatedAt: now
            )
        }

        if fm.fileExists(atPath: tmpRootURL.path) {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .disconnected(reason: "已在 Gemini CLI 登录/初始化，等待会话产生 Token 记录"),
                updatedAt: now
            )
        }

        return QuotaSnapshot(
            id: config.id,
            config: config,
            status: .disconnected(reason: "未检测到 Gemini CLI 本地会话记录"),
            updatedAt: now
        )
    }
}
