import Foundation

/// 设置持久化（存入 ~/Library/Application Support/TokenNotch/settings.json）
public final class SettingsStore {
    public let fileURL: URL
    private let removeRetiredKeys: Bool

    public init(fileURL: URL? = nil, removeRetiredKeys: Bool? = nil) {
        self.removeRetiredKeys = removeRetiredKeys ?? (fileURL == nil)
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport
                .appendingPathComponent("TokenNotch", isDirectory: true)
                .appendingPathComponent("settings.json")
        }
    }

    public func load() -> AppSettings {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        if let retired = Self.retiredRingIDs(in: data), !retired.isEmpty {
            // 若密钥清理失败，保留旧配置文件以便下次启动重试；内存中的退役圆环仍已过滤。
            // 自定义中转站和仍受支持的平台的密钥绝不参与迁移。
            do {
                try save(decoded)
            } catch {
                // 刷新界面使用已过滤的配置；磁盘保留旧 ring 作为下次迁移的重试凭据。
            }
        }
        return decoded
    }

    private static func retiredRingIDs(in data: Data) -> [String]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rings = object["rings"] as? [[String: Any]] else { return nil }
        return rings.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty,
                  let kindName = item["kind"] as? String,
                  let kind = ProviderKind(rawValue: kindName),
                  !kind.isAvailableInTokenNotch else { return nil }
            return id
        }
    }

    public func save(_ settings: AppSettings) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // 无效输入只留在设置页的草稿中。
        var sanitized = settings
        for i in sanitized.rings.indices {
            sanitized.rings[i].sanitizeKeyBinding()
        }
        if removeRetiredKeys,
           let oldData = try? Data(contentsOf: fileURL),
           let retired = Self.retiredRingIDs(in: oldData) {
            let activeIDs = Set(sanitized.rings.map(\.id))
            for id in Set(retired) where !activeIDs.contains(id) {
                try BalanceKeychain.delete(for: RingItemConfig(id: id, kind: .relayAPI))
            }
        }
        let data = try encoder.encode(sanitized)
        try data.write(to: fileURL, options: .atomic)
    }
}
