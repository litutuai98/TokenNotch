import Foundation

/// 超额/透支与低额度告警状态机（严格限频 + 持久化）：
/// - 5 小时额度：同一 5 小时周期内最多提醒 1 次，提醒过后本周期内不再重复弹出或响铃；
/// - 每周 / 每月 / 余额额度：同一自然日内最多提醒 1 次，当天提醒过后不再重复弹出或响铃；
/// - 已提醒记录持久化到 `alert-history.json`，即使重启应用也不会在同周期/当天重复打扰。
public final class QuotaAlertMonitor: @unchecked Sendable {
    public struct Event: Equatable, Sendable {
        public let ringID: String
        public let reason: String
    }

    private struct SessionBaseline: Equatable {
        var bucketKey: String
        var wasExceeded: Bool
        var lastRemainingPercent: Double
    }

    private let fileURL: URL?
    private let lock = NSLock()
    /// bucketKey -> 触发提醒的时间（持久化防重启重复）
    private var alertedBuckets: [String: Date] = [:]
    /// 本次运行内存内记录各窗口上一次观测基线，用于识别「跨入超额」或「超额后首次新消耗」
    private var baselines: [String: SessionBaseline] = [:]

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Date].self, from: data) {
            self.alertedBuckets = decoded
        }
    }

    public func reset() {
        lock.withLock {
            alertedBuckets.removeAll()
            baselines.removeAll()
            persistUnlocked()
        }
    }

    /// 检查单条快照是否需要触发主动弹出和声音提醒。
    public func evaluate(
        snapshot: QuotaSnapshot,
        appearance: RingAppearance,
        enablePrediction: Bool,
        now: Date = Date()
    ) -> Event? {
        guard snapshot.status.isHealthyConnection else { return nil }

        let dayKey = Self.localDayKey(for: now)

        struct Candidate {
            let slotKey: String
            let bucketKey: String
            let remainingPercent: Double
            let exceeded: Bool
            let reason: String
        }

        var candidates: [Candidate] = []

        // 1. 周期型额度（5h 按本 5 小时周期去重；周 / 月按自然日去重）
        for group in snapshot.displayGroups {
            let windows: [(ForecastPeriod, String, QuotaWindow?)] = [
                (.fiveHour, "5h", group.fiveHourWindow),
                (.weekly, "week", group.weeklyWindow),
                (.monthly, "month", group.monthlyWindow)
            ]
            for (period, label, window) in windows {
                guard let window, window.remainingPercent.isFinite else { continue }
                let rem = window.remainingPercent
                let frac = window.progressFraction
                let low = appearance.isLow(frac) || rem <= 0.001
                let overPace = enablePrediction && (snapshot.forecasts.line(for: period, groupID: group.id)?.isWarning == true)
                let slotKey = "\(snapshot.id)|\(group.id)|\(label)"
                let bucketSuffix: String
                if period == .fiveHour {
                    if let reset = window.resetsAt {
                        // 以 5 分钟为粒度对齐重置时间，防止细微时钟抖动分裂同一个 5h 周期
                        let bucket = Int((reset.timeIntervalSince1970 / 300).rounded())
                        bucketSuffix = "cycle-\(bucket)"
                    } else {
                        let slot5h = Int(now.timeIntervalSince1970 / (5 * 3600))
                        bucketSuffix = "slot5h-\(slot5h)"
                    }
                } else {
                    bucketSuffix = "day-\(dayKey)"
                }
                candidates.append(Candidate(
                    slotKey: slotKey,
                    bucketKey: "\(slotKey)|\(bucketSuffix)",
                    remainingPercent: rem,
                    exceeded: low || overPace,
                    reason: low ? "\(label)-low" : "\(label)-overpace"
                ))
            }
        }

        // 2. 余额型 API / 中转站（按自然日去重，每天最多提醒 1 次）
        if let balance = snapshot.apiBalance, !balance.isUnlimited {
            let frac = balance.progressFraction
            let remPct = frac * 100.0
            let low = appearance.isLow(frac) || balance.totalBalance <= 0.001
            let slotKey = "\(snapshot.id)|balance"
            candidates.append(Candidate(
                slotKey: slotKey,
                bucketKey: "\(slotKey)|day-\(dayKey)",
                remainingPercent: remPct,
                exceeded: low,
                reason: "balance-low"
            ))
        }

        guard !candidates.isEmpty else { return nil }

        return lock.withLock {
            // 清理超过 7 天的过期记录，保持文件轻量
            let cutoff = now.addingTimeInterval(-7 * 86_400)
            let beforePrune = alertedBuckets.count
            alertedBuckets = alertedBuckets.filter { $0.value >= cutoff }
            var dirty = alertedBuckets.count != beforePrune

            var triggered: Event?
            for item in candidates {
                let prev = baselines[item.slotKey]
                let updatedBaseline = SessionBaseline(
                    bucketKey: item.bucketKey,
                    wasExceeded: item.exceeded,
                    lastRemainingPercent: item.remainingPercent
                )
                baselines[item.slotKey] = updatedBaseline

                guard item.exceeded else { continue }
                // 本 5h 周期 / 当天已经提醒过 → 严格静默，绝不重复弹出或响铃
                guard alertedBuckets[item.bucketKey] == nil else { continue }

                let shouldAlert: Bool
                if let prev {
                    if !prev.wasExceeded {
                        // 从正常态跨入超额态 → 立刻触发本次周期/当天唯一一次提醒
                        shouldAlert = true
                    } else if prev.bucketKey != item.bucketKey {
                        // 跨入新的一天或新周期后，有新消耗才触发
                        shouldAlert = item.remainingPercent < prev.lastRemainingPercent - 0.001
                    } else {
                        // 启动时原本就已超额，本次产生了新的实际消耗 → 触发本次周期/当天唯一一次提醒
                        shouldAlert = item.remainingPercent < prev.lastRemainingPercent - 0.001
                    }
                } else {
                    // 启动后首次观测到历史存量超额：先静默记基线，等产生实际新消耗再触发（避免每次重启被吓一跳）
                    shouldAlert = false
                }

                if shouldAlert {
                    alertedBuckets[item.bucketKey] = now
                    dirty = true
                    if triggered == nil {
                        triggered = Event(ringID: snapshot.id, reason: item.reason)
                    }
                }
            }

            if dirty { persistUnlocked() }
            return triggered
        }
    }

    private static func localDayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private func persistUnlocked() {
        guard let fileURL else { return }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(alertedBuckets) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
