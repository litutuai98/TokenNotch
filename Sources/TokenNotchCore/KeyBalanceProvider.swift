import Foundation

/// 允许同源安全跳转（如 Nginx 补斜杠 `/api/usage/token` → `/api/usage/token/`），拦截跨站跳转以防泄露 Key。
private final class BalanceSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.originalRequest?.url,
              let next = request.url,
              original.scheme?.lowercased() == next.scheme?.lowercased(),
              original.host?.lowercased() == next.host?.lowercased(),
              original.port == next.port else {
            completionHandler(nil)
            return
        }
        var forwarded = request
        if let auth = task.originalRequest?.value(forHTTPHeaderField: "Authorization"),
           forwarded.value(forHTTPHeaderField: "Authorization") == nil {
            forwarded.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        if let apiKey = task.originalRequest?.value(forHTTPHeaderField: "X-API-Key"),
           forwarded.value(forHTTPHeaderField: "X-API-Key") == nil {
            forwarded.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        }
        if let newApiUser = task.originalRequest?.value(forHTTPHeaderField: "New-Api-User"),
           forwarded.value(forHTTPHeaderField: "New-Api-User") == nil {
            forwarded.setValue(newApiUser, forHTTPHeaderField: "New-Api-User")
        }
        completionHandler(forwarded)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let trust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(trust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }
}

private final class BalanceHTTP: HTTPFetching, @unchecked Sendable {
    static let shared = BalanceHTTP()
    private let session: URLSession

    init() {
        let options = URLSessionConfiguration.ephemeral
        options.timeoutIntervalForRequest = 12
        options.timeoutIntervalForResource = 15
        options.httpShouldSetCookies = false
        options.httpCookieStorage = nil
        options.urlCredentialStorage = nil
        options.urlCache = nil
        options.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: options, delegate: BalanceSessionDelegate(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let delegate = BalanceSessionDelegate()
        let (data, response) = try await session.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...299).contains(http.statusCode) else {
            return (Data(), http)
        }
        guard http.expectedContentLength <= QuotaHTTPConstants.byteLimit,
              data.count <= QuotaHTTPConstants.byteLimit else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        return (data, http)
    }
}

public enum KeyBalanceProvider {
    public static let unrecognizedMessage = "未自动识别到余额接口，可在「高级」切换格式或配置自定义 JSON 字段"
    private typealias Object = [String: Any]

    public static func normalizeCurrency(_ raw: String, fallbackSymbol: String) -> (currency: String, symbol: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "USD", "$", "US$", "美元":
            return ("USD", "$")
        case "CNY", "RMB", "¥", "￥", "元", "人民币":
            return ("CNY", "¥")
        case "":
            let sym = fallbackSymbol.isEmpty ? "¥" : fallbackSymbol
            return (sym == "$" ? "USD" : "CNY", sym)
        default:
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed, trimmed)
        }
    }

    /// 规范化用户输入的 API 地址：支持只写域名（自动补 `https://`）、`/v1` 基址、完整余额路径、以及本机/局域网 `http://`。
    public static func normalizedEndpointURL(_ value: String?) -> URL? {
        guard var text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        guard text.utf8.count <= 512,
              text.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "https://" + text
        }
        guard var comps = URLComponents(string: text),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = comps.host?.lowercased(), !host.isEmpty,
              comps.user == nil, comps.password == nil,
              comps.port.map({ (1...65535).contains($0) }) ?? true else {
            return nil
        }
        comps.scheme = scheme
        comps.host = host
        comps.fragment = nil
        return comps.url
    }

    public static func normalizedEndpointString(_ value: String?) -> String? {
        guard let url = normalizedEndpointURL(value) else { return nil }
        var str = url.absoluteString
        while str.hasSuffix("/") && url.path != "/" && !url.path.isEmpty {
            str.removeLast()
        }
        if url.path == "/" && str.hasSuffix("/") {
            str.removeLast()
        }
        return str
    }

    /// 提取站点的 `scheme://host[:port]`（支持 `https://` 及 `http://` 本地/局域网代理）。
    public static func relayOrigin(_ value: String?) -> String? {
        guard let url = normalizedEndpointURL(value),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    private static let inferencePathSuffixes = [
        "api/v1/chat/completions", "api/v1/responses", "api/v1/messages", "api/v1/models",
        "v1/chat/completions", "v1/responses", "v1/messages", "v1/models",
        "chat/completions", "responses", "messages", "models"
    ]

    /// 规范化中转站基础地址：先剥离末尾推理接口路径，再剥离末尾 `/api/v1`、`/v1` 或 `/api`，保留反向代理子路径前缀。
    public static func relayBaseURL(_ value: String?) -> String? {
        guard let url = normalizedEndpointURL(value),
              let origin = relayOrigin(value) else { return nil }
        var path = url.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let lowerAfterSlash = path.lowercased()
        for suffix in inferencePathSuffixes {
            let fullSuffix = "/" + suffix
            if lowerAfterSlash.hasSuffix(fullSuffix) {
                path.removeLast(fullSuffix.count)
                break
            }
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let lower = path.lowercased()
        for suffix in ["/api/v1", "/v1", "/api"] {
            if lower.hasSuffix(suffix) {
                path.removeLast(suffix.count)
                break
            }
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return origin + path
    }

    /// 判断用户填写的是否是一个直接指向具体余额接口的完整路径（而非站点根路径、`/v1` 基址或推理路径）。
    public static func directBalanceURL(_ value: String?) -> URL? {
        guard let url = normalizedEndpointURL(value) else { return nil }
        let normalizedPath = url.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath.isEmpty || normalizedPath == "v1" || normalizedPath == "api/v1" || normalizedPath == "api"
            || normalizedPath.hasSuffix("/v1") || normalizedPath.hasSuffix("/api/v1") || normalizedPath.hasSuffix("/api") {
            return nil
        }
        if inferencePathSuffixes.contains(where: { normalizedPath == $0 || normalizedPath.hasSuffix("/" + $0) }) {
            return nil
        }
        return url
    }

    /// 计算当前配置的有效目标 URL（供 UI 显示和校验）。
    public static func endpoint(for config: RingItemConfig) -> URL? {
        guard config.kind.supportsBalanceKey else { return nil }

        // 1. 用户填写了自定义地址 → 任意平台均可走第三方中转站或直连余额 URL
        if let rawEndpoint = config.keyEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines), !rawEndpoint.isEmpty {
            guard let base = relayBaseURL(rawEndpoint) ?? relayOrigin(rawEndpoint) else { return nil }
            let proto = config.keyProtocol ?? "detect"
            switch proto {
            case "custom":
                return config.customBilling?.endpoint(origin: base)
            case "auto", "detect":
                return directBalanceURL(rawEndpoint) ?? URL(string: base)
            case "newAPI":
                return URL(string: base + "/api/usage/token")
            case "userSelf":
                return URL(string: base + "/api/user/self")
            case "creditGrants":
                return URL(string: base + "/v1/dashboard/billing/credit_grants")
            case "openAIBilling":
                return URL(string: base + "/v1/dashboard/billing/subscription")
            case "sub2api":
                return URL(string: base + "/v1/usage")
            case "siliconFlow":
                return URL(string: base + "/v1/user/info")
            case "openRouter":
                return URL(string: base + "/api/v1/credits")
            case "deepseek":
                return URL(string: base + "/user/balance")
            case "kimi":
                return URL(string: base + "/v1/users/me/balance")
            default:
                return nil
            }
        }

        // 2. 未填写自定义地址 → 使用对应平台官方余额接口
        switch config.kind {
        case .deepseek:
            return URL(string: "https://api.deepseek.com/user/balance")
        case .openRouter:
            return URL(string: "https://openrouter.ai/api/v1/credits")
        case .kimi:
            switch config.keyRegion ?? "cn" {
            case "cn": return URL(string: "https://api.moonshot.cn/v1/users/me/balance")
            case "global": return URL(string: "https://api.moonshot.ai/v1/users/me/balance")
            default: return nil
            }
        case .grok:
            guard let team = config.keyTeamID, team.utf8.count == 36, UUID(uuidString: team) != nil else { return nil }
            return URL(string: "https://management-api.x.ai/v1/billing/teams/\(team)/prepaid/balance")
        default:
            return nil
        }
    }

    // 成功识别的探测格式驻留内存，后续定时刷新只发 1 次请求。
    private struct Scope: Hashable {
        let endpoint: String
        let ring: String
        let revision: String?
    }
    private actor Formats {
        private var values: [Scope: String] = [:]
        func get(_ scope: Scope) -> String? { values[scope] }
        func remember(_ format: String, for scope: Scope) {
            if values.count >= 128 { values.removeAll() }
            values[scope] = format
        }
    }
    private static let formats = Formats()

    private static let probeOrder: [String] = [
        "direct",
        "newAPI",
        "newAPISlash",
        "creditGrants",
        "creditGrantsRoot",
        "openAIBilling",
        "openAIBillingRoot",
        "sub2api",
        "sub2apiAPI",
        "v1Balance",
        "siliconFlow",
        "openRouter",
        "deepseek",
        "kimi",
        "userSelf",
        "accountBalance",
        "userBalance",
        "genericBalance"
    ]

    // 自动探测到的是账单响应格式，不代表当前圆环属于该平台。
    // 例如 Claude 中转站也可能返回 DeepSeek 兼容 JSON。
    private static func sourceNoteForRelay(_ note: String) -> String {
        if note.contains("令牌额度") { return "API · 令牌额度" }
        if note == "API · OpenRouter Key" { return "API · Key 额度" }
        if note.contains("点数") { return "API · 账户点数" }
        return "API · 账户余额"
    }

    /// 部分站点把权限或业务错误包在 HTTP 200 JSON 中；注意硅基流动等站点用 `code: 20000` + `status: true` 表示成功。
    private static func reportsFailure(_ data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else { return false }
        if let error = root["error"], !(error is NSNull) {
            if let boolErr = error as? Bool { return boolErr }
            if let strErr = error as? String { return !strErr.isEmpty }
            return true
        }
        if (root["success"] as? Bool) == false || (root["status"] as? Bool) == false { return true }
        if let status = root["status"] as? String,
           ["failed", "failure", "error", "denied", "unauthorized", "forbidden"].contains(status.lowercased()) {
            return true
        }
        if (root["success"] as? Bool) == true || (root["status"] as? Bool) == true {
            return false
        }
        if let code = UsageNumber.value(root["code"] ?? root["status"]), code < 0 || (code >= 400 && code < 600) {
            return true
        }
        return false
    }

    private static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    public static func discover(config: RingItemConfig, key: String, fetcher: HTTPFetching? = nil) async throws -> [String] {
        let fields = try await customAmounts(config: config, key: key, fetcher: fetcher)
        return CustomBilling.candidates(fields)
    }

    private static func customAmounts(config: RingItemConfig, key: String, fetcher: HTTPFetching?) async throws -> [String: Double] {
        typealias Failure = CustomBilling.QueryError
        guard config.activeSource == .apiKey, config.kind.supportsBalanceKey, config.keyProtocol == "custom",
              let rule = config.customBilling, let url = endpoint(for: config),
              (1...4096).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure.invalid
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = rule.method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if rule.method == "POST" {
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if rule.auth == "x-api-key" { request.setValue(key, forHTTPHeaderField: "X-API-Key") }
        else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }

        let data: Data, response: HTTPURLResponse
        do {
            try Task.checkCancellation()
            (data, response) = try await (fetcher ?? BalanceHTTP.shared).data(for: request)
            try Task.checkCancellation()
        } catch {
            if isCancellation(error) { throw CancellationError() }
            throw Failure.unavailable
        }
        switch response.statusCode {
        case 200: break
        case 300...399: throw Failure.redirect
        case 401, 403: throw Failure.auth
        case 429: throw Failure.rateLimit
        default: throw Failure.unavailable
        }
        guard data.count <= 262_144, let root = try? JSONSerialization.jsonObject(with: data),
              !reportsFailure(data) else { throw Failure.invalidResponse }
        return try CustomBilling.amounts(in: root, key: key)
    }

    public static func fetch(config rawConfig: RingItemConfig, key: String, fetcher: HTTPFetching? = nil) async -> QuotaSnapshot {
        func fail(_ message: String) -> QuotaSnapshot {
            QuotaSnapshot(id: rawConfig.id, config: rawConfig, status: .error(message: message))
        }
        if let rawEndpoint = rawConfig.keyEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawEndpoint.isEmpty,
           relayOrigin(rawEndpoint) == nil {
            return fail("API 地址格式无效，请检查网址")
        }
        var config = rawConfig
        config.sanitizeKeyBinding()
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard config.activeSource == .apiKey, config.kind.supportsBalanceKey else {
            return fail("请先启用 API Key 余额来源")
        }
        guard (1...4096).contains(trimmedKey.utf8.count),
              trimmedKey.utf8.allSatisfy({ (33...126).contains($0) }) else {
            return fail("API Key 格式无效")
        }

        let client = fetcher ?? BalanceHTTP.shared

        // 模式 1：自定义路径 + 字段
        if config.keyProtocol == "custom" {
            guard let rule = config.customBilling, rule.isValid else { return fail("请检查自定义账单规则") }
            do {
                let fields = try await customAmounts(config: config, key: trimmedKey, fetcher: client)
                guard let raw = fields[rule.field], (raw / rule.divisor).isFinite else {
                    throw CustomBilling.QueryError.missing
                }
                let usedAmount: Double?
                if !rule.usedField.isEmpty,
                   let rawUsed = fields[rule.usedField],
                   (rawUsed / rule.divisor).isFinite,
                   rawUsed / rule.divisor >= 0 {
                    usedAmount = rawUsed / rule.divisor
                } else {
                    usedAmount = nil
                }
                let totalGranted: Double?
                if !rule.totalField.isEmpty,
                   let rawTotal = fields[rule.totalField],
                   (rawTotal / rule.divisor).isFinite,
                   rawTotal / rule.divisor > 0 {
                    totalGranted = rawTotal / rule.divisor
                } else {
                    totalGranted = nil
                }
                let currency = rule.unit == "$" ? "USD" : (rule.unit == "¥" ? "CNY" : rule.unit)
                let balance = APIBalanceInfo(
                    currency: currency,
                    currencySymbol: rule.unit,
                    totalBalance: raw / rule.divisor,
                    usedAmount: usedAmount,
                    totalGranted: totalGranted,
                    referenceBudget: config.referenceBudget
                )
                return QuotaSnapshot(
                    id: config.id,
                    config: config,
                    status: .connected,
                    apiBalance: balance,
                    sourceNote: "API · 自定义余额"
                )
            } catch {
                if isCancellation(error) { return fail("已取消") }
                return fail((error as? CustomBilling.QueryError)?.errorDescription ?? "无法查询自定义余额")
            }
        }

        // 模式 2：未填自定义地址 → 走官方余额接口
        let hasCustomEndpoint = !(config.keyEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if !hasCustomEndpoint {
            guard let officialURL = endpoint(for: config) else {
                return fail("请填写 API 地址（例如 https://relay.example.com/v1）")
            }
            return await fetchSingleOfficial(url: officialURL, config: config, key: trimmedKey, client: client)
        }

        // 模式 3：填写了自定义地址 → 显式协议 或 多协议自动探测
        guard let origin = relayOrigin(config.keyEndpoint) else {
            return fail("API 地址格式无效，请检查网址")
        }
        let explicitProtocol = config.keyProtocol ?? "detect"
        let isDetect = explicitProtocol == "detect" || explicitProtocol == "auto"

        let candidates: [String]
        if isDetect {
            var list: [String] = []
            if directBalanceURL(config.keyEndpoint) != nil {
                list.append("direct")
            }
            for item in probeOrder where item != "direct" {
                list.append(item)
            }
            let scope = Scope(endpoint: config.keyEndpoint ?? origin, ring: config.id, revision: config.keyRevision)
            if let remembered = await formats.get(scope), list.contains(remembered) {
                list = [remembered] + list.filter { $0 != remembered }
            }
            candidates = list
        } else {
            candidates = [explicitProtocol]
        }

        let bases = candidateBases(rawEndpoint: config.keyEndpoint, origin: origin)
        var sawAuthFailure = false
        var sawRateLimit = false
        var sawNetworkError = false
        var sawUncappedOpenRouterKey = false
        var fallbackUnlimited: (APIBalanceInfo, String, String)?

        for format in candidates {
            if Task.isCancelled { return fail("已取消") }

            if format == "openAIBilling" || format == "openAIBillingRoot" {
                let prefix = format == "openAIBilling" ? "/v1" : ""
                var outcome: ProbeOutcome = .notSupported
                for base in bases {
                    outcome = await probeOpenAIBilling(base: base, prefix: prefix, config: config, key: trimmedKey, client: client)
                    if case .notSupported = outcome { continue }
                    break
                }
                switch outcome {
                case .success(let balance, let note):
                    if isDetect && balance.isUnlimited {
                        if fallbackUnlimited == nil { fallbackUnlimited = (balance, sourceNoteForRelay(note), format) }
                        continue
                    }
                    if isDetect {
                        let scope = Scope(endpoint: config.keyEndpoint ?? origin, ring: config.id, revision: config.keyRevision)
                        await formats.remember(format, for: scope)
                    }
                    return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance, sourceNote: sourceNoteForRelay(note))
                case .authError:
                    sawAuthFailure = true
                    if !isDetect { return fail("密钥无效或没有余额查询权限") }
                case .rateLimit:
                    sawRateLimit = true
                    if !isDetect { return fail("查询频率过高，请稍后重试") }
                case .cancelled:
                    return fail("已取消")
                case .networkError:
                    sawNetworkError = true
                    if !isDetect { return fail("无法连接中转站，请检查网络或地址") }
                case .uncappedOpenRouterKey:
                    sawUncappedOpenRouterKey = true
                case .notSupported:
                    if !isDetect { return fail("未找到兼容的 OpenAI 账单接口") }
                }
                continue
            }

            if format == "openRouter" {
                var outcome: ProbeOutcome = .notSupported
                for base in bases {
                    outcome = await probeOpenRouter(base: base, config: config, key: trimmedKey, client: client)
                    if case .notSupported = outcome { continue }
                    break
                }
                switch outcome {
                case .success(let balance, let note):
                    if isDetect && balance.isUnlimited {
                        if fallbackUnlimited == nil { fallbackUnlimited = (balance, sourceNoteForRelay(note), format) }
                        continue
                    }
                    if isDetect {
                        let scope = Scope(endpoint: config.keyEndpoint ?? origin, ring: config.id, revision: config.keyRevision)
                        await formats.remember(format, for: scope)
                    }
                    return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance, sourceNote: sourceNoteForRelay(note))
                case .uncappedOpenRouterKey:
                    sawUncappedOpenRouterKey = true
                    if !isDetect {
                        return fail("该 OpenRouter Key 未设置消费上限，请改用 Management Key 或为 Key 设置额度上限")
                    }
                case .authError:
                    sawAuthFailure = true
                    if !isDetect { return fail("密钥无效或没有余额查询权限") }
                case .rateLimit:
                    sawRateLimit = true
                    if !isDetect { return fail("查询频率过高，请稍后重试") }
                case .cancelled:
                    return fail("已取消")
                case .networkError:
                    sawNetworkError = true
                    return fail("无法连接中转站，请检查网络或地址")
                case .notSupported:
                    if !isDetect { return fail("未找到有效余额，请切换格式或配置自定义 JSON 字段") }
                }
                continue
            }

            let urls = probeURLs(for: format, rawEndpoint: config.keyEndpoint, bases: bases)
            guard !urls.isEmpty else { continue }
            var outcome: ProbeOutcome = .notSupported
            for url in urls {
                outcome = await probeSingleGET(
                    url: url,
                    format: format,
                    config: config,
                    key: trimmedKey,
                    tryXAPIKeyFallback: format == "direct",
                    client: client
                )
                if case .notSupported = outcome { continue }
                break
            }
            switch outcome {
            case .success(let balance, let note):
                let finalNote = sourceNoteForRelay(note)
                // 自动探测中若某端点只返回无限/占位值（如 credit_grants=100000000），先继续探其他真实余额端点
                if isDetect && balance.isUnlimited {
                    if fallbackUnlimited == nil { fallbackUnlimited = (balance, finalNote, format) }
                    continue
                }
                if isDetect {
                    let scope = Scope(endpoint: config.keyEndpoint ?? origin, ring: config.id, revision: config.keyRevision)
                    await formats.remember(format, for: scope)
                }
                return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance, sourceNote: finalNote)
            case .uncappedOpenRouterKey:
                sawUncappedOpenRouterKey = true
                if !isDetect {
                    return fail("该 OpenRouter Key 未设置消费上限，请改用 Management Key 或为 Key 设置额度上限")
                }
            case .authError:
                sawAuthFailure = true
                if !isDetect { return fail("密钥无效或没有余额查询权限") }
            case .rateLimit:
                sawRateLimit = true
                if !isDetect { return fail("查询频率过高，请稍后重试") }
            case .cancelled:
                return fail("已取消")
            case .networkError:
                sawNetworkError = true
                // 网络本身不通时不再盲目重试十几个路径
                return fail("无法连接中转站，请检查网络或地址")
            case .notSupported:
                if !isDetect { return fail("未找到有效余额，请切换格式或配置自定义 JSON 字段") }
            }
        }

        if let (balance, note, format) = fallbackUnlimited {
            if isDetect {
                let scope = Scope(endpoint: config.keyEndpoint ?? origin, ring: config.id, revision: config.keyRevision)
                await formats.remember(format, for: scope)
            }
            return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance, sourceNote: note)
        }

        if sawUncappedOpenRouterKey {
            return fail("该 OpenRouter Key 未设置消费上限，请改用 Management Key 或为 Key 设置额度上限")
        }
        if sawRateLimit { return fail("查询频率过高，请稍后重试") }
        if sawAuthFailure { return fail("密钥无效或该中转站禁止用此 Key 查余额") }
        if sawNetworkError { return fail("无法连接中转站，请检查网络或地址") }
        return fail(unrecognizedMessage)
    }

    private enum ProbeOutcome {
        case success(APIBalanceInfo, String)
        case authError
        case rateLimit
        case networkError
        case cancelled
        case uncappedOpenRouterKey
        case notSupported
    }

    private static func candidateBases(rawEndpoint: String?, origin: String) -> [String] {
        var bases: [String] = []
        if let base = relayBaseURL(rawEndpoint), !base.isEmpty {
            bases.append(base)
        }
        if !bases.contains(origin) {
            bases.append(origin)
        }
        return bases
    }

    private static func probeURLs(for format: String, rawEndpoint: String?, bases: [String]) -> [URL] {
        if format == "direct" {
            return [directBalanceURL(rawEndpoint)].compactMap { $0 }
        }
        var seen: Set<String> = []
        var result: [URL] = []
        for base in bases {
            if let url = probeURL(for: format, rawEndpoint: rawEndpoint, base: base),
               seen.insert(url.absoluteString).inserted {
                result.append(url)
            }
        }
        return result
    }

    private static func probeURL(for format: String, rawEndpoint: String?, base: String) -> URL? {
        switch format {
        case "direct": return directBalanceURL(rawEndpoint)
        case "newAPI": return URL(string: base + "/api/usage/token")
        case "newAPISlash": return URL(string: base + "/api/usage/token/")
        case "creditGrants": return URL(string: base + "/v1/dashboard/billing/credit_grants")
        case "creditGrantsRoot": return URL(string: base + "/dashboard/billing/credit_grants")
        case "sub2api": return URL(string: base + "/v1/usage")
        case "sub2apiAPI": return URL(string: base + "/api/v1/usage")
        case "v1Balance": return URL(string: base + "/v1/balance")
        case "siliconFlow": return URL(string: base + "/v1/user/info")
        case "openRouter": return URL(string: base + "/api/v1/credits")
        case "deepseek": return URL(string: base + "/user/balance")
        case "kimi": return URL(string: base + "/v1/users/me/balance")
        case "userSelf": return URL(string: base + "/api/user/self")
        case "accountBalance": return URL(string: base + "/api/account/balance")
        case "userBalance": return URL(string: base + "/api/user/balance")
        case "genericBalance": return URL(string: base + "/api/balance")
        default: return nil
        }
    }

    private static func makeGET(url: URL, key: String, userId: String? = nil, useXAPIKey: Bool = false) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if useXAPIKey {
            req.setValue(key, forHTTPHeaderField: "X-API-Key")
        } else {
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        if let userId = userId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !userId.isEmpty,
           userId.utf8.count <= 128,
           userId.utf8.allSatisfy({ (33...126).contains($0) }) {
            req.setValue(userId, forHTTPHeaderField: "New-Api-User")
        }
        return req
    }

    private static func fetchSingleOfficial(url: URL, config: RingItemConfig, key: String, client: HTTPFetching) async -> QuotaSnapshot {
        func fail(_ message: String) -> QuotaSnapshot {
            QuotaSnapshot(id: config.id, config: config, status: .error(message: message))
        }
        let req = makeGET(url: url, key: key)
        do {
            try Task.checkCancellation()
            let (data, response) = try await client.data(for: req)
            try Task.checkCancellation()
            switch response.statusCode {
            case 200: break
            case 401, 403:
                if config.kind == .openRouter {
                    let outcome = await probeOpenRouterKey(base: "https://openrouter.ai", config: config, key: key, client: client)
                    switch outcome {
                    case .success(let balance, let note):
                        return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance, sourceNote: note)
                    case .uncappedOpenRouterKey:
                        return fail("该 OpenRouter Key 未设置消费上限，请改用 Management Key 或为 Key 设置额度上限")
                    case .authError:
                        return fail("请检查密钥、账户区域和余额查询权限")
                    case .rateLimit:
                        return fail("查询频率过高，请稍后重试")
                    case .cancelled:
                        return fail("已取消")
                    case .networkError:
                        return fail("无法查询余额，请检查网络连接")
                    case .notSupported:
                        return fail("未找到有效余额数据")
                    }
                }
                return fail("请检查密钥、账户区域和余额查询权限")
            case 404, 405: return fail("未找到官方余额接口")
            case 429: return fail("查询频率过高，请稍后重试")
            default: return fail("余额接口暂时不可用（HTTP \(response.statusCode)）")
            }
            guard data.count <= QuotaHTTPConstants.byteLimit, !reportsFailure(data) else {
                return fail("余额接口返回错误，请检查密钥权限")
            }
            guard let (balance, note) = parseKnownFormat(data: data, format: config.kind.rawValue, config: config) else {
                return fail("未找到有效余额数据")
            }
            return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance, sourceNote: note)
        } catch {
            return fail(isCancellation(error) ? "已取消" : "无法查询余额，请检查网络连接")
        }
    }

    private static func probeOpenRouter(
        base: String,
        config: RingItemConfig,
        key: String,
        client: HTTPFetching
    ) async -> ProbeOutcome {
        guard let creditsURL = URL(string: base + "/api/v1/credits") else { return .notSupported }
        do {
            try Task.checkCancellation()
            let (data, response) = try await client.data(for: makeGET(url: creditsURL, key: key, userId: config.keyUserID))
            try Task.checkCancellation()
            switch response.statusCode {
            case 200:
                guard data.count <= QuotaHTTPConstants.byteLimit else { return .notSupported }
                if reportsFailure(data) {
                    if let root = try? JSONSerialization.jsonObject(with: data) as? Object,
                       let code = UsageNumber.value(root["code"]), code == 401 || code == 403 {
                        return await probeOpenRouterKey(base: base, config: config, key: key, client: client)
                    }
                    return .notSupported
                }
                if let parsed = parseKnownFormat(data: data, format: "openRouter", config: config) {
                    return .success(parsed.0, parsed.1)
                }
                return .notSupported
            case 401, 403:
                return await probeOpenRouterKey(base: base, config: config, key: key, client: client)
            case 429:
                return .rateLimit
            case 404, 405, 500...599:
                return .notSupported
            default:
                return .notSupported
            }
        } catch {
            return isCancellation(error) ? .cancelled : .networkError
        }
    }

    private static func probeOpenRouterKey(
        base: String,
        config: RingItemConfig,
        key: String,
        client: HTTPFetching
    ) async -> ProbeOutcome {
        guard let keyURL = URL(string: base + "/api/v1/key") else { return .notSupported }
        do {
            try Task.checkCancellation()
            let (data, response) = try await client.data(for: makeGET(url: keyURL, key: key, userId: config.keyUserID))
            try Task.checkCancellation()
            switch response.statusCode {
            case 200:
                guard data.count <= QuotaHTTPConstants.byteLimit else { return .notSupported }
                if reportsFailure(data) {
                    if let root = try? JSONSerialization.jsonObject(with: data) as? Object,
                       let code = UsageNumber.value(root["code"]), code == 401 || code == 403 {
                        return .authError
                    }
                    return .notSupported
                }
                switch RelayAPIProvider.parseOpenRouterKey(data: data, referenceBudget: config.referenceBudget) {
                case .balance(let info):
                    return .success(info, "API · OpenRouter Key")
                case .uncappedPayAsYouGo:
                    return .uncappedOpenRouterKey
                case .invalid:
                    return .notSupported
                }
            case 401, 403:
                return .authError
            case 429:
                return .rateLimit
            case 404, 405, 500...599:
                return .notSupported
            default:
                return .notSupported
            }
        } catch {
            return isCancellation(error) ? .cancelled : .networkError
        }
    }

    private static func probeSingleGET(
        url: URL,
        format: String,
        config: RingItemConfig,
        key: String,
        tryXAPIKeyFallback: Bool,
        client: HTTPFetching
    ) async -> ProbeOutcome {
        let authModes = tryXAPIKeyFallback ? [false, true] : [false]
        for (idx, useXAPIKey) in authModes.enumerated() {
            let req = makeGET(url: url, key: key, userId: config.keyUserID, useXAPIKey: useXAPIKey)
            do {
                try Task.checkCancellation()
                let (data, response) = try await client.data(for: req)
                try Task.checkCancellation()
                switch response.statusCode {
                case 200:
                    guard data.count <= QuotaHTTPConstants.byteLimit else { return .notSupported }
                    if reportsFailure(data) {
                        if let root = try? JSONSerialization.jsonObject(with: data) as? Object,
                           let code = UsageNumber.value(root["code"]), code == 401 || code == 403 {
                            if idx + 1 < authModes.count { continue }
                            return .authError
                        }
                        return .notSupported
                    }
                    if format == "direct" {
                        switch RelayAPIProvider.parseOpenRouterKey(data: data, referenceBudget: config.referenceBudget) {
                        case .balance(let info):
                            return .success(info, "API · OpenRouter Key")
                        case .uncappedPayAsYouGo:
                            return .uncappedOpenRouterKey
                        case .invalid:
                            break
                        }
                    }
                    if let parsed = parseKnownFormat(data: data, format: format, config: config)
                        ?? parseUniversalBalance(data: data, config: config) {
                        return .success(parsed.0, parsed.1)
                    }
                    return .notSupported
                case 401, 403:
                    if idx + 1 < authModes.count { continue }
                    return .authError
                case 429:
                    return .rateLimit
                case 404, 405, 500...599:
                    return .notSupported
                default:
                    return .notSupported
                }
            } catch {
                return isCancellation(error) ? .cancelled : .networkError
            }
        }
        return .notSupported
    }

    /// OpenAI 兼容账单探测（One-API / New-API / 多数代理）：`[ /v1 ]/dashboard/billing/subscription` + `usage`。
    private static func probeOpenAIBilling(
        base: String,
        prefix: String,
        config: RingItemConfig,
        key: String,
        client: HTTPFetching
    ) async -> ProbeOutcome {
        guard let subURL = URL(string: base + prefix + "/dashboard/billing/subscription") else { return .notSupported }
        do {
            try Task.checkCancellation()
            let (subData, subResp) = try await client.data(for: makeGET(url: subURL, key: key, userId: config.keyUserID))
            try Task.checkCancellation()
            if subResp.statusCode == 401 || subResp.statusCode == 403 { return .authError }
            if subResp.statusCode == 429 { return .rateLimit }
            guard subResp.statusCode == 200,
                  subData.count <= QuotaHTTPConstants.byteLimit,
                  !reportsFailure(subData),
                  let subObj = try? JSONSerialization.jsonObject(with: subData) as? Object,
                  let limit = UsageNumber.value(subObj["hard_limit_usd"] ?? subObj["system_hard_limit_usd"]),
                  limit >= 0 else {
                return .notSupported
            }
            // 查询近 90 天累计用量
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd"
            let now = Date()
            let start = fmt.string(from: Calendar.current.date(byAdding: .day, value: -90, to: now) ?? now)
            let end = fmt.string(from: Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now)
            guard let usageURL = URL(string: "\(base)\(prefix)/dashboard/billing/usage?start_date=\(start)&end_date=\(end)") else {
                return .notSupported
            }
            let (usageData, usageResp) = try await client.data(for: makeGET(url: usageURL, key: key, userId: config.keyUserID))
            try Task.checkCancellation()
            if usageResp.statusCode == 401 || usageResp.statusCode == 403 { return .authError }
            if usageResp.statusCode == 429 { return .rateLimit }
            guard usageResp.statusCode == 200,
                  usageData.count <= QuotaHTTPConstants.byteLimit,
                  !reportsFailure(usageData),
                  let info = RelayAPIProvider.parseOpenAIBilling(
                    subscriptionData: subData,
                    usageData: usageData,
                    currencySymbol: config.currencySymbol,
                    referenceBudget: config.referenceBudget
                  ) else {
                return .notSupported
            }
            return .success(info, "API · OpenAI 账单")
        } catch {
            return isCancellation(error) ? .cancelled : .networkError
        }
    }

    /// 精确协议解析器
    private static func parseKnownFormat(data: Data, format: String, config: RingItemConfig) -> (APIBalanceInfo, String)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
        let budget = config.referenceBudget
        switch format {
        case "deepseek":
            guard let result = DeepSeekProvider.parseBalanceResponse(data: data, referenceBudget: budget),
                  ["CNY", "USD"].contains(result.currency) else { return nil }
            return (result, "API · 账户余额")
        case "kimi":
            return parseKimi(root: root, config: config, budget: budget)
        case "openRouter":
            guard let info = root["data"] as? Object,
                  let credits = UsageNumber.value(info["total_credits"]), credits >= 0,
                  let used = UsageNumber.value(info["total_usage"]), used >= 0,
                  let result = RelayAPIProvider.parseOpenRouterCredits(data: data, referenceBudget: budget) else { return nil }
            return (result, "API · 账户点数")
        case "grok":
            guard let info = GrokUsage.parse(data: data, config: config, now: Date())?.apiBalance else { return nil }
            return (info, "API · 团队预付余额")
        case "creditGrants", "creditGrantsRoot":
            return parseCreditGrants(root: root, config: config, budget: budget)
        case "siliconFlow":
            return parseSiliconFlow(root: root, budget: budget)
        case "userSelf":
            return parseNewAPIUserSelf(root: root, config: config, budget: budget)
        case "auto", "newAPI", "newAPISlash":
            return parseNewAPI(data: data, root: root, config: config, budget: budget)
        default:
            return nil
        }
    }

    /// 解析兼容 CC Switch 标准返回体（`data.ccswitch.{remaining, used, total, unit}`）。
    private static func parseCCSwitchWallet(root: Object, budget: Double) -> (APIBalanceInfo, String)? {
        guard root["success"] as? Bool != false,
              let data = root["data"] as? Object,
              let wallet = data["ccswitch"] as? Object,
              let remaining = UsageNumber.value(wallet["remaining"]), remaining >= 0 else { return nil }
        let (currency, symbol) = Self.normalizeCurrency(
            (wallet["unit"] as? String) ?? "CNY",
            fallbackSymbol: "¥"
        )
        let used = UsageNumber.value(wallet["used"]).flatMap { $0 >= 0 ? $0 : nil }
        let total = UsageNumber.value(wallet["total"]).flatMap { $0 > 0 ? $0 : nil }
        return (APIBalanceInfo(
            currency: currency,
            currencySymbol: symbol,
            totalBalance: remaining,
            usedAmount: used,
            totalGranted: total,
            referenceBudget: budget
        ), "API · 账户余额")
    }

    private static func parseKimi(root: Object, config: RingItemConfig, budget: Double) -> (APIBalanceInfo, String)? {
        guard let wallet = root["data"] as? Object,
              let amount = UsageNumber.value(wallet["available_balance"]),
              amount.isFinite, amount >= 0 else { return nil }
        if let scode = root["scode"] as? String, scode != "0x0" {
            return nil
        }
        if config.keyProtocol != "kimi" && config.kind != .kimi {
            let hasKimiMarkers = (root["scode"] as? String == "0x0")
                || wallet["cash_balance"] != nil
                || wallet["voucher_balance"] != nil
            guard hasKimiMarkers else { return nil }
        }
        let hasCustom = !(config.keyEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let rawCurrency = (wallet["currency"] as? String) ?? (root["currency"] as? String) ?? ""
        let currency: String
        let symbol: String
        if !rawCurrency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            (currency, symbol) = Self.normalizeCurrency(rawCurrency, fallbackSymbol: config.currencySymbol)
        } else if hasCustom {
            (currency, symbol) = Self.normalizeCurrency("", fallbackSymbol: config.currencySymbol)
        } else {
            let usd = config.keyRegion == "global"
            currency = usd ? "USD" : "CNY"
            symbol = usd ? "$" : "¥"
        }
        return (APIBalanceInfo(
            currency: currency,
            currencySymbol: symbol,
            totalBalance: amount,
            grantedBalance: UsageNumber.value(wallet["voucher_balance"]),
            toppedUpBalance: UsageNumber.value(wallet["cash_balance"]),
            referenceBudget: budget
        ), "API · 账户余额")
    }

    private static func parseNewAPI(data: Data, root: Object, config: RingItemConfig, budget: Double) -> (APIBalanceInfo, String)? {
        guard let info = root["data"] as? Object, config.quotaPerUnit.isFinite, config.quotaPerUnit >= 1 else { return nil }
        let symbol = ["¥", "$"].contains(config.currencySymbol) ? config.currencySymbol : "$"
        if let account = info["user_quota"] as? Object,
           let available = UsageNumber.value(account["total_available"]) {
            let used = UsageNumber.value(account["total_used"]).flatMap { $0 >= 0 ? $0 / config.quotaPerUnit : nil }
            return (APIBalanceInfo(
                currency: symbol == "¥" ? "CNY" : "USD",
                currencySymbol: symbol,
                totalBalance: available / config.quotaPerUnit,
                usedAmount: used,
                referenceBudget: budget
            ), "API · 账户余额")
        }
        guard let result = RelayAPIProvider.parseNewAPITokenUsage(
            data: data,
            quotaPerUnit: config.quotaPerUnit,
            currencySymbol: symbol,
            referenceBudget: budget
        ) else { return nil }
        return (result, "API · 令牌额度")
    }

    private static func parseCreditGrants(root: Object, config: RingItemConfig, budget: Double) -> (APIBalanceInfo, String)? {
        let obj = (root["data"] as? Object) ?? root
        guard let available = UsageNumber.value(obj["total_available"]), available >= 0 else { return nil }
        // 避免误匹配 New-API 的大额 quota（500000 换算体系）
        if obj["object"] as? String != "credit_summary" && root["data"] != nil && available > 10_000 {
            return nil
        }
        // One-API / New-API 无限额度令牌通常返回 100000000（1e8）作为哨兵值
        let isUnlimited = available >= 10_000_000
        let granted = UsageNumber.value(obj["total_granted"]).flatMap { (!isUnlimited && $0 > 0) ? $0 : nil }
        let used = UsageNumber.value(obj["total_used"]).flatMap { $0 >= 0 ? $0 : nil }
        return (APIBalanceInfo(
            currency: "USD",
            currencySymbol: "$",
            totalBalance: isUnlimited ? 0 : available,
            usedAmount: used,
            totalGranted: granted,
            referenceBudget: budget,
            isUnlimited: isUnlimited
        ), "OpenAI Billing")
    }

    /// 硅基流动（SiliconFlow）`/v1/user/info`：`data.{totalBalance, chargeBalance, balance}`
    private static func parseSiliconFlow(root: Object, budget: Double) -> (APIBalanceInfo, String)? {
        guard let d = root["data"] as? Object,
              let total = UsageNumber.value(d["totalBalance"]), total >= 0 else { return nil }
        let charge = UsageNumber.value(d["chargeBalance"])
        let gifted = UsageNumber.value(d["balance"])
        return (APIBalanceInfo(
            currency: "CNY",
            currencySymbol: "¥",
            totalBalance: total,
            grantedBalance: gifted,
            toppedUpBalance: charge,
            referenceBudget: budget
        ), "API · SiliconFlow")
    }

    /// One-API / New-API / Veloera `/api/user/self`：`data.{quota, used_quota}`
    private static func parseNewAPIUserSelf(root: Object, config: RingItemConfig, budget: Double) -> (APIBalanceInfo, String)? {
        guard let d = root["data"] as? Object,
              let quota = UsageNumber.value(d["quota"]), quota >= 0 else { return nil }
        let unit = config.quotaPerUnit.isFinite && config.quotaPerUnit >= 1 ? config.quotaPerUnit : 500_000
        let symbol = ["¥", "$"].contains(config.currencySymbol) ? config.currencySymbol : "$"
        let used = UsageNumber.value(d["used_quota"]).flatMap { $0 >= 0 ? $0 / unit : nil }
        let remaining = quota / unit
        let total = used.map { remaining + $0 }
        return (APIBalanceInfo(
            currency: symbol == "¥" ? "CNY" : "USD",
            currencySymbol: symbol,
            totalBalance: remaining,
            usedAmount: used,
            totalGranted: total,
            referenceBudget: budget
        ), "API · New-API 账户")
    }

    /// 通用中转站 JSON 余额智能识别：按常见结构依次尝试 CC Switch 兼容体 / SiliconFlow / New-API / DeepSeek / OpenRouter / Kimi / Credit Grants / 通用字段。
    public static func parseUniversalBalance(data: Data, config: RingItemConfig) -> (APIBalanceInfo, String)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
        let budget = config.referenceBudget
        if let r = parseCCSwitchWallet(root: root, budget: budget) { return r }
        if let r = parseSiliconFlow(root: root, budget: budget) { return r }
        if let r = DeepSeekProvider.parseBalanceResponse(data: data, referenceBudget: budget) { return (r, "API · DeepSeek") }
        if let r = parseKimi(root: root, config: config, budget: budget) { return r }
        if let info = root["data"] as? Object,
           UsageNumber.value(info["total_credits"]) != nil,
           UsageNumber.value(info["total_usage"]) != nil,
           let r = RelayAPIProvider.parseOpenRouterCredits(data: data, referenceBudget: budget) {
            return (r, "API · OpenRouter")
        }
        if let info = root["data"] as? Object,
           info["limit_remaining"] != nil || info["is_free_tier"] != nil || info.keys.contains("limit_remaining") {
            switch RelayAPIProvider.parseOpenRouterKey(data: data, referenceBudget: budget) {
            case .balance(let r): return (r, "API · OpenRouter Key")
            case .uncappedPayAsYouGo: return nil
            case .invalid: break
            }
        }
        if let r = parseNewAPI(data: data, root: root, config: config, budget: budget) { return r }
        if let r = parseNewAPIUserSelf(root: root, config: config, budget: budget) { return r }
        if let r = parseCreditGrants(root: root, config: config, budget: budget) { return r }

        // 通用字段扫描（支持根对象或 data / account / wallet / billing 子对象，兼容 snake_case 与 camelCase）
        let containers: [Object] = [
            root,
            root["data"] as? Object,
            (root["data"] as? Object)?["wallet"] as? Object,
            (root["data"] as? Object)?["account"] as? Object,
            (root["data"] as? Object)?["billing"] as? Object,
            root["account"] as? Object,
            root["wallet"] as? Object
        ].compactMap { $0 }

        let balanceKeys = [
            "remaining", "remaining_balance", "remainingBalance",
            "available_balance", "availableBalance",
            "total_available", "totalAvailable",
            "totalBalance", "total_balance",
            "balance", "creditBalance", "credit_balance", "credits", "credit",
            "remaining_quota", "remainingQuota", "quota",
            "wallet_balance", "walletBalance"
        ]
        for container in containers {
            for key in balanceKeys {
                guard let raw = UsageNumber.value(container[key]), raw >= 0 else { continue }
                let isQuotaScale = key.lowercased().contains("quota") && raw >= 10_000 && config.quotaPerUnit >= 1
                let divisor = isQuotaScale ? config.quotaPerUnit : 1.0
                let used = UsageNumber.value(
                    container["used"] ?? container["total_used"] ?? container["totalUsed"]
                    ?? container["used_quota"] ?? container["usedQuota"]
                ).flatMap { $0 >= 0 ? $0 / divisor : nil }
                let total = UsageNumber.value(
                    container["total"] ?? container["total_granted"] ?? container["totalGranted"]
                    ?? container["limit"] ?? container["total_quota"] ?? container["totalQuota"]
                ).flatMap { $0 > 0 ? $0 / divisor : nil }
                let unitRaw = (container["unit"] as? String)
                    ?? (container["currency"] as? String)
                    ?? (root["unit"] as? String)
                    ?? (root["currency"] as? String)
                    ?? ""
                let (currency, symbol) = Self.normalizeCurrency(unitRaw, fallbackSymbol: config.currencySymbol)
                return (APIBalanceInfo(
                    currency: currency,
                    currencySymbol: symbol,
                    totalBalance: raw / divisor,
                    usedAmount: used,
                    totalGranted: total,
                    referenceBudget: budget
                ), "API · 账户余额")
            }
        }
        return nil
    }
}
