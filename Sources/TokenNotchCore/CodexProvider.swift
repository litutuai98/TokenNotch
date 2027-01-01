import Foundation

/// 被动读取 Codex CLI 本地会话日志（~/.codex/sessions/）中的 rate_limits 事件
/// 采用 FileHandle 尾部增量读取，避免大日志文件造成内存峰值
public final class CodexProvider: QuotaProvider {
    private let sessionsRootURL: URL

    public init(sessionsRootURL: URL? = nil) {
        if let sessionsRootURL {
            self.sessionsRootURL = sessionsRootURL
        } else {
            self.sessionsRootURL = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent(".codex/sessions", isDirectory: true)
        }
    }

    public func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        let now = Date()
        guard FileManager.default.fileExists(atPath: sessionsRootURL.path) else {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .disconnected(reason: "未检测到 ~/.codex/sessions 会话日志，请先使用一次 Codex CLI"),
                updatedAt: now
            )
        }

        let jsonlFiles = findRecentJSONLFiles(in: sessionsRootURL, limit: 10)
        guard !jsonlFiles.isEmpty else {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .disconnected(reason: "尚未找到 Codex 会话记录"),
                updatedAt: now
            )
        }

        // 文件可能因恢复旧会话而被重新写入。按最近一次明确的额度信号判断，
        // 不让旧会话里还没过期的周额度覆盖新会话的显式空额度。
        var latest: Signal?
        let automatic = config.sessionMode == .automatic
        for fileURL in jsonlFiles {
            let modified = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let latest, let modified, modified < latest.date { break }
            guard let signal = Self.latestSignal(fileURL: fileURL, now: now, fileDate: modified,
                                                 respectEmpty: automatic) else { continue }
            if latest == nil || signal.date > (latest?.date ?? .distantPast) { latest = signal }
            if !automatic { break }
        }
        if let parsed = latest?.windows {
            return QuotaSnapshot(
                id: config.id,
                config: config,
                status: .connected,
                fiveHourWindow: parsed.fiveHour,
                weeklyWindow: parsed.weekly,
                updatedAt: now,
                sourceNote: "来自 Codex 本地会话日志"
            )
        }

        return QuotaSnapshot(
            id: config.id,
            config: config,
            status: .disconnected(reason: "等待 Codex 会话写入当前周期的额度"),
            updatedAt: now
        )
    }

    private func findRecentJSONLFiles(in root: URL, limit: Int) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [(URL, Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let mtime = values?.contentModificationDate ?? .distantPast
            candidates.append((fileURL, mtime))
        }

        return candidates
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { $0.0 }
    }

    /// 优先只读取文件尾部 256KB；若未命中且文件较大再读尾部 1MB，避免将 100MB+ 日志全量加载进内存
    public static func parseRateLimitsFromJSONL(fileURL: URL, now: Date = Date()) -> (fiveHour: QuotaWindow?, weekly: QuotaWindow?)? {
        let fileDate = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return latestSignal(fileURL: fileURL, now: now, fileDate: fileDate, respectEmpty: true)?.windows
    }

    // 无信号表示还需查找，空 windows 表示本条记录明确没有额度。
    private struct Signal {
        let date: Date
        let windows: (fiveHour: QuotaWindow?, weekly: QuotaWindow?)?
    }

    private static func latestSignal(fileURL: URL, now: Date, fileDate: Date?, respectEmpty: Bool) -> Signal? {
        for tailBytes in [262_144, 1_048_576] {
            guard let chunk = readTailString(fileURL: fileURL, maxBytes: tailBytes) else { return nil }
            if let signal = parseSignal(chunk, now: now, fileDate: fileDate, respectEmpty: respectEmpty) {
                return signal
            }
            if chunk.utf8.count < tailBytes { break }
        }
        return nil
    }

    private static func readTailString(fileURL: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return nil
        }

        let offset = fileSize > UInt64(maxBytes) ? fileSize - UInt64(maxBytes) : 0
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd() ?? Data()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }

    public static func parseRateLimitsFromJSONLString(_ content: String, now: Date = Date(), fileDate: Date? = nil) -> (fiveHour: QuotaWindow?, weekly: QuotaWindow?)? {
        parseSignal(content, now: now, fileDate: fileDate, respectEmpty: true)?.windows
    }

    private static func parseSignal(_ content: String, now: Date, fileDate: Date?, respectEmpty: Bool) -> Signal? {
        let lines = content.split(whereSeparator: \.isNewline)
        for line in lines.reversed() {
            guard line.contains("rate_limits"),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  let rawLimits = payload["rate_limits"] else {
                continue
            }

            var fiveHour: QuotaWindow?
            var weekly: QuotaWindow?
            let recordedAt = (obj["timestamp"] as? String).flatMap { stamp in
                let formatter = ISO8601DateFormatter()
                if stamp.contains(".") { formatter.formatOptions.insert(.withFractionalSeconds) }
                return formatter.date(from: stamp)
            } ?? fileDate

            let date = recordedAt ?? .distantPast
            if date.timeIntervalSince(now) > 60 { continue }
            // 启动占位（info 和 rate_limits 都是 null）及没有额度字段的事件不代表切换了来源。
            if respectEmpty, payload["type"] as? String == "token_count",
               rawLimits is NSNull, !(payload["info"] is NSNull) {
                return Signal(date: date, windows: nil)
            }
            guard let rateLimits = rawLimits as? [String: Any] else { continue }
            let slots: [(String, [String: Any])] = [
                ("primary", rateLimits["primary"] as? [String: Any]),
                ("secondary", rateLimits["secondary"] as? [String: Any])
            ].compactMap { key, val in
                guard let val else { return nil }
                return (key, val)
            }

            for (slotKey, dict) in slots {
                guard let usedPercent = doubleValue(dict["used_percent"]), usedPercent.isFinite else { continue }
                let windowMinutes = doubleValue(dict["window_minutes"])
                let resetsAt = doubleValue(dict["resets_at"]).map { Date(timeIntervalSince1970: $0) }

                // 旧日志不能说明重置后的实际余额，等待该窗口的新读数。
                if let resetsAt, resetsAt <= now { continue }
                let remaining = max(0, 100.0 - usedPercent)

                let isWeekly: Bool
                if let windowMinutes {
                    isWeekly = windowMinutes > 600
                } else {
                    isWeekly = (slotKey == "secondary")
                }

                if isWeekly {
                    weekly = QuotaWindow(remainingPercent: remaining, resetsAt: resetsAt, label: "周额度", recordedAt: recordedAt)
                } else {
                    fiveHour = QuotaWindow(remainingPercent: remaining, resetsAt: resetsAt, label: "5小时额度", recordedAt: recordedAt)
                }
            }

            if fiveHour != nil || weekly != nil {
                return Signal(date: date, windows: (fiveHour, weekly))
            }
        }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String { return Double(s) }
        return nil
    }
}
