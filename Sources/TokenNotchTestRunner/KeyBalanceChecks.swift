import Darwin
import Foundation
import os
import TokenNotchCore

func testKeyBalance() async throws {
    let dummy = "sk-fake-" + UUID().uuidString
    func config(_ kind: ProviderKind) -> RingItemConfig {
        RingItemConfig(id: "test-\(kind.rawValue)", kind: kind, usageSource: .apiKey)
    }

    // 1. 灵活 URL 规范化（含无 scheme、/v1、反向代理子路径、本地 http、直连完整路径）
    try expectEqual(KeyBalanceProvider.relayOrigin(" https://RELAY.example:8443/api/v1/ "), "https://relay.example:8443")
    try expectEqual(KeyBalanceProvider.relayOrigin("relay.example/v1"), "https://relay.example")
    try expectEqual(KeyBalanceProvider.relayOrigin("http://127.0.0.1:3000/v1"), "http://127.0.0.1:3000")
    try expectEqual(KeyBalanceProvider.relayBaseURL("https://gateway.example/openai/v1"), "https://gateway.example/openai")
    try expectEqual(KeyBalanceProvider.relayBaseURL("https://gateway.example/proxy/api/v1/"), "https://gateway.example/proxy")
    try expectEqual(KeyBalanceProvider.relayBaseURL("https://relay.example/v1"), "https://relay.example")
    try expectEqual(KeyBalanceProvider.directBalanceURL("https://relay.example/v1"), nil)
    try expectEqual(KeyBalanceProvider.directBalanceURL("https://gateway.example/openai/v1"), nil)
    try expectEqual(KeyBalanceProvider.directBalanceURL("https://gateway.example/openai/api/v1"), nil)
    try expectEqual(KeyBalanceProvider.directBalanceURL("https://gateway.example/openai/api"), nil)
    try expectEqual(KeyBalanceProvider.directBalanceURL("https://relay.example/api/account/balance")?.absoluteString,
                    "https://relay.example/api/account/balance")
    try expectEqual(KeyBalanceProvider.directBalanceURL("https://gateway.example/openai/api/usage/token")?.absoluteString,
                    "https://gateway.example/openai/api/usage/token")

    var subPathCfg = config(.relayAPI)
    subPathCfg.keyEndpoint = "https://gateway.example/openai/v1"
    subPathCfg.keyProtocol = "newAPI"
    try expectEqual(KeyBalanceProvider.endpoint(for: subPathCfg)?.absoluteString,
                    "https://gateway.example/openai/api/usage/token")

    // BUG-CH2: 粘贴带推理路径的 URL 时，directBalanceURL 必须返回 nil，relayBaseURL 必须正确剥离推理后缀
    let inferenceCases: [(String, String)] = [
        ("https://relay.example/v1/chat/completions", "https://relay.example"),
        ("https://relay.example/api/v1/chat/completions", "https://relay.example"),
        ("https://gateway.example/openai/v1/messages", "https://gateway.example/openai"),
        ("https://relay.example/v1/responses", "https://relay.example"),
        ("https://relay.example/v1/models", "https://relay.example"),
        ("https://relay.example/chat/completions", "https://relay.example")
    ]
    for (pasted, expectedBase) in inferenceCases {
        try expectEqual(KeyBalanceProvider.directBalanceURL(pasted), nil, "Inference URL must not be treated as directBalanceURL: \(pasted)")
        try expectEqual(KeyBalanceProvider.relayBaseURL(pasted), expectedBase, "relayBaseURL mismatch for: \(pasted)")
    }
    subPathCfg.keyEndpoint = "https://gateway.example/openai/v1/messages"
    try expectEqual(KeyBalanceProvider.endpoint(for: subPathCfg)?.absoluteString,
                    "https://gateway.example/openai/api/usage/token")

    // 2. 官方直连：DeepSeek / OpenRouter / Kimi / Grok
    let deepWallet = #"{"balance_infos":[{"total_balance":"13.45","currency":"CNY"}]}"#
    let deepMock = MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://api.deepseek.com/user/balance")
        try expectEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer " + dummy)
        return (Data(deepWallet.utf8), 200)
    }
    let deepRes = await KeyBalanceProvider.fetch(config: config(.deepseek), key: dummy, fetcher: deepMock)
    try expectEqual(deepRes.apiBalance?.totalBalance, 13.45)

    let routerBody = #"{"data":{"total_credits":10.5,"total_usage":1.5}}"#
    let routerRes = await KeyBalanceProvider.fetch(config: config(.openRouter), key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://openrouter.ai/api/v1/credits")
        return (Data(routerBody.utf8), 200)
    })
    try expectEqual(routerRes.apiBalance?.totalBalance, 9)

    var kimi = config(.kimi)
    let kimiBody = #"{"data":{"available_balance":12.34,"cash_balance":10,"voucher_balance":2.34}}"#
    for region in ["cn", "global"] {
        kimi.keyRegion = region
        let tld = region == "cn" ? "cn" : "ai"
        let res = await KeyBalanceProvider.fetch(config: kimi, key: dummy, fetcher: MockHTTPFetcher { req in
            try expectEqual(req.url?.absoluteString, "https://api.moonshot.\(tld)/v1/users/me/balance")
            return (Data(kimiBody.utf8), 200)
        })
        try expectEqual(res.apiBalance?.currency, region == "cn" ? "CNY" : "USD")
        try expectEqual(res.apiBalance?.totalBalance, 12.34)
    }

    var grok = config(.grok)
    let team = UUID().uuidString
    grok.keyTeamID = team
    let grokRes = await KeyBalanceProvider.fetch(config: grok, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance")
        return (Data(#"{"total":{"val":"-1234"}}"#.utf8), 200)
    })
    try expectEqual(grokRes.apiBalance?.totalBalance, 12.34)

    // 3. 任意平台走第三方中转站（DeepSeek / Grok / MiniMax / Qwen / Doubao / Claude / Codex）
    for kind in [ProviderKind.deepseek, .grok, .minimax, .qwen, .doubao, .claude, .codex] {
        var c = config(kind)
        if kind.supportsSessionMode { c.sessionMode = .thirdParty }
        c.keyEndpoint = "https://my-relay.example/v1"
        c.keyProtocol = "newAPI"
        c.quotaPerUnit = 100
        c.currencySymbol = "$"
        let snap = await KeyBalanceProvider.fetch(config: c, key: dummy, fetcher: MockHTTPFetcher { req in
            try expectEqual(req.url?.absoluteString, "https://my-relay.example/api/usage/token")
            return (Data(#"{"data":{"total_available":250,"total_used":50}}"#.utf8), 200)
        })
        try expectEqual(snap.apiBalance?.totalBalance, 2.5)
    }

    // 4. 通用识别 CC Switch 标准返回体（data.ccswitch.{remaining, used, total, unit}）
    var ccRelay = config(.claude)
    ccRelay.sessionMode = .thirdParty
    ccRelay.keyEndpoint = "https://billing.example/api/account/balance"
    ccRelay.keyProtocol = "detect"
    let ccRelayRes = await KeyBalanceProvider.fetch(config: ccRelay, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://billing.example/api/account/balance")
        return (Data(#"{"success":true,"data":{"ccswitch":{"remaining":"187.4","used":12.6,"total":200,"unit":"CNY"}}}"#.utf8), 200)
    })
    try expectEqual(ccRelayRes.apiBalance?.totalBalance, 187.4)
    try expectEqual(ccRelayRes.apiBalance?.currencySymbol, "¥")

    // Claude 中转站返回 DeepSeek 兼容账单结构时，来源文字不能把解析格式冒充为平台。
    var claudeRelay = config(.claude)
    claudeRelay.sessionMode = .thirdParty
    claudeRelay.keyEndpoint = "https://claude-relay.example/v1"
    claudeRelay.keyProtocol = "detect"
    claudeRelay.keyRevision = UUID().uuidString
    let claudeRelayRes = await KeyBalanceProvider.fetch(config: claudeRelay, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/user/balance" {
            return (Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"187.4"}]}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(claudeRelayRes.config.kind, .claude)
    try expectEqual(claudeRelayRes.apiBalance?.totalBalance, 187.4)
    try expectEqual(claudeRelayRes.sourceNote, "API · 账户余额")

    // 5. 自动探测链路：即使 /api/usage/token 返回 401，仍继续探测 OpenAI Billing / Credit Grants 并命中缓存
    var relay = config(.relayAPI)
    relay.keyEndpoint = "https://proxy.example/v1"
    relay.keyProtocol = "detect"
    relay.keyRevision = UUID().uuidString
    var probed: [String] = []
    let billingMock = MockHTTPFetcher { req in
        let path = req.url?.path ?? ""
        probed.append(path)
        switch path {
        case "/api/usage/token", "/api/usage/token/": return (Data(), 401)
        case "/v1/dashboard/billing/credit_grants": return (Data(), 404)
        case "/v1/dashboard/billing/subscription":
            return (Data(#"{"hard_limit_usd":50.0}"#.utf8), 200)
        case "/v1/dashboard/billing/usage":
            return (Data(#"{"total_usage":1250.0}"#.utf8), 200)
        default: return (Data(), 404)
        }
    }
    let billed = await KeyBalanceProvider.fetch(config: relay, key: dummy, fetcher: billingMock)
    try expectEqual(billed.apiBalance?.totalBalance, 37.5)
    try expectEqual(billed.apiBalance?.totalGranted, 50.0)
    // 第二次刷新应命中内存缓存，直接查 subscription + usage，不再重复探前面的 401/404
    probed.removeAll()
    let cached = await KeyBalanceProvider.fetch(config: relay, key: dummy, fetcher: billingMock)
    try expectEqual(cached.apiBalance?.totalBalance, 37.5)
    try expectEqual(probed, ["/v1/dashboard/billing/subscription", "/v1/dashboard/billing/usage"])

    // 6. 直连自定义完整余额路径 + X-API-Key 自动回退 + 通用字段解析
    var direct = config(.deepseek)
    direct.keyEndpoint = "https://custom-hub.example/api/v2/wallet"
    direct.keyProtocol = "detect"
    direct.keyRevision = UUID().uuidString
    var directCalls = 0
    let directRes = await KeyBalanceProvider.fetch(config: direct, key: dummy, fetcher: MockHTTPFetcher { req in
        directCalls += 1
        try expectEqual(req.url?.absoluteString, "https://custom-hub.example/api/v2/wallet")
        if req.value(forHTTPHeaderField: "X-API-Key") == dummy {
            return (Data(#"{"data":{"wallet_balance":88.5,"currency":"CNY"}}"#.utf8), 200)
        }
        return (Data(), 401)
    })
    try expectEqual(directCalls, 2)
    try expectEqual(directRes.apiBalance?.totalBalance, 88.5)
    try expectEqual(directRes.apiBalance?.currencySymbol, "¥")

    // 7. 扩展兼容校验：新版 New-API (remaining_quota)、硅基流动 (code: 20000)、/api/user/self + New-Api-User、无 /v1 的 dashboard/billing
    var newApiV2 = config(.relayAPI)
    newApiV2.keyEndpoint = "https://newapi2.example/v1"
    newApiV2.keyProtocol = "detect"
    newApiV2.keyRevision = UUID().uuidString
    newApiV2.quotaPerUnit = 500_000
    let newApiV2Res = await KeyBalanceProvider.fetch(config: newApiV2, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/usage/token" {
            return (Data(#"{"success":true,"data":{"unlimited_quota":false,"total_quota":1000000,"used_quota":250000,"remaining_quota":750000}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(newApiV2Res.apiBalance?.totalBalance, 1.5)
    try expectEqual(newApiV2Res.apiBalance?.usedAmount, 0.5)

    var sf = config(.deepseek)
    sf.keyEndpoint = "https://siliconflow-mock.example/v1"
    sf.keyProtocol = "detect"
    sf.keyRevision = UUID().uuidString
    let sfRes = await KeyBalanceProvider.fetch(config: sf, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/v1/user/info" {
            return (Data(#"{"code":20000,"message":"OK","status":true,"data":{"balance":"0.88","chargeBalance":"88.00","totalBalance":"88.88"}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(sfRes.apiBalance?.totalBalance, 88.88)
    try expectEqual(sfRes.apiBalance?.currencySymbol, "¥")

    var selfCfg = config(.relayAPI)
    selfCfg.keyEndpoint = "https://oneapi.example"
    selfCfg.keyProtocol = "detect"
    selfCfg.keyUserID = "42"
    selfCfg.keyRevision = UUID().uuidString
    selfCfg.quotaPerUnit = 500_000
    let selfRes = await KeyBalanceProvider.fetch(config: selfCfg, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/user/self" {
            try expectEqual(req.value(forHTTPHeaderField: "New-Api-User"), "42")
            return (Data(#"{"success":true,"data":{"quota":2500000,"used_quota":500000}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(selfRes.apiBalance?.totalBalance, 5.0)
    try expectEqual(selfRes.apiBalance?.usedAmount, 1.0)

    // 8. 纯 Swift 预设协议全覆盖：newAPI / userSelf / openAIBilling / creditGrants / sub2api / siliconFlow / openRouter / deepseek / kimi / detect
    // 8a. explicit "newAPI"
    var pNewAPI = config(.relayAPI)
    pNewAPI.keyEndpoint = "https://preset-newapi.example/v1"
    pNewAPI.keyProtocol = "newAPI"
    pNewAPI.quotaPerUnit = 500_000
    pNewAPI.currencySymbol = "$"
    let pNewAPIRes = await KeyBalanceProvider.fetch(config: pNewAPI, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://preset-newapi.example/api/usage/token")
        return (Data(#"{"code":true,"data":{"total_available":3000000,"total_used":1000000,"total_granted":4000000}}"#.utf8), 200)
    })
    try expectEqual(pNewAPIRes.status, .connected)
    try expectEqual(pNewAPIRes.apiBalance?.totalBalance, 6.0)
    try expectEqual(pNewAPIRes.apiBalance?.usedAmount, 2.0)

    // 8b. explicit "userSelf" + New-Api-User header
    var pUserSelf = config(.relayAPI)
    pUserSelf.keyEndpoint = "https://preset-self.example/v1"
    pUserSelf.keyProtocol = "userSelf"
    pUserSelf.keyUserID = "99"
    pUserSelf.quotaPerUnit = 500_000
    pUserSelf.currencySymbol = "¥"
    let pUserSelfRes = await KeyBalanceProvider.fetch(config: pUserSelf, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://preset-self.example/api/user/self")
        try expectEqual(req.value(forHTTPHeaderField: "New-Api-User"), "99")
        return (Data(#"{"success":true,"data":{"quota":1500000,"used_quota":500000}}"#.utf8), 200)
    })
    try expectEqual(pUserSelfRes.status, .connected)
    try expectEqual(pUserSelfRes.apiBalance?.totalBalance, 3.0)
    try expectEqual(pUserSelfRes.apiBalance?.currencySymbol, "¥")

    // 8b-2. 同源 HTTP 重定向时 BalanceSessionDelegate 必须保留 New-Api-User（BUG-N2）
    try await testSameOriginRedirectPreservesNewAPIUser(key: dummy)

    // 8c. explicit "openAIBilling"（含 usage 端点 401/403 -> authError 与 429 -> rateLimit，BUG-N3）
    var pOpenAIBilling = config(.relayAPI)
    pOpenAIBilling.keyEndpoint = "https://preset-oai.example/v1"
    pOpenAIBilling.keyProtocol = "openAIBilling"
    pOpenAIBilling.currencySymbol = "$"
    let oai401 = await KeyBalanceProvider.fetch(config: pOpenAIBilling, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path.hasSuffix("/subscription") == true {
            return (Data(#"{"hard_limit_usd":25.0}"#.utf8), 200)
        }
        return (Data(), 403)
    })
    if case .error(let msg) = oai401.status {
        try expect(msg.contains("密钥无效") || msg.contains("权限"), "403 on usage must report authError, got: \(msg)")
    } else {
        throw TestFailure(description: "Expected .error on 403 usage endpoint")
    }
    let oai429 = await KeyBalanceProvider.fetch(config: pOpenAIBilling, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path.hasSuffix("/subscription") == true {
            return (Data(#"{"hard_limit_usd":25.0}"#.utf8), 200)
        }
        return (Data(), 429)
    })
    if case .error(let msg) = oai429.status {
        try expect(msg.contains("频率过高"), "429 on usage must report rateLimit, got: \(msg)")
    } else {
        throw TestFailure(description: "Expected .error on 429 usage endpoint")
    }

    // 8d. explicit "creditGrants"
    var pCreditGrants = config(.relayAPI)
    pCreditGrants.keyEndpoint = "https://preset-cg.example/v1"
    pCreditGrants.keyProtocol = "creditGrants"
    let pCreditGrantsRes = await KeyBalanceProvider.fetch(config: pCreditGrants, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://preset-cg.example/v1/dashboard/billing/credit_grants")
        return (Data(#"{"object":"credit_summary","total_granted":40.0,"total_used":15.0,"total_available":25.0}"#.utf8), 200)
    })
    try expectEqual(pCreditGrantsRes.status, .connected)
    try expectEqual(pCreditGrantsRes.apiBalance?.totalBalance, 25.0)
    try expectEqual(pCreditGrantsRes.apiBalance?.usedAmount, 15.0)

    // 8e. explicit "sub2api"（/v1/usage 与 404 后回退 /api/v1/usage）
    var pSub2API = config(.relayAPI)
    pSub2API.keyEndpoint = "https://preset-sub2.example/v1"
    pSub2API.keyProtocol = "sub2api"
    pSub2API.currencySymbol = "$"
    var sub2Paths: [String] = []
    let pSub2Res1 = await KeyBalanceProvider.fetch(config: pSub2API, key: dummy, fetcher: MockHTTPFetcher { req in
        sub2Paths.append(req.url?.path ?? "")
        if req.url?.path == "/v1/usage" {
            return (Data(#"{"remaining":18.5,"used":1.5,"total":20.0,"unit":"USD"}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(sub2Paths, ["/v1/usage"])
    try expectEqual(pSub2Res1.status, .connected)
    try expectEqual(pSub2Res1.apiBalance?.totalBalance, 18.5)
    try expectEqual(pSub2Res1.sourceNote, "API · 账户余额")

    // /v1/usage 返回 404 时，detect 自动探测应命中 sub2apiAPI (/api/v1/usage)
    var pSub2Detect = config(.relayAPI)
    pSub2Detect.keyEndpoint = "https://preset-sub2-api.example/v1"
    pSub2Detect.keyProtocol = "detect"
    pSub2Detect.keyRevision = UUID().uuidString
    let pSub2Res2 = await KeyBalanceProvider.fetch(config: pSub2Detect, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/v1/usage" {
            return (Data(#"{"data":{"remaining_balance":44.0,"used":6.0,"total":50.0,"currency":"CNY"}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(pSub2Res2.status, .connected)
    try expectEqual(pSub2Res2.apiBalance?.totalBalance, 44.0)
    try expectEqual(pSub2Res2.apiBalance?.currencySymbol, "¥")
    try expectEqual(pSub2Res2.sourceNote, "API · 账户余额")

    // 8f. explicit "siliconFlow"
    var pSF = config(.relayAPI)
    pSF.keyEndpoint = "https://siliconflow-mock.example/v1"
    pSF.keyProtocol = "siliconFlow"
    let pSFRes = await KeyBalanceProvider.fetch(config: pSF, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://siliconflow-mock.example/v1/user/info")
        return (Data(#"{"code":20000,"status":true,"data":{"balance":"1.00","chargeBalance":"19.00","totalBalance":"20.00"}}"#.utf8), 200)
    })
    try expectEqual(pSFRes.status, .connected)
    try expectEqual(pSFRes.apiBalance?.totalBalance, 20.0)
    try expectEqual(pSFRes.sourceNote, "API · 账户余额")

    // 8g. explicit "openRouter" 与官方 .openRouter（/api/v1/credits + 401/403 回退 /api/v1/key + 无上限 null-limit 拒绝）
    let orKeyFallback = await KeyBalanceProvider.fetch(config: config(.openRouter), key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/v1/credits" { return (Data(), 403) }
        if req.url?.path == "/api/v1/key" {
            return (Data(#"{"data":{"label":"dev","usage":4.5,"limit":20.0,"limit_remaining":15.5,"is_free_tier":false}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(orKeyFallback.status, .connected)
    try expectEqual(orKeyFallback.apiBalance?.totalBalance, 15.5)
    try expectEqual(orKeyFallback.apiBalance?.usedAmount, 4.5)
    try expectEqual(orKeyFallback.apiBalance?.totalGranted, 20.0)
    try expectEqual(orKeyFallback.sourceNote, "API · OpenRouter Key")

    var relayKey = config(.claude)
    relayKey.sessionMode = .thirdParty
    relayKey.keyEndpoint = "https://openrouter-compatible.example/v1"
    relayKey.keyProtocol = "openRouter"
    let relayKeyResult = await KeyBalanceProvider.fetch(config: relayKey, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/v1/credits" { return (Data(), 403) }
        if req.url?.path == "/api/v1/key" {
            return (Data(#"{"data":{"usage":4.5,"limit":20.0,"limit_remaining":15.5,"is_free_tier":false}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(relayKeyResult.sourceNote, "API · Key 额度")

    let orUncappedOfficial = await KeyBalanceProvider.fetch(config: config(.openRouter), key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/v1/credits" { return (Data(), 401) }
        if req.url?.path == "/api/v1/key" {
            return (Data(#"{"data":{"label":"payg","usage":12.3,"limit":null,"limit_remaining":null,"is_free_tier":false}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    if case .error(let msg) = orUncappedOfficial.status {
        try expect(msg.contains("未设置消费上限"), "Uncapped OpenRouter key must not fake $0, got: \(msg)")
    } else {
        throw TestFailure(description: "Uncapped OpenRouter key must return error")
    }

    var pOR = config(.relayAPI)
    pOR.keyEndpoint = "https://or-relay.example/v1"
    pOR.keyProtocol = "openRouter"
    let pORRes = await KeyBalanceProvider.fetch(config: pOR, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/api/v1/credits" { return (Data(), 401) }
        if req.url?.path == "/api/v1/key" {
            return (Data(#"{"data":{"usage":1.0,"limit":10.0,"limit_remaining":9.0}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(pORRes.status, .connected)
    try expectEqual(pORRes.apiBalance?.totalBalance, 9.0)

    // 8h. explicit "deepseek" & "kimi"（走自定义中转站地址）
    var pDS = config(.relayAPI)
    pDS.keyEndpoint = "https://ds-relay.example/v1"
    pDS.keyProtocol = "deepseek"
    let pDSRes = await KeyBalanceProvider.fetch(config: pDS, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://ds-relay.example/user/balance")
        return (Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"55.50"}]}"#.utf8), 200)
    })
    try expectEqual(pDSRes.status, .connected)
    try expectEqual(pDSRes.apiBalance?.totalBalance, 55.5)

    var pKimi = config(.relayAPI)
    pKimi.keyEndpoint = "https://kimi-relay.example/v1"
    pKimi.keyProtocol = "kimi"
    pKimi.currencySymbol = "$"
    let pKimiRes = await KeyBalanceProvider.fetch(config: pKimi, key: dummy, fetcher: MockHTTPFetcher { req in
        try expectEqual(req.url?.absoluteString, "https://kimi-relay.example/v1/users/me/balance")
        return (Data(#"{"scode":"0x0","data":{"available_balance":19.25}}"#.utf8), 200)
    })
    try expectEqual(pKimiRes.status, .connected)
    try expectEqual(pKimiRes.apiBalance?.totalBalance, 19.25)
    try expectEqual(pKimiRes.apiBalance?.currency, "USD")

    // 8i. "detect" 去重（根域名中转站不得重复请求同一 URL）及无上限 OpenRouter 明确提示
    var dedupCfg = config(.relayAPI)
    dedupCfg.keyEndpoint = "https://root-dedup.example/v1"
    dedupCfg.keyProtocol = "detect"
    dedupCfg.keyRevision = UUID().uuidString
    var visitedURLs: [String] = []
    let dedupRes = await KeyBalanceProvider.fetch(config: dedupCfg, key: dummy, fetcher: MockHTTPFetcher { req in
        visitedURLs.append(req.url?.absoluteString ?? "")
        if req.url?.path == "/api/v1/credits" { return (Data(), 401) }
        if req.url?.path == "/api/v1/key" {
            return (Data(#"{"data":{"usage":3.2,"limit":null,"limit_remaining":null}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(visitedURLs.count, Set(visitedURLs).count, "Root relay detect must not issue duplicate requests")
    if case .error(let msg) = dedupRes.status {
        try expect(msg.contains("未设置消费上限"), "Detect should surface uncapped OpenRouter warning if nothing else succeeds")
    } else {
        throw TestFailure(description: "Expected uncapped OpenRouter warning in detect fallback")
    }

    // 8j. 反向代理子路径前缀：先请求带子路径接口，404 时回退至 relayOrigin
    var gatewayCfg = config(.relayAPI)
    gatewayCfg.keyEndpoint = "https://gateway.example/openai/v1"
    gatewayCfg.keyProtocol = "newAPI"
    var gatewayURLs: [String] = []
    let gatewayRes = await KeyBalanceProvider.fetch(config: gatewayCfg, key: dummy, fetcher: MockHTTPFetcher { req in
        gatewayURLs.append(req.url?.absoluteString ?? "")
        if req.url?.absoluteString == "https://gateway.example/api/usage/token" {
            return (Data(#"{"code":true,"data":{"total_available":1000000,"total_used":0}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(gatewayURLs, [
        "https://gateway.example/openai/api/usage/token",
        "https://gateway.example/api/usage/token"
    ])
    try expectEqual(gatewayRes.status, .connected)
    try expectEqual(gatewayRes.apiBalance?.totalBalance, 2.0)

    // 8k. normalizeCurrency 与 CancellationError / URLError.cancelled 处理（BUG-N3）
    try expectEqual(KeyBalanceProvider.normalizeCurrency("usd", fallbackSymbol: "¥").currency, "USD")
    try expectEqual(KeyBalanceProvider.normalizeCurrency("美元", fallbackSymbol: "¥").symbol, "$")
    try expectEqual(KeyBalanceProvider.normalizeCurrency("rmb", fallbackSymbol: "$").currency, "CNY")
    try expectEqual(KeyBalanceProvider.normalizeCurrency("￥", fallbackSymbol: "$").symbol, "¥")
    try expectEqual(KeyBalanceProvider.normalizeCurrency("", fallbackSymbol: "$").currency, "USD")
    try expectEqual(KeyBalanceProvider.normalizeCurrency("积分", fallbackSymbol: "¥").symbol, "积分")

    let cancelRes = await KeyBalanceProvider.fetch(config: pNewAPI, key: dummy, fetcher: MockHTTPFetcher { _ in
        throw CancellationError()
    })
    try expectEqual(cancelRes.status, .error(message: "已取消"))

    let urlCancelRes = await KeyBalanceProvider.fetch(config: pNewAPI, key: dummy, fetcher: MockHTTPFetcher { _ in
        throw URLError(.cancelled)
    })
    try expectEqual(urlCancelRes.status, .error(message: "已取消"))

    // CH-4: 未经 sanitizeKeyBinding 的 keyUserID 含 CRLF 时，fetch 绝不发出包含 CR/LF 的 New-Api-User 头
    var dirtyUIDCfg = config(.relayAPI)
    dirtyUIDCfg.keyEndpoint = "https://dirty-uid.example/v1"
    dirtyUIDCfg.keyProtocol = "userSelf"
    dirtyUIDCfg.keyUserID = "42\r\nX-Inject: 1"
    dirtyUIDCfg.quotaPerUnit = 500_000
    var observedUserHeader: String? = "sentinel"
    let dirtyUIDRes = await KeyBalanceProvider.fetch(config: dirtyUIDCfg, key: dummy, fetcher: MockHTTPFetcher { req in
        observedUserHeader = req.value(forHTTPHeaderField: "New-Api-User")
        return (Data(#"{"success":true,"data":{"quota":500000,"used_quota":0}}"#.utf8), 200)
    })
    try expectEqual(dirtyUIDRes.status, .connected)
    try expectEqual(observedUserHeader, nil, "CRLF keyUserID must be stripped before sending New-Api-User")

    // CH-5: detect 模式遇到 {"data":{"available_balance":50.0,"currency":"CNY"}} 且默认货币为 "$" 时，保留 CNY/¥ 而非被 Kimi 抢占为 "$"
    var ch5Cfg = config(.relayAPI)
    ch5Cfg.keyEndpoint = "https://cny-wallet.example/v1"
    ch5Cfg.keyProtocol = "detect"
    ch5Cfg.keyRevision = UUID().uuidString
    ch5Cfg.currencySymbol = "$"
    let ch5Res = await KeyBalanceProvider.fetch(config: ch5Cfg, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/v1/balance" {
            return (Data(#"{"data":{"available_balance":50.0,"currency":"CNY"}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(ch5Res.status, .connected)
    try expectEqual(ch5Res.apiBalance?.currency, "CNY")
    try expectEqual(ch5Res.apiBalance?.currencySymbol, "¥")
    try expectEqual(ch5Res.apiBalance?.totalBalance, 50.0)

    // CH-6: RelayAPIProvider.parseOpenRouterKey 遇到负数 limit_remaining（如 -0.05 超额）返回 $0.00 余额而非 .invalid
    let overageResult = RelayAPIProvider.parseOpenRouterKey(
        data: Data(#"{"data":{"usage":10.05,"limit":10.0,"limit_remaining":-0.05}}"#.utf8),
        referenceBudget: 10
    )
    if case .balance(let overageInfo) = overageResult {
        try expectEqual(overageInfo.totalBalance, 0)
        try expectEqual(overageInfo.formattedBalance, "$0.00")
    } else {
        throw TestFailure(description: "Expected .balance($0.00) for negative limit_remaining overage")
    }

    // 9. 自动充值峰值（高水位）与手动满环总额覆盖测试
    let peakFile = FileManager.default.temporaryDirectory.appendingPathComponent("peaks-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: peakFile) }
    let peakStore = BalancePeakStore(fileURL: peakFile)
    let scope = BalancePeakStore.scope(for: relay, currency: "CNY")
    // 首次读到 ¥180，接口历史累计 ¥2000（>5倍）应忽略累计大额，直接以 ¥180 为 100% 起点
    try expectEqual(peakStore.observe(scope: scope, balance: 180, reportedTotal: 2000), 180)
    // 消耗到 ¥90，维持 ¥180 为分母（50%）
    try expectEqual(peakStore.observe(scope: scope, balance: 90, reportedTotal: 2000), 180)
    // 新充值到 ¥150（高于上次 ¥90），自动将本轮满环总额重置为 ¥150
    try expectEqual(peakStore.observe(scope: scope, balance: 150, reportedTotal: 2060), 150)
    // 持久化重读仍保持 ¥150
    let reloadedStore = BalancePeakStore(fileURL: peakFile)
    try expectEqual(reloadedStore.peak(for: scope), 150)
    // 手动满环总额严格覆盖接口 totalGranted 和自动峰值
    let baseBal = APIBalanceInfo(currency: "CNY", currencySymbol: "¥", totalBalance: 100, totalGranted: 2000, referenceBudget: 100)
    let customBal = baseBal.applyingBudget(customTotal: 200, autoPeak: 150)
    try expectEqual(customBal.usesCustomTotal, true)
    try expectNear(customBal.progressFraction, 0.5)
    let autoBal = baseBal.applyingBudget(customTotal: nil, autoPeak: 150)
    try expectEqual(autoBal.isAutoPeakTotal, true)
    try expectNear(autoBal.progressFraction, 100.0 / 150.0)

    // 10. One-API 无限额度哨兵值 (100000000) 识别为无限；若后续端点有真实余额则优先真实余额
    var unlimitedCfg = config(.claude)
    unlimitedCfg.sessionMode = .thirdParty
    unlimitedCfg.keyEndpoint = "https://unlimited.example/v1"
    unlimitedCfg.keyProtocol = "detect"
    unlimitedCfg.keyRevision = UUID().uuidString
    let unlimitedRes = await KeyBalanceProvider.fetch(config: unlimitedCfg, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/v1/dashboard/billing/credit_grants" {
            return (Data(#"{"object":"credit_summary","total_granted":100000000,"total_used":0,"total_available":100000000}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(unlimitedRes.apiBalance?.isUnlimited, true)
    try expectEqual(unlimitedRes.apiBalance?.formattedBalance, "无限")
    try expectEqual(unlimitedRes.sourceNote, "API · 账户余额")

    var preferRealCfg = unlimitedCfg
    preferRealCfg.keyEndpoint = "https://prefer-real.example/v1"
    preferRealCfg.keyRevision = UUID().uuidString
    let preferRealRes = await KeyBalanceProvider.fetch(config: preferRealCfg, key: dummy, fetcher: MockHTTPFetcher { req in
        if req.url?.path == "/v1/dashboard/billing/credit_grants" {
            return (Data(#"{"object":"credit_summary","total_granted":100000000,"total_used":0,"total_available":100000000}"#.utf8), 200)
        }
        if req.url?.path == "/api/account/balance" {
            return (Data(#"{"success":true,"data":{"ccswitch":{"remaining":187.4,"unit":"CNY"}}}"#.utf8), 200)
        }
        return (Data(), 404)
    })
    try expectEqual(preferRealRes.apiBalance?.isUnlimited, false)
    try expectEqual(preferRealRes.apiBalance?.totalBalance, 187.4)
}

private func testSameOriginRedirectPreservesNewAPIUser(key: String) async throws {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let bindOK = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard bindOK == 0, Darwin.listen(fd, 4) == 0 else {
        Darwin.close(fd)
        return
    }
    var bound = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameOK = withUnsafeMutablePointer(to: &bound) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.getsockname(fd, $0, &len)
        }
    }
    guard nameOK == 0 else {
        Darwin.close(fd)
        return
    }
    let port = Int(UInt16(bigEndian: bound.sin_port))
    let acceptedLock = OSAllocatedUnfairLock(initialState: 0)
    DispatchQueue.global(qos: .userInitiated).async {
        for _ in 0..<2 {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let client = Darwin.accept(fd, &clientAddr, &clientLen)
            guard client >= 0 else { break }
            acceptedLock.withLock { $0 += 1 }
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.recv(client, &buf, buf.count, 0)
            let reqText = n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""
            let response: String
            if reqText.hasPrefix("GET /api/user/self ") {
                response = "HTTP/1.1 308 Permanent Redirect\r\nLocation: http://127.0.0.1:\(port)/api/user/self/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            } else if reqText.lowercased().contains("new-api-user: 777") && reqText.lowercased().contains("authorization: bearer \(key.lowercased())") {
                let body = #"{"success":true,"data":{"quota":1000000,"used_quota":0}}"#
                response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            } else {
                response = "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            }
            let bytes = Array(response.utf8)
            _ = bytes.withUnsafeBytes { Darwin.send(client, $0.baseAddress!, bytes.count, 0) }
            Darwin.close(client)
        }
    }
    defer { Darwin.close(fd) }

    var cfg = RingItemConfig(id: "redirect-self", kind: .relayAPI, usageSource: .apiKey)
    cfg.keyEndpoint = "http://127.0.0.1:\(port)"
    cfg.keyProtocol = "userSelf"
    cfg.keyUserID = "777"
    cfg.quotaPerUnit = 500_000
    let snap = await KeyBalanceProvider.fetch(config: cfg, key: key)
    let accepted = acceptedLock.withLock { $0 }
    if accepted > 0 {
        try expectEqual(snap.status, .connected)
        try expectEqual(snap.apiBalance?.totalBalance, 2.0)
    }
}

private actor KeyRouteProbe: QuotaProvider {
    private(set) var calls: [String] = []
    func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        calls.append(config.id)
        return QuotaAggregator.demoSnapshot(for: config)
    }
}

func testKeyRouting() async throws {
    let keys = KeyRouteProbe()
    let cli = KeyRouteProbe()
    let aggregator = QuotaAggregator(claudeProvider: cli, miniMaxProvider: cli, keyProvider: keys)
    var settings = AppSettings(demoModeEnabled: true)
    var ring = RingItemConfig(id: "test-key", kind: .deepseek, usageSource: .apiKey)
    ring.keyRevision = UUID().uuidString
    var minimax = RingItemConfig(id: "test-mmx", kind: .minimax, usageSource: .officialCLI)
    settings.rings = [ring, minimax]
    _ = await aggregator.refreshAll(settings: settings)
    settings.demoModeEnabled = false
    settings.rings[0].isEnabled = false
    settings.rings[1].isEnabled = true
    _ = await aggregator.refreshAll(settings: settings)
    let initial = await keys.calls
    try expect(initial.isEmpty, "Demo, disabled and officialCLI routes never invoke key provider")
    minimax.usageSource = .apiKey
    settings.rings = [ring, minimax]
    _ = await aggregator.refreshAll(settings: settings)
    let final = await keys.calls
    try expectEqual(Set(final), Set([ring.id, minimax.id]), "Enabled apiKey rings route to keyProvider")
}
