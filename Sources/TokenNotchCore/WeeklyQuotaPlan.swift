import Foundation

/// 百分数统一以整周额度为分母。一天从周重置时刻开始，每隔 24 小时换日。
public struct WeeklyQuotaPlan: Equatable, Sendable {
    public static let dayLength: TimeInterval = 86_400
    public static let weekLength = 7 * dayLength

    public let day: Int
    public let dayEndsAt: Date
    public let openingPercent: Double?
    public let remainingPercent: Double
    public let previousDayUsed: Double?

    public var daysIncludingCurrent: Int { 8 - day }
    public var isEstimate: Bool { openingPercent == nil }
    let estimateStart: Double?
    var hasTodayEstimate: Bool { estimateStart != nil }
    var baseline: Double { openingPercent ?? estimateStart ?? remainingPercent }
    public var allocation: Double { baseline / Double(daysIncludingCurrent) }
    public var usedThisDay: Double? { openingPercent.map { max(0, $0 - remainingPercent) } }
    public var leftInPlan: Double? { usedThisDay.map { max(0, allocation - $0) } }
    public var completedDayAverage: Double? {
        guard day > 1, let openingPercent else { return nil }
        return (100 - openingPercent) / Double(day - 1)
    }
    /// 白线标记本日按计划用完时还应剩下的周额度。缺少日初或本日新读数时，按最近已知基线估算。
    public var targetRemainingFraction: Double? {
        max(0, baseline - allocation) / 100
    }

    fileprivate init(day: Int, dayEndsAt: Date, opening: Double?, remaining: Double, previous: Double?, estimateStart: Double?) {
        self.estimateStart = estimateStart
        self.day = day
        self.dayEndsAt = dayEndsAt
        self.openingPercent = opening
        self.remainingPercent = remaining
        self.previousDayUsed = previous
    }
}

/// 每个圆环的每个模型组只保留本周期、每天最后一次读数。无会话、账号或请求内容。
/// 在刷新结果确认仍为最新一代之后，才从主线程写入。fileURL 为空时仅保留于内存。
public final class WeeklyPlanStore {
    private struct Reading: Codable, Equatable {
        let at: Date
        let remaining: Double
        let first: Double?
    }

    private struct Cycle: Codable, Equatable {
        let reset: Date
        var days: [Int: Reading] = [:]
    }

    private let fileURL: URL?
    private var cycles: [String: Cycle]
    // 允许最长 10 分钟的设置间隔及少量请求耗时。跨夜关机后不把缺失区间归给某一天。
    private static let closeTolerance: TimeInterval = 15 * 60

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let history = try? JSONDecoder().decode([String: Cycle].self, from: data) {
            cycles = history.filter { _, cycle in
                guard UsageTimestamp.unix(cycle.reset.timeIntervalSince1970) != nil else { return false }
                return cycle.days.allSatisfy { day, sample in
                    let age = cycle.reset.timeIntervalSince(sample.at)
                    return (1...7).contains(day) && (0...100).contains(sample.remaining)
                        && (sample.remaining...100).contains(sample.first ?? sample.remaining) && age > 0 && age <= WeeklyQuotaPlan.weekLength
                }
            }
        } else {
            cycles = [:]
        }
    }

    public func plans(for snapshot: QuotaSnapshot, now evaluationDate: Date? = nil) -> [String: WeeklyQuotaPlan] {
        guard snapshot.status.isHealthyConnection else { return [:] }
        // 文件更新时间只说明读数属于哪一天，重读旧文件不能让规划的时钟倒退。
        let now = evaluationDate ?? snapshot.updatedAt
        guard UsageTimestamp.unix(now.timeIntervalSince1970) != nil else { return [:] }
        let count = cycles.count
        cycles = cycles.filter { $0.value.reset > now }
        var changed = cycles.count != count
        var plans: [String: WeeklyQuotaPlan] = [:]
        for group in snapshot.displayGroups {
            guard let window = group.weeklyWindow, let reset = window.resetsAt,
                  UsageTimestamp.unix(reset.timeIntervalSince1970) != nil, window.remainingPercent.isFinite else { continue }
            let start = reset.addingTimeInterval(-WeeklyQuotaPlan.weekLength)
            guard start <= now, now < reset else { continue }
            let timestamp = window.recordedAt ?? snapshot.updatedAt
            guard UsageTimestamp.unix(timestamp.timeIntervalSince1970) != nil,
                  timestamp.timeIntervalSince(now) <= 60 else { continue }
            let observed = min(timestamp, now)
            guard observed >= start else { continue }
            let dayLength = WeeklyQuotaPlan.dayLength
            let day = min(7, 1 + Int(now.timeIntervalSince(start) / dayLength))
            let dayEnd = start.addingTimeInterval(Double(day) * dayLength)
            let observedDay = min(7, 1 + Int(observed.timeIntervalSince(start) / dayLength))
            let observedEnd = start.addingTimeInterval(Double(observedDay) * dayLength)
            let current = window.remainingPercent
            let kind = snapshot.config.kind
            // 本机订阅保留既有历史。其他来源的旧键无法辨别文件或地址，重新采集本周期读数。
            let key = kind.hasLocalHistory
                ? "\(kind.rawValue)/\(snapshot.id)/\(group.id)"
                : ForecastIdentity.key(snapshot, group.id, .weekly) + ForecastIdentity.source(of: snapshot)
            // 重置时间变化即换周期。余额回升可能来自账号切换或额度校正，放弃原有基线。
            var cycle = cycles[key] ?? Cycle(reset: reset)
            if cycle.reset != reset {
                cycle = Cycle(reset: reset)
            } else if let latest = cycle.days.values.max(by: { $0.at < $1.at }) {
                guard observed >= latest.at else { continue }
                if latest.remaining + 0.0001 < current { cycle = Cycle(reset: reset) }
            }

            // 重读旧的本地日志不能替代临近日界的新读数，来源时间决定读数属于哪一天。
            let previousReading = cycle.days[observedDay]
            let nowNearEnd = observedEnd.timeIntervalSince(observed) <= Self.closeTolerance
            let savedNearEnd = previousReading.map { observedEnd.timeIntervalSince($0.at) <= Self.closeTolerance } ?? false
            if previousReading?.remaining != current || (nowNearEnd && !savedNearEnd) {
                cycle.days[observedDay] = Reading(at: observed, remaining: current, first: previousReading?.first ?? previousReading?.remaining ?? current)
                cycles[key] = cycle
                changed = true
            }

            func closing(_ day: Int) -> Double? {
                if day == 0 { return 100 }
                guard let value = cycle.days[day], (0...100).contains(value.remaining) else { return nil }
                let gap = start.addingTimeInterval(Double(day) * dayLength).timeIntervalSince(value.at)
                guard gap >= 0, gap <= Self.closeTolerance else { return nil }
                return value.remaining
            }

            let opening = observedDay == day ? closing(day - 1) : nil
            let previous = day > 1 ? closing(day - 2).flatMap { prior in
                opening.map { max(0, prior - $0) }
            } : nil
            plans[group.id] = WeeklyQuotaPlan(day: day, dayEndsAt: dayEnd, opening: opening,
                                              remaining: current, previous: previous,
                                              estimateStart: observedDay == day ? (cycle.days[day]?.first ?? current) : nil)

        }
        if changed, let fileURL {
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(cycles).write(to: fileURL, options: .atomic)
            } catch {
                // 只读环境仍使用内存内的本周期读数。
            }
        }
        return plans
    }
}
