import Foundation
import TokenNotchCore

func testQuotaForecasts() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("forecast-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("forecast.json")
    let weekFile = folder.appendingPathComponent("weekly-plan.json")
    let hour: TimeInterval = 3600, day: TimeInterval = 86400
    let epoch = Date(timeIntervalSince1970: 1_800_003_167)
    func date(_ offset: TimeInterval) -> Date { epoch.addingTimeInterval(offset) }
    func quota(_ left: Double, _ reset: Double?, recorded: Double? = nil) -> QuotaWindow {
        QuotaWindow(remainingPercent: left, resetsAt: reset.map(date), label: "", recordedAt: recorded.map(date))
    }
    let book = WeeklyPlanStore(fileURL: weekFile)
    let store = QuotaForecastStore(fileURL: file)
    let codex = RingItemConfig(id: "codex", kind: .codex)
    func snapshot(_ at: Double, _ config: RingItemConfig, five: QuotaWindow? = nil,
                  week: QuotaWindow? = nil, month: QuotaWindow? = nil) -> QuotaSnapshot {
        QuotaSnapshot(id: config.id, config: config, status: .connected, fiveHourWindow: five,
                      weeklyWindow: week, monthlyWindow: month, updatedAt: date(at))
    }

    // 当期已用 2% 不应被描述成透支。周预测必须与既有 API 的文案及白线一致。
    var first = snapshot(120, codex, five: quota(98, 5 * hour), week: quota(98, 7 * day))
    first.weeklyPlans = book.plans(for: first)
    let forecasts = store.forecasts(for: first, now: date(120))
    try expectEqual(forecasts.nextBoundary, date(hour))
    let short = forecasts.line(for: .fiveHour)
    try expectNear(short?.targetRemainingFraction ?? -1, 0.8)
    try expect(short?.text(.zhHans).contains("18.0%") == true, "2% leaves 18% within the first hour")
    try expect(short?.text(.en).contains("20.0%") == true, "English hourly plan")
    guard let week = first.weeklyPlans.values.first else { throw TestFailure(description: "missing weekly plan") }
    try expectEqual(forecasts.line(for: .weekly)?.text(.zhHans), L10n.weeklyPlanLine(week, lang: .zhHans))
    try expectEqual(forecasts.line(for: .weekly)?.help(.en), L10n.weeklyPlanHelp(week, lang: .en))
    try expectEqual(forecasts.line(for: .weekly)?.targetRemainingFraction, week.targetRemainingFraction)
    try expectEqual(forecasts.line(for: .monthly), nil)
    try expectEqual(forecasts.line(for: .weekly, groupID: "unknown"), nil)

    // 重复读旧日志不能冒充期末采样。真正的本小时末读数应在重启后继续生效。
    let stale = snapshot(hour - 10, codex, five: quota(98, 5 * hour, recorded: 120))
    _ = store.forecasts(for: stale, now: date(hour - 10))
    let next = snapshot(hour, codex, five: quota(88, 5 * hour))
    let gap = QuotaForecastStore(fileURL: file).forecasts(for: next, now: date(hour))
    try expectNear(gap.line(for: .fiveHour)?.targetRemainingFraction ?? -1, 0.66)
    try expect(gap.line(for: .fiveHour)?.text(.zhHans).contains("估算") == true, "Missing hourly baseline")
    let fresh = snapshot(hour - 3, codex, five: quota(90, 5 * hour))
    _ = store.forecasts(for: fresh, now: date(hour - 3))
    let reopened = QuotaForecastStore(fileURL: file)
    let recalculated = reopened.forecasts(for: next, now: date(hour))
    try expectNear(recalculated.line(for: .fiveHour)?.targetRemainingFraction ?? -1, 0.675)
    try expectEqual(recalculated.nextBoundary, date(hour * 2))
    let reset = snapshot(hour * 5, codex, five: quota(99, hour * 10))
    try expectEqual(reopened.forecasts(for: reset, now: date(hour * 5)).line(for: .fiveHour)?.targetRemainingFraction, 0.8)
    let expired = reopened.forecasts(for: next, now: date(hour * 5))
    try expectEqual(expired.nextBoundary, nil)
    try expect(expired.line(for: .fiveHour)?.text(.en).contains("Reset due") == true, "Expired readings cannot predict")
    let future = snapshot(0, codex, five: quota(20, hour * 5, recorded: hour), week: quota(10, day * 7, recorded: hour))
    try expect(book.plans(for: future).isEmpty, "Future file timestamp cannot contribute to a weekly plan")
    try expectEqual(store.forecasts(for: future, now: date(0)).line(for: .fiveHour)?.targetRemainingFraction, nil)

    let ag = RingItemConfig(id: "ag", kind: .antigravity, antigravityGroupID: "b")
    let groups = [QuotaGroup(id: "a", title: "One", fiveHourWindow: quota(98, hour * 5), weeklyWindow: quota(57, nil)),
                  QuotaGroup(id: "b", title: "Two", fiveHourWindow: quota(100, nil), weeklyWindow: quota(100, nil))]
    let split = QuotaSnapshot(id: ag.id, config: ag, status: .connected, groups: groups, updatedAt: epoch)
    let rows = store.forecasts(for: split, now: epoch)
    try expectEqual(rows.line(for: .fiveHour, groupID: "a")?.targetRemainingFraction, 0.8)
    try expectEqual(rows.line(for: .fiveHour)?.targetRemainingFraction, 0.8)
    try expectNear(rows.line(for: .weekly, groupID: "b")?.targetRemainingFraction ?? -1, 6.0 / 7)
    try expectNear(rows.line(for: .fiveHour, groupID: "b")?.targetRemainingFraction ?? -1, 0.8)
    try expectEqual(rows.line(for: .weekly, groupID: "a")?.targetRemainingFraction, nil)
    try expect(rows.line(for: .weekly, groupID: "a")?.text(.en).contains("unknown") == true, "No invented reset")
    try expect(rows.line(for: .weekly, groupID: "b")?.text(.zhHans).contains("14.3%") == true, "Full cycle guide")
    try expectEqual(rows.selectingPrimary("b").line(for: .weekly), rows.line(for: .weekly, groupID: "b"))
    try expect(rows.line(for: .fiveHour, groupID: "b")?.text(.en).contains("20%") == true, "Full hourly guide")

    // 月长不固定，按至重置还剩几个 24 小时段计算，来源地址、协议、自定义规则和套餐都独立。
    for kind: ProviderKind in [.qwen, .doubao] {
        let config = RingItemConfig(id: kind.rawValue, kind: kind, usageSource: .officialCLI)
        let closing = snapshot(day - 10, config, week: quota(80, day * 7), month: quota(90, day * 11))
        _ = book.plans(for: closing)
        let projected = store.forecasts(for: closing, now: date(day - 10))
        try expectEqual(projected.nextBoundary, date(day))
        try expectNear(projected.line(for: .monthly)?.targetRemainingFraction ?? -1, 9.0 / 11)
        try expect(projected.line(for: .monthly)?.text(.en).contains("8.2%") == true, "90% across 11 periods")
        func today(_ c: RingItemConfig) -> QuotaSnapshot {
            snapshot(day, c, week: quota(78, day * 7), month: quota(89, day * 11))
        }
        let dayTwo = store.forecasts(for: today(config), now: date(day))
        try expectNear(dayTwo.line(for: .monthly)?.targetRemainingFraction ?? -1, 0.81)
        try expectEqual(book.plans(for: today(config)).values.first?.openingPercent, 80)
        var other = config
        other.planID = kind == .qwen ? "token-plan" : "agent-plan"
        try expectEqual(book.plans(for: today(other)).values.first?.openingPercent, nil)
        try expectNear(store.forecasts(for: today(other), now: date(day)).line(for: .monthly)?.targetRemainingFraction ?? -1, 0.801)
        var api = config
        api.usageSource = .apiKey
        api.keyEndpoint = "https://example.invalid/a"
        _ = book.plans(for: snapshot(day - 10, api, week: quota(80, day * 7)))
        api.keyEndpoint = "https://example.invalid/b"
        try expectEqual(book.plans(for: today(api)).values.first?.openingPercent, nil)
    }

    for kind: ProviderKind in [.deepseek, .grok, .kimi, .openRouter, .relayAPI] {
        let ledger = QuotaForecastStore(fileURL: file)
        var source = RingItemConfig(id: "private-name", kind: kind, usageSource: .apiKey)
        source.keyEndpoint = "https://example.invalid/amount"
        source.keyProtocol = "newAPI"
        func balance(_ amount: Double, _ at: Double, now: Double? = nil, unlimited: Bool = false) -> ForecastLine? {
            let balance = APIBalanceInfo(currency: "USD", currencySymbol: "$", totalBalance: amount,
                                         referenceBudget: source.referenceBudget, isUnlimited: unlimited)
            let reading = QuotaSnapshot(id: source.id, config: source, status: .connected, apiBalance: balance, updatedAt: date(at))
            return ledger.forecasts(for: reading, now: date(now ?? at)).line(for: .balance)
        }
        try expect(balance(100, 0)?.text(.zhHans).contains("采样") == true, "One sample cannot predict")
        try expect(balance(100, 0, now: hour)?.text(.zhHans).contains("采样") == true, "Old files are not new samples")
        try expect(balance(100, hour)?.text(.en).contains("No net spend") == true, "Flat balances lack a rate")
        source.referenceBudget = 10000
        try expect(balance(90, hour * 2)?.text(.en).contains("18.0 h") == true, "Rate must use actual decline")
        try expect(balance(100, hour * 3)?.text(.zhHans).contains("回升") == true, "Top-up must invalidate prior rate")
        try expect(balance(80, hour * 4)?.text(.zhHans).contains("4.0 小时") == true, "Only post-top-up rate")
        try expect(balance(80, hour * 4, now: hour * 5)?.text(.zhHans).contains("3.0 小时") == true,
                   "Repeated old balance must not extend the projected exhaustion time")
        try expect(balance(80, hour * 4, now: hour * 9)?.text(.en).contains("fresh") == true,
                   "Expired estimates need a new balance, not a countdown for an old file")
        source.keyEndpoint = "https://example.invalid/other"
        try expect(balance(70, hour * 5)?.text(.zhHans).contains("采样") == true, "No rate shared across endpoints")
        try expect(balance(70, hour * 5, now: day * 3)?.text(.en).contains("fresh") == true, "Stale local balance")
        try expect(balance(0, hour * 6)?.text(.en).contains("exhausted") == true, "Zero balance")
        try expect(balance(100, hour * 7, unlimited: true)?.text(.zhHans).contains("不限额") == true, "Unlimited")

        // ForecastIdentity 必须区分 keyEndpoint / keyProtocol / customBilling
        source.keyEndpoint = "https://example.invalid/proto-check"
        source.keyProtocol = "newAPI"
        _ = balance(100, hour * 8)
        try expect(balance(90, hour * 9)?.text(.en).contains("9.0 h") == true, "Baseline rate with newAPI")
        source.keyProtocol = "userSelf"
        try expect(balance(80, hour * 10)?.text(.zhHans).contains("采样") == true, "Changing keyProtocol must invalidate stale forecast series")
        source.keyProtocol = "custom"
        var cb = CustomBilling()
        cb.field = "data.balance"
        source.customBilling = cb
        _ = balance(100, hour * 11)
        cb.usedField = "data.used"
        source.customBilling = cb
        try expect(balance(90, hour * 12)?.text(.zhHans).contains("采样") == true, "Changing customBilling must invalidate stale forecast series")
        source.customBilling = nil
        source.keyProtocol = "detect"
        _ = balance(100, hour * 13)
    }
    for url in [weekFile, file] {
        let data = try String(contentsOf: url, encoding: .utf8)
        try expect(!data.contains("example.invalid") && !data.contains("/private/") && !data.contains("private-name"),
                   "Forecast history must not expose the source or account")
    }
    let archived = try String(contentsOf: weekFile, encoding: .utf8)
    try expect(archived.replacingOccurrences(of: "\\/", with: "/").contains("codex/codex/codex-default"),
               "Keep legacy local subscription history readable")

    // 旧周记录能正常恢复。超大日期、过远的重置时间和不可用来源不得产生预测。
    let localBook = WeeklyPlanStore(fileURL: weekFile)
    _ = localBook.plans(for: snapshot(day - 5, codex, week: quota(80, 7 * day)))
    let reopenedBook = WeeklyPlanStore(fileURL: weekFile)
    let second = snapshot(day, codex, week: quota(77, 7 * day))
    try expectEqual(reopenedBook.plans(for: second).values.first?.openingPercent, 80)
    let invalid = snapshot(0, codex, five: quota(85, 10 * hour), week: quota(50, 1e100), month: quota(10, 180 * day))
    let rejected = store.forecasts(for: invalid, now: epoch)
    try expectEqual(rejected.nextBoundary, nil)
    for period: ForecastPeriod in [.fiveHour, .weekly, .monthly] {
        try expectEqual(rejected.line(for: period)?.targetRemainingFraction, nil)
        try expect(rejected.line(for: period)?.text(.en).contains("Invalid") == true, "Malformed reset should be explained")
    }
    let offline = QuotaSnapshot(id: "codex", config: codex, status: .error(message: "Example"),
                                fiveHourWindow: quota(60, hour * 5), updatedAt: epoch)
    try expectEqual(store.forecasts(for: offline, now: epoch), QuotaForecasts())

    let broken = folder.appendingPathComponent("invalid-history.json")
    _ = QuotaForecastStore(fileURL: broken).forecasts(for: fresh, now: date(hour - 3))
    let contents = try String(contentsOf: broken, encoding: .utf8)
    let corrupted = contents.replacingOccurrences(of: #""at":[0-9.]+"#, with: #""at":-1e100"#, options: .regularExpression)
    try expect(contents != corrupted, "Fixture must corrupt the stored timestamp")
    try corrupted.write(to: broken, atomically: true, encoding: .utf8)
    let ignored = QuotaForecastStore(fileURL: broken).forecasts(for: next, now: date(hour))
    try expectNear(ignored.line(for: .fiveHour)?.targetRemainingFraction ?? -1, 0.66)

    // 保留最近三天内的真实新样本，重启恢复且最多每小时一个历史点。
    let ledgerURL = folder.appendingPathComponent("ledger.json")
    var config = RingItemConfig(id: "test", kind: .kimi, usageSource: .apiKey)
    config.keyEndpoint = "https://example.invalid/ledger"
    func ledger(_ index: Int) -> QuotaSnapshot {
        let balance = APIBalanceInfo(currency: "USD", currencySymbol: "$",
                                     totalBalance: 200 - Double(index), referenceBudget: 1)
        return QuotaSnapshot(id: config.id, config: config, status: .connected, apiBalance: balance,
                             updatedAt: date(Double(index) * hour / 2))
    }
    let sampleStore = QuotaForecastStore(fileURL: ledgerURL)
    for index in 0...150 {
        let current = ledger(index)
        _ = sampleStore.forecasts(for: current, now: current.updatedAt)
    }
    let last = ledger(151)
    let estimate = QuotaForecastStore(fileURL: ledgerURL).forecasts(for: last, now: last.updatedAt)
    try expect(estimate.line(for: .balance)?.text(.en).contains("1.0 d") == true, "49 ÷ 2 per hour = 24.5 h")
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: ledgerURL)) as? [String: [String: Any]]
    let records = object?.values.first?["samples"] as? [[String: Any]]
    try expect((72...73).contains(records?.count ?? 0), "Hourly history size must be bounded")

    // 固定整格阶梯模式：周按每天 1/7（第 1 天 6/7=85.7%，第 2 天 5/7=71.4%，第 3 天 4/7=57.1%），5h 按每小时 1/5。
    let steadyStore = QuotaForecastStore()
    // 第 2 天（剩 5d 21h，countNow=6）→ 白线直接跳到 5/7 (71.4%)，当前 54% → 透支 17.4%
    let overdraftSnap = snapshot(0, codex, week: quota(54, 5 * day + 21 * hour))
    let overdraftLine = steadyStore.forecasts(for: overdraftSnap, now: epoch, mode: .steadyPace).line(for: .weekly)
    try expectNear(overdraftLine?.targetRemainingFraction ?? -1, 5.0 / 7.0)
    try expectEqual(overdraftLine?.isWarning, true)
    try expect(overdraftLine?.text(.zhHans).contains("第 2/7 天") == true && overdraftLine?.text(.zhHans).contains("透支 17.4%") == true,
               "Day 2 target is 5/7 (71.4%), 54% left = 17.4% overdraft")
    try expect(overdraftLine?.text(.en).contains("Day 2/7") == true && overdraftLine?.text(.en).contains("17.4% overdraft") == true,
               "English Day 2 overdraft label")

    // 第 3 天（剩 4d 20h，countNow=5）→ 白线直接跳到 4/7 (57.1%)，当前 87% → 预留 29.9%
    let bufferSnap = snapshot(0, codex, week: quota(87, 4 * day + 20 * hour))
    let bufferLine = steadyStore.forecasts(for: bufferSnap, now: epoch, mode: .steadyPace).line(for: .weekly)
    try expectNear(bufferLine?.targetRemainingFraction ?? -1, 4.0 / 7.0)
    try expectEqual(bufferLine?.isWarning, false)
    try expect(bufferLine?.text(.zhHans).contains("第 3/7 天") == true && bufferLine?.text(.zhHans).contains("预留 29.9%") == true,
               "Day 3 target is 4/7 (57.1%), 87% left = 29.9% buffer")

    // 5 小时额度第 2 小时（剩 3h 30m，countNow=4）→ 白线在 3/5 (60%)
    let fiveStepSnap = snapshot(0, codex, five: quota(75, 3 * hour + 1800))
    let fiveStepLine = steadyStore.forecasts(for: fiveStepSnap, now: epoch, mode: .steadyPace).line(for: .fiveHour)
    try expectNear(fiveStepLine?.targetRemainingFraction ?? -1, 0.6)
    try expectEqual(fiveStepLine?.isWarning, false)

    try expectEqual(AppSettings().forecastMode, .steadyPace)
    let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
    try expectEqual(legacyDecoded.forecastMode, .steadyPace)
    var savedSettings = AppSettings(forecastMode: .dynamicDaily)
    let encodedSettings = try JSONEncoder().encode(savedSettings)
    savedSettings = try JSONDecoder().decode(AppSettings.self, from: encodedSettings)
    try expectEqual(savedSettings.forecastMode, .dynamicDaily)
    try expectEqual(savedSettings.enableOverQuotaAlert, true)
    try expectEqual(savedSettings.alertSound, .glass)

    // 超额主动弹出与声音提醒状态机：
    // - 周额度每天最多触发 1 次（继续消耗和重启均不重复，次日新消耗才允许再次提醒）；
    // - 5 小时额度每 5h 周期最多触发 1 次（重置进入新周期才允许再次提醒）。
    let alertFile = folder.appendingPathComponent("alert-history.json")
    let monitor = QuotaAlertMonitor(fileURL: alertFile)
    let appearance = RingAppearance()
    func makeSteadySnap(_ rem: Double, resetOffset: TimeInterval, fiveRem: Double? = nil, fiveResetOffset: TimeInterval = 3 * hour, at time: Date) -> QuotaSnapshot {
        let fiveWin = fiveRem.map { QuotaWindow(remainingPercent: $0, resetsAt: time.addingTimeInterval(fiveResetOffset), label: "5h") }
        var s = QuotaSnapshot(id: "codex", config: codex, status: .connected,
                              fiveHourWindow: fiveWin,
                              weeklyWindow: QuotaWindow(remainingPercent: rem, resetsAt: time.addingTimeInterval(resetOffset), label: "week"),
                              updatedAt: time)
        s.forecasts = QuotaForecastStore().forecasts(for: s, now: time, mode: .steadyPace)
        return s
    }
    // 1. 正常态（周剩 90%，时间剩 83.9%）→ 不触发
    let okSnap = makeSteadySnap(90, resetOffset: 5 * day + 21 * hour, at: epoch)
    try expectEqual(monitor.evaluate(snapshot: okSnap, appearance: appearance, enablePrediction: true, now: epoch), nil)
    // 2. 从正常跨入透支（周掉到 70%）→ 当天首次触发！
    let crossed = makeSteadySnap(70, resetOffset: 5 * day + 21 * hour - 60, at: epoch.addingTimeInterval(60))
    let firstEvent = monitor.evaluate(snapshot: crossed, appearance: appearance, enablePrediction: true, now: epoch.addingTimeInterval(60))
    try expectEqual(firstEvent?.ringID, "codex")
    // 3. 同一天继续大幅消耗（掉到 60%、50%）→ 当天已提醒过，绝不重复触发！
    let deeperSameDay = makeSteadySnap(50, resetOffset: 5 * day + 21 * hour - 600, at: epoch.addingTimeInterval(600))
    try expectEqual(monitor.evaluate(snapshot: deeperSameDay, appearance: appearance, enablePrediction: true, now: epoch.addingTimeInterval(600)), nil)
    // 4. 即使重启应用（重新加载 alert-history.json）且继续消耗 → 当天依然不再触发！
    let restartedMonitor = QuotaAlertMonitor(fileURL: alertFile)
    _ = restartedMonitor.evaluate(snapshot: deeperSameDay, appearance: appearance, enablePrediction: true, now: epoch.addingTimeInterval(660))
    let evenDeeper = makeSteadySnap(45, resetOffset: 5 * day + 21 * hour - 720, at: epoch.addingTimeInterval(720))
    try expectEqual(restartedMonitor.evaluate(snapshot: evenDeeper, appearance: appearance, enablePrediction: true, now: epoch.addingTimeInterval(720)), nil)
    // 5. 到了次日（+24h）再次消耗 → 允许新的一天触发一次！
    let nextDay = epoch.addingTimeInterval(day + 600)
    let nextDayDrop = makeSteadySnap(40, resetOffset: 4 * day + 21 * hour - 600, at: nextDay)
    let nextDayEvent = restartedMonitor.evaluate(snapshot: nextDayDrop, appearance: appearance, enablePrediction: true, now: nextDay)
    try expectEqual(nextDayEvent?.ringID, "codex")
    // 6. 5 小时额度测试：同一 5h 周期只提醒一次，重置进入下一个 5h 周期后才可再提醒
    let fiveMonitor = QuotaAlertMonitor()
    let fiveOK = makeSteadySnap(95, resetOffset: 6 * day, fiveRem: 90, fiveResetOffset: 3 * hour, at: epoch)
    try expectEqual(fiveMonitor.evaluate(snapshot: fiveOK, appearance: appearance, enablePrediction: true, now: epoch), nil)
    let fiveCross = makeSteadySnap(95, resetOffset: 6 * day - 60, fiveRem: 30, fiveResetOffset: 3 * hour - 60, at: epoch.addingTimeInterval(60))
    try expectEqual(fiveMonitor.evaluate(snapshot: fiveCross, appearance: appearance, enablePrediction: true, now: epoch.addingTimeInterval(60))?.reason, "5h-overpace")
    let fiveMore = makeSteadySnap(95, resetOffset: 6 * day - 120, fiveRem: 20, fiveResetOffset: 3 * hour - 120, at: epoch.addingTimeInterval(120))
    try expectEqual(fiveMonitor.evaluate(snapshot: fiveMore, appearance: appearance, enablePrediction: true, now: epoch.addingTimeInterval(120)), nil)
    // 新 5h 周期（+6h）重新正常后再超额 → 可再次触发
    let newCycleTime = epoch.addingTimeInterval(6 * hour)
    let newCycleOK = makeSteadySnap(95, resetOffset: 5 * day + 18 * hour, fiveRem: 95, fiveResetOffset: 4 * hour, at: newCycleTime)
    try expectEqual(fiveMonitor.evaluate(snapshot: newCycleOK, appearance: appearance, enablePrediction: true, now: newCycleTime), nil)
    let newCycleCross = makeSteadySnap(95, resetOffset: 5 * day + 18 * hour - 60, fiveRem: 40, fiveResetOffset: 4 * hour - 60, at: newCycleTime.addingTimeInterval(60))
    try expectEqual(fiveMonitor.evaluate(snapshot: newCycleCross, appearance: appearance, enablePrediction: true, now: newCycleTime.addingTimeInterval(60))?.reason, "5h-overpace")
}
