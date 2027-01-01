import AppKit
import Foundation

/// 仅确认国内豆包桌面客户端是否安装。桌面客户端与火山方舟套餐不是同一额度来源。
public final class DoubaoDesktopProvider: QuotaProvider {
    public static let bundleIdentifier = "com.bot.pc.doubao"

    private let applicationURLs: [URL]?

    /// 注入候选路径供测试使用；默认先询问 Launch Services，再检查常见安装位置。
    public init(applicationURLs: [URL]? = nil) {
        self.applicationURLs = applicationURLs
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        let urls: [URL]
        if let applicationURLs {
            urls = applicationURLs
        } else {
            urls = await MainActor.run { Self.defaultApplicationURLs() }
        }
        let installed = urls.contains(where: Self.matchesOfficialBundle)
        let reason = installed
            ? "已检测到豆包工作桌面版；可在官方「订阅与额度管理」查看额度，TokenNotch 暂未自动读取"
            : "未检测到豆包桌面版；安装客户端也不会提供火山方舟套餐额度"
        return QuotaSnapshot(id: config.id, config: config, status: .disconnected(reason: reason))
    }

    @MainActor
    private static func defaultApplicationURLs() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier),
            URL(fileURLWithPath: "/Applications/Doubao.app"),
            home.appendingPathComponent("Applications/Doubao.app")
        ].compactMap { $0 }
    }

    private static func matchesOfficialBundle(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "app",
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              Bundle(url: url)?.bundleIdentifier == bundleIdentifier else { return false }
        return true
    }
}
