import Foundation

/// agy usage --json 的 usage.total_tokens 只表示本次查询的消耗。
/// 订阅剩余额度在 command.data.groups 中，不能由 token 数或其他模型组推算。
enum AntigravityUsage {
    private typealias Object = [String: Any]

    static func parse(_ output: String) -> [QuotaGroup] {
        let raw = output.trimmingCharacters(in: .whitespacesAndNewlines)
        // CLI 启动提示有时在 JSON 前面。JSON 里的说明文字不能作为额度行解析。
        guard let start = raw.firstIndex(of: "{") else { return parseText(raw) }
        guard let root = try? JSONSerialization.jsonObject(with: Data(raw[start...].utf8)) as? Object,
              (root["status"] as? String ?? "SUCCESS").uppercased() == "SUCCESS" else { return [] }

        let command = root["command"] as? Object
        let data = command?["data"] as? Object
        let entries = data?["groups"] as? [Object] ?? []
        var groups: [QuotaGroup] = []
        for entry in entries {
            let name = entry["name"] as? String ?? ""
            var group = Group(name: name)
            for bucket in entry["buckets"] as? [Object] ?? [] {
                let id = bucket["id"] as? String ?? ""
                let window = bucket["window"] as? String ?? bucket["name"] as? String ?? ""
                guard let fraction = bucket["remaining_fraction"] as? NSNumber,
                      CFGetTypeID(fraction) != CFBooleanGetTypeID(),
                      (0...1).contains(fraction.doubleValue) else { continue }
                group.add(window: window, id: id, remaining: fraction.doubleValue * 100,
                          reset: resetDate(bucket["reset_time"] as? String))
            }
            if let value = group.value, !groups.contains(where: { $0.id == value.id }) {
                groups.append(value)
            }
        }
        if groups.isEmpty, let table = root["response"] as? String {
            return parseText(table)
        }
        return groups
    }

    /// 兼容命令返回的制表符分隔表和早期纯文本输出。
    private static func parseText(_ raw: String) -> [QuotaGroup] {
        let clean = raw.replacingOccurrences(of: #"\x1B\[[0-9;?]*[A-Za-z]"#, with: "",
                                             options: .regularExpression)
        var groups: [Group] = []
        for line in clean.split(whereSeparator: \.isNewline) {
            let fields = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            let isTable = fields.count >= 3
            let name = isTable ? fields[0] : ""
            let value = isTable ? fields[2] : String(line)
            guard let match = value.range(of: #"(?<![\d.-])[0-9]+(?:\.[0-9]+)?\s*%"#, options: .regularExpression),
                  let percent = Double(value[match].dropLast().trimmingCharacters(in: .whitespaces)),
                  (0...100).contains(percent) else { continue }
            // 例如 Weekly quota: 82% left, resets in 5h，后半段的 5h 仅是倒计时。
            let label = isTable ? fields[1] : String(value[..<match.lowerBound])
            let used = line.range(of: #"\bused\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            let remaining = used ? 100 - percent : percent
            let index = groups.firstIndex { $0.name == name } ?? groups.count
            if index == groups.count { groups.append(Group(name: name)) }
            groups[index].add(window: label, id: "", remaining: remaining,
                              reset: fields.count >= 4 ? resetDate(fields[3]) : nil)
        }
        return groups.compactMap(\.value)
    }

    private static func resetDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        if raw.contains(".") { formatter.formatOptions.insert(.withFractionalSeconds) }
        guard let date = formatter.date(from: raw), date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }

    private struct Group {
        let name: String
        var fiveHour: QuotaWindow?
        var weekly: QuotaWindow?
        var groupID: String?

        mutating func add(window: String, id: String, remaining: Double, reset: Date?) {
            let label = window.lowercased().replacingOccurrences(of: "-", with: " ")
            if id.hasSuffix("-5h") || label.contains("5h") || label.contains("5 hour") || label.contains("five hour") {
                if fiveHour == nil {
                    fiveHour = QuotaWindow(remainingPercent: remaining, resetsAt: reset, label: "5小时额度")
                }
            } else if id.hasSuffix("-weekly") || label.contains("week") || label.contains("7 day") {
                if weekly == nil {
                    weekly = QuotaWindow(remainingPercent: remaining, resetsAt: reset, label: "周额度")
                }
            }
            if id.hasPrefix("gemini-") { groupID = "ag-gemini" }
            if id.hasPrefix("3p-") { groupID = "ag-third-party" }
        }

        var value: QuotaGroup? {
            guard fiveHour != nil || weekly != nil else { return nil }
            let key = name.lowercased()
            let id: String
            if let groupID { id = groupID }
            else if key == "gemini models" || key == "gemini" { id = "ag-gemini" }
            else if key == "claude and gpt models" { id = "ag-third-party" }
            else { id = "ag-" + (key.isEmpty ? "default" : key) }
            return QuotaGroup(id: id, title: name, fiveHourWindow: fiveHour, weeklyWindow: weekly)
        }
    }
}
