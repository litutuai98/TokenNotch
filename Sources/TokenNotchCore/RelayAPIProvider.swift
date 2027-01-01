import Foundation

/// 用户提供的中转站账单结果解码器，不猜测端点或发起额外请求。
public enum RelayAPIProvider {
    public static func parseNewAPITokenUsage(
        data: Data,
        quotaPerUnit: Double,
        currencySymbol: String,
        referenceBudget: Double
    ) -> APIBalanceInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let codeBool = root["code"] as? NSNumber, CFGetTypeID(codeBool) == CFBooleanGetTypeID(), !codeBool.boolValue {
            return nil
        }
        if let code = doubleValue(root["code"]), code >= 400 || code < 0 { return nil }
        if let successBool = root["success"] as? Bool, successBool == false {
            return nil
        }

        guard let d = root["data"] as? [String: Any] else {
            return nil
        }

        let unlimited = (d["unlimited_quota"] as? Bool) ?? false
        let grantedRaw = doubleValue(d["total_granted"]) ?? doubleValue(d["total_quota"])
        let usedRaw = doubleValue(d["total_used"]) ?? doubleValue(d["used_quota"])
        let availableRaw = doubleValue(d["total_available"]) ?? doubleValue(d["remaining_quota"])

        // 只给总额无法推算余额。单独提供余额时也不能假设消费为零。
        guard unlimited || availableRaw != nil || (grantedRaw != nil && usedRaw != nil),
              (grantedRaw ?? 0) >= 0, (usedRaw ?? 0) >= 0 else {
            return nil
        }

        let unit = quotaPerUnit.isFinite ? max(quotaPerUnit, 1.0) : 500_000
        let granted = grantedRaw.map { $0 / unit }
        let available = availableRaw.map { $0 / unit } ?? max((granted ?? 0) - (usedRaw ?? 0) / unit, 0)
        let used = usedRaw.map { $0 / unit } ?? granted.flatMap { $0 >= available ? $0 - available : nil }

        return APIBalanceInfo(
            currency: currencySymbol == "¥" ? "CNY" : "USD",
            currencySymbol: currencySymbol,
            totalBalance: available,
            usedAmount: used,
            totalGranted: granted.flatMap { $0 > 0 ? $0 : nil },
            referenceBudget: referenceBudget,
            isUnlimited: unlimited
        )
    }

    public static func parseOpenAIBilling(
        subscriptionData: Data,
        usageData: Data?,
        currencySymbol: String,
        referenceBudget: Double
    ) -> APIBalanceInfo? {
        struct SubResp: Decodable {
            let hard_limit_usd: Double?
            let system_hard_limit_usd: Double?
        }
        struct UsageResp: Decodable {
            let total_usage: Double?
        }

        guard let sub = try? JSONDecoder().decode(SubResp.self, from: subscriptionData),
              let limit = sub.hard_limit_usd ?? sub.system_hard_limit_usd else {
            return nil
        }

        guard let usageData, let usedCents = try? JSONDecoder().decode(UsageResp.self, from: usageData).total_usage,
              limit.isFinite, usedCents.isFinite, usedCents >= 0, limit >= 0 else { return nil }
        let isUnlimited = limit >= 10_000_000
        let usedUSD = usedCents / 100.0
        let remaining = isUnlimited ? 0 : max(limit - usedUSD, 0)

        return APIBalanceInfo(
            currency: currencySymbol == "¥" ? "CNY" : "USD",
            currencySymbol: currencySymbol,
            totalBalance: remaining,
            usedAmount: usedUSD,
            totalGranted: (!isUnlimited && limit > 0) ? limit : nil,
            referenceBudget: referenceBudget,
            isUnlimited: isUnlimited
        )
    }

    public static func parseOpenRouterCredits(data: Data, referenceBudget: Double) -> APIBalanceInfo? {
        struct Wrapper: Decodable {
            let data: CreditsData?
        }
        struct CreditsData: Decodable {
            let total_credits: Double
            let total_usage: Double
        }

        guard let decoded = try? JSONDecoder().decode(Wrapper.self, from: data),
              let credits = decoded.data,
              credits.total_credits.isFinite, credits.total_credits >= 0,
              credits.total_usage.isFinite, credits.total_usage >= 0 else {
            return nil
        }

        let remaining = max(credits.total_credits - credits.total_usage, 0)
        return APIBalanceInfo(
            currency: "USD",
            currencySymbol: "$",
            totalBalance: remaining,
            usedAmount: credits.total_usage,
            totalGranted: credits.total_credits > 0 ? credits.total_credits : nil,
            referenceBudget: referenceBudget
        )
    }

    public enum OpenRouterKeyParseResult: Equatable, Sendable {
        case balance(APIBalanceInfo)
        case uncappedPayAsYouGo
        case invalid
    }

    public static func parseOpenRouterKey(data: Data, referenceBudget: Double) -> OpenRouterKeyParseResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            return .invalid
        }

        let rawLimitRemaining = doubleValue(d["limit_remaining"]).flatMap { $0.isFinite ? $0 : nil }
        let limit = doubleValue(d["limit"]).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let usage = doubleValue(d["usage"]).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }

        if let rawRemaining = rawLimitRemaining {
            return .balance(APIBalanceInfo(
                currency: "USD",
                currencySymbol: "$",
                totalBalance: max(0, rawRemaining),
                usedAmount: usage,
                totalGranted: limit,
                referenceBudget: referenceBudget
            ))
        }

        let hasNullOrAbsentLimitRemaining = d["limit_remaining"] == nil || d["limit_remaining"] is NSNull
        let hasNullOrAbsentLimit = d["limit"] == nil || d["limit"] is NSNull
        if hasNullOrAbsentLimitRemaining && hasNullOrAbsentLimit {
            if d["usage"] != nil || d["is_free_tier"] != nil || d["label"] != nil || d.keys.contains("limit") || d.keys.contains("limit_remaining") {
                return .uncappedPayAsYouGo
            }
        }

        return .invalid
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        UsageNumber.value(raw)
    }
}
