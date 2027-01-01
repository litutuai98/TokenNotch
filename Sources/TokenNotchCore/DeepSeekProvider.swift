import Foundation

/// 只解析用户提供的余额结果。认证与请求由数据提供方处理。
public enum DeepSeekProvider {
    public static func parseBalanceResponse(data: Data, referenceBudget: Double) -> APIBalanceInfo? {
        struct Response: Decodable {
            let is_available: Bool?
            let balance_infos: [BalanceEntry]?
        }
        struct BalanceEntry: Decodable {
            let currency: String
            let total_balance: String
            let granted_balance: String?
            let topped_up_balance: String?
        }

        guard let decoded = try? JSONDecoder().decode(Response.self, from: data),
              let entries = decoded.balance_infos,
              !entries.isEmpty else {
            return nil
        }

        // 优先选取人民币钱包，其次取第一个可用钱包
        let preferred = entries.first { $0.currency.uppercased() == "CNY" } ?? entries[0]
        guard let total = Double(preferred.total_balance), total.isFinite else { return nil }
        let granted = preferred.granted_balance.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
        let toppedUp = preferred.topped_up_balance.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
        let symbol = preferred.currency.uppercased() == "CNY" ? "¥" : "$"

        return APIBalanceInfo(
            currency: preferred.currency.uppercased(),
            currencySymbol: symbol,
            totalBalance: total,
            grantedBalance: granted,
            toppedUpBalance: toppedUp,
            referenceBudget: referenceBudget
        )
    }
}
