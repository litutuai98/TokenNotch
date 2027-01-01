import Foundation

/// 只使用官方 agy usage 输出或用户已有的本地同步文件。认证由 agy 自己处理。
public final class AntigravityProvider: QuotaProvider {
    public static var defaultQuotaFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".tokennotch/antigravity_quota.json")
    }

    public static var defaultCLISearchPaths: [String] {
        // Finder 启动的应用不继承终端的 PATH，优先查找 Google CLI 实际安装目录。
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.gemini/bin/agy",
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "\(home)/.antigravity/antigravity/bin/agy"
        ]
    }

    private let quotaFileURL: URL
    private let cliSearchPaths: [String]
    private let timeout: TimeInterval

    public init(
        quotaFileURL: URL? = nil,
        cliSearchPaths: [String]? = nil,
        timeout: TimeInterval = 10
    ) {
        self.quotaFileURL = quotaFileURL ?? Self.defaultQuotaFileURL
        self.cliSearchPaths = cliSearchPaths ?? Self.defaultCLISearchPaths
        self.timeout = timeout
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        let failure: QuotaStatus
        if let path = cliSearchPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let cli = QuotaCLI(executable: path, timeout: timeout)
            do {
                var result = try await cli.run(arguments: ["usage", "--json"])
                // 只在旧版 CLI 明确拒绝 JSON 参数时重试，登录和网络错误不重复请求。
                let diagnostic = (result.stderr + result.stdout).lowercased()
                if result.status != 0, diagnostic.contains("json"),
                   ["unknown flag", "unrecognized option", "flag provided but not defined", "unknown option"]
                    .contains(where: diagnostic.contains) {
                    result = try await cli.run(arguments: ["usage"])
                }
                if result.status == 0 {
                    let groups = AntigravityUsage.parse(result.stdout)
                    if !groups.isEmpty {
                        return QuotaSnapshot(id: config.id, config: config, status: .connected,
                                             groups: groups, sourceNote: "agy usage")
                    }
                }
                failure = Self.failureStatus(result)
            } catch QuotaCLI.Failure.timedOut {
                failure = .error(message: "agy 查询超时，请检查网络后刷新")
            } catch QuotaCLI.Failure.invalidOutput {
                failure = .error(message: "agy 输出异常，请更新 CLI 后重试")
            } catch {
                failure = .error(message: "无法运行 agy，请检查 CLI 安装和权限")
            }
        } else {
            failure = .disconnected(reason: "未找到 agy，请安装并登录 Antigravity CLI")
        }

        if let parsed = LocalQuotaJSONParser.read(fileURL: quotaFileURL) {
            return QuotaSnapshot(
                id: config.id, config: config, status: .connected,
                fiveHourWindow: parsed.fiveHour, weeklyWindow: parsed.weekly, monthlyWindow: parsed.monthly,
                sourceNote: parsed.note ?? "来自本地额度同步文件"
            )
        }

        return QuotaSnapshot(id: config.id, config: config, status: failure)
    }

    // 只展示固定文案，不把 CLI 日志、账号标识或认证链接写入界面。
    private static func failureStatus(_ result: QuotaCLI.Output) -> QuotaStatus {
        let message = (result.stderr + result.stdout).lowercased()
        if message.contains("api key") || message.contains("api_key") {
            return .disconnected(reason: "API 密钥登录不提供订阅额度，请在 agy 使用 Google 账号登录")
        }
        if ["login", "log in", "sign in", "not logged", "unauthenticated", "authentication required", "401"]
            .contains(where: message.contains) {
            return .disconnected(reason: "请在终端运行 agy 完成登录，再刷新额度")
        }
        if message.contains("unknown command") || message.contains("unknown subcommand") {
            return .error(message: "此版本不支持 agy usage，请更新 Antigravity CLI")
        }
        if ["timeout", "timed out", "network", "unavailable", "connection", "no such host"]
            .contains(where: message.contains) {
            return .error(message: "agy 暂时无法连接，请检查网络后刷新")
        }
        if result.status == 0 {
            return .error(message: "agy 未返回可用的额度百分比，请核对 agy usage")
        }
        return .error(message: "agy 查询失败，请在终端检查 agy usage")
    }

    /// 兼容旧接口，返回默认主组的两个窗口。
    public static func parseAgyUsageOutput(_ raw: String) -> (fiveHour: QuotaWindow?, weekly: QuotaWindow?)? {
        let groups = AntigravityUsage.parse(raw)
        guard let group = groups.first(where: { $0.id == "ag-gemini" }) ?? groups.first else { return nil }
        return (group.fiveHourWindow, group.weeklyWindow)
    }
}
