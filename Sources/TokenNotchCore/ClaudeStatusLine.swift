import Foundation

/// 仅在用户点击设置页按钮后运行。保留已有状态行及其配置，只落盘额度字段。
public enum ClaudeStatusLine {
    private enum InstallationError: Error { case invalidSettings, unsupportedHook }
    private static let command = #""$HOME/.tokennotch/claude_statusline_sync.sh""#
    private static let oldPrefix = #"tee "$HOME/.tokennotch/claude_rate_limits.json" | "#
    private static let script = #"""
    #!/bin/bash
    umask 077
    dir="$HOME/.tokennotch"
    payload=$(/bin/cat)
    if tmp=$(/usr/bin/mktemp "$dir/usage.XXXXXXXX"); then
        trap '/bin/rm -f "$tmp"' EXIT
        if printf '%s' "$payload" | /usr/bin/plutil -extract rate_limits json -o "$tmp" - 2>/dev/null; then
            /bin/mv -f "$tmp" "$dir/claude_rate_limits.json"
        elif [[ "$payload" =~ ^[[:space:]]*\{ ]] && printf '%s' "$payload" | /usr/bin/plutil -convert json -o - - >/dev/null 2>&1; then
            # 收到有效会话但没有订阅额度。清空上一账号的读数，截断或无效的输入不改动快照。
            printf '{}\n' > "$tmp" && /bin/mv -f "$tmp" "$dir/claude_rate_limits.json"
        fi
    fi
    if [[ "$1" == "--forward" ]]; then printf '%s\n' "$payload"; fi
    """#

    public static func isInstalled(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let scriptURL = home.appendingPathComponent(".tokennotch/claude_statusline_sync.sh")
        guard FileManager.default.isExecutableFile(atPath: scriptURL.path),
              let data = try? Data(contentsOf: home.appendingPathComponent(".claude/settings.json")),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hook = root["statusLine"] as? [String: Any],
              (hook["type"] as? String ?? "command") == "command",
              let value = hook["command"] as? String else { return false }
        return value == command || value == scriptURL.path || value.hasPrefix(command + " --forward | ")
    }

    public static func install(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let fm = FileManager.default
        let directory = home.appendingPathComponent(".tokennotch", isDirectory: true)
        let scriptURL = directory.appendingPathComponent("claude_statusline_sync.sh")
        let claude = home.appendingPathComponent(".claude", isDirectory: true)
        let file = claude.appendingPathComponent("settings.json")
        var root: [String: Any] = [:]
        if fm.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            guard let existing = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw InstallationError.invalidSettings
            }
            root = existing
        }
        var hook: [String: Any] = ["type":"command", "command":command]
        if let value = root["statusLine"] {
            guard let saved = value as? [String: Any], (saved["type"] as? String ?? "command") == "command",
                  var previous = saved["command"] as? String, !previous.isEmpty else {
                throw InstallationError.unsupportedHook
            }
            hook = saved
            while previous.hasPrefix(oldPrefix) { previous.removeFirst(oldPrefix.count) }
            let prefix = command + " --forward | "
            if previous == scriptURL.path || previous == command {
                hook["command"] = command
            } else if !previous.hasPrefix(prefix) {
                hook["command"] = prefix + previous
            }
        }
        root["statusLine"] = hook
        let output = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted])
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try fm.createDirectory(at: claude, withIntermediateDirectories: true)
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        try output.write(to: file, options: .atomic)
    }
}
