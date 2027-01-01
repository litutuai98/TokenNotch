import Foundation

/// 自动追踪按量付费 API / 中转站的「本轮充值峰值（高水位线）」。
/// 首次读取时记录起点总额；后续监测到余额明显上涨（充值）时自动将新余额设为新的 100% 满环总额。
public final class BalancePeakStore: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var peakBalance: Double
        public var lastBalance: Double
        public var updatedAt: Date
    }

    private let fileURL: URL?
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            self.entries = decoded.filter {
                $0.value.peakBalance.isFinite && $0.value.peakBalance > 0 &&
                $0.value.lastBalance.isFinite && $0.value.lastBalance >= 0
            }
        }
    }

    public static func scope(for config: RingItemConfig, currency: String) -> String {
        let host = config.keyEndpoint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "official"
        return "\(config.id)|\(currency.uppercased())|\(host)"
    }

    /// 观察一次最新余额并返回当前轮次的自动满环总额。
    /// - Parameters:
    ///   - scope: 平台 + 币种 + 接口地址组合键
    ///   - balance: 当前可用余额
    ///   - reportedTotal: 接口自报的总额（可选；仅在首次初始化且数值合理时作为初值参考，避免历史累计大额误导）
    ///   - now: 当前时间
    @discardableResult
    public func observe(
        scope: String,
        balance: Double,
        reportedTotal: Double? = nil,
        now: Date = Date()
    ) -> Double {
        guard balance.isFinite, balance >= 0 else {
            return lock.withLock { entries[scope]?.peakBalance ?? 0 }
        }
        return lock.withLock {
            let current = entries[scope]
            if var entry = current {
                // 余额比上次高出 0.01 且涨幅超过 0.5%，判定为新充值 → 重置本轮满环起点
                let threshold = max(0.01, entry.lastBalance * 0.005)
                if balance > entry.lastBalance + threshold {
                    entry.peakBalance = balance
                } else if balance > entry.peakBalance {
                    entry.peakBalance = balance
                }
                entry.lastBalance = balance
                entry.updatedAt = now
                entries[scope] = entry
                persistUnlocked()
                return entry.peakBalance
            } else {
                guard balance > 0 else { return 0 }
                // 首次观测：若接口给了当前周期合理总额（<= 余额的 5 倍），沿用之；否则直接以当前余额为 100% 起点
                let initialPeak: Double
                if let reported = reportedTotal,
                   reported.isFinite,
                   reported >= balance,
                   reported <= balance * 5.0 {
                    initialPeak = reported
                } else {
                    initialPeak = balance
                }
                let entry = Entry(peakBalance: initialPeak, lastBalance: balance, updatedAt: now)
                entries[scope] = entry
                persistUnlocked()
                return initialPeak
            }
        }
    }

    public func peak(for scope: String) -> Double? {
        lock.withLock {
            guard let peak = entries[scope]?.peakBalance, peak.isFinite, peak > 0 else { return nil }
            return peak
        }
    }

    public func clear(ringID: String) {
        let prefix = ringID + "|"
        lock.withLock {
            let before = entries.count
            entries = entries.filter { !$0.key.hasPrefix(prefix) }
            if entries.count != before { persistUnlocked() }
        }
    }

    private func persistUnlocked() {
        guard let fileURL else { return }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
