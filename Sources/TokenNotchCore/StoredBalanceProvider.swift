import Foundation

/// 从本地持久化存储读取 API Key 并查询余额，全程静默免密。
public struct StoredBalanceProvider: QuotaProvider {
    public static let permissionMessage = "请重新保存 API Key"
    public static let lockedMessage = "请重新保存 API Key"
    public static let cancelledMessage = "已取消"

    /// 本地存储不再触发系统钥匙串弹窗，因此永不处于待授权阻塞态。
    public static func needsAuthorization(_ snapshot: QuotaSnapshot?) -> Bool {
        false
    }

    public init(interactive: Bool = false) {}

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        func missing(_ message: String) -> QuotaSnapshot {
            .init(id: config.id, config: config, status: .disconnected(reason: message))
        }
        guard !Task.isCancelled, config.kind.supportsBalanceKey, config.activeSource == .apiKey else {
            return missing("请在「用量来源」填写 API 地址和 Key")
        }
        guard KeyBalanceProvider.endpoint(for: config) != nil else {
            return missing("请填写有效的 API 地址")
        }
        guard let key = try? BalanceKeychain.read(for: config), !key.isEmpty else {
            return missing("请在「用量来源」填写并保存 API Key")
        }
        guard !Task.isCancelled else { return missing("已取消") }
        return await KeyBalanceProvider.fetch(config: config, key: key)
    }
}
