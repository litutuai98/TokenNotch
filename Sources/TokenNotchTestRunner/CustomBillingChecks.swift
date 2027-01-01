import Foundation
import TokenNotchCore

func testCustomBilling() async throws {
    var config = RingItemConfig(id: "custom-test", kind: .relayAPI, usageSource: .apiKey)
    config.keyEndpoint = "https://bills.example:8443/v1"
    config.keyProtocol = "custom"
    var rule = CustomBilling()
    config.customBilling = rule
    let key = "dummyKey42"
    var calls = 0
    var requestOK = true
    let sample = """
    {"code":200,"success":true,"data":{"balance":"1250","quota":500,"wallet":[{"left":4}],
    "secret":3,"api_key":12,"userId":4,"password":1,"active":true,"email":"12","bad.value":4,
    "balance-\(key)":5,"\(key)":123,"echo":"\(key)","hasCredit":"NaN","value":null}}
    """
    let mock = MockHTTPFetcher { req in
        calls += 1
        if req.url?.absoluteString != "https://bills.example:8443/api/user/balance" ||
            req.httpShouldHandleCookies || req.cachePolicy != .reloadIgnoringLocalCacheData ||
            req.value(forHTTPHeaderField: "Cookie") != nil { requestOK = false }
        if req.httpMethod == "POST" {
            if req.httpBody != Data("{}".utf8) || req.value(forHTTPHeaderField: "Authorization") != nil ||
                req.value(forHTTPHeaderField: "X-API-Key") != key { requestOK = false }
        } else if req.httpMethod != "GET" || req.httpBody != nil ||
            req.value(forHTTPHeaderField: "Authorization") != "Bearer " + key ||
            req.value(forHTTPHeaderField: "X-API-Key") != nil { requestOK = false }
        return (Data(sample.utf8), 200)
    }
    let fields = try await KeyBalanceProvider.discover(config: config, key: key, fetcher: mock)
    try expectEqual(fields, ["data.balance", "data.quota", "data.wallet.0.left"])
    try expect(!rule.isValid, "No field selected")
    rule.field = "data.balance"
    rule.unit = "$"
    rule.divisor = 100
    rule.auth = "x-api-key"
    rule.method = "POST"
    config.customBilling = rule
    let snapshot = await KeyBalanceProvider.fetch(config: config, key: key, fetcher: mock)
    try expectEqual(snapshot.apiBalance?.totalBalance, 12.5)
    try expectEqual(snapshot.apiBalance?.currency, "USD")
    try expect(!String(describing: snapshot).contains(key), "No reflected key in balance")
    rule.field = "data.wallet.0.left"
    rule.unit = "积分"
    rule.divisor = 1
    config.customBilling = rule
    let array = await KeyBalanceProvider.fetch(config: config, key: key, fetcher: mock)
    try expectEqual(array.apiBalance?.totalBalance, 4)
    try expectEqual(array.apiBalance?.currencySymbol, "积分")
    try expect(requestOK && calls == 3, "Only expected HTTPS requests")
    for path in ["", "/", "https://other.example", "//other.example", "/api/../admin", "/x//test", "/x?key=1",
                 "/x#frag", "/sk-sensitive", "/api_key", "/x%2f", "/x\\secret", "/x\n", "/" + String(repeating: "b", count: 194)] {
        var bad = rule
        bad.path = path
        config.customBilling = bad
        try expect(!bad.isValid && KeyBalanceProvider.endpoint(for: config) == nil, "Reject unsafe path")
        do {
            _ = try await KeyBalanceProvider.discover(config: config, key: key, fetcher: mock)
            throw TestFailure(description: "Unexpected field discovery")
        } catch CustomBilling.QueryError.invalid {}
    }
    for name in ["data..value", "data.key", "access_token", "token", "password", "data.1?secret", "data[2]", "sk-test", "a.b.c.d.e.f.g.h.i"] {
        var bad = rule
        bad.field = name
        try expect(!bad.isValid, "Reject unsafe field")
    }
    for name in ["token_balance", "remaining_tokens", "available_tokens", "token_quota"] {
        var quota = rule
        quota.field = "data." + name
        try expect(quota.isValid, "Accept named quota fields")
    }
    for change in 0..<5 {
        var bad = rule
        switch change {
        case 0: bad.method = "DELETE"
        case 1: bad.auth = "custom"
        case 2: bad.divisor = 0
        case 3: bad.divisor = .infinity
        default: bad.unit = "other"
        }
        config.customBilling = bad
        _ = await KeyBalanceProvider.fetch(config: config, key: key, fetcher: mock)
    }
    try expectEqual(calls, 3)
    config.customBilling = rule
    for (code, body) in [(302,sample), (401,sample), (429,sample), (200,"not json"), (200,"{\"success\":false,\"message\":\"\(key)\"}")] {
        let errorMock = MockHTTPFetcher { _ in (Data(body.utf8),code) }
        do {
            _ = try await KeyBalanceProvider.discover(config: config, key: key, fetcher: errorMock)
            throw TestFailure(description: "Error reply accepted")
        } catch let error as CustomBilling.QueryError {
            try expect(!error.localizedDescription.contains(key), "No raw data in failure")
        }
    }

    // 旧版 CustomBilling JSON（无 usedField / totalField）向后兼容解码
    let legacyBillingJSON = Data(#"{"path":"/api/wallet","method":"GET","auth":"bearer","field":"data.balance","unit":"$","divisor":100}"#.utf8)
    let decodedLegacy = try JSONDecoder().decode(CustomBilling.self, from: legacyBillingJSON)
    try expectEqual(decodedLegacy.path, "/api/wallet")
    try expectEqual(decodedLegacy.field, "data.balance")
    try expectEqual(decodedLegacy.usedField, "")
    try expectEqual(decodedLegacy.totalField, "")
    try expect(decodedLegacy.isValid, "Legacy CustomBilling without optional fields must remain valid")

    // usedField / totalField 可选字段：存在时填充 usedAmount / totalGranted；缺失或非法时不使查询失败
    var enrichedRule = CustomBilling()
    enrichedRule.field = "data.balance"
    enrichedRule.usedField = "data.quota"
    enrichedRule.totalField = "data.total_quota"
    enrichedRule.unit = "$"
    enrichedRule.divisor = 100
    config.customBilling = enrichedRule
    let enrichedSnap = await KeyBalanceProvider.fetch(config: config, key: key, fetcher: MockHTTPFetcher { _ in
        (Data(#"{"data":{"balance":1250,"quota":350,"total_quota":1600}}"#.utf8), 200)
    })
    try expectEqual(enrichedSnap.status, .connected)
    try expectEqual(enrichedSnap.apiBalance?.totalBalance, 12.5)
    try expectEqual(enrichedSnap.apiBalance?.usedAmount, 3.5)
    try expectEqual(enrichedSnap.apiBalance?.totalGranted, 16.0)

    // 可选字段在响应中缺失或为负数时，仍成功返回主余额
    let partialSnap = await KeyBalanceProvider.fetch(config: config, key: key, fetcher: MockHTTPFetcher { _ in
        (Data(#"{"data":{"balance":1250,"quota":-5}}"#.utf8), 200)
    })
    try expectEqual(partialSnap.status, .connected)
    try expectEqual(partialSnap.apiBalance?.totalBalance, 12.5)
    try expectEqual(partialSnap.apiBalance?.usedAmount, nil)
    try expectEqual(partialSnap.apiBalance?.totalGranted, nil)

    // 非法可选字段名应使 isValid 为 false
    var invalidUsedField = enrichedRule
    invalidUsedField.usedField = "data.secret"
    try expect(!invalidUsedField.isValid, "Invalid usedField must fail validation")
    var invalidTotalField = enrichedRule
    invalidTotalField.totalField = "data..bad"
    try expect(!invalidTotalField.isValid, "Invalid totalField must fail validation")

    // fingerprint 区分所有关键字段（包括 usedField / totalField）
    let baseFingerprint = enrichedRule.fingerprint
    var changedUsed = enrichedRule
    changedUsed.usedField = "data.other_used"
    try expect(changedUsed.fingerprint != baseFingerprint, "fingerprint must reflect usedField")
    var changedTotal = enrichedRule
    changedTotal.totalField = "data.other_total"
    try expect(changedTotal.fingerprint != baseFingerprint, "fingerprint must reflect totalField")

    // 纯 Swift URL 安全校验（%, \, @, .., sk-, 段长 > 32, http:// 拒绝）
    let longSegment = "/" + String(repeating: "a", count: 33)
    for badPath in ["/a%2fb", "/a\\b", "/a@b", "/a/../b", "/sk-secret/bal", longSegment] {
        var check = CustomBilling()
        check.path = badPath
        check.field = "data.balance"
        try expectEqual(check.endpoint(origin: "https://relay.example"), nil, "Should reject unsafe path: \(badPath)")
    }
    var validCheck = CustomBilling()
    validCheck.path = "/api/v1/user/balance"
    validCheck.field = "data.balance"
    try expectEqual(validCheck.endpoint(origin: "http://relay.example"), nil, "Must reject http:// origin")
    try expectEqual(validCheck.endpoint(origin: "http://127.0.0.1:8080"), nil, "CustomBilling requires https:// even for localhost")
    try expectEqual(validCheck.endpoint(origin: "https://user@relay.example"), nil, "Must reject @ userinfo in origin")
    try expectEqual(validCheck.endpoint(origin: "https://relay.example")?.absoluteString, "https://relay.example/api/v1/user/balance")
}
