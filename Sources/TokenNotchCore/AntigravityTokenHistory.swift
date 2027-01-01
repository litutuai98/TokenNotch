import Darwin
import Foundation
import os

/// 仅保留时间、步骤编号和三个计数。每次刷新重新汇总，文件没有变化时复用解析结果。
struct AntigravityTokenHistory: Sendable {
    private struct Row: Decodable {
        let created_at: String
        let step_index: Int?
        let status: String?
        let input_tokens: UInt32?
        let output_tokens: UInt32?
        let cache_read_tokens: UInt32?
    }

    // 回退会话后步骤编号可能复用，不能仅凭 step_index 去重。
    private struct Event: Hashable, Sendable {
        let time: Date
        let step: Int?
        let input: Int64
        let output: Int64
        let cached: Int64
    }

    private struct Log: Sendable {
        let modified: Date
        let size: Int
        let events: [Event]
    }

    private let roots: [URL]
    private let cache = OSAllocatedUnfairLock(initialState: [URL: Log]())

    init(roots: [URL]) {
        self.roots = roots
    }

    func totals(now: Date) -> TokenTotals {
        let calendar = Calendar.current
        guard let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) else { return TokenTotals() }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.dateFormat = "yyyy-MM-dd"

        let previous = cache.withLock { $0 }
        var updated: [URL: Log] = [:]
        var sessions: [String: Set<Event>] = [:]
        let cutoff = min(now, Date()).addingTimeInterval(-9 * 86400)
        for root in roots {
            guard let directories = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for directory in directories {
                guard !Task.isCancelled else { return TokenTotals() }
                guard let info = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      info.isDirectory == true, info.isSymbolicLink != true else { continue }
                let logs = directory.appendingPathComponent(".system_generated/logs", isDirectory: true)
                // 同一会话的精简版与完整版记录相同计数，优先读小文件。不同客户端也可能共享会话。
                for name in ["transcript.jsonl", "transcript_full.jsonl"] {
                    let file = logs.appendingPathComponent(name)
                    guard let log = readLog(file, cutoff: cutoff, previous: previous[file]) else { continue }
                    updated[file] = log
                    let events = log.events.filter { $0.time >= start && $0.time <= now }
                    guard !events.isEmpty else { continue }
                    sessions[directory.lastPathComponent, default: []].formUnion(events)
                    break
                }
            }
        }
        guard !Task.isCancelled else { return TokenTotals() }
        cache.withLock { [updated] state in
            for (file, log) in updated {
                if let existing = state[file],
                   existing.modified > log.modified || (existing.modified == log.modified && existing.size > log.size) {
                    continue
                }
                state[file] = log
            }
            state = state.filter { file, log in
                updated[file] != nil || (log.modified >= cutoff && FileManager.default.fileExists(atPath: file.path))
            }
        }

        var result = TokenTotals(now: now)
        for events in sessions.values {
            for event in events {
                let key = day.string(from: event.time)
                // 逐步日志的输入不含缓存读取，输出已包含思考 Token。
                let total = TokenTotals.saturatingAdd(event.input, TokenTotals.saturatingAdd(event.output, event.cached))
                result.add((event.input, event.output, event.cached, total), at: event.time, dayKey: key)
            }
        }
        return result
    }

    private func readLog(_ url: URL, cutoff: Date, previous: Log?) -> Log? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                           .contentModificationDateKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let modified = info.contentModificationDate, modified >= cutoff,
              let size = info.fileSize, size > 0 else { return nil }
        if let previous, previous.modified == modified && previous.size == size { return previous }

        // 逐行读取，避免将整段会话（尤其是含工具输出的大日志）载入内存。
        guard let file = fopen(url.path, "r") else { return nil }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(buffer); fclose(file) }
        let decoder = JSONDecoder()
        let iso = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let marker = Data("_tokens\"".utf8)
        var events: [Event] = []
        while !Task.isCancelled {
            let length = getline(&buffer, &capacity, file)
            guard length > 0, let bytes = buffer else { break }
            let line = Data(bytesNoCopy: bytes, count: length, deallocator: .none)
            guard line.range(of: marker) != nil,
                  let row = try? decoder.decode(Row.self, from: line),
                  let time = iso.date(from: row.created_at) ?? fractional.date(from: row.created_at) else { continue }
            if let status = row.status, !["DONE", "COMPLETED", "SUCCESS", "SUCCEEDED", "FINISHED"].contains(status.uppercased()) {
                continue
            }
            let input = Int64(row.input_tokens ?? 0)
            let output = Int64(row.output_tokens ?? 0)
            let cached = Int64(row.cache_read_tokens ?? 0)
            guard TokenTotals.saturatingAdd(input, TokenTotals.saturatingAdd(output, cached)) > 0 else { continue }
            events.append(Event(time: time, step: row.step_index, input: input, output: output, cached: cached))
        }
        guard !Task.isCancelled, ferror(file) == 0 else { return nil }
        return Log(modified: modified, size: size, events: events)
    }
}
