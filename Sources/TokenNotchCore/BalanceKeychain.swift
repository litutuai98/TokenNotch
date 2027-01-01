import Darwin
import Foundation

/// 本地 API Key 持久化存储（保存在 ~/Library/Application Support/TokenNotch/api_keys.json，权限 0600）。
/// 彻底摆脱 macOS 钥匙串弹窗与重复输密码问题，重编译或后台定时刷新均可无感读取。
public enum BalanceKeychain {
    public enum Failure: Error, Equatable {
        case invalidKey, invalidTarget, wrongBinding, unavailable, locked, needsPermission, cancelled
    }

    private static let lock = NSLock()

    /// 供单元测试覆盖的存储文件路径，避免污染真实用户配置。
    @_spi(Testing) public static var storageURLOverride: URL?

    public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("TokenNotch", isDirectory: true)
            .appendingPathComponent("api_keys.json")
    }

    private static var activeURL: URL {
        storageURLOverride ?? defaultStorageURL
    }

    public static func validate(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4096).contains(trimmed.utf8.count),
              trimmed.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure.invalidKey
        }
    }

    /// 校验基本格式；不再用过于苛刻的规则拦截合法中转站地址。
    public static func validateDestination(_ config: RingItemConfig, key: String) throws {
        try validate(key)
        guard config.kind.supportsBalanceKey else { throw Failure.invalidTarget }
        guard KeyBalanceProvider.endpoint(for: config) != nil else {
            throw Failure.invalidTarget
        }
    }

    private static func loadAllUnlocked() -> [String: String] {
        (try? loadAllStrictUnlocked()) ?? [:]
    }

    private static func loadAllStrictUnlocked() throws -> [String: String] {
        let url = activeURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [:]
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw Failure.unavailable
        }
        if let text = String(data: data, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [:]
        }
        do {
            return try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            throw Failure.unavailable
        }
    }

    private static func saveAllUnlocked(_ map: [String: String]) throws {
        let url = activeURL
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(map)

        let tempURL = dir.appendingPathComponent(".api_keys.\(UUID().uuidString).tmp")
        let fd = Darwin.open(tempURL.path, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        var fdOpen = true
        defer {
            if fdOpen { _ = Darwin.close(fd) }
        }
        if Darwin.fchmod(fd, mode_t(0o600)) != 0 {
            let err = errno
            _ = Darwin.close(fd)
            fdOpen = false
            try? FileManager.default.removeItem(at: tempURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written > 0 {
                    offset += written
                } else if written == -1 && errno == EINTR {
                    continue
                } else {
                    let err = errno
                    _ = Darwin.close(fd)
                    fdOpen = false
                    try? FileManager.default.removeItem(at: tempURL)
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
                }
            }
        }
        _ = Darwin.close(fd)
        fdOpen = false
        if Darwin.rename(tempURL.path, url.path) != 0 {
            let err = errno
            try? FileManager.default.removeItem(at: tempURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
    }

    public static func save(_ key: String, for config: RingItemConfig) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try validate(trimmed)
        guard !config.id.isEmpty else { throw Failure.invalidTarget }
        try lock.withLock {
            var map = try loadAllStrictUnlocked()
            map[config.id] = trimmed
            try saveAllUnlocked(map)
        }
    }

    /// 无感读取已保存的 API Key（不再触发 macOS 钥匙串授权弹窗）。
    public static func read(for config: RingItemConfig, interactive: Bool = false) throws -> String? {
        guard !config.id.isEmpty else { return nil }
        return lock.withLock {
            let map = loadAllUnlocked()
            guard let value = map[config.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else {
                return nil
            }
            return value
        }
    }

    public static func hasKey(for ringID: String) -> Bool {
        guard !ringID.isEmpty else { return false }
        return lock.withLock {
            let map = loadAllUnlocked()
            guard let value = map[ringID]?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return !value.isEmpty
        }
    }

    public static func delete(for config: RingItemConfig) throws {
        guard !config.id.isEmpty else { return }
        try lock.withLock {
            var map = try loadAllStrictUnlocked()
            guard map.removeValue(forKey: config.id) != nil else { return }
            try saveAllUnlocked(map)
        }
    }
}
