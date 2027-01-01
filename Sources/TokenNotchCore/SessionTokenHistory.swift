import Darwin
import Foundation
import os

/// 共享 Codex / Claude Code 的逐行扫描和缓存。缓存仅含日期、计数和去重所需的消息 ID。
struct SessionTokenHistory: Sendable {
    typealias Usage = (input: Int64, output: Int64, cached: Int64, total: Int64)
    private struct Event: Sendable {
        let date: Date
        let messageID: String?
        let usage: Usage
    }
    private struct Revision: Equatable, Sendable {
        let inode: UInt64
        let size: Int64
        let modified: Date
        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            inode = info.st_ino
            size = info.st_size
            modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        }
    }
    private struct FileEvents: Sendable {
        let revision: Revision
        let events: [Event]
    }

    let kind: ProviderKind
    let root: URL
    private let cache = OSAllocatedUnfairLock(initialState: [URL: FileEvents]())

    func totals(validKeys: Set<String>, now: Date) -> TokenTotals {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles]) else { return TokenTotals() }
        let parser = Parser(kind: kind)
        let previous = cache.withLock { $0 }
        var updated: [URL: FileEvents] = [:]
        var seen = Set<String>()
        var result = TokenTotals(now: now)
        let cutoff = now.addingTimeInterval(-9 * 86_400)
        for case let url as URL in files {
            guard !Task.isCancelled else { return TokenTotals() }
            guard url.pathExtension == "jsonl", let revision = Revision(url), revision.modified >= cutoff else { continue }
            let log: FileEvents
            if let saved = previous[url], saved.revision == revision {
                log = saved
            } else if let events = parser.read(url, fallback: revision.modified) {
                log = FileEvents(revision: revision, events: events)
            } else {
                continue
            }
            updated[url] = log
            parser.add(log.events, validKeys: validKeys, through: now, seen: &seen, to: &result)
        }
        if !Task.isCancelled {
            cache.withLock { [updated] state in
                for (url, log) in updated {
                    if let existing = state[url],
                       existing.revision != log.revision,
                       existing.revision.modified > log.revision.modified {
                        continue
                    }
                    state[url] = log
                }
                state = state.filter { url, log in
                    updated[url] != nil || (log.revision.modified >= cutoff && FileManager.default.fileExists(atPath: url.path))
                }
            }
        }
        return result
    }

    /// 内存输入与磁盘扫描走同一套解析和去重逻辑。
    static func accumulate(_ content: String, kind: ProviderKind, fallback: Date?, validKeys: Set<String>,
                           seen: inout Set<String>, into result: inout [String: Usage]) {
        let parser = Parser(kind: kind)
        var running: Int64 = 0
        let events = content.split(whereSeparator: \.isNewline).compactMap {
            parser.event(Data($0.utf8), fallback: fallback, running: &running)
        }
        var totals = TokenTotals(days: result)
        parser.add(events, validKeys: validKeys, through: .distantFuture, seen: &seen, to: &totals)
        result = totals.days
    }

    private struct Parser {
        let kind: ProviderKind
        let marker: [UInt8]
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        let day = DateFormatter()

        init(kind: ProviderKind) {
            self.kind = kind
            marker = Array((kind == .codex ? "\"last_token_usage\"" : "\"usage\"").utf8)
            fractional.formatOptions.insert(.withFractionalSeconds)
            day.locale = Locale(identifier: "en_US_POSIX")
            day.calendar = .current
            day.timeZone = .current
            day.dateFormat = "yyyy-MM-dd"
        }

        func read(_ url: URL, fallback: Date) -> [Event]? {
            guard let file = fopen(url.path, "r") else { return nil }
            var line: UnsafeMutablePointer<CChar>?
            var capacity = 0
            defer { free(line); fclose(file) }
            var running: Int64 = 0
            var events: [Event] = []
            while !Task.isCancelled {
                let length = getline(&line, &capacity, file)
                guard length > 0, let bytes = line else { break }
                // 图片和工具输出可占数百 MB，不将整份日志转换成 Swift String。
                guard marker.withUnsafeBytes({ memmem(bytes, length, $0.baseAddress!, $0.count) != nil }) else { continue }
                let data = Data(bytesNoCopy: bytes, count: length, deallocator: .none)
                if let record = event(data, fallback: fallback, running: &running) { events.append(record) }
            }
            return Task.isCancelled || ferror(file) != 0 ? nil : events
        }

        func event(_ data: Data, fallback: Date?, running: inout Int64) -> Event? {
            guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let stamp = (row["timestamp"] as? String).flatMap { fractional.date(from: $0) ?? plain.date(from: $0) }
            func count(_ value: Any?) -> Int64 {
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return 0 }
                return max(0, min(n.int64Value, Int64.max / 4))
            }
            if kind == .codex {
                guard let payload = row["payload"] as? [String: Any], payload["type"] as? String == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let usage = info["last_token_usage"] as? [String: Any], let date = stamp ?? fallback else { return nil }
                let cumulative = count((info["total_token_usage"] as? [String: Any])?["total_tokens"])
                if cumulative > 0 {
                    guard cumulative != running else { return nil }
                    running = cumulative
                }
                let allInput = count(usage["input_tokens"])
                let cached = count(usage["cached_input_tokens"])
                let output = count(usage["output_tokens"])
                let raw = count(usage["total_tokens"])
                let total = raw > 0 ? raw : TokenTotals.saturatingAdd(allInput, output)
                guard total > 0 else { return nil }
                return Event(date: date, messageID: nil, usage: (max(0, allInput - cached), output, cached, total))
            }
            guard let message = row["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any], let date = stamp else { return nil }
            let input = count(usage["input_tokens"])
            let output = count(usage["output_tokens"])
            let cached = TokenTotals.saturatingAdd(count(usage["cache_creation_input_tokens"]), count(usage["cache_read_input_tokens"]))
            let total = TokenTotals.saturatingAdd(input, TokenTotals.saturatingAdd(output, cached))
            guard total > 0 else { return nil }
            return Event(date: date, messageID: message["id"] as? String, usage: (input, output, cached, total))
        }

        func add(_ events: [Event], validKeys: Set<String>, through now: Date, seen: inout Set<String>, to result: inout TokenTotals) {
            for record in events where record.date <= now {
                let key = day.string(from: record.date)
                guard validKeys.contains(key) else { continue }
                if let id = record.messageID, !id.isEmpty, !seen.insert(id).inserted { continue }
                result.add(record.usage, at: record.date, dayKey: key)
            }
        }
    }
}
