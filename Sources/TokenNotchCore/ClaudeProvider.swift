import Foundation

/// 读取 Claude Code 额度（优先读取官方 statusLine 写入的 ~/.tokennotch/claude_rate_limits.json）
public final class ClaudeProvider: QuotaProvider {
    public static var defaultRateLimitsFileURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".tokennotch/claude_rate_limits.json")
    }

    private let rateLimitsFileURL: URL
    private let projectsDirectoryURL: URL

    public init(rateLimitsFileURL: URL? = nil, projectsDirectoryURL: URL? = nil) {
        self.rateLimitsFileURL = rateLimitsFileURL ?? Self.defaultRateLimitsFileURL
        self.projectsDirectoryURL = projectsDirectoryURL
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects", isDirectory: true)
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        let now = Date()

        // 1. 优先读取由 Claude Code statusLine 同步的精确 5h / 周额度 JSON
        if let parsed = LocalQuotaJSONParser.read(fileURL: rateLimitsFileURL, now: now) {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                fiveHourWindow: parsed.fiveHour,
                weeklyWindow: parsed.weekly,
                monthlyWindow: parsed.monthly,
                updatedAt: now,
                sourceNote: parsed.note ?? "来自 Claude Code 状态行同步"
            )
        }

        // 2. 检测本机是否安装并使用过 Claude Code，给出清晰接入指引
        if FileManager.default.fileExists(atPath: projectsDirectoryURL.path) {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .disconnected(reason: "在「用量来源」配置 Claude Code 状态行，等待会话返回额度"),
                updatedAt: now
            )
        }

        return QuotaSnapshot(
            id: config.id,
            config: config,
            status: .disconnected(reason: "未检测到 Claude Code 额度同步文件"),
            updatedAt: now
        )
    }
}
