import SwiftUI
import TokenNotchCore

private func connectionMessage(_ result: QuotaSnapshot, _ language: AppLanguage) -> String {
    switch result.status {
    case .connected:
        let bal = result.apiBalance?.formattedBalance(language: language) ?? ""
        let note = L10n.sourceNote(result.sourceNote, lang: language)
        return L10n.t("连接成功", "Connected", lang: language) + " · \(note) \(bal)"
    case .error(let reason), .disconnected(let reason):
        return L10n.statusMessage(reason, lang: language)
    case .loading:
        return "…"
    }
}

/// 极简内联 API 地址 + API Key 配置卡片（无弹窗、无钥匙串密码、支持自动识别与纯 Swift 预设格式）。
struct BalanceKeyControls: View {
    let ring: RingItemConfig
    @ObservedObject var viewModel: AppViewModel

    @State private var endpoint: String
    @State private var apiKey: String
    @State private var showKey = false
    @State private var proto: String
    @State private var relayName: String
    @State private var kimiRegion: String
    @State private var grokTeamID: String
    @State private var userID: String
    @State private var billing: CustomBilling
    @State private var scaleText: String
    @State private var discoveredFields: [String] = []
    @State private var currencySymbol: String
    @State private var customTotalText: String
    @State private var quotaPerUnit: Double
    @State private var showAdvanced = false
    @State private var statusMessage = ""
    @State private var statusIsSuccess = false
    @State private var busyTask: Task<Void, Never>?
    @State private var busyTaskID: UUID?
    @State private var lastSyncedRevision: String?

    init(ring: RingItemConfig, viewModel: AppViewModel) {
        self.ring = ring
        self.viewModel = viewModel
        _endpoint = State(initialValue: ring.keyEndpoint ?? "")
        _apiKey = State(initialValue: (try? BalanceKeychain.read(for: ring)) ?? "")
        _proto = State(initialValue: ring.keyProtocol ?? "detect")
        _relayName = State(initialValue: ring.kind == .relayAPI ? (ring.customName ?? "") : (ring.billingName ?? ""))
        _kimiRegion = State(initialValue: ring.keyRegion ?? "cn")
        _grokTeamID = State(initialValue: ring.keyTeamID ?? "")
        _userID = State(initialValue: ring.keyUserID ?? "")
        let rule = ring.customBilling ?? CustomBilling()
        _billing = State(initialValue: rule)
        _scaleText = State(initialValue: Self.formatScale(rule.divisor))
        _currencySymbol = State(initialValue: ring.currencySymbol)
        if let custom = ring.customTotalBudget, custom.isFinite, custom > 0 {
            _customTotalText = State(initialValue: Self.formatEditableAmount(custom))
        } else {
            _customTotalText = State(initialValue: "")
        }
        _quotaPerUnit = State(initialValue: ring.quotaPerUnit)
        _lastSyncedRevision = State(initialValue: ring.keyRevision)
    }

    private static func formatScale(_ value: Double) -> String {
        let safe = value.isFinite && value > 0 ? value : 1
        return String(safe).replacingOccurrences(of: "\\.0$", with: "", options: .regularExpression)
    }

    private static func formatEditableAmount(_ value: Double) -> String {
        if value.rounded() == value {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
    }

    private var parsedCustomTotal: Double? {
        let cleaned = customTotalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let v = Double(cleaned), v.isFinite, v > 0 else { return nil }
        return v
    }

    private var currentLiveBalance: APIBalanceInfo? {
        viewModel.snapshots.first(where: { $0.id == ring.id })?.apiBalance
    }

    private var lang: AppLanguage { viewModel.settings.language }
    private func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang: lang) }
    private var hasSavedKey: Bool { BalanceKeychain.hasKey(for: ring.id) }
    private var blocked: Bool { viewModel.settings.demoModeEnabled || viewModel.settings.panel.recordingMode }

    private var endpointPlaceholder: String {
        switch ring.kind {
        case .deepseek:
            return t("留空查 DeepSeek 官方，或填中转站地址（如 https://relay.example.com/v1）", "Blank for DeepSeek official, or relay URL (e.g. https://relay.example.com/v1)")
        case .openRouter:
            return t("留空查 OpenRouter 官方，或填中转站地址", "Blank for OpenRouter official, or relay URL")
        case .kimi:
            return t("留空查 Moonshot 官方，或填中转站地址", "Blank for Moonshot official, or relay URL")
        default:
            return t("https://relay.example.com/v1 或完整余额查询地址", "https://relay.example.com/v1 or full balance URL")
        }
    }

    private func makeDraftConfig(preserveEmptyCustomField: Bool) -> RingItemConfig {
        var config = ring
        if config.kind.supportsSessionMode {
            config.sessionMode = .thirdParty
        } else {
            config.usageSource = .apiKey
        }
        let cleanEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        config.keyEndpoint = cleanEndpoint.isEmpty ? nil : cleanEndpoint
        config.keyProtocol = proto
        if config.kind == .kimi { config.keyRegion = kimiRegion }
        if config.kind == .grok {
            let cleanTeam = grokTeamID.trimmingCharacters(in: .whitespacesAndNewlines)
            config.keyTeamID = cleanTeam.isEmpty ? nil : cleanTeam
        }
        let cleanUID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        config.keyUserID = cleanUID.isEmpty ? nil : cleanUID
        let cleanName = relayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.kind == .relayAPI && !cleanName.isEmpty {
            config.customName = cleanName
        } else if config.kind.supportsSessionMode {
            config.billingName = cleanName.isEmpty ? nil : cleanName
        }
        if proto == "custom" {
            var rule = billing
            rule.path = rule.path.trimmingCharacters(in: .whitespacesAndNewlines)
            rule.field = rule.field.trimmingCharacters(in: .whitespacesAndNewlines)
            rule.usedField = rule.usedField.trimmingCharacters(in: .whitespacesAndNewlines)
            rule.totalField = rule.totalField.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsedDivisor = Double(scaleText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1
            rule.divisor = parsedDivisor.isFinite && parsedDivisor > 0 ? parsedDivisor : 1
            config.customBilling = rule
        } else {
            config.customBilling = nil
        }
        config.currencySymbol = currencySymbol
        config.customTotalBudget = parsedCustomTotal
        if let custom = parsedCustomTotal {
            config.referenceBudget = custom
        }
        config.quotaPerUnit = quotaPerUnit.isFinite && quotaPerUnit >= 1 ? quotaPerUnit : 500_000
        let savedCustom = config.customBilling
        config.sanitizeKeyBinding()
        if preserveEmptyCustomField {
            config.customBilling = savedCustom
        }
        return config
    }

    private var draftConfig: RingItemConfig {
        makeDraftConfig(preserveEmptyCustomField: false)
    }

    private var discoveryConfig: RingItemConfig {
        makeDraftConfig(preserveEmptyCustomField: true)
    }

    private var canSubmit: Bool {
        guard !blocked, busyTask == nil else { return false }
        let hasKey = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasSavedKey
        guard hasKey else { return false }
        return KeyBalanceProvider.endpoint(for: draftConfig) != nil
    }

    private var canDiscover: Bool {
        guard !blocked, busyTask == nil else { return false }
        let hasKey = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasSavedKey
        guard hasKey else { return false }
        return KeyBalanceProvider.endpoint(for: discoveryConfig) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 0. 中转站显示名称（独立中转站直接置顶展示，便于多中转站区分和重命名）
            if ring.kind == .relayAPI {
                HStack(spacing: 8) {
                    Text(t("显示名称", "Name"))
                        .frame(width: 58, alignment: .leading)
                        .foregroundColor(.white.opacity(0.72))
                    TextField(t("例如：主力中转 / 备用 API", "e.g. Primary Relay / Backup API"), text: $relayName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            let trimmed = relayName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                viewModel.renameRelay(id: ring.id, name: trimmed)
                            }
                        }
                }
            }

            // 1. API 地址
            HStack(spacing: 8) {
                Text(t("API 地址", "API URL"))
                    .frame(width: 58, alignment: .leading)
                    .foregroundColor(.white.opacity(0.72))
                TextField(endpointPlaceholder, text: $endpoint)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
            }

            // 2. API Key
            HStack(spacing: 8) {
                Text("API Key")
                    .frame(width: 58, alignment: .leading)
                    .foregroundColor(.white.opacity(0.72))
                Group {
                    if showKey {
                        TextField(keyPlaceholder, text: $apiKey)
                    } else {
                        SecureField(keyPlaceholder, text: $apiKey)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .disableAutocorrection(true)

                Button {
                    showKey.toggle()
                } label: {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.60))
                }
                .buttonStyle(.plain)
                .help(showKey ? t("隐藏 Key", "Hide key") : t("显示 Key", "Show key"))
            }

            // 3. 满环总额（留空自动按充值峰值；支持一键以当前余额为满环）
            HStack(spacing: 8) {
                Text(t("满环总额", "Ring Total"))
                    .frame(width: 58, alignment: .leading)
                    .foregroundColor(.white.opacity(0.72))
                Picker("", selection: $currencySymbol) {
                    Text("¥").tag("¥")
                    Text("$").tag("$")
                }
                .labelsHidden()
                .frame(width: 50)
                TextField(t("留空自动（按充值峰值）", "Auto (recharge peak)"), text: $customTotalText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 148)
                    .onSubmit {
                        viewModel.updateCustomTotalBudget(id: ring.id, total: parsedCustomTotal)
                    }
                if let live = currentLiveBalance, !live.isUnlimited, live.totalBalance > 0 {
                    Button(t("按当前余额", "Use Current")) {
                        let rounded = (live.totalBalance * 100).rounded() / 100
                        customTotalText = Self.formatEditableAmount(rounded)
                        currencySymbol = live.currencySymbol
                        viewModel.updateCustomTotalBudget(id: ring.id, total: rounded)
                    }
                    .controlSize(.small)
                    .help(t("把当前余额 \(live.formattedBalance) 设为 100% 满环", "Set current balance \(live.formattedBalance(language: lang)) as 100% full ring"))
                }
                if !customTotalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(t("自动", "Auto")) {
                        customTotalText = ""
                        viewModel.updateCustomTotalBudget(id: ring.id, total: nil)
                    }
                    .controlSize(.small)
                    .help(t("恢复自动按充值峰值计算满环", "Revert to automatic recharge peak"))
                }
            }
            .controlSize(.small)

            // 4. 操作按钮行
            HStack(spacing: 8) {
                Button(t("测试连接", "Test")) {
                    runTest()
                }
                .disabled(!canSubmit)

                Button(t("保存并刷新", "Save & Refresh")) {
                    saveConfig()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)

                if hasSavedKey || ring.keyRevision != nil {
                    Button(t("清除", "Clear"), role: .destructive) {
                        clearSaved()
                    }
                    .disabled(busyTask != nil)
                }

                Spacer(minLength: 4)

                if hasSavedKey {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.mint)
                        Text(t("已本地保存", "Saved locally"))
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
            }
            .controlSize(.small)

            // 5. 即时反馈信息
            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(statusIsSuccess ? Color.mint : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 6. 高级选项（纯 Swift 预设格式、自定义固定字段与 New-API 换算）
            DisclosureGroup(
                t("高级：中转站格式 / 自定义字段 / 额度换算", "Advanced: Relay format / Custom fields / Quota unit"),
                isExpanded: $showAdvanced
            ) {
                advancedSection
                    .padding(.top, 8)
            }
            .font(.system(size: 11))
            .foregroundColor(.white.opacity(0.65))
        }
        .font(.system(size: 11.5))
        .onChange(of: ring) { newRing in
            syncFromRing(newRing)
        }
        .onDisappear {
            busyTask?.cancel()
            busyTask = nil
            busyTaskID = nil
        }
    }

    private var keyPlaceholder: String {
        t("粘贴 API Key（sk-...）", "Paste API key (sk-...)")
    }

    @ViewBuilder
    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 第三方会话标注名称（中转站自身已在顶部展示显示名称）
            if ring.kind.supportsSessionMode {
                HStack(spacing: 8) {
                    Text(t("显示名称", "Label"))
                        .frame(width: 58, alignment: .leading)
                    TextField(t("选填（如 主力中转 / 公司 API）", "Optional label"), text: $relayName)
                        .textFieldStyle(.roundedBorder)
                }
                .controlSize(.small)
            }

            // 协议选择（纯 Swift 预设与自定义固定字段）
            HStack(spacing: 8) {
                Text(t("余额格式", "Format"))
                    .frame(width: 58, alignment: .leading)
                Picker("", selection: $proto) {
                    Text(t("自动识别（推荐）", "Auto-detect (Recommended)")).tag("detect")
                    Text("New-API / One-API (/api/usage/token)").tag("newAPI")
                    Text("New-API / One-API (/api/user/self)").tag("userSelf")
                    Text("OpenAI Billing (Subscription)").tag("openAIBilling")
                    Text("OpenAI Credit Grants").tag("creditGrants")
                    Text("Sub2API (/v1/usage)").tag("sub2api")
                    Text("SiliconFlow (/v1/user/info)").tag("siliconFlow")
                    Text("OpenRouter").tag("openRouter")
                    Text("DeepSeek").tag("deepseek")
                    Text("Kimi / Moonshot").tag("kimi")
                    Text(t("自定义 JSON 字段", "Custom JSON Field")).tag("custom")
                }
                .labelsHidden()
                .frame(maxWidth: 250)
            }
            .controlSize(.small)

            // 可选 User ID（供需要 New-Api-User 请求头的 New-API / One-API 站点使用）
            HStack(spacing: 8) {
                Text("User ID")
                    .frame(width: 58, alignment: .leading)
                TextField(t("选填，仅部分 New-API 查 /api/user/self 时需要（New-Api-User）", "Optional, only for New-API /api/user/self (New-Api-User)"), text: $userID)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
            }
            .controlSize(.small)

            // Kimi 官方地区 / Grok 官方 Team ID（留空 URL 查官方时使用）
            if ring.kind == .kimi && endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 8) {
                    Text(t("官方地区", "Region"))
                        .frame(width: 58, alignment: .leading)
                    Picker("", selection: $kimiRegion) {
                        Text(t("中国 (moonshot.cn)", "China (moonshot.cn)")).tag("cn")
                        Text(t("国际 (moonshot.ai)", "Global (moonshot.ai)")).tag("global")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                .controlSize(.small)
            }

            if ring.kind == .grok && endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 8) {
                    Text("Team ID")
                        .frame(width: 58, alignment: .leading)
                    TextField(t("仅查 xAI 官方预付余额时需要（UUID）", "UUID required only for official xAI billing"), text: $grokTeamID)
                        .textFieldStyle(.roundedBorder)
                        .disableAutocorrection(true)
                }
                .controlSize(.small)
            }

            // 自定义 JSON 字段配置
            if proto == "custom" {
                customBillingControls
            }

            // New-API 每单位额度换算
            if ["detect", "auto", "newAPI", "userSelf"].contains(proto) {
                HStack(spacing: 8) {
                    Text(t("额度换算", "Quota/unit"))
                        .frame(width: 58, alignment: .leading)
                    TextField("500000", value: $quotaPerUnit, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Text(t("New-API 每 1 单位金额对应的 quota 数值（默认 500000）", "New-API quota units per 1 currency unit (default 500000)"))
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.50))
                }
                .controlSize(.small)
            }
        }
        .foregroundColor(.white.opacity(0.75))
    }

    @ViewBuilder
    private var customBillingControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(t("查询路径", "Path")).frame(width: 58, alignment: .leading)
                TextField("/api/user/balance", text: $billing.path)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
            }
            HStack(spacing: 8) {
                Text(t("请求认证", "Request")).frame(width: 58, alignment: .leading)
                Picker("", selection: $billing.method) {
                    Text("GET").tag("GET")
                    Text("POST").tag("POST")
                }.labelsHidden().frame(width: 72)
                Picker("", selection: $billing.auth) {
                    Text("Bearer").tag("bearer")
                    Text("X-API-Key").tag("x-api-key")
                }.labelsHidden().frame(width: 96)
                Button(t("自动发现字段", "Discover")) {
                    discoverCustomFields()
                }
                .disabled(!canDiscover)
                if !discoveredFields.isEmpty {
                    Menu(t("选字段", "Pick")) {
                        ForEach(discoveredFields, id: \.self) { f in
                            Button(f) { billing.field = f }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Text(t("余额字段", "Balance")).frame(width: 58, alignment: .leading)
                TextField("data.balance", text: $billing.field)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                Picker("", selection: $billing.unit) {
                    Text("¥").tag("¥")
                    Text("$").tag("$")
                    Text(t("积分", "Pts")).tag("积分")
                }.labelsHidden().frame(width: 66)
                Text("÷")
                TextField("1", text: $scaleText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
            }
            HStack(spacing: 8) {
                Text(t("已用字段", "Used")).frame(width: 58, alignment: .leading)
                TextField(t("data.used（选填）", "data.used (optional)"), text: $billing.usedField)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                if !discoveredFields.isEmpty {
                    Menu(t("选已用", "Pick")) {
                        ForEach(discoveredFields, id: \.self) { f in
                            Button(f) { billing.usedField = f }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Text(t("总额字段", "Total")).frame(width: 58, alignment: .leading)
                TextField(t("data.total（选填）", "data.total (optional)"), text: $billing.totalField)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                if !discoveredFields.isEmpty {
                    Menu(t("选总额", "Pick")) {
                        ForEach(discoveredFields, id: \.self) { f in
                            Button(f) { billing.totalField = f }
                        }
                    }
                }
            }
        }
        .controlSize(.small)
    }

    private func discoverCustomFields() {
        statusIsSuccess = false
        statusMessage = t("正在探测返回字段…", "Discovering fields…")
        let cfg = discoveryConfig
        let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = UUID()
        busyTaskID = token
        busyTask?.cancel()
        busyTask = Task {
            defer {
                if busyTaskID == token {
                    busyTask = nil
                    busyTaskID = nil
                }
            }
            let key = typed.isEmpty ? ((try? BalanceKeychain.read(for: cfg)) ?? "") : typed
            do {
                let paths = try await KeyBalanceProvider.discover(config: cfg, key: key)
                guard !Task.isCancelled else { return }
                discoveredFields = paths
                if let first = paths.first, billing.field.isEmpty { billing.field = first }
                statusIsSuccess = !paths.isEmpty
                statusMessage = paths.isEmpty
                    ? t("未发现可用数字字段，请检查查询路径/认证方式或手动填写余额字段", "No numeric fields found. Check path/auth or enter the balance field manually.")
                    : t("已识别 \(paths.count) 个候选字段，请选择后测试。", "Found \(paths.count) candidate fields.")
            } catch {
                guard !Task.isCancelled else { return }
                statusIsSuccess = false
                statusMessage = L10n.statusMessage(error.localizedDescription, lang: lang)
            }
        }
    }

    private func runTest() {
        statusIsSuccess = false
        statusMessage = t("正在测试连接…", "Testing connection…")
        let cfg = draftConfig
        let keyInput = apiKey
        let token = UUID()
        busyTaskID = token
        busyTask?.cancel()
        busyTask = Task {
            defer {
                if busyTaskID == token {
                    busyTask = nil
                    busyTaskID = nil
                }
            }
            let result = await viewModel.testBalanceKey(keyInput, target: cfg)
            guard !Task.isCancelled else { return }
            statusIsSuccess = result.status.isHealthyConnection
            statusMessage = connectionMessage(result, lang)
            if !result.status.isHealthyConnection && proto == "detect" {
                showAdvanced = true
            }
        }
    }

    private func saveConfig() {
        do {
            try viewModel.commitBalanceKey(apiKey, target: draftConfig)
            // 保存后保持输入框内仍显示已存 Key（密码圆点，可点小眼睛核对），不再清空让人误以为丢了
            if let persisted = try? BalanceKeychain.read(for: draftConfig), !persisted.isEmpty {
                apiKey = persisted
            }
            lastSyncedRevision = viewModel.settings.rings.first(where: { $0.id == ring.id })?.keyRevision
            statusIsSuccess = true
            statusMessage = t("已保存到本地并开始刷新（后续免密自动查询）。", "Saved locally and refreshing.")
        } catch {
            statusIsSuccess = false
            statusMessage = t("保存失败：请检查 API 地址、Key 或自定义字段。", "Save failed. Check API URL, key, or custom fields.")
        }
    }

    private func clearSaved() {
        do {
            try viewModel.deleteBalanceKey(id: ring.id)
            resetAllFields(preservingName: ring.kind == .relayAPI ? (ring.customName ?? "") : "")
            statusIsSuccess = false
            statusMessage = t("已清除本地保存的配置与 Key。", "Cleared saved configuration and key.")
        } catch {
            statusIsSuccess = false
            statusMessage = t("清除失败。", "Failed to clear.")
        }
    }

    private func resetAllFields(preservingName: String = "") {
        apiKey = ""
        endpoint = ""
        userID = ""
        customTotalText = ""
        proto = "detect"
        relayName = preservingName
        kimiRegion = "cn"
        grokTeamID = ""
        billing = CustomBilling()
        scaleText = "1"
        discoveredFields = []
        quotaPerUnit = 500_000
        let usd = ring.kind == .grok || ring.kind == .openRouter || ring.kind == .relayAPI
        currencySymbol = usd ? "$" : "¥"
        lastSyncedRevision = nil
    }

    private func syncFromRing(_ newRing: RingItemConfig) {
        endpoint = newRing.keyEndpoint ?? ""
        proto = newRing.keyProtocol ?? "detect"
        relayName = newRing.kind == .relayAPI ? (newRing.customName ?? "") : (newRing.billingName ?? "")
        kimiRegion = newRing.keyRegion ?? "cn"
        grokTeamID = newRing.keyTeamID ?? ""
        userID = newRing.keyUserID ?? ""
        let rule = newRing.customBilling ?? CustomBilling()
        billing = rule
        scaleText = Self.formatScale(rule.divisor)
        currencySymbol = newRing.currencySymbol
        if let custom = newRing.customTotalBudget, custom.isFinite, custom > 0 {
            customTotalText = Self.formatEditableAmount(custom)
        } else {
            customTotalText = ""
        }
        quotaPerUnit = newRing.quotaPerUnit
        if newRing.keyRevision != lastSyncedRevision {
            lastSyncedRevision = newRing.keyRevision
            if let persisted = try? BalanceKeychain.read(for: newRing), !persisted.isEmpty {
                apiKey = persisted
            } else if newRing.keyRevision == nil && !BalanceKeychain.hasKey(for: newRing.id) {
                apiKey = ""
            }
        }
    }
}
