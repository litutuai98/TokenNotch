import Foundation
import Darwin

/// 仅执行内建的用量命令。参数由代码提供，不运行 shell 或用户自定义脚本。
struct QuotaCLI {
    static func resolve(_ binary: String) -> String? {
        guard ["mmx", "bl", "arkcli", "grok"].contains(binary) else { return nil }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var locations = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin",
                         "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/.bun/bin",
                         "\(home)/.arkcli/bin", "\(home)/.bailian/bin", "\(home)/.grok/bin", "\(home)/bin"]
        let node = "\(home)/.nvm/versions/node"
        let versions = (try? fm.contentsOfDirectory(atPath: node)) ?? []
        locations += versions.filter { $0.first == "v" }.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { "\(node)/\($0)/bin" }
        return locations.map { "\($0)/\(binary)" }.first { fm.isExecutableFile(atPath: $0) }
    }

    let executable: String
    let timeout: TimeInterval

    enum Failure: Error {
        case timedOut, invalidOutput, unreadable
    }

    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    func run(arguments: [String]) async throws -> Output {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        // CLI 使用自己的登录状态。只传运行环境，避免把宿主的 API 密钥交给子进程。
        let allowed = Set(["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR",
                           "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "__CF_USER_TEXT_ENCODING"])
        var environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        environment["NO_COLOR"] = "1"
        environment["NO_UPDATE_NOTIFIER"] = "1"
        environment["DO_NOT_TRACK"] = "1"
        environment["ARKCLI_NO_TUI"] = "1"
        environment["ARKCLI_NO_UPDATE_NOTIFIER"] = "1"
        let dir = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        environment["PATH"] = "\(dir):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        var output = try Capture(stdout)
        var diagnostic = try Capture(stderr)
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
        }

        let deadline = ContinuousClock.now + .seconds(timeout)
        while process.isRunning {
            guard ContinuousClock.now < deadline else { throw Failure.timedOut }
            try output.drain()
            try diagnostic.drain()
            try await Task.sleep(for: .milliseconds(50))
        }
        try output.drain()
        try diagnostic.drain()
        return Output(status: process.terminationStatus, stdout: output.text, stderr: diagnostic.text)
    }

    /// 非阻塞读取也避免在 CLI 派生进程继承管道时一直等不到 EOF。
    private struct Capture {
        let handle: FileHandle
        var data = Data()
        var text: String { String(decoding: data, as: UTF8.self) }

        init(_ pipe: Pipe) throws {
            handle = pipe.fileHandleForReading
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                throw Failure.unreadable
            }
        }

        mutating func drain() throws {
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let count = read(handle.fileDescriptor, &buffer, buffer.count)
                if count == 0 || (count < 0 && errno == EAGAIN) { return }
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.unreadable }
                guard data.count + count <= 512 * 1024 else { throw Failure.invalidOutput }
                data.append(buffer, count: count)
            }
        }
    }
}
