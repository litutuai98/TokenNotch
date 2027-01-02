import Foundation

/// 应用界面语言
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

/// 轻量双语文本辅助（中 / 英即时热切换，无需重启应用）
public enum L10n {
    public static func t(_ zh: String, _ en: String, lang: AppLanguage) -> String {
        lang == .en ? en : zh
    }

    public static func edgeName(_ edge: EdgePosition, lang: AppLanguage) -> String {
        switch edge {
        case .top: return t("顶部", "Top", lang: lang)
        case .left: return t("左侧", "Left", lang: lang)
        case .right: return t("右侧", "Right", lang: lang)
        case .bottom: return t("底部", "Bottom", lang: lang)
        }
    }

    public static func topAlignmentName(_ align: TopAlignment, lang: AppLanguage) -> String {
        switch align {
        case .notchLeft: return t("刘海左侧", "Left of Notch", lang: lang)
        case .center: return t("顶部居中", "Center", lang: lang)
        case .notchRight: return t("刘海右侧", "Right of Notch", lang: lang)
        }
    }

    public static func idleStyleName(_ style: IdleStyle, lang: AppLanguage) -> String {
        switch style {
        case .completelyHidden: return t("彻底隐身", "Fully Hidden", lang: lang)
        case .thinIndicatorBar: return t("极细提示线", "Thin Indicator", lang: lang)
        }
    }

    public static func surfaceStyleName(_ style: SurfaceStyle, lang: AppLanguage) -> String {
        switch style {
        case .liquidGlass: return t("液态玻璃", "Liquid Glass", lang: lang)
        case .obsidianDark: return t("纯黑曜石", "Obsidian Dark", lang: lang)
        }
    }

    public static func ringMappingName(_ mapping: RingMapping, lang: AppLanguage) -> String {
        switch mapping {
        case .outerWeeklyInnerFiveHour:
            return t("外圈：周额度  /  内圈：5小时", "Outer: Weekly  /  Inner: 5-Hour", lang: lang)
        case .outerFiveHourInnerWeekly:
            return t("外圈：5小时  /  内圈：周额度", "Outer: 5-Hour  /  Inner: Weekly", lang: lang)
        }
    }

    public static func resetDescription(for date: Date?, lang: AppLanguage, now: Date = Date()) -> String {
        guard let seconds = UsageTimestamp.seconds(date, from: now) else { return t("重置时间未知", "Reset unknown", lang: lang) }
        if seconds <= 0 {
            return t("即将重置", "Resetting soon", lang: lang)
        }
        let totalMinutes = seconds / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60

        if lang == .en {
            if days >= 1 {
                return "Resets in \(days)d \(hours)h"
            } else if hours >= 1 {
                return "Resets in \(hours)h \(minutes)m"
            } else {
                return "Resets in \(max(minutes, 1))m"
            }
        } else {
            if days >= 1 {
                return "\(days) 天 \(hours) 小时后重置"
            } else if hours >= 1 {
                return "\(hours) 小时 \(minutes) 分钟后重置"
            } else {
                return "\(max(minutes, 1)) 分钟后重置"
            }
        }
    }

    public static func paceTag(for projection: QuotaProjection, lang: AppLanguage) -> String {
        let delta = projection.paceDeltaPercent
        if abs(delta) < 0.05 { return t("与匀速一致", "On pace", lang: lang) }
        let amount = String(format: "%.1f", abs(delta))
        return delta < 0
            ? t("比匀速多用 \(amount) 个百分点", "\(amount) pp above pace", lang: lang)
            : t("比匀速少用 \(amount) 个百分点", "\(amount) pp below pace", lang: lang)
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    public static func weeklyPlanLine(_ plan: WeeklyQuotaPlan, lang: AppLanguage) -> String {
        let day = t("第 \(plan.day) 天", "Day \(plan.day)", lang: lang)
        let budget = percent(plan.allocation)
        guard let left = plan.leftInPlan else {
            if let target = plan.targetRemainingFraction {
                let excess = target * 100 - plan.remainingPercent
                if excess >= 0.05 {
                    return t("\(day) · 估算多用 \(percent(excess))", "\(day) · Est. \(percent(excess)) over", lang:lang)
                }
            }
            return t("\(day) · 估算日均 \(budget)", "\(day) · Est. \(budget) per day", lang: lang)
        }
        if let used = plan.usedThisDay, used >= plan.allocation - 0.05 {
            let excess = used - plan.allocation
            if excess >= 0.05 {
                return t("\(day) · 计划 \(budget) · 多用 \(percent(excess))",
                         "\(day) · Plan \(budget) · \(percent(excess)) above plan", lang: lang)
            }
            return t("\(day) · 已达日计划 \(budget)", "\(day) · Daily target of \(budget) reached", lang: lang)
        }
        let remaining = percent(left)
        return t("\(day) · 建议 \(budget) · 计划内剩 \(remaining)",
                 "\(day) · Plan \(budget) · \(remaining) left", lang: lang)
    }

    public static func weeklyPlanHelp(_ plan: WeeklyQuotaPlan, lang: AppLanguage) -> String {
        let end = DateFormatter.localizedString(from: plan.dayEndsAt, dateStyle: .short, timeStyle: .short)
        let count = plan.daysIncludingCurrent
        let budget = percent(plan.allocation)
        let start = percent(plan.baseline)
        guard let used = plan.usedThisDay else {
            if !plan.hasTodayEstimate {
                return t("本日尚无新读数，白线暂按最近一次已知剩余 \(start) 估算。按含今天在内的 \(count) 天均分，约为每天 \(budget)，本日产生新用量后会自动更新。",
                         "No reading today yet. The line estimates from the last known balance of \(start). Splitting across \(count) days including today gives about \(budget) per day.", lang: lang)
            }
            return t("缺少这一天开始时的额度记录。白线按本日首次读数估算。将剩余 \(start) 按含今天在内的 \(count) 天均分，约为每天 \(budget)。",
                     "No opening reading. The line uses the first reading today. Splitting \(start) across \(count) days including today gives about \(budget) per day.", lang: lang)
        }
        var lines = [t("每 24 小时为一天，本日截至 \(end)。", "Each day lasts 24 hours. This one ends at \(end).", lang: lang)]
        if let previous = plan.previousDayUsed {
            lines.append(t("上一天用了 \(percent(previous))。", "Previous day used \(percent(previous)).", lang: lang))
        }
        if plan.day > 2, let average = plan.completedDayAverage {
            lines.append(t("本周期前 \(plan.day - 1) 天平均每天用 \(percent(average))。",
                           "Average use over the first \(plan.day - 1) days was \(percent(average)) per day.", lang: lang))
        }
        lines.append(t("日初剩余 \(start) ÷ \(count) 天 ≈ \(budget)/天，本日已用 \(percent(used))。",
                       "\(start) at the start of the day ÷ \(count) days ≈ \(budget) per day. Used \(percent(used)) today.", lang: lang))
        lines.append(t("白线标记本日计划用完的位置。计划仅供参考，所有比例均按整周额度计算。",
                       "The white line marks the daily target. All percentages refer to the full weekly quota. This is a guide.", lang: lang))
        return lines.joined(separator: "\n")
    }
}
