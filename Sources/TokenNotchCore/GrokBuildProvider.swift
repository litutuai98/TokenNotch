import Foundation
import CoreFoundation

/// Grok Build unified 2.x 的官方套餐查询。仅执行固定命令，由 CLI 管理登录状态。
public final class GrokBuildProvider: QuotaProvider {
    private let executable: String?
    private let timeout: TimeInterval

    public init(executable: String? = nil, timeout: TimeInterval = 10) {
        self.executable = executable
        self.timeout = timeout
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        func failure(_ status: QuotaStatus) -> QuotaSnapshot {
            QuotaSnapshot(id: config.id, config: config, status: status)
        }
        guard let path = executable ?? QuotaCLI.resolve("grok"),
              FileManager.default.isExecutableFile(atPath: path) else {
            return failure(.disconnected(reason: "未找到 grok，请安装 Grok Build 2.x CLI 并登录"))
        }

        do {
            let result = try await QuotaCLI(executable: path, timeout: timeout)
                .run(arguments: ["usage", "--json"])
            guard result.status == 0 else {
                let diagnostic = (result.stderr + result.stdout).lowercased()
                if ["login", "sign in", "unauthenticated", "not logged", "401"]
                    .contains(where: diagnostic.contains) {
                    return failure(.disconnected(reason: "请先在 Grok Build 2.x CLI 登录后刷新"))
                }
                if ["can't show your plan", "not available", "not supported", "unknown option"]
                    .contains(where: diagnostic.contains) {
                    return failure(.error(message: "当前 grok 版本不支持后台额度查询，请升级到 unified 2.x"))
                }
                return failure(.error(message: "Grok Build 套餐查询失败，请检查 CLI 登录和版本"))
            }
            return Self.parse(data: Data(result.stdout.utf8), config: config, now: Date())
                ?? failure(.error(message: "grok 未返回有效的周额度，请检查 unified 2.x CLI"))
        } catch QuotaCLI.Failure.timedOut {
            return failure(.error(message: "Grok Build 查询超时，请稍后刷新"))
        } catch QuotaCLI.Failure.invalidOutput {
            return failure(.error(message: "grok 输出异常，请更新 CLI 后重试"))
        } catch {
            return failure(.error(message: "无法运行 grok，请检查 CLI 安装和权限"))
        }
    }

    /// 只信任成功的 weekly 套餐快照。拒绝旧版错误、部分失败和非法百分比。
    public static func parse(data: Data, config: RingItemConfig, now: Date) -> QuotaSnapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["status"] as? String == "ok",
              object["period"] as? String == "weekly",
              object["partialFailure"] == nil || object["partialFailure"] is NSNull,
              let rawPercent = object["usedPercent"] as? NSNumber,
              CFGetTypeID(rawPercent) != CFBooleanGetTypeID(),
              rawPercent.doubleValue.isFinite,
              (0...100).contains(rawPercent.doubleValue),
              let rawReset = object["resetsAt"] as? String,
              let reset = resetDate(rawReset), reset > now else { return nil }

        return QuotaSnapshot(
            id: config.id, config: config, status: .connected,
            weeklyWindow: QuotaWindow(remainingPercent: 100 - rawPercent.doubleValue,
                                      resetsAt: reset, label: "周额度"),
            updatedAt: now, sourceNote: "Grok Build 官方 CLI"
        )
    }

    private static func resetDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
