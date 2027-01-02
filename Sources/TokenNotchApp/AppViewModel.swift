import Foundation
import Combine
import CoreGraphics
import os
import TokenNotchCore

/// 预览只影响显示。松手后才保存停靠位置。
enum PanelDragState: Equatable {
    case idle
    case floating
    case preview(EdgePosition)

    var edge: EdgePosition? {
        if case .preview(let edge) = self { return edge }
        return nil
    }
}

@MainActor
public final class AppViewModel: ObservableObject {
    @Published public var settings: AppSettings
    @Published public var snapshots: [QuotaSnapshot] = []
    @Published var pendingUsageRingID: String?
    func openSettings(for snapshot: QuotaSnapshot) {
        pendingUsageRingID = snapshot.id
        onOpenSettings?()
    }

    @Published var panelDrag: PanelDragState = .idle
    public var isDraggingPanel: Bool { panelDrag != .idle }
    @Published private(set) var showingAllRings = false
    @Published var restingLine: RestingLine?
    private var defersHover = false
    private var pendingHoverID: String?

    func hoverRing(_ id: String, inside: Bool) {
        guard inside else {
            if pendingHoverID == id { pendingHoverID = nil }
            return
        }
        guard isExpanded, !isDraggingPanel, !settings.panel.recordingMode else { return }
        if defersHover {
            pendingHoverID = id
        } else if hoveredRingID != id {
            hoveredRingID = id
        }
    }

    func deferRingHover(_ deferHover: Bool) {
        defersHover = deferHover
        defer { pendingHoverID = nil }
        if !deferHover, let id = pendingHoverID, panelSnapshots.contains(where: { $0.id == id }) {
            hoverRing(id, inside: true)
        }
    }

    func cancelDeferredHover() {
        defersHover = false
        pendingHoverID = nil
    }

    func activateRing(_ id: String) {
        guard isExpanded, !isDraggingPanel, !settings.panel.recordingMode else { return }
        cancelDeferredHover()
        hoveredRingID = hoveredRingID == id ? nil : id
    }
    @Published public var overlapsNotch = false
    @Published public var ringStripOffset: CGFloat = 0
    @Published var panelAxisLength: CGFloat = 0
    @Published public var isExpanded: Bool = false
    @Published public var hoveredRingID: String? = nil {
        didSet {
            if oldValue != hoveredRingID {
                onLayoutChanged?()
            }
        }
    }
    public var isRefreshing: Bool { !refreshTasks.isEmpty }
    @Published public var lastUpdatedAt: Date? = nil

    /// 由 EdgePanelController 更新，避免重建 NSHostingView 导致动画和 hover 状态丢失
    @Published public var topNotchClearance: CGFloat = 0
    @Published public var hasHardwareNotch: Bool = false

    public var onLayoutChanged: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onQuotaAlert: ((String) -> Void)?

    private let settingsStore: SettingsStore
    private let aggregator: QuotaAggregator
    private let planStore: WeeklyPlanStore
    private let forecastStore: QuotaForecastStore
    private let peakStore: BalancePeakStore
    private let alertMonitor: QuotaAlertMonitor
    private var demoForecastStore = QuotaForecastStore()
    private nonisolated(unsafe) var refreshTimer: Timer?
    private let activeTaskLock = OSAllocatedUnfairLock<[String: Task<Void, Never>]>(initialState: [:])
    @Published private var refreshTasks: [String: Task<Void, Never>] = [:]
    @Published var showsHourlyTokens = false
    func isRefreshingRing(_ id: String) -> Bool { refreshTasks[id] != nil }
    private var showingDemo = false

    deinit {
        if let timer = refreshTimer {
            refreshTimer = nil
            if Thread.isMainThread {
                timer.invalidate()
            } else {
                final class TimerHolder: @unchecked Sendable {
                    let timer: Timer
                    init(_ timer: Timer) { self.timer = timer }
                }
                let holder = TimerHolder(timer)
                DispatchQueue.main.async { holder.timer.invalidate() }
            }
        }
        let tasks = activeTaskLock.withLock {
            let values = Array($0.values)
            $0.removeAll()
            return values
        }
        tasks.forEach { $0.cancel() }
    }

    public func cleanup() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        for task in refreshTasks.values {
            task.cancel()
        }
        refreshTasks.removeAll()
        activeTaskLock.withLock { $0.removeAll() }
    }

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        aggregator: QuotaAggregator = QuotaAggregator()
    ) {
        self.settingsStore = settingsStore
        self.aggregator = aggregator
        self.planStore = WeeklyPlanStore(fileURL: settingsStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("weekly-plan.json"))
        self.forecastStore = QuotaForecastStore(fileURL: settingsStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("forecast.json"))
        self.peakStore = BalancePeakStore(fileURL: settingsStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("balance-peaks.json"))
        self.alertMonitor = QuotaAlertMonitor(fileURL: settingsStore.fileURL.deletingLastPathComponent()
            .appendingPathComponent("alert-history.json"))
        self.settings = settingsStore.load()
        self.lastPredictionSetting = settings.enableUsagePrediction
        self.lastForecastMode = settings.forecastMode
        triggerRefresh()
    }

    public var enabledRingCount: Int {
        settings.rings.filter(\.isEnabled).count
    }

    /// 折叠只改变面板上的排列。所有已启用平台继续刷新并参与低额度提醒。
    var panelSnapshots: [QuotaSnapshot] {
        let pinned = settings.pinnedRingIDs
        guard !pinned.isEmpty else { return snapshots }
        let first = snapshots.filter { pinned.contains($0.id) }
        return showingAllRings ? first + snapshots.filter { !pinned.contains($0.id) } : first
    }

    var otherSnapshots: [QuotaSnapshot] {
        let pinned = settings.pinnedRingIDs
        return pinned.isEmpty ? [] : snapshots.filter { !pinned.contains($0.id) }
    }

    var panelSlotCount: Int { panelSnapshots.count + (otherSnapshots.isEmpty ? 0 : 1) }
    var foldedSlotCount: Int { showingAllRings ? panelSlotCount - otherSnapshots.count : panelSlotCount }

    func togglePin(id: String) {
        guard settings.rings.contains(where: { $0.id == id && ($0.isEnabled || settings.panel.pinnedIDs.contains(id)) }) else { return }
        var ids = settings.panel.pinnedIDs
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
        settings.panel.pinnedIDs = ids
        showingAllRings = false
        hoveredRingID = nil
        saveSettings(needsLayoutUpdate: true)
    }

    func toggleOtherRings() {
        guard !isDraggingPanel, !otherSnapshots.isEmpty else { return }
        pendingHoverID = nil
        showingAllRings.toggle()
        if hoveredRingID != nil { hoveredRingID = nil } else { onLayoutChanged?() }
    }

    func foldOtherRings() {
        guard showingAllRings else { return }
        showingAllRings = false
        onLayoutChanged?()
    }

    func unfoldAllRingsForAlert() {
        guard !otherSnapshots.isEmpty, !showingAllRings else { return }
        showingAllRings = true
        onLayoutChanged?()
    }

    func previewQuotaAlert() {
        guard let targetID = snapshots.first(where: { $0.status.isHealthyConnection })?.id ?? snapshots.first?.id else { return }
        onQuotaAlert?(targetID)
    }

    func setRecordingMode(_ enabled: Bool) {
        guard settings.panel.recordingMode != enabled else { return }
        pendingHoverID = nil
        settings.panel.recordingMode = enabled
        hoveredRingID = nil
        saveSettings(needsLayoutUpdate: true)
    }

    public var lowestRemainingFraction: Double? {
        QuotaAggregator.lowestRemainingFraction(in: snapshots)
    }

    public func saveSettings(
        needsLayoutUpdate: Bool = false,
        needsRefresh: Bool = false
    ) {
        try? settingsStore.save(settings)
        if settings.enableUsagePrediction != lastPredictionSetting || settings.forecastMode != lastForecastMode {
            lastPredictionSetting = settings.enableUsagePrediction
            lastForecastMode = settings.forecastMode
            let now = Date()
            snapshots = snapshots.map { snapshot in
                var updated = snapshot
                updateForecasts(&updated, now: now)
                return updated
            }
            if !settings.demoModeEnabled { advanceTimerForBoundary() }
        }
        if needsLayoutUpdate {
            onLayoutChanged?()
        }
        if needsRefresh { triggerRefresh() }
    }

    /// 定时和手动全量刷新。增删平台走单独的增量路径，不改变原有刷新时间。
    public func triggerRefresh() {
        startRefreshTimer()
        reconcileRings(refreshAll: true)
    }

    // 直接读取本地已保存的 API Key 刷新余额（无需任何钥匙串弹窗或密码）。
    @Published private(set) var authorizingIDs: Set<String> = []

    func authorizeBalance(_ ring: RingItemConfig) async -> QuotaSnapshot? {
        guard !settings.demoModeEnabled, !settings.panel.recordingMode,
              settings.rings.contains(ring), ring.activeSource == .apiKey,
              authorizingIDs.insert(ring.id).inserted else { return nil }
        defer { authorizingIDs.remove(ring.id) }
        let result = await StoredBalanceProvider().fetch(config: ring)
        guard !Task.isCancelled else { return nil }
        publishBalanceTest(result)
        return result
    }

    func testBalanceKey(_ secret: String, target: RingItemConfig) async -> QuotaSnapshot {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey: String
        if !trimmed.isEmpty {
            effectiveKey = trimmed
        } else if let saved = try? BalanceKeychain.read(for: target), !saved.isEmpty {
            effectiveKey = saved
        } else {
            return QuotaSnapshot(id: target.id, config: target, status: .error(message: "请先输入 API Key"))
        }
        var probeConfig = target
        if probeConfig.kind.supportsSessionMode {
            probeConfig.sessionMode = .thirdParty
        } else {
            probeConfig.usageSource = .apiKey
        }
        probeConfig.sanitizeKeyBinding()
        let result = await KeyBalanceProvider.fetch(config: probeConfig, key: effectiveKey)
        if result.status.isHealthyConnection,
           settings.rings.contains(where: { $0.id == target.id && $0.isEnabled && $0.activeSource == .apiKey && $0.keyEndpoint == target.keyEndpoint }) {
            publishBalanceTest(result)
        }
        return result
    }

    private func publishBalanceTest(_ result: QuotaSnapshot) {
        guard !settings.demoModeEnabled, !settings.panel.recordingMode,
              result.config.activeSource == .apiKey, result.config.isEnabled,
              settings.rings.contains(where: {
                  $0.id == result.id &&
                  $0.kind == result.config.kind &&
                  $0.isEnabled &&
                  $0.activeSource == .apiKey &&
                  $0.keyEndpoint == result.config.keyEndpoint
              }),
              let slot = snapshots.firstIndex(where: { $0.id == result.id }) else { return }
        refreshTasks.removeValue(forKey: result.id)?.cancel()
        activeTaskLock.withLock { _ = $0.removeValue(forKey: result.id) }
        var updated = applyBalanceBudget(result, config: result.config)
        updated.weeklyTokens = snapshots[slot].weeklyTokens
        updateForecasts(&updated, now: Date())
        snapshots[slot] = updated
        lastUpdatedAt = Date()
        advanceTimerForBoundary()
        onLayoutChanged?()
        checkQuotaAlert(for: updated)
    }

    func refreshRing(_ id: String) {
        guard let ring = settings.rings.first(where: { $0.id == id && $0.isEnabled }) else { return }
        startReading(ring)
    }

    private func reconcileRings(refreshAll: Bool = false, changedID: String? = nil, debounce: Bool = false) {
        let rings = settings.rings.filter(\.isEnabled)
        let switched = showingDemo != settings.demoModeEnabled
        if switched {
            showingDemo = settings.demoModeEnabled
            demoForecastStore = QuotaForecastStore()
        }
        let enabled = Set(rings.map(\.id))
        for id in Array(refreshTasks.keys) where !enabled.contains(id) || switched {
            refreshTasks.removeValue(forKey: id)?.cancel()
            activeTaskLock.withLock { _ = $0.removeValue(forKey: id) }
        }
        let old = snapshots
        var requests = [RingItemConfig]()
        let next = rings.map { ring -> QuotaSnapshot in
            let prior = old.first { $0.id == ring.id }
            let reusable = !switched &&
                prior?.config.kind == ring.kind &&
                prior?.config.activeSource == ring.activeSource &&
                prior?.config.planCode == ring.planCode &&
                prior?.config.sessionMode == ring.sessionMode &&
                prior?.config.keyRevision == ring.keyRevision &&
                prior?.config.keyEndpoint == ring.keyEndpoint &&
                prior?.config.keyProtocol == ring.keyProtocol &&
                prior?.config.keyRegion == ring.keyRegion &&
                prior?.config.keyTeamID == ring.keyTeamID &&
                prior?.config.keyUserID == ring.keyUserID &&
                prior?.config.currencySymbol == ring.currencySymbol &&
                prior?.config.quotaPerUnit == ring.quotaPerUnit &&
                prior?.config.customBilling == ring.customBilling &&
                prior?.config.relayProtocol == ring.relayProtocol
            if refreshAll || !reusable || ring.id == changedID { requests.append(ring) }
            if reusable, let prior { return prior }
            return QuotaSnapshot(id: ring.id, config: ring, status: .loading)
        }
        if next != old { snapshots = next }
        if otherSnapshots.isEmpty { showingAllRings = false }
        if let id = hoveredRingID, !panelSnapshots.contains(where: { $0.id == id }) { hoveredRingID = nil }
        if next != old { onLayoutChanged?() }
        for ring in requests { startReading(ring, debounce: debounce && ring.id == changedID) }
    }

    private func startReading(_ ring: RingItemConfig, debounce: Bool = false) {
        let id = ring.id
        refreshTasks[id]?.cancel()
        var request = settings
        request.rings = [ring]
        let single = request
        let source = aggregator
        let task = Task { @MainActor [weak self] in
            if debounce { try? await Task.sleep(nanoseconds: 650_000_000) }
            guard !Task.isCancelled else { return }
            let publish: @MainActor @Sendable (Int, QuotaSnapshot, Bool) -> Void = { [weak self] _, snapshot, loadingHistory in
                guard let self, !Task.isCancelled,
                      let slot = self.snapshots.firstIndex(where: { $0.id == id }),
                      let live = self.settings.rings.first(where: { $0.id == id && $0.isEnabled }) else { return }
                var updated = self.withPresentation(snapshot, config: live)
                updated = self.applyBalanceBudget(updated, config: live)
                let prior = self.snapshots[slot]
                if loadingHistory { updated.weeklyTokens = prior.weeklyTokens }
                if snapshot.config.kind.hasLocalHistory, !loadingHistory, prior.updatedAt == snapshot.updatedAt {
                    updated.weeklyPlans = prior.weeklyPlans
                    updated.forecasts = prior.forecasts
                } else {
                    self.updateForecasts(&updated, now: Date())
                }
                self.snapshots[slot] = updated
                if !single.demoModeEnabled {
                    self.advanceTimerForBoundary()
                    if !loadingHistory {
                        self.checkQuotaAlert(for: updated)
                    }
                }
                if self.panelSnapshots.contains(where: { $0.id == id }) { self.onLayoutChanged?() }
            }
            _ = await source.refreshAll(settings: single,
                onQuota: { index, snap in publish(index, snap, true) },
                onSnapshot: { index, snap in publish(index, snap, false) })
            guard !Task.isCancelled, let self else { return }
            self.refreshTasks[id] = nil
            self.activeTaskLock.withLock { _ = $0.removeValue(forKey: id) }
            self.lastUpdatedAt = Date()
        }
        refreshTasks[id] = task
        activeTaskLock.withLock { $0[id] = task }
    }

    private var lastPredictionSetting = true
    private var lastForecastMode: ForecastMode = .steadyPace

    private func checkQuotaAlert(for snapshot: QuotaSnapshot) {
        guard settings.enableOverQuotaAlert,
              !settings.demoModeEnabled,
              !settings.panel.recordingMode else { return }
        if let event = alertMonitor.evaluate(
            snapshot: snapshot,
            appearance: settings.ringAppearance,
            enablePrediction: settings.enableUsagePrediction,
            now: Date()
        ) {
            onQuotaAlert?(event.ringID)
        }
    }

    private func updateForecasts(_ snapshot: inout QuotaSnapshot, now: Date) {
        guard settings.enableUsagePrediction else {
            snapshot.weeklyPlans = [:]
            snapshot.forecasts = QuotaForecasts()
            return
        }
        let weekly = settings.demoModeEnabled ? WeeklyPlanStore() : planStore
        snapshot.weeklyPlans = weekly.plans(for: snapshot, now: now)
        let forecasts = settings.demoModeEnabled ? demoForecastStore : forecastStore
        snapshot.forecasts = forecasts.forecasts(for: snapshot, now: now, mode: settings.forecastMode)
    }

    /// 切组只更换已读到的窗口，不重跑 CLI。查询过程中切组也保留用户最后的选择。
    func selectAntigravityGroup(_ groupID: String, ringID: String) {
        guard let index = snapshots.firstIndex(where: { $0.id == ringID && $0.config.kind == .antigravity }),
              snapshots[index].groups.contains(where: { $0.id == groupID }) else { return }
        updateRing(id: ringID, mutate: { $0.antigravityGroupID = groupID }, debouncedRefresh: false)
        if let config = settings.rings.first(where: { $0.id == ringID }) {
            snapshots[index] = withPresentation(snapshots[index], config: config)
        }
    }

    /// 应用方案 3 的满环总额规则：用户手填 `customTotalBudget` 时严格优先；留空则自动按本轮充值峰值（高水位）算满环。
    private func applyBalanceBudget(_ snapshot: QuotaSnapshot, config: RingItemConfig) -> QuotaSnapshot {
        guard !settings.demoModeEnabled,
              let balance = snapshot.apiBalance,
              !balance.isUnlimited else {
            return snapshot
        }
        let adjusted: APIBalanceInfo
        if let custom = config.customTotalBudget, custom.isFinite, custom > 0 {
            adjusted = balance.applyingBudget(customTotal: custom, autoPeak: nil)
        } else {
            let scope = BalancePeakStore.scope(for: config, currency: balance.currency)
            let peak = peakStore.observe(scope: scope, balance: balance.totalBalance, reportedTotal: balance.totalGranted, now: snapshot.updatedAt)
            adjusted = balance.applyingBudget(customTotal: nil, autoPeak: peak > 0 ? peak : nil)
        }
        guard adjusted != balance else { return snapshot }
        var updated = QuotaSnapshot(
            id: snapshot.id,
            config: snapshot.config,
            status: snapshot.status,
            fiveHourWindow: snapshot.fiveHourWindow,
            weeklyWindow: snapshot.weeklyWindow,
            monthlyWindow: snapshot.monthlyWindow,
            groups: snapshot.groups,
            apiBalance: adjusted,
            weeklyTokens: snapshot.weeklyTokens,
            updatedAt: snapshot.updatedAt,
            sourceNote: snapshot.sourceNote
        )
        updated.weeklyPlans = snapshot.weeklyPlans
        updated.forecasts = snapshot.forecasts
        return updated
    }

    private func withPresentation(_ snapshot: QuotaSnapshot, config: RingItemConfig) -> QuotaSnapshot {
        guard config.dailyTokenBudget != snapshot.config.dailyTokenBudget || config.customName != snapshot.config.customName ||
              config.antigravityGroupID != snapshot.config.antigravityGroupID ||
              config.customTotalBudget != snapshot.config.customTotalBudget else { return snapshot }
        var presentation = snapshot.config
        presentation.dailyTokenBudget = config.dailyTokenBudget
        presentation.customName = config.customName
        presentation.antigravityGroupID = config.antigravityGroupID
        presentation.customTotalBudget = config.customTotalBudget
        var updated = QuotaSnapshot(id: snapshot.id, config: presentation, status: snapshot.status,
                                    fiveHourWindow: snapshot.fiveHourWindow, weeklyWindow: snapshot.weeklyWindow,
                                    monthlyWindow: snapshot.monthlyWindow, groups: snapshot.groups,
                                    apiBalance: snapshot.apiBalance, weeklyTokens: snapshot.weeklyTokens,
                                    updatedAt: snapshot.updatedAt, sourceNote: snapshot.sourceNote)
        updated.weeklyPlans = snapshot.weeklyPlans
        updated.forecasts = snapshot.forecasts.selectingPrimary(updated.displayGroups.first?.id)
        return updated
    }

    public func renameRelay(id: String, name: String) {
        guard let index = settings.rings.firstIndex(where: { $0.id == id && $0.kind == .relayAPI }) else { return }
        settings.rings[index].customName = name
        if let slot = snapshots.firstIndex(where: { $0.id == id }) {
            snapshots[slot] = withPresentation(snapshots[slot], config: settings.rings[index])
        }
        saveSettings(needsLayoutUpdate: true)
    }

    public func toggleRingEnabled(id: String, enabled: Bool) {
        guard let idx = settings.rings.firstIndex(where: { $0.id == id }) else { return }
        settings.rings[idx].isEnabled = enabled
        saveSettings()
        reconcileRings()
    }

    public func moveRing(id: String, offset: Int) {
        guard let idx = settings.rings.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard target >= 0 && target < settings.rings.count else { return }
        let item = settings.rings.remove(at: idx)
        settings.rings.insert(item, at: target)
        let existing = snapshots
        snapshots = settings.rings.filter(\.isEnabled).compactMap { ring in existing.first { $0.id == ring.id } }
        saveSettings(needsLayoutUpdate: true)
    }

    public func updateRing(id: String, mutate: (inout RingItemConfig) -> Void, debouncedRefresh: Bool = true) {
        guard let idx = settings.rings.firstIndex(where: { $0.id == id }) else { return }
        let previous = settings.rings[idx]
        mutate(&settings.rings[idx])
        let next = settings.rings[idx]
        let sourceChanged = previous.activeSource != next.activeSource ||
            previous.planCode != next.planCode || previous.sessionMode != next.sessionMode ||
            previous.keyRegion != next.keyRegion || previous.keyTeamID != next.keyTeamID ||
            previous.currencySymbol != next.currencySymbol || previous.quotaPerUnit != next.quotaPerUnit ||
            previous.customBilling != next.customBilling || previous.relayProtocol != next.relayProtocol ||
            previous.keyProtocol != next.keyProtocol || previous.keyEndpoint != next.keyEndpoint ||
            previous.keyUserID != next.keyUserID
        saveSettings()
        if next.isEnabled && (sourceChanged || debouncedRefresh) {
            reconcileRings(changedID: id, debounce: !sourceChanged)
        }
    }

    @discardableResult
    public func addCustomRelayRing() -> String {
        let count = settings.rings.filter { $0.kind == .relayAPI }.count + 1
        var newRing = RingItemConfig(
            id: "relay-\(UUID().uuidString.prefix(8).lowercased())",
            kind: .relayAPI,
            customName: settings.language == .en ? "Relay \(count)" : "中转站 \(count)",
            isEnabled: true,
            referenceBudget: 20,
            currencySymbol: "$",
            relayProtocol: .newAPI,
            quotaPerUnit: 500_000,
            usageSource: .apiKey
        )
        newRing.keyProtocol = "detect"
        settings.rings.append(newRing)
        saveSettings()
        reconcileRings()
        return newRing.id
    }

    /// 直接保存 API 地址、协议和本地 API Key（免密持久化，不再弹出系统钥匙串密码框）。
    func commitBalanceKey(_ secret: String, target: RingItemConfig) throws {
        guard !settings.demoModeEnabled, !settings.panel.recordingMode,
              let idx = settings.rings.firstIndex(where: { $0.id == target.id && $0.kind == target.kind }),
              target.kind.supportsBalanceKey
        else { throw BalanceKeychain.Failure.invalidTarget }
        let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKey: String
        if !trimmedSecret.isEmpty {
            effectiveKey = trimmedSecret
        } else if let existing = try? BalanceKeychain.read(for: target), !existing.isEmpty {
            effectiveKey = existing
        } else {
            throw BalanceKeychain.Failure.invalidKey
        }

        var next = settings
        var binding = next.rings[idx]
        let previousKey = try? BalanceKeychain.read(for: binding)
        if binding.kind.supportsSessionMode {
            binding.sessionMode = .thirdParty
        } else {
            binding.usageSource = .apiKey
        }
        if binding.kind == .relayAPI { binding.customName = target.customName }
        if binding.kind.supportsSessionMode { binding.billingName = target.billingName }
        binding.keyEndpoint = target.keyEndpoint
        binding.keyRegion = target.keyRegion
        binding.keyTeamID = target.keyTeamID
        binding.keyUserID = target.keyUserID
        binding.keyProtocol = target.keyProtocol ?? "detect"
        binding.customBilling = target.customBilling
        binding.currencySymbol = target.currencySymbol
        binding.referenceBudget = target.referenceBudget
        binding.customTotalBudget = target.customTotalBudget
        binding.quotaPerUnit = target.quotaPerUnit
        binding.keyRevision = UUID().uuidString
        binding.sanitizeKeyBinding()
        try BalanceKeychain.validateDestination(binding, key: effectiveKey)
        next.rings[idx] = binding

        if !trimmedSecret.isEmpty {
            try BalanceKeychain.save(effectiveKey, for: binding)
        }
        do {
            try settingsStore.save(next)
        } catch {
            if !trimmedSecret.isEmpty {
                if let previousKey {
                    try? BalanceKeychain.save(previousKey, for: binding)
                } else {
                    try? BalanceKeychain.delete(for: binding)
                }
            }
            throw error
        }
        settings = next
        if let slot = snapshots.firstIndex(where: { $0.id == binding.id }), snapshots[slot].apiBalance != nil {
            let refreshed = applyBalanceBudget(withPresentation(snapshots[slot], config: binding), config: binding)
            snapshots[slot] = refreshed
            onLayoutChanged?()
        }
        if binding.isEnabled {
            reconcileRings(changedID: binding.id)
        }
    }

    /// 快捷更新满环总额（留空恢复自动按充值峰值），无需重输 Key 或重查接口，圆环立即生效。
    func updateCustomTotalBudget(id: String, total: Double?) {
        guard let idx = settings.rings.firstIndex(where: { $0.id == id }) else { return }
        let normalized = total.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        settings.rings[idx].customTotalBudget = normalized
        if let normalized {
            settings.rings[idx].referenceBudget = normalized
        }
        saveSettings()
        let updatedConfig = settings.rings[idx]
        if let slot = snapshots.firstIndex(where: { $0.id == id }), snapshots[slot].apiBalance != nil {
            snapshots[slot] = applyBalanceBudget(withPresentation(snapshots[slot], config: updatedConfig), config: updatedConfig)
            onLayoutChanged?()
        }
    }

    func deleteBalanceKey(id: String) throws {
        guard let i = settings.rings.firstIndex(where: { $0.id == id }) else { return }
        let old = settings.rings[i]
        var next = settings
        next.rings[i].clearKeyBinding()
        next.rings[i].customTotalBudget = nil
        try settingsStore.save(next)
        refreshTasks.removeValue(forKey: id)?.cancel()
        activeTaskLock.withLock { _ = $0.removeValue(forKey: id) }
        try? BalanceKeychain.delete(for: old)
        peakStore.clear(ringID: id)
        settings = next
        reconcileRings(changedID: id)
    }

    @discardableResult
    public func removeCustomRelayRing(id: String) -> Bool {
        guard id != "relay-default" else { return false }
        guard let relay = settings.rings.first(where: { $0.id == id && $0.kind == .relayAPI }) else { return false }
        try? BalanceKeychain.delete(for: relay)
        peakStore.clear(ringID: id)
        settings.rings.removeAll { $0.id == id && $0.kind == .relayAPI }
        settings.panel.pinnedIDs.removeAll { $0 == id }
        saveSettings()
        reconcileRings()
        return true
    }

    public func resetDockPosition() {
        settings.edgePosition = .top
        settings.topAlignment = .notchLeft
        settings.dockFraction = nil
        settings.dockScreenID = nil
        saveSettings(needsLayoutUpdate: true)
    }

    public func setRefreshInterval(_ seconds: Int) {
        settings.refreshIntervalSeconds = max(30, seconds)
        saveSettings()
        startRefreshTimer()
        if !settings.demoModeEnabled { advanceTimerForBoundary() }
    }

    /// 单次定时器避免在更新周期附近连续触发两次查询。下一次查询仍从正常间隔开始安排。
    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        let interval = TimeInterval(settings.effectiveRefreshSeconds)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerRefresh()
            }
        }
    }

    private func advanceTimerForBoundary() {
        guard let timer = refreshTimer else { return }
        let now = Date()
        let resets = snapshots.flatMap(\.displayGroups).flatMap { group in
            [group.fiveHourWindow, group.weeklyWindow, group.monthlyWindow].compactMap { $0?.resetsAt }
        }
        for boundary in resets + snapshots.compactMap({ $0.forecasts.nextBoundary }) {
            guard boundary > now else { continue }
            let next = boundary.addingTimeInterval(2)
            if next > now && next < timer.fireDate { timer.fireDate = next }
        }
    }
}

extension QuotaGroup {
    func localizedTitle(_ language: AppLanguage) -> String {
        switch id {
        case "ag-gemini": return L10n.t("Gemini 模型", "Gemini models", lang: language)
        case "ag-third-party": return L10n.t("Claude 和 GPT 模型", "Claude and GPT models", lang: language)
        default: return title
        }
    }
}
