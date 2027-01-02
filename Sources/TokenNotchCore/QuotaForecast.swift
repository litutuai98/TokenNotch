import Foundation
import CryptoKit

public enum ForecastPeriod: String, Hashable, Sendable {
    case fiveHour, weekly, monthly, balance
}

/// 只对实际使用的来源生成指纹，不把请求地址、文件名、用户命名的环或模型组写到新记录中。
enum ForecastIdentity {
    static func source(of snapshot: QuotaSnapshot) -> String {
        let config = snapshot.config
        let source = config.activeSource
        return digest([
            source.rawValue,
            config.keyRevision ?? "",
            config.keyEndpoint ?? "",
            config.keyProtocol ?? "",
            config.keyRegion ?? "",
            config.keyTeamID ?? "",
            config.keyUserID ?? "",
            config.customBilling?.fingerprint ?? "",
            snapshot.sourceNote ?? "",
            config.planCode,
            snapshot.apiBalance?.currency ?? "",
            config.relayProtocol?.rawValue ?? "",
            String(config.quotaPerUnit)
        ])
    }

    static func key(_ snapshot: QuotaSnapshot, _ groupID: String, _ period: ForecastPeriod) -> String {
        digest([snapshot.config.kind.rawValue, snapshot.id, groupID, period.rawValue])
    }

    // 长度编码避免相邻字段拼接歧义。
    private static func digest(_ fields: [String]) -> String {
        let input = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return Data(SHA256.hash(data: Data(input.utf8))).base64EncodedString()
    }
}

/// 与读数一起发布。切换语言或悬停时只读取，不会重新采样。
public struct QuotaForecasts: Equatable, Sendable {
    fileprivate var primaryID = ""
    fileprivate var lines: [ForecastPeriod: [String: ForecastLine]] = [:]
    public fileprivate(set) var nextBoundary: Date?

    public init() {}

    public func line(for period: ForecastPeriod, groupID: String = "") -> ForecastLine? {
        let id = groupID.isEmpty && period != .balance ? primaryID : groupID
        return lines[period]?[id]
    }

    /// 切换主环只改变默认查阅的组，不增加采样。
    public func selectingPrimary(_ id: String?) -> Self {
        var updated = self
        updated.primaryID = id ?? ""
        return updated
    }

    fileprivate mutating func schedule(_ date: Date) {
        nextBoundary = min(nextBoundary ?? date, date)
    }
}

public struct ForecastLine: Equatable, Sendable {
    public let targetRemainingFraction: Double?
    public let isWarning: Bool
    private let zh, en, detailZH, detailEN: String

    fileprivate init(_ zh: String, _ en: String, _ detailZH: String, _ detailEN: String,
                     target: Double? = nil, isWarning: Bool = false) {
        self.zh = zh
        self.en = en
        self.detailZH = detailZH
        self.detailEN = detailEN
        self.targetRemainingFraction = target
        self.isWarning = isWarning
    }

    public func text(_ lang: AppLanguage) -> String { L10n.t(zh, en, lang: lang) }
    public func help(_ lang: AppLanguage) -> String { L10n.t(detailZH, detailEN, lang: lang) }

    fileprivate static let expired = Self("已到重置时间 · 等待新读数", "Reset due · Awaiting update",
        "等待新周期的读数和重置时间，上一周期的计划已结束。",
        "The prior plan has ended. Waiting for the new window and its reset time.")

    fileprivate static let invalid = Self("重置时间异常 · 暂不估算", "Invalid reset · No estimate",
        "重置时间超出了该额度周期的合理范围，暂时无法确定还剩多少时段。",
        "The reset time is outside this window. The remaining number of periods is unknown.")

    fileprivate static let stale = Self("等待本时段的新读数", "Waiting for a fresh reading",
        "当前记录过旧或时间异常。再次读取同一条记录不会产生新的使用数据。",
        "The reading is stale or has an invalid timestamp. Rereading it cannot supply a new sample.")

    fileprivate static let staleBalance = Self("等待新的余额记录", "Waiting for a fresh balance",
        "记录时间异常、已超过 24 小时，或上次估算的可用时长已过。需要新的余额记录后才能继续估算。",
        "The timestamp is invalid, the reading is older than 24 hours or the last estimate has elapsed. A new balance is needed.")

    fileprivate static func unknownReset(_ period: ForecastPeriod, full: Bool) -> Self {
        if full && (period == .fiveHour || period == .weekly) {
            let hourly = period == .fiveHour
            return Self(hourly ? "满额 · 每小时参考 20%" : "满额 · 每天参考 14.3%",
                        hourly ? "Full · Guide 20% per hour" : "Full · Guide 14.3% per day",
                        "平台没有提供重置时间。仅按一个完整周期均分满额，实际周期开始后再按读数重算。",
                        "No reset time was supplied. This guide simply divides a full quota over one complete window.", target: hourly ? 0.8 : 6.0 / 7)
        }
        return Self("缺少重置时间 · 暂不估算", "Reset unknown · No estimate",
                    "尚无法确定本次额度还需使用多久。收到重置时间后再计算预算。",
                    "A reset time is needed to determine how long the quota must last.")
    }

    fileprivate static func weekly(_ plan: WeeklyQuotaPlan) -> Self {
        let exceededPlan = (plan.usedThisDay.map { $0 >= plan.allocation - 0.05 } ?? false)
            || ((plan.targetRemainingFraction.map { $0 * 100 - plan.remainingPercent } ?? 0) >= 0.05)
        return Self(L10n.weeklyPlanLine(plan, lang: .zhHans), L10n.weeklyPlanLine(plan, lang: .en),
                    L10n.weeklyPlanHelp(plan, lang: .zhHans), L10n.weeklyPlanHelp(plan, lang: .en),
                    target: plan.targetRemainingFraction, isWarning: exceededPlan)
    }

    /// 固定整格阶梯模式：周按每天 1/7（第 1 天 6/7、第 2 天 5/7…）、5h 按每小时 1/5、月按每天 1/30，
    /// 白线固定画在本段（今天/本小时）结束时的累计剩余位置，并对比当前余量输出「预留 / 透支」。
    fileprivate static func steadyPace(_ period: ForecastPeriod, remaining: Double, remainingSteps: Int, end: Date) -> Self {
        let totalSteps: Int
        let stepNameZH: String
        let stepNameEN: String
        let fractionLabel: String
        switch period {
        case .fiveHour:
            totalSteps = 5
            stepNameZH = "小时"
            stepNameEN = "Hour"
            fractionLabel = "1/5"
        case .weekly:
            totalSteps = 7
            stepNameZH = "天"
            stepNameEN = "Day"
            fractionLabel = "1/7"
        case .monthly:
            totalSteps = max(30, remainingSteps)
            stepNameZH = "天"
            stepNameEN = "Day"
            fractionLabel = "1/\(totalSteps)"
        case .balance:
            totalSteps = 7
            stepNameZH = "天"
            stepNameEN = "Day"
            fractionLabel = "1/7"
        }
        let clampedRemainingSteps = min(max(remainingSteps, 1), totalSteps)
        let currentStep = totalSteps - clampedRemainingSteps + 1
        let targetPercent = (Double(clampedRemainingSteps - 1) / Double(totalSteps)) * 100.0
        let delta = remaining - targetPercent
        let target = targetPercent / 100.0
        let targetStr = String(format: "%.1f%%", targetPercent)
        let remStr = String(format: "%.1f%%", remaining)
        let until = DateFormatter.localizedString(from: end, dateStyle: .short, timeStyle: .short)
        let stepTagZH = "第 \(currentStep)/\(totalSteps) \(stepNameZH)"
        let stepTagEN = "\(stepNameEN) \(currentStep)/\(totalSteps)"
        if abs(delta) < 0.05 {
            return Self("\(stepTagZH) · 刚好踩线", "\(stepTagEN) · On target",
                        "按固定每\(stepNameZH) \(fractionLabel) 计算（截至 \(until)）：本\(stepNameZH)结束应剩 \(targetStr)，当前剩余 \(remStr)，刚好达到本\(stepNameZH)累计上限。",
                        "Fixed \(fractionLabel) per \(stepNameEN.lowercased()) (ends \(until)): target remaining is \(targetStr), currently \(remStr) left.",
                        target: target, isWarning: false)
        }
        let diffStr = String(format: "%.1f%%", abs(delta))
        if delta > 0 {
            return Self("\(stepTagZH) · 预留 \(diffStr)", "\(stepTagEN) · \(diffStr) buffer",
                        "按固定每\(stepNameZH) \(fractionLabel) 计算（截至 \(until)）：本\(stepNameZH)结束应剩 \(targetStr)，当前剩余 \(remStr)，本\(stepNameZH)还可再用 \(diffStr)。",
                        "Fixed \(fractionLabel) per \(stepNameEN.lowercased()) (ends \(until)): target remaining is \(targetStr), currently \(remStr) left (\(diffStr) buffer remaining).",
                        target: target, isWarning: false)
        } else {
            return Self("\(stepTagZH) · 透支 \(diffStr)", "\(stepTagEN) · \(diffStr) overdraft",
                        "按固定每\(stepNameZH) \(fractionLabel) 计算（截至 \(until)）：本\(stepNameZH)结束应剩 \(targetStr)，当前仅剩 \(remStr)，已超过本\(stepNameZH)累计上限 \(diffStr)。",
                        "Fixed \(fractionLabel) per \(stepNameEN.lowercased()) (ends \(until)): target remaining is \(targetStr), currently \(remStr) left (\(diffStr) over cumulative budget).",
                        target: target, isWarning: true)
        }
    }

    fileprivate static func allocation(_ period: ForecastPeriod, remaining: Double,
                                        opening: Double?, count: Int, end: Date, first: Double? = nil) -> Self {
        let hourly = period == .fiveHour
        let perZH = hourly ? "每小时" : "每天"
        let perEN = hourly ? "hour" : "day"
        let span = hourly ? "1 小时" : "24 小时"
        let currentZH = hourly ? "本小时" : "本日"
        let currentEN = hourly ? "Hour" : "Day"
        let baseline = opening ?? first ?? remaining
        let budget = baseline / Double(count)
        func pct(_ n: Double) -> String { n > 0 && n < 0.05 ? "<0.1%" : String(format: "%.1f%%", n) }
        let amount = pct(budget)
        let until = DateFormatter.localizedString(from: end, dateStyle: .short, timeStyle: .short)
        guard let opening else {
            let excess = baseline - budget - remaining
            return Self(excess >= 0.05 ? "\(currentZH)估算多用 \(pct(excess))" : "估算\(perZH)可用 \(amount)",
                        excess >= 0.05 ? "\(currentEN) · Est. \(pct(excess)) over" : "Est. \(amount) per \(perEN)",
                        "缺少期初读数。以实际重置时间为准，按\(span)分段，含当前时段还剩 \(count) 段。白线按本段首次读数 \(pct(baseline)) 估算，均分后约为\(perZH) \(amount)。本段截至 \(until)。",
                        "No opening sample. The line uses the first reading. Splitting \(pct(baseline)) over \(count) periods including this one gives about \(amount) per \(perEN). This period ends at \(until).",
                        target: max(0, baseline - budget) / 100, isWarning: excess >= 0.05)
        }
        let target = max(0, opening - budget)
        let left = max(0, remaining - target)
        let spent = pct(max(0, opening - remaining))
        let reached = left <= 0
        return Self(reached ? "\(currentZH)已达建议量 \(amount)" : "\(currentZH)建议 \(amount) · 还可用 \(pct(left))",
                    reached ? "\(currentEN) target \(amount) reached" : "\(currentEN) plan \(amount) · \(pct(left)) left",
                    "按\(span)分段，本段截至 \(until)。期初 \(pct(opening)) ÷ 剩余 \(count) 段 ≈ \(amount)，本段已用 \(spent)。白线标记用完建议量时的剩余额度，仅供参考。",
                    "This period ends at \(until). Opening \(pct(opening)) ÷ \(count) periods ≈ \(amount). Used \(spent) this \(perEN). The white line marks the target remaining quota, a guide only.",
                    target: target / 100, isWarning: reached)
    }

    fileprivate static func duration(_ seconds: TimeInterval, elapsed: TimeInterval) -> Self {
        let amount: String, unitZH: String, unitEN: String
        switch seconds {
        case ..<60: (amount, unitZH, unitEN) = ("< 1", "分钟", "min")
        case ..<3600: (amount, unitZH, unitEN) = (String(format: "%.0f", seconds / 60), "分钟", "min")
        case ..<86400: (amount, unitZH, unitEN) = (String(format: "%.1f", seconds / 3600), "小时", "h")
        case ..<31_536_000: (amount, unitZH, unitEN) = (String(format: "%.1f", seconds / 86400), "天", "d")
        default: (amount, unitZH, unitEN) = ("365+", "天", "d")
        }
        let hours = String(format: "%.1f", elapsed / 3600)
        return Self("预计可用 \(amount) \(unitZH)", "Est. \(amount) \(unitEN) left",
                    "按本机最近 \(hours) 小时的余额净下降量计算平均消耗，用最新余额除以该速率，再扣除读数后经过的时间。余额回升后重新采样。估算不使用圆环参考上限。",
                    "Latest balance divided by the average net drop over \(hours) hours of local readings, less the time since the reading. An increase restarts sampling. The ring's reference limit is not used.")
    }
}

/// 使用已确认的快照，不查询服务。小时和月预算每组只需要上一段的期末值与本段期初值。
/// 金额型来源没有重置时刻，仅对同一来源、同一币种的实际余额变化估算可用时间。
public final class QuotaForecastStore {
    private static let hour: TimeInterval = 3600
    private static let day = WeeklyQuotaPlan.dayLength
    private static let balanceHistory = 3 * day
    private static let maxEntries = 128

    private struct Reading: Codable, Equatable {
        let at: Date
        let value: Double
        var isValid: Bool { UsageTimestamp.unix(at.timeIntervalSince1970) != nil && value.isFinite && value >= 0 }
    }
    private struct History: Codable, Equatable {
        let source: String
        var latest: Reading
        var reset: Date?
        var opening: Double?
        var first: Double?
        var samples: [Reading] = []
    }
    private let fileURL: URL?
    private var history: [String: History] = [:]

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL, let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size <= 1_048_576, let data = try? Data(contentsOf: fileURL),
           let loaded = try? JSONDecoder().decode([String: History].self, from: data) {
            history = loaded.filter { _, entry in
                guard entry.latest.isValid else { return false }
                if let reset = entry.reset {
                    return UsageTimestamp.unix(reset.timeIntervalSince1970) != nil && reset > entry.latest.at
                        && entry.latest.value <= 100 && (0...100).contains(entry.opening ?? 0) && (entry.latest.value...100).contains(entry.first ?? entry.latest.value) && entry.samples.isEmpty
                }
                return entry.samples.count <= 73 && entry.samples.allSatisfy { $0.isValid && $0.at <= entry.latest.at }
            }
        }
    }

    public func forecasts(for snapshot: QuotaSnapshot, now: Date, mode: ForecastMode = .dynamicDaily) -> QuotaForecasts {
        var result = QuotaForecasts()
        guard snapshot.status.isHealthyConnection, UsageTimestamp.unix(now.timeIntervalSince1970) != nil else { return result }
        let previous = history
        history = history.filter { _, value in
            if let reset = value.reset { return reset > now }
            return now.timeIntervalSince(value.latest.at) <= Self.balanceHistory
        }
        defer {
            if history.count > Self.maxEntries {
                history = Dictionary(uniqueKeysWithValues: history.sorted { $0.value.latest.at > $1.value.latest.at }
                    .prefix(Self.maxEntries).map { ($0.key, $0.value) })
            }
            if history != previous { persist() }
        }

        let signature = ForecastIdentity.source(of: snapshot)
        if let balance = snapshot.apiBalance {
            result.lines[.balance] = ["": balanceLine(balance,
                key: ForecastIdentity.key(snapshot, "", .balance), signature: signature, at: snapshot.updatedAt, now: now)]
        }
        let groups = snapshot.displayGroups
        result.primaryID = groups.first?.id ?? ""
        for group in groups {
            let windows: [(ForecastPeriod, QuotaWindow?)] = [
                (.fiveHour, group.fiveHourWindow), (.weekly, group.weeklyWindow), (.monthly, group.monthlyWindow)
            ]
            for (period, value) in windows {
                guard let window = value else { continue }
                let line = quotaLine(window, period: period, key: ForecastIdentity.key(snapshot, group.id, period), signature: signature,
                                     plan: snapshot.weeklyPlans[group.id], observed: window.recordedAt ?? snapshot.updatedAt,
                                     now: now, mode: mode, result: &result)
                result.lines[period, default: [:]][group.id] = line
            }
        }
        return result
    }

    private func quotaLine(_ window: QuotaWindow, period: ForecastPeriod, key: String, signature: String,
                           plan: WeeklyQuotaPlan?, observed: Date, now: Date, mode: ForecastMode, result: inout QuotaForecasts) -> ForecastLine {
        let remaining = window.remainingPercent
        guard remaining.isFinite, let at = sampleTime(observed, now: now) else { return .stale }
        guard let reset = window.resetsAt else { return .unknownReset(period, full: remaining == 100) }
        guard UsageTimestamp.unix(reset.timeIntervalSince1970) != nil else { return .invalid }
        guard reset > now else { return .expired }
        let hourly = period == .fiveHour
        let step = hourly ? Self.hour : Self.day
        // 账单月长度未知，不从下次重置时间武断地减去 30 天。仅向前数剩余的 24 小时段。
        let maximum = hourly ? 5 * step : (period == .weekly ? 7 * step : 32 * step)
        guard reset.timeIntervalSince(now) <= maximum else { return .invalid }
        func count(at time: Date) -> Int { Int(ceil(reset.timeIntervalSince(time) / step)) }
        let countNow = count(at: now)
        let end = reset.addingTimeInterval(-Double(countNow - 1) * step)
        result.schedule(end)
        if mode == .steadyPace {
            return .steadyPace(period, remaining: remaining, remainingSteps: countNow, end: end)
        }
        guard reset.timeIntervalSince(at) <= maximum else { return .stale }
        let observedCount = count(at: at)
        if period == .weekly {
            if let plan, plan.day == 8 - countNow, abs(plan.dayEndsAt.timeIntervalSince(end)) < 0.001,
               plan.remainingPercent == remaining, observedCount == countNow || plan.isEstimate {
                return .weekly(plan)
            }
            guard observedCount == countNow else { return .stale }
            return .allocation(period, remaining: remaining, opening: nil, count: countNow, end: end)
        }

        let reading = Reading(at: at, value: remaining)
        let old = history[key]
        let sameCycle = old?.reset == reset && old?.source == signature
        let tolerance: TimeInterval = 15 * 60
        let start = end.addingTimeInterval(-step)
        var opening: Double? = hourly && observedCount == 5 ? 100 : nil
        var first = remaining
        var save = true
        if sameCycle, let old {
            guard at >= old.latest.at else { return .stale }
            let prior = old.latest
            let oldCount = count(at: prior.at)
            if remaining <= prior.value {
                if oldCount == observedCount {
                    opening = old.opening
                    first = old.first ?? prior.value
                    // 对相同读数仅在进入段末取样区时再写一次。旧文件的修改时间不会随轮询改变。
                    let close = reset.addingTimeInterval(-Double(observedCount - 1) * step - tolerance)
                    save = prior.value != remaining || (prior.at < close && at >= close)
                } else if observedCount == countNow, oldCount == countNow + 1,
                          start.timeIntervalSince(prior.at) <= tolerance {
                    opening = prior.value
                }
            }
        }
        if save { history[key] = History(source: signature, latest: reading, reset: reset, opening: opening, first: first) }
        guard observedCount == countNow else { return .stale }
        return .allocation(period, remaining: remaining, opening: opening, count: countNow, end: end, first: first)
    }

    private func balanceLine(_ balance: APIBalanceInfo, key: String, signature: String,
                             at observed: Date, now: Date) -> ForecastLine {
        if balance.isUnlimited {
            history[key] = nil
            return ForecastLine("不限额 · 无需估算时长", "Unlimited · No estimate needed",
                "来源标明此额度不限量。", "The source reports an unlimited balance.")
        }
        let amount = balance.totalBalance
        guard amount.isFinite, let at = sampleTime(observed, now: now),
              now.timeIntervalSince(at) <= Self.day else { return .staleBalance }
        let sample = Reading(at: at, value: amount)
        var record = history[key].flatMap { $0.source == signature ? $0 : nil }
            ?? History(source: signature, latest: sample)
        guard at >= record.latest.at else { return .staleBalance }
        if amount == 0 {
            history[key] = nil
            return ForecastLine("余额已用完", "Balance exhausted",
                                "当前可用余额为零，余额恢复后重新采样。", "No balance remains. Sampling restarts once funds are available.")
        }
        if amount > record.latest.value {
            history[key] = History(source: signature, latest: sample, samples: [sample])
            return ForecastLine("余额回升 · 重新采样", "Balance rose · Resampling",
                "充值、退款或账户变化都可能导致余额回升。只用回升后的读数重新估算。",
                "A top-up, refund or account change may have raised the balance. Estimates restart from this reading.")
        }
        // 每小时最多保留一个历史点，另留最新变化以便识别充值。重复刷新同一份 JSON 不会增加样本。
        record.samples.removeAll { at.timeIntervalSince($0.at) > Self.balanceHistory }
        if record.samples.last.map({ at.timeIntervalSince($0.at) >= Self.hour }) ?? true {
            record.samples.append(sample)
            record.latest = sample
        } else if amount != record.latest.value {
            guard at > record.latest.at else { return .staleBalance }
            record.latest = sample
        }
        history[key] = record
        guard let first = record.samples.first, at.timeIntervalSince(first.at) >= Self.hour else {
            return ForecastLine("采样中 · 至少间隔 1 小时", "Sampling · Need 1 h of data",
                "需要两条相隔至少一小时的有效余额记录，等待余额变化后即可估算。",
                "Two balance readings at least one hour apart are required to estimate remaining duration.")
        }
        let drop = first.value - amount
        guard drop > 0 else {
            return ForecastLine("余额未下降 · 暂不估算", "No net spend · No estimate",
                "采样期间没有观察到余额净下降，暂时无法推算可用时间。",
                "There was no measured decline over the sampling period.")
        }
        let elapsed = at.timeIntervalSince(first.at)
        let duration = amount / drop * elapsed
        let left = duration - now.timeIntervalSince(at)
        guard left > 0 else { return .staleBalance }
        return .duration(left, elapsed: elapsed)
    }

    private func sampleTime(_ date: Date, now: Date) -> Date? {
        guard UsageTimestamp.unix(date.timeIntervalSince1970) != nil, date.timeIntervalSince(now) <= 60 else { return nil }
        return min(now, date)
    }

    private func persist() {
        guard let fileURL, let data = try? JSONEncoder().encode(history) else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // 文件不可写时仍可使用当前进程中的记录。
        }
    }
}
