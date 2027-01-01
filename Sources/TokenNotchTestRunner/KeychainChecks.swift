import Foundation
@_spi(Testing) import TokenNotchCore

/// 测试本地 API Key 持久化存储（无钥匙串弹窗、0600 权限、改地址不丢 Key）。
func testKeychainBinding() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tn-keys-\(UUID().uuidString)", isDirectory: true)
    let file = dir.appendingPathComponent("api_keys.json")
    defer {
        BalanceKeychain.storageURLOverride = nil
        try? FileManager.default.removeItem(at: dir)
    }
    BalanceKeychain.storageURLOverride = file

    var cfg = RingItemConfig(id: "fake-relay", kind: .relayAPI, relayProtocol: .newAPI, usageSource: .apiKey)
    cfg.keyRevision = UUID().uuidString
    cfg.keyEndpoint = "https://example.invalid/v1"
    cfg.keyProtocol = "detect"
    let key = "sk-test-" + UUID().uuidString

    try BalanceKeychain.save(key, for: cfg)
    try expect(BalanceKeychain.hasKey(for: cfg.id), "Local key store reports saved key")
    try expectEqual(try BalanceKeychain.read(for: cfg), key)

    // 校验文件权限为 0600 且设置 JSON 中绝不包含密钥（BUG-S3：即便在宽松 umask 下也不产生 0644 窗口）
    let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
    try expectEqual(perms, 0o600)
    let settings = try JSONEncoder().encode(cfg)
    try expect(settings.range(of: Data(key.utf8)) == nil, "No credential in settings")

    // 重新保存仍严格保持 0600 权限
    try BalanceKeychain.save(key + "-v2", for: cfg)
    let reSavedAttrs = try FileManager.default.attributesOfItem(atPath: file.path)
    try expectEqual((reSavedAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    try BalanceKeychain.save(key, for: cfg)

    // keyProtocol == "script" 不再享有特权：validateDestination 拒绝，sanitizeKeyBinding 归一为 "detect"
    var legacyScriptCfg = cfg
    legacyScriptCfg.keyProtocol = "script"
    try expectEqual(KeyBalanceProvider.endpoint(for: legacyScriptCfg), nil)
    do {
        try BalanceKeychain.validateDestination(legacyScriptCfg, key: key)
        throw TestFailure(description: "Legacy script protocol should no longer validate destination")
    } catch BalanceKeychain.Failure.invalidTarget {}
    legacyScriptCfg.sanitizeKeyBinding()
    try expectEqual(legacyScriptCfg.keyProtocol, "detect")
    try BalanceKeychain.validateDestination(legacyScriptCfg, key: key)

    // 修改名称、地址或预算后无需重填 Key 仍可读取
    var updated = cfg
    updated.customName = "新名称"
    updated.keyEndpoint = "https://other-relay.example/v1"
    updated.referenceBudget = 42
    try expectEqual(try BalanceKeychain.read(for: updated), key)

    // 删除后不再存在
    try BalanceKeychain.delete(for: cfg)
    try expect(!BalanceKeychain.hasKey(for: cfg.id), "Deleted key should be absent")
    try expectEqual(try BalanceKeychain.read(for: cfg), nil)

    // 拒绝非法格式 Key
    for invalid in ["", "   ", "abc def", "abc\r\nHeader: extra", "a\0b", String(repeating: "a", count: 4097)] {
        do {
            try BalanceKeychain.save(invalid, for: cfg)
            throw TestFailure(description: "Invalid credential accepted")
        } catch BalanceKeychain.Failure.invalidKey {}
    }

    // StoredBalanceProvider 永不需要钥匙串弹窗授权
    let snap = QuotaSnapshot(id: cfg.id, config: cfg, status: .disconnected(reason: "未配置"))
    try expect(!StoredBalanceProvider.needsAuthorization(snap), "Local key store never blocks on Keychain authorization")

    // CH-3: api_keys.json 损坏时 save 必须抛出 unavailable 并原封保留损坏文件，绝不静默覆盖其他密钥
    let corruptedBytes = Data("{corrupted".utf8)
    try corruptedBytes.write(to: file)
    do {
        try BalanceKeychain.save("sk-new-key", for: cfg)
        throw TestFailure(description: "Saving into corrupted api_keys.json must fail instead of overwriting")
    } catch BalanceKeychain.Failure.unavailable {}
    try expectEqual(try Data(contentsOf: file), corruptedBytes)
}
