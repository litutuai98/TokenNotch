import Foundation

/// 屏幕停靠边缘
public enum EdgePosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case top
    case left
    case right
    case bottom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .top: return "顶部（刘海）"
        case .left: return "左边缘"
        case .right: return "右边缘"
        case .bottom: return "底部边缘"
        }
    }

    public var isHorizontal: Bool {
        self == .top || self == .bottom
    }
}

/// 静息隐藏模式
public enum IdleStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case completelyHidden
    case thinIndicatorBar

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .completelyHidden: return "彻底隐身（碰边/移至刘海展开）"
        case .thinIndicatorBar: return "极细提示线（2–3px 边缘指示条）"
        }
    }
}

/// 双环内外圈映射方向
public enum RingMapping: String, Codable, CaseIterable, Identifiable, Sendable {
    case outerWeeklyInnerFiveHour
    case outerFiveHourInnerWeekly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .outerWeeklyInnerFiveHour: return "外圈：周额度  /  内圈：5小时额度"
        case .outerFiveHourInnerWeekly: return "外圈：5小时额度  /  内圈：周额度"
        }
    }

    public var outerShortLabel: String {
        switch self {
        case .outerWeeklyInnerFiveHour: return "周"
        case .outerFiveHourInnerWeekly: return "5h"
        }
    }

    public var innerShortLabel: String {
        switch self {
        case .outerWeeklyInnerFiveHour: return "5h"
        case .outerFiveHourInnerWeekly: return "周"
        }
    }
}

/// 内建服务与用户添加的自定义数据源。
public enum ProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case antigravity
    case gemini
    case deepseek
    case grok, grokBuild, minimax, qwen, doubao, doubaoDesktop, kimi, openRouter
    case relayAPI

    /// 旧平台仍可解码，但不再出现在圆环和后台查询中。
    public var isAvailableInTokenNotch: Bool {
        switch self {
        case .claude, .codex, .antigravity, .deepseek, .openRouter, .relayAPI: return true
        default: return false
        }
    }

    public var id: String { rawValue }

    public var defaultName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        case .grok: return "Grok"
        case .grokBuild: return "Grok Build"
        case .minimax: return "MiniMax"
        case .qwen: return "千问"
        case .doubao: return "火山方舟"
        case .doubaoDesktop: return "豆包"
        case .kimi: return "Kimi"
        case .openRouter: return "OpenRouter"
        case .relayAPI: return "中转站 API"
        }
    }

    public var shortBadge: String {
        switch self {
        case .claude: return "CL"
        case .codex: return "CX"
        case .antigravity: return "AG"
        case .gemini: return "GM"
        case .deepseek: return "DS"
        case .grok: return "G"
        case .grokBuild: return "GB"
        case .minimax: return "M"
        case .qwen: return "Q"
        case .doubao: return "舟"
        case .doubaoDesktop: return "豆"
        case .kimi: return "K"
        case .openRouter: return "OR"
        case .relayAPI: return "API"
        }
    }

    public var symbolName: String {
        switch self {
        case .claude: return "sparkles"
        case .codex: return "terminal"
        case .antigravity: return "paperplane"
        case .gemini: return "diamond"
        case .deepseek: return "waveform.path.ecg"
        case .grok: return "g.circle"
        case .grokBuild: return "g.circle"
        case .minimax: return "waveform"
        case .qwen: return "q.circle"
        case .doubao: return "cloud.fill"
        case .doubaoDesktop: return "bubble.left"
        case .kimi: return "k.circle"
        case .openRouter: return "arrow.triangle.branch"
        case .relayAPI: return "network"
        }
    }

    public var isSubscription: Bool {
        switch self {
        case .claude, .codex, .antigravity, .gemini, .grokBuild, .minimax, .qwen, .doubao, .doubaoDesktop:
            return true
        case .deepseek, .relayAPI, .grok, .kimi, .openRouter:
            return false
        }
    }

    public var usesRelayAddress: Bool { supportsBalanceKey }
    public var supportsBalanceKey: Bool { self != .antigravity && self != .doubaoDesktop && self != .grokBuild }
    public var supportsSessionMode: Bool { self == .codex || self == .claude || self == .gemini }
    public var hasLocalHistory: Bool { self == .codex || self == .claude || self == .antigravity || self == .gemini }
    public var hasPlanCLI: Bool { self == .grokBuild || self == .minimax || self == .qwen || self == .doubao }
}

public enum UsageSource: String, Codable, CaseIterable, Sendable {
    case officialCLI
    case apiKey
}

/// 第三方中转站协议预设
public enum RelayProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case newAPI
    case openAIStandard
    case openRouter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .newAPI: return "New-API / One-API"
        case .openAIStandard: return "OpenAI 兼容账单接口"
        case .openRouter: return "OpenRouter"
        }
    }
}

/// 单个圆环配置项（可开关、可排序、可自定义名称与 API 端点）
public enum SessionMode: String, Codable, Sendable {
    case automatic, subscription, thirdParty
}

public struct RingItemConfig: Codable, Identifiable, Equatable, Sendable {
    public var sessionMode: SessionMode = .automatic
    public var dailyTokenBudget: Int64?
    public var id: String
    public var kind: ProviderKind
    public var customName: String?
    public var isEnabled: Bool
    /// Antigravity 主环使用的模型组。未选择或该组不可用时优先显示 Gemini。
    public var antigravityGroupID: String?
    public var planID: String?
    public var usageSource: UsageSource?

    // API 余额查询配置（密钥单独持久化在 ~/Library/Application Support/TokenNotch/api_keys.json）
    public var keyRevision: String?
    public var keyEndpoint: String?
    public var keyRegion: String?
    public var keyProtocol: String?
    public var billingName: String?
    public var keyTeamID: String?
    /// 可选：部分 New-API / One-API 站点查 `/api/user/self` 所需的 `New-Api-User`
    public var keyUserID: String?
    public var customBilling: CustomBilling?

    public mutating func clearKeyBinding() {
        keyRevision = nil
        keyEndpoint = nil
        keyRegion = nil
        keyProtocol = nil
        billingName = nil
        keyTeamID = nil
        keyUserID = nil
        customBilling = nil
    }

    public mutating func sanitizeKeyBinding() {
        referenceBudget = referenceBudget.isFinite && referenceBudget > 0 ? referenceBudget : 100
        quotaPerUnit = quotaPerUnit.isFinite && quotaPerUnit >= 1 ? quotaPerUnit : 500_000
        guard kind.supportsBalanceKey else {
            clearKeyBinding()
            return
        }
        if let rawEndpoint = keyEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines), !rawEndpoint.isEmpty {
            keyEndpoint = KeyBalanceProvider.normalizedEndpointString(rawEndpoint)
        } else {
            keyEndpoint = nil
        }
        if kind != .grok { keyTeamID = nil }
        if kind != .kimi { keyRegion = nil }
        if let region = keyRegion, !["cn", "global"].contains(region) { keyRegion = nil }
        let allowedProtocols: Set<String> = [
            "detect", "newAPI", "userSelf", "openAIBilling", "creditGrants",
            "sub2api", "siliconFlow", "openRouter", "deepseek", "kimi", "custom"
        ]
        if let proto = keyProtocol {
            if proto == "auto" || !allowedProtocols.contains(proto) {
                keyProtocol = "detect"
            }
        }
        if let team = keyTeamID?.trimmingCharacters(in: .whitespacesAndNewlines), !team.isEmpty {
            keyTeamID = UUID(uuidString: team) != nil ? team : nil
        } else {
            keyTeamID = nil
        }
        if let uid = keyUserID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !uid.isEmpty,
           uid.utf8.count <= 128,
           uid.utf8.allSatisfy({ (33...126).contains($0) }) {
            keyUserID = uid
        } else {
            keyUserID = nil
        }
        if keyProtocol == "custom" {
            if customBilling?.isValid != true {
                customBilling = nil
                if keyRevision != nil { keyRevision = nil }
            }
        } else {
            customBilling = nil
        }
        if let version = keyRevision, UUID(uuidString: version) == nil {
            keyRevision = nil
        }
    }

    public var planCode: String {
        if kind == .qwen && planID == "token-plan" { return "token-plan" }
        if kind == .doubao && planID == "agent-plan" { return "agent-plan" }
        return "coding-plan"
    }

    public var allowedSources: [UsageSource] {
        var sources: [UsageSource] = []
        if kind.supportsSessionMode || kind.hasPlanCLI { sources.append(.officialCLI) }
        // 套餐类平台的新配置直接使用官方 CLI。已有第三方配置仍可切回并管理，
        // 新的中转站接入统一放在独立「中转站 API」圆环。
        let legacyPlanKey = kind.hasPlanCLI && (usageSource == .apiKey || keyRevision != nil)
        if kind.supportsBalanceKey && (!kind.hasPlanCLI || legacyPlanKey) { sources.append(.apiKey) }
        return sources
    }

    public var activeSource: UsageSource {
        if kind.supportsSessionMode { return sessionMode == .thirdParty ? .apiKey : .officialCLI }
        if let usageSource, allowedSources.contains(usageSource) { return usageSource }
        if kind.hasPlanCLI { return .officialCLI }
        if kind.supportsBalanceKey { return .apiKey }
        return .officialCLI
    }
    /// API 型圆环用于换算圆环比例的参考上限金额（例如 ¥100 或 $20）
    public var referenceBudget: Double
    /// 用户主动指定的满环总额（留空则自动按本轮充值峰值计算；填写后优先按此值画圆环）
    public var customTotalBudget: Double?
    /// 货币符号（¥ 或 $）
    public var currencySymbol: String
    /// 中转站协议类型
    public var relayProtocol: RelayProtocol?
    /// New-API 每 1 美元对应的 quota 数值（默认 500000）
    public var quotaPerUnit: Double

    public var displayName: String {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customName
        }
        return kind.defaultName
    }

    public init(
        id: String,
        kind: ProviderKind,
        customName: String? = nil,
        isEnabled: Bool = true,
        referenceBudget: Double = 100,
        customTotalBudget: Double? = nil,
        currencySymbol: String = "¥",
        relayProtocol: RelayProtocol? = nil,
        quotaPerUnit: Double = 500_000,
        antigravityGroupID: String? = nil,
        planID: String? = nil,
        usageSource: UsageSource? = nil
    ) {
        self.id = id
        self.kind = kind
        self.customName = customName
        self.isEnabled = isEnabled
        self.antigravityGroupID = antigravityGroupID
        self.planID = planID
        self.usageSource = usageSource
        self.referenceBudget = referenceBudget.isFinite && referenceBudget > 0 ? referenceBudget : 100
        self.customTotalBudget = customTotalBudget.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.currencySymbol = currencySymbol
        self.relayProtocol = relayProtocol
        self.quotaPerUnit = quotaPerUnit.isFinite && quotaPerUnit >= 1 ? quotaPerUnit : 500_000
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, customName, isEnabled, referenceBudget, customTotalBudget
        case currencySymbol, relayProtocol, quotaPerUnit, antigravityGroupID
        case planID, usageSource, sessionMode, dailyTokenBudget
        case keyRevision, keyEndpoint, keyRegion, keyProtocol, keyTeamID, keyUserID, customBilling, billingName
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case usageSource, relayProtocol, keyProtocol
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(ProviderKind.self, forKey: .kind)
        customName = try? c.decodeIfPresent(String.self, forKey: .customName)
        isEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
        antigravityGroupID = try? c.decodeIfPresent(String.self, forKey: .antigravityGroupID)
        sessionMode = (try? c.decode(SessionMode.self, forKey: .sessionMode)) ?? .automatic
        if !kind.supportsSessionMode, let limit = try? c.decode(Int64.self, forKey: .dailyTokenBudget), limit > 0 { dailyTokenBudget = limit }
        planID = try? c.decodeIfPresent(String.self, forKey: .planID)
        if let rawSource = try? legacy.decodeIfPresent(String.self, forKey: .usageSource) {
            if let parsed = UsageSource(rawValue: rawSource) {
                usageSource = parsed
            } else if ["readOnlyAPI", "localFile", "ccSwitch", "manualBudget"].contains(rawSource) {
                if kind.supportsSessionMode && (rawSource == "readOnlyAPI" || rawSource == "localFile") {
                    usageSource = .officialCLI
                } else if kind.hasPlanCLI {
                    usageSource = .officialCLI
                } else {
                    usageSource = .apiKey
                }
            }
        }
        let decodedBudget = (try? c.decodeIfPresent(Double.self, forKey: .referenceBudget)) ?? 100
        referenceBudget = decodedBudget.isFinite && decodedBudget > 0 ? decodedBudget : 100
        if let custom = try? c.decodeIfPresent(Double.self, forKey: .customTotalBudget), custom.isFinite, custom > 0 {
            customTotalBudget = custom
        }
        currencySymbol = (try? c.decodeIfPresent(String.self, forKey: .currencySymbol)) ?? "¥"
        if let rawRelay = try? legacy.decodeIfPresent(String.self, forKey: .relayProtocol) {
            if let parsed = RelayProtocol(rawValue: rawRelay) {
                relayProtocol = parsed
            } else if rawRelay == "manualBudget" {
                relayProtocol = .newAPI
            }
        }
        let decodedQuota = (try? c.decodeIfPresent(Double.self, forKey: .quotaPerUnit)) ?? 500_000
        quotaPerUnit = decodedQuota.isFinite && decodedQuota >= 1 ? decodedQuota : 500_000
        keyRevision = try? c.decode(String.self, forKey: .keyRevision)
        keyEndpoint = try? c.decode(String.self, forKey: .keyEndpoint)
        keyRegion = try? c.decode(String.self, forKey: .keyRegion)
        let rawKeyProto = try? legacy.decodeIfPresent(String.self, forKey: .keyProtocol)
        keyProtocol = rawKeyProto == "script" ? "detect" : rawKeyProto
        keyTeamID = try? c.decode(String.self, forKey: .keyTeamID)
        keyUserID = try? c.decode(String.self, forKey: .keyUserID)
        billingName = try? c.decode(String.self, forKey: .billingName)
        customBilling = try? c.decode(CustomBilling.self, forKey: .customBilling)
        sanitizeKeyBinding()
    }
}

/// 顶部停靠对齐位置（刘海屏默认靠刘海左侧齐平顶边，避免被 37pt 物理刘海顶高）
public enum TopAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case notchLeft
    case center
    case notchRight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .notchLeft: return "刘海左侧（齐平顶边，最矮）"
        case .center: return "顶部居中"
        case .notchRight: return "刘海右侧"
        }
    }
}

/// 面板视觉表面风格
public enum SurfaceStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case liquidGlass
    case obsidianDark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .liquidGlass: return "液态玻璃（半透明磨砂折射）"
        case .obsidianDark: return "纯黑曜石（实色深暗）"
        }
    }
}

public enum RingPalette: String, Codable, CaseIterable, Sendable {
    case lagoon, iris, sunset, silver
}

public enum QuotaDisplay: String, Codable, CaseIterable, Sendable {
    case remaining, used

    public func fraction(_ remaining: Double) -> Double {
        self == .remaining ? remaining : 1 - remaining
    }

    public func percent(_ remaining: Double) -> Int {
        let left = Int((remaining * 100).rounded())
        return self == .remaining ? left : 100 - left
    }
}

/// 展示方向和告警判断彼此独立。金额型圆环始终按余额显示。
public struct RingAppearance: Codable, Equatable, Sendable {
    public var palette: RingPalette = .sunset
    public var display: QuotaDisplay = .remaining
    public var showsValue = true
    public var alertBelow = 20

    public init() {}

    public func isLow(_ remaining: Double) -> Bool {
        alertBelow > 0 && remaining + 1e-12 < Double(min(alertBelow, 100)) / 100
    }

    /// 接近阈值时避免把低于 20% 的实际余额四舍五入成红色的 “20%”。
    public func formattedPercent(_ remaining: Double, mode: QuotaDisplay? = nil) -> String {
        let mode = mode ?? display
        let rounded = QuotaDisplay.remaining.percent(remaining)
        if isLow(remaining), rounded == alertBelow {
            return mode == .remaining ? "<\(alertBelow)%" : ">\(100 - alertBelow)%"
        }
        return "\(mode.percent(remaining))%"
    }

    public func displayMode(for kind: ProviderKind) -> QuotaDisplay {
        kind.isSubscription ? display : .remaining
    }

    enum CodingKeys: String, CodingKey { case palette, display, showsValue, alertBelow }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        palette = (try? c.decode(RingPalette.self, forKey: .palette)) ?? .sunset
        display = (try? c.decode(QuotaDisplay.self, forKey: .display)) ?? .remaining
        showsValue = (try? c.decode(Bool.self, forKey: .showsValue)) ?? true
        alertBelow = min(100, max(0, (try? c.decode(Int.self, forKey: .alertBelow)) ?? 20))
    }
}

/// 额度预测算法模式
public enum ForecastMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 动态日预算：剩余额度 ÷ 剩余天数（或小时），白线标记本日/本小时建议用完的位置
    case dynamicDaily
    /// 固定匀速线：按周期固定匀速（周 1/7、5h 1/5）对照剩余时间，白线标记匀速位置并显示预留 / 透支
    case steadyPace

    public var id: String { rawValue }
}

/// 超额提醒提示音（使用 macOS 原生系统音效，零外部资源依赖）
public enum AlertSound: String, Codable, CaseIterable, Identifiable, Sendable {
    case glass = "Glass"
    case pop = "Pop"
    case ping = "Ping"
    case funk = "Funk"
    case silent = "Silent"

    public var id: String { rawValue }
}

/// 应用全局设置（极简，前向兼容 Codable）
public struct AppSettings: Codable, Equatable, Sendable {
    public var edgePosition: EdgePosition
    public var topAlignment: TopAlignment
    public var dockFraction: Double?
    public var dockScreenID: UInt32?
    public var lockPosition: Bool
    public var idleStyle: IdleStyle
    public var surfaceStyle: SurfaceStyle
    public var ringMapping: RingMapping
    public var ringAppearance: RingAppearance
    public var panel: PanelPreferences
    public var rings: [RingItemConfig]
    public var refreshIntervalSeconds: Int
    public var effectiveRefreshSeconds: Int { max(30, refreshIntervalSeconds) }
    public var demoModeEnabled: Bool
    public var enableUsagePrediction: Bool
    public var forecastMode: ForecastMode
    public var enableOverQuotaAlert: Bool
    public var alertSound: AlertSound
    public var language: AppLanguage

    public init(
        edgePosition: EdgePosition = .top,
        topAlignment: TopAlignment = .notchLeft,
        idleStyle: IdleStyle = .thinIndicatorBar,
        dockFraction: Double? = nil,
        dockScreenID: UInt32? = nil,
        lockPosition: Bool = false,
        surfaceStyle: SurfaceStyle = .liquidGlass,
        ringMapping: RingMapping = .outerWeeklyInnerFiveHour,
        ringAppearance: RingAppearance = RingAppearance(),
        panel: PanelPreferences = PanelPreferences(),
        rings: [RingItemConfig] = AppSettings.defaultRings,
        refreshIntervalSeconds: Int = 60,
        demoModeEnabled: Bool = false,
        enableUsagePrediction: Bool = true,
        forecastMode: ForecastMode = .steadyPace,
        enableOverQuotaAlert: Bool = true,
        alertSound: AlertSound = .glass,
        language: AppLanguage = .zhHans
    ) {
        self.edgePosition = edgePosition
        self.topAlignment = topAlignment
        self.dockFraction = dockFraction.map { min(1, max(0, $0)) }
        self.dockScreenID = dockScreenID
        self.lockPosition = lockPosition
        self.idleStyle = idleStyle
        self.surfaceStyle = surfaceStyle
        self.ringMapping = ringMapping
        self.ringAppearance = ringAppearance
        self.panel = panel
        self.rings = rings
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.demoModeEnabled = demoModeEnabled
        self.enableUsagePrediction = enableUsagePrediction
        self.forecastMode = forecastMode
        self.enableOverQuotaAlert = enableOverQuotaAlert
        self.alertSound = alertSound
        self.language = language
    }

    enum CodingKeys: String, CodingKey {
        case edgePosition, topAlignment, idleStyle, surfaceStyle, ringMapping, ringAppearance, panel, rings
        case dockFraction, dockScreenID, lockPosition
        case refreshIntervalSeconds, demoModeEnabled, enableUsagePrediction, forecastMode
        case enableOverQuotaAlert, alertSound, language
    }

    private struct AnyDecodable: Decodable {
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { return }
            if (try? container.decode(Bool.self)) != nil { return }
            if (try? container.decode(Int64.self)) != nil { return }
            if (try? container.decode(Double.self)) != nil { return }
            if (try? container.decode(String.self)) != nil { return }
            if (try? container.decode([AnyDecodable].self)) != nil { return }
            if (try? container.decode([String: AnyDecodable].self)) != nil { return }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        edgePosition = (try? c.decodeIfPresent(EdgePosition.self, forKey: .edgePosition)) ?? .top
        topAlignment = (try? c.decodeIfPresent(TopAlignment.self, forKey: .topAlignment)) ?? .notchLeft
        idleStyle = (try? c.decodeIfPresent(IdleStyle.self, forKey: .idleStyle)) ?? .thinIndicatorBar
        dockFraction = (try? c.decodeIfPresent(Double.self, forKey: .dockFraction)).flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        dockScreenID = try? c.decodeIfPresent(UInt32.self, forKey: .dockScreenID)
        lockPosition = (try? c.decodeIfPresent(Bool.self, forKey: .lockPosition)) ?? false
        surfaceStyle = (try? c.decodeIfPresent(SurfaceStyle.self, forKey: .surfaceStyle)) ?? .liquidGlass
        ringMapping = (try? c.decodeIfPresent(RingMapping.self, forKey: .ringMapping)) ?? .outerWeeklyInnerFiveHour
        ringAppearance = (try? c.decodeIfPresent(RingAppearance.self, forKey: .ringAppearance)) ?? RingAppearance()
        panel = (try? c.decodeIfPresent(PanelPreferences.self, forKey: .panel)) ?? PanelPreferences()
        if c.contains(.rings), var ringsArray = try? c.nestedUnkeyedContainer(forKey: .rings) {
            var decodedRings: [RingItemConfig] = []
            while !ringsArray.isAtEnd {
                if let ring = try? ringsArray.decode(RingItemConfig.self) {
                    decodedRings.append(ring)
                } else if (try? ringsArray.decode(AnyDecodable.self)) == nil {
                    break
                }
            }
            rings = decodedRings
        } else {
            rings = AppSettings.defaultRings
        }
        // 旧平台只用于解码兼容；它们从可用列表和后台刷新中退出。
        rings.removeAll { !$0.kind.isAvailableInTokenNotch }
        let validIDs = Set(rings.map(\.id))
        panel.pinnedIDs.removeAll { !validIDs.contains($0) }
        // 保留现有顺序和中转站实例，仅补齐缺失的可选入口。
        for item in Self.optionalRings where !rings.contains(where: { $0.kind == item.kind }) {
            rings.append(item)
        }
        refreshIntervalSeconds = (try? c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds)) ?? 60
        demoModeEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .demoModeEnabled)) ?? false
        enableUsagePrediction = (try? c.decodeIfPresent(Bool.self, forKey: .enableUsagePrediction)) ?? true
        forecastMode = (try? c.decodeIfPresent(ForecastMode.self, forKey: .forecastMode)) ?? .steadyPace
        enableOverQuotaAlert = (try? c.decodeIfPresent(Bool.self, forKey: .enableOverQuotaAlert)) ?? true
        alertSound = (try? c.decodeIfPresent(AlertSound.self, forKey: .alertSound)) ?? .glass
        language = (try? c.decodeIfPresent(AppLanguage.self, forKey: .language)) ?? .zhHans
    }

    public static var optionalRings: [RingItemConfig] {
        [
            RingItemConfig(id: "deepseek", kind: .deepseek, isEnabled: false,
                           referenceBudget: 100, currencySymbol: "¥"),
            RingItemConfig(id: "openRouter", kind: .openRouter, isEnabled: false,
                           referenceBudget: 20, currencySymbol: "$"),
            RingItemConfig(id: "relay-default", kind: .relayAPI, isEnabled: false,
                           referenceBudget: 20, currencySymbol: "$", usageSource: .apiKey)
        ]
    }

    public static var additionalRings: [RingItemConfig] { optionalRings }

    public static var defaultRings: [RingItemConfig] {
        [
            RingItemConfig(id: "claude", kind: .claude, isEnabled: true),
            RingItemConfig(id: "codex", kind: .codex, isEnabled: true),
            RingItemConfig(id: "antigravity", kind: .antigravity, isEnabled: true),
        ] + optionalRings
    }
}

/// 单个时间窗口额度（5 小时 / 周 / 月）
public struct QuotaWindow: Equatable, Sendable {
    public let remainingPercent: Double
    public let resetsAt: Date?
    public let label: String
    /// 本地来源实际写入读数的时间，区别于应用再次刷新界面的时间。
    public let recordedAt: Date?

    public init(remainingPercent: Double, resetsAt: Date? = nil, label: String, recordedAt: Date? = nil) {
        let safePercent = remainingPercent.isFinite ? remainingPercent : 0
        self.remainingPercent = min(max(safePercent, 0), 100)
        self.resetsAt = resetsAt
        self.label = label
        self.recordedAt = recordedAt
    }

    public var progressFraction: Double {
        remainingPercent / 100.0
    }

    /// 兼容旧调用方的线性速率计算。每周规划使用 WeeklyPlanStore，不按小时外推。
    public func project(windowDuration: TimeInterval, now: Date = Date()) -> QuotaProjection? {
        guard let resetsAt, windowDuration > 0 else { return nil }
        let remainingTime = resetsAt.timeIntervalSince(now)
        guard remainingTime > 0 else { return nil }

        let clampedRemainingTime = min(remainingTime, windowDuration)
        let timeRemainingPercent = (clampedRemainingTime / windowDuration) * 100.0
        let elapsed = windowDuration - clampedRemainingTime
        let paceDelta = remainingPercent - timeRemainingPercent

        // 周期刚开始时（5h 窗口不足 5 分钟 / 周窗口不足 30 分钟）跳过节奏提示，避免噪声
        let minElapsed: TimeInterval = windowDuration <= 6 * 3600 ? 300 : 1800
        guard elapsed >= minElapsed else { return nil }

        let usedPercent = max(0, 100.0 - remainingPercent)
        if remainingPercent <= 0.01 {
            return QuotaProjection(
                paceDeltaPercent: paceDelta,
                projectedRemainingAtReset: 0,
                willExhaustBeforeReset: true,
                secondsUntilExhaustion: 0
            )
        }
        if usedPercent <= 0.01 {
            return QuotaProjection(
                paceDeltaPercent: paceDelta,
                projectedRemainingAtReset: 100,
                willExhaustBeforeReset: false,
                secondsUntilExhaustion: nil
            )
        }

        let burnRatePerSecond = usedPercent / elapsed
        let projectedTotalUsed = burnRatePerSecond * windowDuration

        if projectedTotalUsed > 100.0 {
            let secondsLeft = remainingPercent / burnRatePerSecond
            return QuotaProjection(
                paceDeltaPercent: paceDelta,
                projectedRemainingAtReset: 0,
                willExhaustBeforeReset: true,
                secondsUntilExhaustion: secondsLeft
            )
        } else {
            let projectedRem = max(0, 100.0 - projectedTotalUsed)
            return QuotaProjection(
                paceDeltaPercent: paceDelta,
                projectedRemainingAtReset: projectedRem,
                willExhaustBeforeReset: false,
                secondsUntilExhaustion: nil
            )
        }
    }
}

/// 额度节奏与消耗预测结果
public struct QuotaProjection: Equatable, Sendable {
    /// 剩余额度与剩余时间的差值，单位为百分点。
    public let paceDeltaPercent: Double
    /// 到重置时刻预计剩余的百分比（0...100）
    public let projectedRemainingAtReset: Double
    /// 按当前消耗速率，是否会在重置前提前用完
    public let willExhaustBeforeReset: Bool
    /// 若会提前用完，预计还能撑多久（秒）
    public let secondsUntilExhaustion: TimeInterval?

    public init(
        paceDeltaPercent: Double,
        projectedRemainingAtReset: Double,
        willExhaustBeforeReset: Bool,
        secondsUntilExhaustion: TimeInterval?
    ) {
        self.paceDeltaPercent = paceDeltaPercent
        self.projectedRemainingAtReset = min(max(projectedRemainingAtReset, 0), 100)
        self.willExhaustBeforeReset = willExhaustBeforeReset
        self.secondsUntilExhaustion = secondsUntilExhaustion
    }

    public var isOverdraft: Bool {
        paceDeltaPercent < -0.05
    }

    public var inlinePaceTag: String {
        L10n.paceTag(for: self, lang: .zhHans)
    }
}

/// API 余额数据
public struct APIBalanceInfo: Equatable, Sendable {
    public let currency: String
    public let currencySymbol: String
    public let totalBalance: Double
    public let grantedBalance: Double?
    public let toppedUpBalance: Double?
    public let usedAmount: Double?
    public let totalGranted: Double?
    public let referenceBudget: Double
    public let isUnlimited: Bool
    public let usesCustomTotal: Bool
    public let isAutoPeakTotal: Bool

    public init(
        currency: String,
        currencySymbol: String,
        totalBalance: Double,
        grantedBalance: Double? = nil,
        toppedUpBalance: Double? = nil,
        usedAmount: Double? = nil,
        totalGranted: Double? = nil,
        referenceBudget: Double,
        isUnlimited: Bool = false,
        usesCustomTotal: Bool = false,
        isAutoPeakTotal: Bool = false
    ) {
        self.currency = currency
        self.currencySymbol = currencySymbol
        let safeBalance = totalBalance.isFinite ? totalBalance : 0
        let safeBudget = referenceBudget.isFinite ? referenceBudget : 100
        self.totalBalance = max(safeBalance, 0)
        self.grantedBalance = grantedBalance.flatMap { $0.isFinite ? $0 : nil }
        self.toppedUpBalance = toppedUpBalance.flatMap { $0.isFinite ? $0 : nil }
        self.usedAmount = usedAmount.flatMap { $0.isFinite ? $0 : nil }
        self.totalGranted = totalGranted.flatMap { $0.isFinite ? $0 : nil }
        self.referenceBudget = max(safeBudget, 0.01)
        self.isUnlimited = isUnlimited
        self.usesCustomTotal = usesCustomTotal
        self.isAutoPeakTotal = isAutoPeakTotal
    }

    public func applyingBudget(customTotal: Double?, autoPeak: Double?) -> APIBalanceInfo {
        if let custom = customTotal, custom.isFinite, custom > 0 {
            return APIBalanceInfo(
                currency: currency,
                currencySymbol: currencySymbol,
                totalBalance: totalBalance,
                grantedBalance: grantedBalance,
                toppedUpBalance: toppedUpBalance,
                usedAmount: usedAmount,
                totalGranted: totalGranted,
                referenceBudget: custom,
                isUnlimited: isUnlimited,
                usesCustomTotal: true,
                isAutoPeakTotal: false
            )
        }
        if let peak = autoPeak, peak.isFinite, peak > 0 {
            return APIBalanceInfo(
                currency: currency,
                currencySymbol: currencySymbol,
                totalBalance: totalBalance,
                grantedBalance: grantedBalance,
                toppedUpBalance: toppedUpBalance,
                usedAmount: usedAmount,
                totalGranted: totalGranted,
                referenceBudget: peak,
                isUnlimited: isUnlimited,
                usesCustomTotal: false,
                isAutoPeakTotal: true
            )
        }
        return self
    }

    /// 实际用于圆环进度条的分母金额
    public var effectiveTotal: Double {
        if usesCustomTotal || isAutoPeakTotal {
            return referenceBudget
        }
        if let totalGranted, totalGranted > 0 {
            return totalGranted
        }
        return referenceBudget
    }

    public var progressFraction: Double {
        if isUnlimited { return 1.0 }
        return min(max(totalBalance / max(effectiveTotal, 0.01), 0), 1)
    }

    public var formattedTotal: String {
        Self.formatAmount(effectiveTotal, symbol: currencySymbol)
    }

    public static func formatAmount(_ amount: Double, symbol: String) -> String {
        if amount >= 1_000_000 {
            return String(format: "%@%.1fM", symbol, amount / 1_000_000)
        } else if amount >= 10_000 {
            return String(format: "%@%.1fk", symbol, amount / 1_000)
        } else if amount >= 1000 {
            return String(format: "%@%.0f", symbol, amount)
        } else if amount >= 100 {
            return String(format: "%@%.1f", symbol, amount)
        } else {
            return String(format: "%@%.2f", symbol, amount)
        }
    }

    public var formattedBalance: String {
        formattedBalance(language: .zhHans)
    }

    public func formattedBalance(language: AppLanguage) -> String {
        if isUnlimited {
            return L10n.t("无限", "Unlimited", lang: language)
        }
        return Self.formatAmount(totalBalance, symbol: currencySymbol)
    }
}

/// 连接状态
public enum QuotaStatus: Equatable, Sendable {
    case loading
    case connected
    case disconnected(reason: String)
    case error(message: String)

    public var isHealthyConnection: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// 多模型分组额度（如 Antigravity 的 Gemini 模型组 / Claude 和 GPT 模型组）
public struct QuotaGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let fiveHourWindow: QuotaWindow?
    public let weeklyWindow: QuotaWindow?
    public let monthlyWindow: QuotaWindow?

    public init(
        id: String,
        title: String,
        fiveHourWindow: QuotaWindow? = nil,
        weeklyWindow: QuotaWindow? = nil,
        monthlyWindow: QuotaWindow? = nil
    ) {
        self.id = id
        self.title = title
        self.fiveHourWindow = fiveHourWindow
        self.weeklyWindow = weeklyWindow
        self.monthlyWindow = monthlyWindow
    }
}

/// 单个圆环的实时快照
public struct QuotaSnapshot: Identifiable, Equatable, Sendable {
    public let id: String
    public let config: RingItemConfig
    public let status: QuotaStatus
    public let fiveHourWindow: QuotaWindow?
    public let weeklyWindow: QuotaWindow?
    public let monthlyWindow: QuotaWindow?
    public let groups: [QuotaGroup]
    public let apiBalance: APIBalanceInfo?
    public var weeklyTokens: WeeklyTokenSummary?
    public let updatedAt: Date
    public let sourceNote: String?
    /// 以分组 ID 查询当期规划。切换主组只影响显示顺序。
    public var weeklyPlans: [String: WeeklyQuotaPlan] = [:]
    /// 与原始读数同时更新，按组和窗口精确匹配。只用于展示。
    public var forecasts = QuotaForecasts()

    public init(
        id: String,
        config: RingItemConfig,
        status: QuotaStatus,
        fiveHourWindow: QuotaWindow? = nil,
        weeklyWindow: QuotaWindow? = nil,
        monthlyWindow: QuotaWindow? = nil,
        groups: [QuotaGroup] = [],
        apiBalance: APIBalanceInfo? = nil,
        weeklyTokens: WeeklyTokenSummary? = nil,
        updatedAt: Date = Date(),
        sourceNote: String? = nil
    ) {
        self.id = id
        self.config = config
        self.status = status
        // 主组排在详情卡第一位，两个周期始终来自同一组，单周期也不借用其他组的数据。
        if config.kind == .antigravity, !groups.isEmpty {
            var ordered = groups
            let index = config.antigravityGroupID.flatMap { id in groups.firstIndex { $0.id == id } }
                ?? groups.firstIndex { $0.id == "ag-gemini" } ?? 0
            let primary = ordered.remove(at: index)
            ordered.insert(primary, at: 0)
            self.groups = ordered
            self.fiveHourWindow = primary.fiveHourWindow
            self.weeklyWindow = primary.weeklyWindow
            self.monthlyWindow = primary.monthlyWindow
        } else {
            self.groups = groups
            self.fiveHourWindow = fiveHourWindow
            self.weeklyWindow = weeklyWindow
            self.monthlyWindow = monthlyWindow
        }
        self.apiBalance = apiBalance
        self.weeklyTokens = weeklyTokens
        self.updatedAt = updatedAt
        self.sourceNote = sourceNote
    }

    /// 供展开详情卡渲染的标准化分组列表（若无显式分组，则将主 5h/周额度自动包装为单组）
    public var displayGroups: [QuotaGroup] {
        if !groups.isEmpty {
            return groups
        }
        if fiveHourWindow != nil || weeklyWindow != nil || monthlyWindow != nil {
            return [
                QuotaGroup(
                    id: "\(id)-default",
                    title: "",
                    fiveHourWindow: fiveHourWindow,
                    weeklyWindow: weeklyWindow,
                    monthlyWindow: monthlyWindow
                )
            ]
        }
        return []
    }

    public var isLocalUsage: Bool {
        config.kind.supportsSessionMode && status.isHealthyConnection && displayGroups.isEmpty &&
            apiBalance == nil && weeklyTokens != nil
    }

    public var dailyRemaining: Double? {
        guard isLocalUsage, let budget = config.dailyTokenBudget, budget > 0, let weeklyTokens else { return nil }
        return max(0, 1 - Double(weeklyTokens.todayTokens) / Double(budget))
    }

    public static func localUsage(_ config: RingItemConfig, tokens: WeeklyTokenSummary?, at date: Date, sourceNote: String? = nil) -> Self {
        Self(id: config.id, config: config,
             status: tokens == nil ? .disconnected(reason: "近 7 天暂无本机会话用量") : .connected,
             weeklyTokens: tokens, updatedAt: date, sourceNote: sourceNote)
    }

    public func ringVisual(mapping: RingMapping) -> RingVisualSpec {
        guard status.isHealthyConnection else {
            return RingVisualSpec(
                mode: .offline,
                outerFraction: 0,
                innerFraction: nil,
                outerLabel: nil,
                innerLabel: nil,
                compactValueText: "—"
            )
        }

        if isLocalUsage, let weeklyTokens {
            return RingVisualSpec(mode: dailyRemaining == nil ? .activity : .single,
                                  outerFraction: dailyRemaining ?? 1, innerFraction: nil,
                                  outerLabel: "今日 Token", innerLabel: nil,
                                  compactValueText: WeeklyTokenSummary.formatTokenCount(weeklyTokens.todayTokens))
        }

        if let balance = apiBalance {
            return RingVisualSpec(
                mode: .single,
                outerFraction: balance.progressFraction,
                innerFraction: nil,
                outerLabel: "余额",
                innerLabel: nil,
                compactValueText: balance.formattedBalance
            )
        }

        if let weekly = weeklyWindow, let fiveHour = fiveHourWindow {
            switch mapping {
            case .outerWeeklyInnerFiveHour:
                return RingVisualSpec(
                    mode: .dual,
                    outerFraction: weekly.progressFraction,
                    innerFraction: fiveHour.progressFraction,
                    outerLabel: "周额度",
                    innerLabel: "5小时",
                    compactValueText: "\(Int(weekly.remainingPercent.rounded()))% · \(Int(fiveHour.remainingPercent.rounded()))%"
                )
            case .outerFiveHourInnerWeekly:
                return RingVisualSpec(
                    mode: .dual,
                    outerFraction: fiveHour.progressFraction,
                    innerFraction: weekly.progressFraction,
                    outerLabel: "5小时",
                    innerLabel: "周额度",
                    compactValueText: "\(Int(fiveHour.remainingPercent.rounded()))% · \(Int(weekly.remainingPercent.rounded()))%"
                )
            }
        }

        if let onlyWindow = fiveHourWindow ?? weeklyWindow ?? monthlyWindow {
            return RingVisualSpec(
                mode: .single,
                outerFraction: onlyWindow.progressFraction,
                innerFraction: nil,
                outerLabel: onlyWindow.label,
                innerLabel: nil,
                compactValueText: "\(Int(onlyWindow.remainingPercent.rounded()))%"
            )
        }

        return RingVisualSpec(
            mode: .offline,
            outerFraction: 0,
            innerFraction: nil,
            outerLabel: nil,
            innerLabel: nil,
            compactValueText: "—"
        )
    }

    public var lowestRemainingFraction: Double? {
        guard status.isHealthyConnection else { return nil }
        if isLocalUsage { return dailyRemaining }
        if let apiBalance {
            return apiBalance.progressFraction
        }
        let values = [fiveHourWindow?.progressFraction, weeklyWindow?.progressFraction, monthlyWindow?.progressFraction].compactMap { $0 }
        return values.min()
    }
}

public enum RingDisplayMode: Equatable, Sendable {
    case dual
    case activity
    case single
    case offline
}

public struct RingVisualSpec: Equatable, Sendable {
    public let mode: RingDisplayMode
    public let outerFraction: Double
    public let innerFraction: Double?
    public let outerLabel: String?
    public let innerLabel: String?
    public let compactValueText: String
}

/// 格式化倒计时与重置时间（中文）
public enum QuotaDateFormatter {
    public static func resetDescription(for date: Date?, now: Date = Date()) -> String {
        guard let date, let seconds = UsageTimestamp.seconds(date, from: now) else { return "重置时间未知" }
        if seconds <= 0 {
            return "即将重置"
        }
        let totalMinutes = seconds / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60

        if days >= 1 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm"
            return "\(formatter.string(from: date)) 重置"
        } else if hours >= 1 {
            return "\(hours)小时\(minutes)分后重置"
        } else {
            return "\(max(minutes, 1))分钟后重置"
        }
    }
}
