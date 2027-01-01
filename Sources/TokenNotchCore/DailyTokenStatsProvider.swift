import Foundation
import os

/// 每日或每小时的 Token 消耗
public struct DailyTokenBucket: Identifiable, Equatable, Sendable {
    public let dayKey: String       // yyyy-MM-dd 或 yyyy-MM-ddTHH
    public let shortLabel: String   // 如 "25" 或 "今"
    public let fullDateLabel: String // 如 "12月31日"
    public let inputTokens: Int64
    public let outputTokens: Int64
    public let cachedTokens: Int64
    public let totalTokens: Int64

    public var id: String { dayKey }

    public init(
        dayKey: String,
        shortLabel: String,
        fullDateLabel: String,
        inputTokens: Int64 = 0,
        outputTokens: Int64 = 0,
        cachedTokens: Int64 = 0,
        totalTokens: Int64 = 0
    ) {
        self.dayKey = dayKey
        self.shortLabel = shortLabel
        self.fullDateLabel = fullDateLabel
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedTokens = cachedTokens
        self.totalTokens = totalTokens
    }
}

/// 近 7 天每日 Token 消耗汇总
public struct WeeklyTokenSummary: Equatable, Sendable {
    /// 按时间升序排列的 7 天数据（最后一项为今天）
    public let days: [DailyTokenBucket]

    /// 本地时间 00 至 23 点。仅有日汇总的来源返回空数组。
    public let todayHours: [DailyTokenBucket]

    public init(days: [DailyTokenBucket], todayHours: [DailyTokenBucket] = []) {
        self.days = days
        self.todayHours = todayHours
    }

    public var todayTokens: Int64 {
        days.last?.totalTokens ?? 0
    }

    public var weekTotalTokens: Int64 {
        days.reduce(0) { TokenTotals.saturatingAdd($0, $1.totalTokens) }
    }

    public var maxDayTokens: Int64 {
        days.map(\.totalTokens).max() ?? 0
    }

    public static func formatTokenCount(_ count: Int64) -> String {
        if count >= 1_000_000_000 {
            return String(format: "%.2fB", Double(count) / 1_000_000_000.0)
        } else if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        } else {
            return "\(count)"
        }
    }

    public static func demo(for kind: ProviderKind, now: Date = Date()) -> WeeklyTokenSummary {
        let baseCounts: [Int64]
        switch kind {
        case .claude:
            baseCounts = [12_400_000, 28_600_000, 19_100_000, 44_800_000, 31_200_000, 52_900_000, 24_500_000]
        case .codex:
            baseCounts = [6_800_000, 15_200_000, 9_400_000, 21_500_000, 14_700_000, 18_300_000, 11_900_000]
        case .gemini:
            baseCounts = [4_200_000, 9_500_000, 6_300_000, 13_400_000, 8_800_000, 11_200_000, 7_400_000]
        default:
            baseCounts = [3_200_000, 5_600_000, 4_100_000, 8_900_000, 6_400_000, 7_200_000, 4_800_000]
        }

        let keys = DailyTokenStatsProvider.recentSevenDayKeys(now: now)
        let buckets = zip(keys, baseCounts).map { meta, total in
            let cached = Int64(Double(total) * 0.72)
            let input = Int64(Double(total) * 0.22)
            let output = max(total - cached - input, 0)
            return DailyTokenBucket(
                dayKey: meta.dayKey,
                shortLabel: meta.shortLabel,
                fullDateLabel: meta.fullDateLabel,
                inputTokens: input,
                outputTokens: output,
                cachedTokens: cached,
                totalTokens: total
            )
        }
        guard let today = buckets.last else { return WeeklyTokenSummary(days: []) }
        let weights: [Int64] = [2, 1, 0, 0, 0, 0, 1, 3, 5, 12, 8, 18, 4, 3, 16, 14, 7, 12, 2, 5, 11, 7, 3, 1]
        let elapsed = weights.prefix(Calendar.current.component(.hour, from: now) + 1)
        let denominator = elapsed.reduce(0, +)
        // 累计取整后相减，保证各分项逐小时求和与演示日总数一致。
        var prefix: Int64 = 0
        let hours = elapsed.map { weight -> SessionTokenHistory.Usage in
            func part(_ n: Int64) -> Int64 { n * (prefix + weight) / denominator - n * prefix / denominator }
            let input = part(today.inputTokens), output = part(today.outputTokens), cached = part(today.cachedTokens)
            prefix += weight
            return (input, output, cached, input + output + cached)
        }
        return WeeklyTokenSummary(days: buckets, todayHours: hourlyBuckets(dayKey: today.dayKey, values: hours))
    }

    static func hourlyBuckets(dayKey: String, values: [SessionTokenHistory.Usage]) -> [DailyTokenBucket] {
        (0..<24).map { hour in
            let label = String(format: "%02d", hour)
            let usage: SessionTokenHistory.Usage = hour < values.count ? values[hour] : (0, 0, 0, 0)
            return DailyTokenBucket(dayKey: dayKey + "T" + label, shortLabel: label,
                                    fullDateLabel: String(format: "%02d:00–%02d:00", hour, hour + 1),
                                    inputTokens: usage.input, outputTokens: usage.output,
                                    cachedTokens: usage.cached, totalTokens: usage.total)
        }
    }
}

/// 日、时两种粒度只接收一次已去重事件。以本地钟点为准，夏令时回拨的两个同名小时合并。
struct TokenTotals {
    typealias Usage = SessionTokenHistory.Usage
    var days: [String: Usage] = [:]
    var hours: [Usage] = Array(repeating: (0, 0, 0, 0), count: 24)
    private let calendar = Calendar.current
    private let today: Date?

    init(now: Date? = nil, days: [String: Usage] = [:]) {
        self.days = days
        self.today = now.map { Calendar.current.startOfDay(for: $0) }
    }

    static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        if overflow {
            return (lhs >= 0 && rhs >= 0) ? Int64.max : 0
        }
        return sum
    }

    mutating func add(_ usage: Usage, at date: Date, dayKey: String) {
        func merge(_ row: inout Usage) {
            row.input = Self.saturatingAdd(row.input, usage.input)
            row.output = Self.saturatingAdd(row.output, usage.output)
            row.cached = Self.saturatingAdd(row.cached, usage.cached)
            row.total = Self.saturatingAdd(row.total, usage.total)
        }
        merge(&days[dayKey, default: (0, 0, 0, 0)])
        if let today, date >= today {
            let hour = calendar.component(.hour, from: date)
            merge(&hours[hour])
        }
    }
}

/// 从本机 Claude Code、Codex、Antigravity 和 Gemini CLI 会话日志汇总近 7 个自然日的 Token。
public final class DailyTokenStatsProvider: Sendable {
    private let claudeHistory: SessionTokenHistory
    private let codexHistory: SessionTokenHistory
    private let antigravityHistory: AntigravityTokenHistory
    private let geminiHistory: GeminiTokenHistory

    public init(
        claudeProjectsRoot: URL? = nil,
        codexSessionsRoot: URL? = nil,
        antigravityBrainRoots: [URL]? = nil,
        geminiTmpRoot: URL? = nil
    ) {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        self.claudeHistory = SessionTokenHistory(kind: .claude, root: claudeProjectsRoot ?? home.appendingPathComponent(".claude/projects", isDirectory: true))
        self.codexHistory = SessionTokenHistory(kind: .codex, root: codexSessionsRoot ?? home.appendingPathComponent(".codex/sessions", isDirectory: true))
        self.antigravityHistory = AntigravityTokenHistory(roots: antigravityBrainRoots ??
            ["antigravity", "antigravity-cli", "antigravity-ide"].map {
                home.appendingPathComponent(".gemini/\($0)/brain", isDirectory: true)
            })
        self.geminiHistory = GeminiTokenHistory(root: geminiTmpRoot ?? home.appendingPathComponent(".gemini/tmp", isDirectory: true))
    }

    public struct DayMeta: Sendable {
        public let dayKey: String
        public let shortLabel: String
        public let fullDateLabel: String
    }

    public static func recentSevenDayKeys(now: Date = Date(), calendar: Calendar = .current) -> [DayMeta] {
        let keyFmt = DateFormatter()
        keyFmt.calendar = calendar
        keyFmt.locale = Locale(identifier: "en_US_POSIX")
        keyFmt.dateFormat = "yyyy-MM-dd"

        let shortFmt = DateFormatter()
        shortFmt.calendar = calendar
        shortFmt.locale = Locale(identifier: "zh_CN")
        shortFmt.dateFormat = "d"

        let fullFmt = DateFormatter()
        fullFmt.calendar = calendar
        fullFmt.locale = Locale(identifier: "zh_CN")
        fullFmt.dateFormat = "M月d日"

        let todayStart = calendar.startOfDay(for: now)
        return (0..<7).compactMap { offset -> DayMeta? in
            let daysAgo = 6 - offset
            guard let date = calendar.date(byAdding: .day, value: -daysAgo, to: todayStart) else { return nil }
            let key = keyFmt.string(from: date)
            let short = (daysAgo == 0) ? "今" : shortFmt.string(from: date)
            let full = (daysAgo == 0) ? "今日（\(fullFmt.string(from: date))）" : fullFmt.string(from: date)
            return DayMeta(dayKey: key, shortLabel: short, fullDateLabel: full)
        }
    }

    public func loadWeeklyTokens(for kind: ProviderKind, now: Date = Date()) -> WeeklyTokenSummary? {
        guard kind.hasLocalHistory else { return nil }
        let days = Self.recentSevenDayKeys(now: now)
        let keys = Set(days.map(\.dayKey))
        let totals: TokenTotals
        switch kind {
        case .claude: totals = claudeHistory.totals(validKeys: keys, now: now)
        case .codex: totals = codexHistory.totals(validKeys: keys, now: now)
        case .antigravity: totals = antigravityHistory.totals(now: now)
        case .gemini: totals = geminiHistory.totals(validKeys: keys, now: now)
        default: return nil
        }
        guard !totals.days.isEmpty else { return nil }
        return buildSummary(dayMetas: days, accum: totals)
    }

    public static func accumulateClaudeJSONL(
        content: String,
        validKeys: Set<String>,
        seenMessageIDs: inout Set<String>,
        into accum: inout [String: (input: Int64, output: Int64, cached: Int64, total: Int64)]
    ) {
        SessionTokenHistory.accumulate(content, kind: .claude, fallback: nil, validKeys: validKeys,
                                       seen: &seenMessageIDs, into: &accum)
    }

    public static func accumulateCodexJSONL(
        content: String,
        fallbackDate: Date,
        validKeys: Set<String>,
        into accum: inout [String: (input: Int64, output: Int64, cached: Int64, total: Int64)]
    ) {
        var seen = Set<String>()
        SessionTokenHistory.accumulate(content, kind: .codex, fallback: fallbackDate, validKeys: validKeys,
                                       seen: &seen, into: &accum)
    }

    private func buildSummary(
        dayMetas: [DayMeta],
        accum: TokenTotals
    ) -> WeeklyTokenSummary {
        let buckets = dayMetas.map { meta in
            let row = accum.days[meta.dayKey] ?? (0, 0, 0, 0)
            return DailyTokenBucket(
                dayKey: meta.dayKey,
                shortLabel: meta.shortLabel,
                fullDateLabel: meta.fullDateLabel,
                inputTokens: row.input,
                outputTokens: row.output,
                cachedTokens: row.cached,
                totalTokens: row.total
            )
        }
        let hourly = dayMetas.last.map { WeeklyTokenSummary.hourlyBuckets(dayKey: $0.dayKey, values: accum.hours) } ?? []
        return WeeklyTokenSummary(days: buckets, todayHours: hourly)
    }
}

/// 被动解析 Gemini CLI 会话日志（~/.gemini/tmp/*/chats/session-*.json*）。
/// 严格隔离在 `*/chats/session-*` 路径，绝不扫描 Antigravity `brain` 目录。
struct GeminiTokenHistory: Sendable {
    typealias Usage = SessionTokenHistory.Usage

    private struct Event: Sendable {
        let date: Date
        let dedupID: String?
        let usage: Usage
    }

    private struct FileLog: Sendable {
        let modified: Date
        let size: Int
        let events: [Event]
    }

    private let root: URL
    private let cache = OSAllocatedUnfairLock(initialState: [URL: FileLog]())

    init(root: URL) {
        self.root = root
    }

    func totals(validKeys: Set<String>, now: Date) -> TokenTotals {
        let fm = FileManager.default
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return TokenTotals()
        }

        let parser = Parser()
        let previous = cache.withLock { $0 }
        var updated: [URL: FileLog] = [:]
        var seen = Set<String>()
        var result = TokenTotals(now: now)
        let cutoff = now.addingTimeInterval(-9 * 86_400)

        for projectDir in projectDirs {
            guard !Task.isCancelled else { return TokenTotals() }
            // 防止误传 ~/.gemini 根目录时扫入 Antigravity 目录
            guard !projectDir.lastPathComponent.lowercased().hasPrefix("antigravity") else { continue }
            guard let dirInfo = try? projectDir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  dirInfo.isDirectory == true, dirInfo.isSymbolicLink != true else { continue }

            let chatsDir = projectDir.appendingPathComponent("chats", isDirectory: true)
            guard let chatInfo = try? chatsDir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  chatInfo.isDirectory == true, chatInfo.isSymbolicLink != true,
                  let files = try? fm.contentsOfDirectory(
                    at: chatsDir,
                    includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                  ) else { continue }

            for file in files {
                guard !Task.isCancelled else { return TokenTotals() }
                let name = file.lastPathComponent
                let ext = file.pathExtension.lowercased()
                guard name.hasPrefix("session-"), ext == "json" || ext == "jsonl" else { continue }
                guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true,
                      let modified = info.contentModificationDate, modified >= cutoff,
                      let size = info.fileSize, size > 0, size <= 64 * 1024 * 1024 else { continue }

                let log: FileLog
                if let saved = previous[file], saved.modified == modified, saved.size == size {
                    log = saved
                } else if let events = (ext == "jsonl" ? parser.readJSONL(file, fallback: modified) : parser.readJSON(file, fallback: modified)) {
                    log = FileLog(modified: modified, size: size, events: events)
                } else {
                    continue
                }
                updated[file] = log
                parser.add(log.events, validKeys: validKeys, through: now, seen: &seen, to: &result)
            }
        }

        if !Task.isCancelled {
            cache.withLock { [updated] state in
                for (url, log) in updated {
                    if let existing = state[url],
                       existing.modified > log.modified || (existing.modified == log.modified && existing.size > log.size) {
                        continue
                    }
                    state[url] = log
                }
                state = state.filter { url, log in
                    updated[url] != nil || (log.modified >= cutoff && FileManager.default.fileExists(atPath: url.path))
                }
            }
        }

        return result
    }

    private struct Parser {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        let day = DateFormatter()
        let tokensMarker = Array("\"tokens\"".utf8)
        let sessionMarker = Array("\"session".utf8)

        init() {
            fractional.formatOptions.insert(.withFractionalSeconds)
            day.locale = Locale(identifier: "en_US_POSIX")
            day.calendar = .current
            day.timeZone = .current
            day.dateFormat = "yyyy-MM-dd"
        }

        func readJSON(_ url: URL, fallback: Date) -> [Event]? {
            guard let data = try? Data(contentsOf: url),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }
            let sessionID = (root["sessionId"] as? String) ?? (root["session_id"] as? String) ?? url.lastPathComponent
            let sessionDate = parseDate(root["lastUpdated"] ?? root["updatedAt"] ?? root["startTime"] ?? root["createdAt"]) ?? fallback

            if let rawMessages = root["messages"] as? [Any] {
                let messages = rawMessages.compactMap { $0 as? [String: Any] }
                return extractMessages(messages, sessionID: sessionID, fallbackDate: sessionDate)
            }
            if let tokens = root["tokens"] as? [String: Any],
               let usage = parseTokens(tokens) {
                let date = parseDate(root["timestamp"]) ?? sessionDate
                return [Event(date: date, dedupID: sessionID, usage: usage)]
            }
            return []
        }

        func readJSONL(_ url: URL, fallback: Date) -> [Event]? {
            guard let file = fopen(url.path, "r") else { return nil }
            var line: UnsafeMutablePointer<CChar>?
            var capacity = 0
            defer { free(line); fclose(file) }

            var sessionID = url.lastPathComponent
            var orderedIDs: [String] = []
            var keyedEvents: [String: Event] = [:]
            var unkeyedEvents: [Event] = []

            func appendEvent(_ event: Event) {
                if let id = event.dedupID {
                    if keyedEvents[id] == nil { orderedIDs.append(id) }
                    keyedEvents[id] = event
                } else {
                    unkeyedEvents.append(event)
                }
            }

            while !Task.isCancelled {
                let length = getline(&line, &capacity, file)
                guard length > 0, let bytes = line else { break }
                let hasTokens = tokensMarker.withUnsafeBytes { memmem(bytes, length, $0.baseAddress!, $0.count) != nil }
                let hasSession = !hasTokens && sessionMarker.withUnsafeBytes { memmem(bytes, length, $0.baseAddress!, $0.count) != nil }
                guard hasTokens || hasSession else { continue }

                let data = Data(bytesNoCopy: bytes, count: length, deallocator: .none)
                guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let sid = (row["sessionId"] as? String) ?? (row["session_id"] as? String), !sid.isEmpty {
                    sessionID = sid
                }
                guard hasTokens else { continue }

                let lineDate = parseDate(row["timestamp"] ?? row["lastUpdated"] ?? row["updatedAt"]) ?? fallback
                if let rawMessages = row["messages"] as? [Any] {
                    let messages = rawMessages.compactMap { $0 as? [String: Any] }
                    for event in extractMessages(messages, sessionID: sessionID, fallbackDate: lineDate) {
                        appendEvent(event)
                    }
                    continue
                }
                if let message = row["message"] as? [String: Any],
                   let tokens = message["tokens"] as? [String: Any],
                   let usage = parseTokens(tokens) {
                    let msgDate = parseDate(message["timestamp"]) ?? lineDate
                    let msgID = (message["id"] as? String) ?? (message["messageId"] as? String) ?? (row["id"] as? String)
                    let dedup = msgID.flatMap { $0.isEmpty ? nil : "\(sessionID)|\($0)" }
                    appendEvent(Event(date: msgDate, dedupID: dedup, usage: usage))
                    continue
                }
                if let tokens = row["tokens"] as? [String: Any],
                   let usage = parseTokens(tokens) {
                    let msgID = (row["id"] as? String) ?? (row["messageId"] as? String)
                    let dedup = msgID.flatMap { $0.isEmpty ? nil : "\(sessionID)|\($0)" }
                    appendEvent(Event(date: lineDate, dedupID: dedup, usage: usage))
                }
            }
            guard !Task.isCancelled, ferror(file) == 0 else { return nil }
            return orderedIDs.compactMap { keyedEvents[$0] } + unkeyedEvents
        }

        private func extractMessages(_ messages: [[String: Any]], sessionID: String, fallbackDate: Date) -> [Event] {
            var events: [Event] = []
            for msg in messages {
                guard let tokens = msg["tokens"] as? [String: Any],
                      let usage = parseTokens(tokens) else { continue }
                let date = parseDate(msg["timestamp"]) ?? fallbackDate
                let msgID = (msg["id"] as? String) ?? (msg["messageId"] as? String)
                let dedup = msgID.flatMap { $0.isEmpty ? nil : "\(sessionID)|\($0)" }
                events.append(Event(date: date, dedupID: dedup, usage: usage))
            }
            return events
        }

        private func parseTokens(_ dict: [String: Any]) -> Usage? {
            func count(_ value: Any?) -> Int64 {
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return 0 }
                return max(0, min(n.int64Value, Int64.max / 4))
            }
            let rawInput = count(dict["input"])
            let rawOutput = count(dict["output"])
            let cached = count(dict["cached"])
            let thoughts = count(dict["thoughts"])
            let tool = count(dict["tool"])
            let rawTotal = count(dict["total"])

            let output = TokenTotals.saturatingAdd(rawOutput, TokenTotals.saturatingAdd(thoughts, tool))
            let total = rawTotal > 0 ? rawTotal : TokenTotals.saturatingAdd(rawInput, TokenTotals.saturatingAdd(output, cached))
            guard total > 0 else { return nil }

            // 兼容 rawInput 已包含 cached 与不包含 cached 两种常见日志格式
            let input: Int64
            if rawTotal > 0 && cached > 0 && TokenTotals.saturatingAdd(rawInput, output) == rawTotal {
                input = max(0, rawInput - cached)
            } else {
                input = rawInput
            }
            return (input, output, cached, total)
        }

        private func parseDate(_ raw: Any?) -> Date? {
            if let str = raw as? String {
                return fractional.date(from: str) ?? plain.date(from: str)
            }
            if let epoch = UsageNumber.value(raw) {
                return UsageTimestamp.unix(epoch > 10_000_000_000 ? epoch / 1000.0 : epoch)
            }
            return nil
        }

        func add(_ events: [Event], validKeys: Set<String>, through now: Date, seen: inout Set<String>, to result: inout TokenTotals) {
            for record in events where record.date <= now {
                let key = day.string(from: record.date)
                guard validKeys.contains(key) else { continue }
                if let id = record.dedupID, !id.isEmpty, !seen.insert(id).inserted { continue }
                result.add(record.usage, at: record.date, dayKey: key)
            }
        }
    }
}
