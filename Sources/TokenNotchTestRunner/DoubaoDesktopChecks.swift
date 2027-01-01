import Foundation
import TokenNotchCore

/// 只用临时假 app 检查安装状态，不读取真实豆包客户端的私有文件。
func testDoubaoDesktopSplit() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("doubao-detection-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let fakeApp = root.appendingPathComponent("Doubao.app")
    let contents = fakeApp.appendingPathComponent("Contents")
    try fm.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = contents.appendingPathComponent("Info.plist")
    func writeBundleID(_ id: String, to url: URL) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"],
            format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }

    let desktop = RingItemConfig(id: "doubaoDesktop", kind: .doubaoDesktop, isEnabled: true)
    let missing = await DoubaoDesktopProvider(applicationURLs: []).fetch(config: desktop)
    try expect(!missing.status.isHealthyConnection, "No installed app must not produce quota")
    if case .disconnected(let reason) = missing.status {
        try expect(reason.contains("未检测到豆包"), "Missing app should be identified accurately")
    } else { throw TestFailure(description: "Expected disconnected desktop app") }

    let wrongApp = root.appendingPathComponent("Other.app")
    let wrongContents = wrongApp.appendingPathComponent("Contents")
    try fm.createDirectory(at: wrongContents, withIntermediateDirectories: true)
    try writeBundleID("example.unrelated", to: wrongContents.appendingPathComponent("Info.plist"))
    let wrong = await DoubaoDesktopProvider(applicationURLs: [wrongApp]).fetch(config: desktop)
    try expectEqual(wrong.status, missing.status, "An unrelated app cannot pass detection by filename")

    try writeBundleID(DoubaoDesktopProvider.bundleIdentifier, to: info)
    let found = await DoubaoDesktopProvider(applicationURLs: [fakeApp]).fetch(config: desktop)
    try expect(!found.status.isHealthyConnection, "Installing app cannot imply quota access")
    if case .disconnected(let reason) = found.status {
        try expect(reason.contains("已检测到豆包") && reason.contains("TokenNotch 暂未自动读取"),
                   "Installed app should be acknowledged without inventing quota")
    } else { throw TestFailure(description: "Expected unsupported quota status") }
    try expect(found.apiBalance == nil && found.displayGroups.isEmpty && found.weeklyTokens == nil,
               "Consumer app must not inherit Ark quota or token totals")

    let aggregator = QuotaAggregator(doubaoDesktopProvider: DoubaoDesktopProvider(applicationURLs: [fakeApp]))
    let snapshots = await aggregator.refreshAll(settings: AppSettings(rings: [desktop]))
    try expectEqual(snapshots.count, 1)
    try expectEqual(snapshots[0].status, found.status)
    let demo = QuotaAggregator.demoSnapshot(for: desktop)
    try expect(!demo.status.isHealthyConnection && demo.apiBalance == nil && demo.displayGroups.isEmpty,
               "Demo must not manufacture consumer-app quota")

    let legacyArk = RingItemConfig(id: "doubao", kind: .doubao, isEnabled: true)
    let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings(rings: [legacyArk])))
    try expect(!restored.rings.contains(where: { $0.kind == .doubao || $0.kind == .doubaoDesktop }),
               "Retired Ark and Doubao Desktop rings must not survive migration")
    try expectEqual(legacyArk.displayName, "火山方舟")
    try expectEqual(desktop.displayName, "豆包")
    try expect(!desktop.kind.supportsBalanceKey && desktop.allowedSources.isEmpty,
               "Consumer app must not offer an Ark or arbitrary API key path")
}
