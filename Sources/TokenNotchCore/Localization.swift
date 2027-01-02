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

    /// 按当前界面语言本地化平台或中转站显示名（不修改用户自定义的英文/专有名称）。
    public static func ringDisplayName(_ ring: RingItemConfig, lang: AppLanguage) -> String {
        let raw = ring.displayName
        guard lang == .en else { return raw }
        if raw == "中转站 API" { return "Relay API" }
        if raw.hasPrefix("中转站 ") {
            return "Relay " + raw.dropFirst("中转站 ".count)
        }
        switch raw {
        case "千问": return "Qwen"
        case "豆包": return "Doubao"
        case "火山方舟": return "Volcengine Ark"
        default: return raw
        }
    }

    /// 本地化数据来源标注（`sourceNote`），兼容热切换中英文且不破坏 Core 侧断言。
    public static func sourceNote(_ note: String?, lang: AppLanguage) -> String {
        let raw = note ?? "API"
        guard lang == .en else { return raw }
        switch raw {
        case "agy usage": return "Antigravity official CLI"
        case "API · 余额": return "API · Balance"
        case "API · 账户余额": return "API · Account balance"
        case "API · 账户点数": return "API · Account credits"
        case "API · Key 额度": return "API · Key quota"
        case "API · 令牌额度": return "API · Token quota"
        case "API · 自定义余额": return "API · Custom balance"
        case "API · OpenAI 账单": return "API · OpenAI Billing"
        case "API · 团队预付余额": return "API · Team prepaid balance"
        case "API · New-API 账户": return "API · New-API account"
        case "来自 Codex 本地会话日志": return "Local Codex sessions"
        case "来自 Claude Code 状态行同步": return "Claude Code status line"
        case "来自本地额度同步文件": return "Local quota file"
        case "来自 Gemini CLI 本地会话": return "Local Gemini CLI sessions"
        case "Grok Build 官方 CLI": return "Grok Build CLI"
        case "MiniMax 套餐": return "MiniMax Plan"
        case "百炼 · Coding Plan": return "Bailian · Coding Plan"
        case "百炼 · Token Plan": return "Bailian · Token Plan"
        case "火山方舟 · Coding Plan": return "Volcengine Ark · Coding Plan"
        case "火山方舟 · Agent Plan": return "Volcengine Ark · Agent Plan"
        case "演示预览数据": return "Demo data"
        case "xAI 团队文本 Token": return "xAI team text tokens"
        case "xAI 团队预付余额": return "xAI team prepaid balance"
        case "xAI 预付余额 · 用量数据不可用": return "xAI prepaid balance · Usage unavailable"
        case "xAI 团队预付余额 · 文本 Token": return "xAI team prepaid balance · Text tokens"
        default: break
        }
        if raw.hasPrefix("API · 令牌额度") {
            return "API · Token quota" + raw.dropFirst("API · 令牌额度".count)
        }
        if raw.hasPrefix("API · 账户余额") {
            return "API · Account balance" + raw.dropFirst("API · 账户余额".count)
        }
        if raw.hasPrefix("API · 账户点数") {
            return "API · Account credits" + raw.dropFirst("API · 账户点数".count)
        }
        if raw.hasPrefix("API · Key 额度") {
            return "API · Key quota" + raw.dropFirst("API · Key 额度".count)
        }
        return raw
    }

    /// 本地化各 Provider 返回的断开/错误说明文案，确保切换英文后界面零中文残留。
    public static func statusMessage(_ raw: String, lang: AppLanguage) -> String {
        guard lang == .en else { return raw }
        switch raw {
        // StoredBalanceProvider / API setup
        case "未配置":
            return "Not configured"
        case "请重新保存 API Key":
            return "Please save your API key again."
        case "请在「用量来源」填写 API 地址和 Key", "请在设置中填写 API 地址和 Key":
            return "Enter an API URL and key in Data Sources."
        case "请在「用量来源」填写并保存 API Key", "请先配置 API Key", "未检测到已保存的 API Key":
            return "Enter and save an API key in Data Sources."
        case "请先输入 API Key":
            return "Please enter an API key first."
        case "请填写有效的 API 地址":
            return "Enter a valid API URL."
        case "请填写 API 地址（例如 https://relay.example.com/v1）", "未填写 API 地址（例如 https://relay.example.com/v1）":
            return "Enter an API URL (e.g. https://relay.example.com/v1)."
        case "API 地址格式无效，请检查网址":
            return "Invalid API URL format. Please check the URL."
        case "请先启用 API Key 余额来源":
            return "Enable API Key balance source first."
        case "API Key 格式无效":
            return "Invalid API key format."
        case "已取消":
            return "Cancelled."
        // KeyBalanceProvider & CustomBilling
        case "请检查自定义账单规则":
            return "Check custom billing field rules."
        case "无法查询自定义余额":
            return "Unable to query custom balance."
        case "未自动识别到余额接口，可在「高级」切换格式或配置自定义 JSON 字段":
            return "No compatible balance endpoint detected. Select a format or custom JSON field under Advanced."
        case "密钥无效或没有余额查询权限":
            return "Invalid API key or missing balance permission."
        case "密钥无效或该中转站禁止用此 Key 查余额":
            return "Invalid key or this relay disallows balance checks with this key."
        case "查询频率过高，请稍后重试":
            return "Rate limited. Please retry later."
        case "无法连接中转站，请检查网络或地址":
            return "Unable to connect to relay. Check network or URL."
        case "未找到兼容的 OpenAI 账单接口":
            return "No compatible OpenAI billing endpoint found."
        case "未找到有效余额，请切换格式或配置自定义 JSON 字段":
            return "No valid balance found. Try another format or custom JSON field."
        case "该 OpenRouter Key 未设置消费上限，请改用 Management Key 或为 Key 设置额度上限":
            return "This OpenRouter key has no spend limit. Use a Management Key or set a key credit limit."
        case "请检查密钥、账户区域和余额查询权限":
            return "Check your API key, region, and balance permissions."
        case "未找到官方余额接口":
            return "Official balance endpoint not found."
        case "余额接口返回错误，请检查密钥权限":
            return "Balance API returned an error. Check key permissions."
        case "未找到有效余额数据":
            return "No valid balance data returned."
        case "无法查询余额，请检查网络连接":
            return "Unable to query balance. Check your network connection."
        case "请检查 HTTPS 地址、查询路径、认证方式和密钥格式":
            return "Check the HTTPS URL, path, auth method, and key format."
        case "请检查密钥、认证方式和账单查询权限":
            return "Check the key, auth method, and billing permissions."
        case "已阻止余额接口跳转，请直接填写正确地址":
            return "Redirect blocked. Enter the direct billing endpoint URL."
        case "无法查询余额，请检查网络或账单接口":
            return "Unable to query balance. Check network or endpoint."
        case "接口未返回有效的账单 JSON，请检查地址和权限":
            return "Endpoint did not return valid billing JSON. Check URL and permissions."
        case "未找到有效余额，请检查字段和换算比例":
            return "No valid balance found. Check field path and divisor."
        // Codex / Claude / Antigravity / Gemini / Doubao / Grok / MiniMax
        case "未检测到 ~/.codex/sessions 会话日志，请先使用一次 Codex CLI":
            return "No ~/.codex/sessions logs found. Run Codex CLI once."
        case "尚未找到 Codex 会话记录":
            return "No Codex session logs found yet."
        case "等待 Codex 会话写入当前周期的额度":
            return "Waiting for a Codex session to report current quota."
        case "在「用量来源」配置 Claude Code 状态行，等待会话返回额度":
            return "Configure the Claude Code status line in Data Sources, then run a session."
        case "未检测到 Claude Code 额度同步文件":
            return "No Claude Code quota sync file found."
        case "近 7 天暂无本机会话用量":
            return "No local session usage in the last 7 days."
        case "未找到 agy，请安装并登录 Antigravity CLI":
            return "agy not found. Install and sign in to Antigravity CLI."
        case "agy 查询超时，请检查网络后刷新":
            return "agy timed out. Check network and refresh."
        case "agy 输出异常，请更新 CLI 后重试":
            return "Unexpected agy output. Update CLI and retry."
        case "无法运行 agy，请检查 CLI 安装和权限":
            return "Unable to run agy. Check CLI installation and permissions."
        case "API 密钥登录不提供订阅额度，请在 agy 使用 Google 账号登录":
            return "API key login does not provide subscription quota. Sign in with a Google account in agy."
        case "请在终端运行 agy 完成登录，再刷新额度":
            return "Run agy in Terminal to sign in, then refresh."
        case "此版本不支持 agy usage，请更新 Antigravity CLI":
            return "This version does not support agy usage. Update Antigravity CLI."
        case "agy 暂时无法连接，请检查网络后刷新":
            return "agy could not connect. Check network and refresh."
        case "agy 未返回可用的额度百分比，请核对 agy usage":
            return "agy returned no usable quota percentages. Check agy usage."
        case "agy 查询失败，请在终端检查 agy usage":
            return "agy query failed. Run agy usage in Terminal to inspect."
        case "已在 Gemini CLI 登录/初始化，等待会话产生 Token 记录":
            return "Gemini CLI initialized. Waiting for session token logs."
        case "未检测到 Gemini CLI 本地会话记录":
            return "No local Gemini CLI session logs found."
        case "已找到 Gemini 桌面版；可在官方「设置 → Usage limits」查看额度，TokenNotch 暂未自动读取":
            return "Gemini desktop app found. View quota in Settings → Usage limits; TokenNotch does not read it automatically."
        case "已检测到豆包工作桌面版；可在官方「订阅与额度管理」查看额度，TokenNotch 暂未自动读取":
            return "Doubao desktop app found. Open its official quota page; TokenNotch does not read it automatically."
        case "未检测到豆包桌面版；安装客户端也不会提供火山方舟套餐额度":
            return "Doubao desktop app not found. Installing it does not provide Volcengine Ark plan quota."
        case "未找到 mmx，请安装并登录 MiniMax 官方 CLI":
            return "mmx not found. Install and sign in to MiniMax CLI."
        case "无法查询 MiniMax 套餐，请检查 mmx 登录状态和套餐权限":
            return "Unable to query MiniMax plan. Check mmx sign-in and permissions."
        case "mmx 未返回有效的套餐额度，请检查版本和套餐":
            return "mmx returned no valid plan quota. Check version and plan."
        case "MiniMax 查询超时，请稍后刷新":
            return "MiniMax query timed out. Refresh later."
        case "无法读取 MiniMax CLI 的结果":
            return "Unable to read MiniMax CLI output."
        case "未找到 grok，请安装 Grok Build 2.x CLI 并登录":
            return "grok not found. Install Grok Build 2.x CLI and sign in."
        case "请先在 Grok Build 2.x CLI 登录后刷新":
            return "Sign in with Grok Build 2.x CLI first, then refresh."
        case "当前 grok 版本不支持后台额度查询，请升级到 unified 2.x":
            return "Current grok version does not support quota queries. Upgrade to unified 2.x."
        case "Grok Build 套餐查询失败，请检查 CLI 登录和版本":
            return "Grok Build query failed. Check CLI sign-in and version."
        case "grok 未返回有效的周额度，请检查 unified 2.x CLI":
            return "grok returned no valid weekly quota. Check unified 2.x CLI."
        case "Grok Build 查询超时，请稍后刷新":
            return "Grok Build query timed out. Refresh later."
        case "grok 输出异常，请更新 CLI 后重试":
            return "Unexpected grok output. Update CLI and retry."
        case "无法运行 grok，请检查 CLI 安装和权限":
            return "Unable to run grok. Check CLI installation and permissions."
        case "仅有团队用量，未提供 xAI 预付余额":
            return "Team usage only; xAI prepaid balance not provided."
        case "请选择支持的套餐":
            return "Please select a supported plan."
        default: break
        }
        // 带动态参数的状态文案
        if raw.hasPrefix("余额接口暂时不可用（HTTP ") && raw.hasSuffix("）") {
            let code = raw.dropFirst("余额接口暂时不可用（HTTP ".count).dropLast()
            return "Balance API temporarily unavailable (HTTP \(code))."
        }
        if raw.hasPrefix("未找到 ") && raw.contains("，请安装对应的官方 CLI 后运行 ") {
            let rest = raw.dropFirst("未找到 ".count)
            if let range = rest.range(of: "，请安装对应的官方 CLI 后运行 ") {
                let bin = rest[..<range.lowerBound]
                let login = rest[range.upperBound...]
                return "\(bin) not found. Install the official CLI and run \(login)."
            }
        }
        if raw.hasPrefix("请在终端运行 ") && raw.hasSuffix(" 后刷新") {
            let cmd = raw.dropFirst("请在终端运行 ".count).dropLast(" 后刷新".count)
            return "Run \(cmd) in Terminal, then refresh."
        }
        if raw.hasSuffix(" 查询超时，请检查网络后刷新") {
            let bin = raw.dropLast(" 查询超时，请检查网络后刷新".count)
            return "\(bin) timed out. Check network and refresh."
        }
        if raw.hasSuffix(" 查询失败，请检查登录、权限及 CLI 版本") {
            let bin = raw.dropLast(" 查询失败，请检查登录、权限及 CLI 版本".count)
            return "\(bin) query failed. Check login, permissions, and CLI version."
        }
        if raw.hasPrefix("无法读取 ") && raw.hasSuffix(" 的查询结果，请检查 CLI 安装和权限") {
            let bin = raw.dropFirst("无法读取 ".count).dropLast(" 的查询结果，请检查 CLI 安装和权限".count)
            return "Unable to read \(bin) output. Check CLI installation and permissions."
        }
        if raw.hasSuffix(" 暂不可用，请检查订阅及查询权限") {
            let title = raw.dropLast(" 暂不可用，请检查订阅及查询权限".count)
            return "\(sourceNote(String(title), lang: .en)) unavailable. Check subscription and permissions."
        }
        if raw.hasSuffix(" 暂无有效额度，请核对套餐或稍后刷新") {
            let title = raw.dropLast(" 暂无有效额度，请核对套餐或稍后刷新".count)
            return "No active quota for \(sourceNote(String(title), lang: .en)). Check plan or refresh later."
        }
        return raw
    }
}
