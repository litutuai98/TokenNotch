import Foundation

/// 只描述公开的查询规则，不接受完整 URL、任意请求头、模板或脚本。
public struct CustomBilling: Codable, Equatable, Sendable {
    public var path = "/api/user/balance"
    public var method = "GET"
    public var auth = "bearer"
    public var field = ""
    public var usedField: String = ""
    public var totalField: String = ""
    public var unit = "¥"
    public var divisor: Double = 1
    public init() {}

    enum CodingKeys: String, CodingKey {
        case path, method, auth, field, usedField, totalField, unit, divisor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? "/api/user/balance"
        method = try c.decodeIfPresent(String.self, forKey: .method) ?? "GET"
        auth = try c.decodeIfPresent(String.self, forKey: .auth) ?? "bearer"
        field = try c.decodeIfPresent(String.self, forKey: .field) ?? ""
        usedField = try c.decodeIfPresent(String.self, forKey: .usedField) ?? ""
        totalField = try c.decodeIfPresent(String.self, forKey: .totalField) ?? ""
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? "¥"
        divisor = try c.decodeIfPresent(Double.self, forKey: .divisor) ?? 1
    }

    public var fingerprint: String {
        [path, method, auth, field, usedField, totalField, unit, String(divisor)].joined(separator: "|")
    }

    public enum QueryError: LocalizedError {
        case invalid, auth, redirect, unavailable, invalidResponse, rateLimit, missing
        public var errorDescription: String? {
            switch self {
            case .invalid: return "请检查 HTTPS 地址、查询路径、认证方式和密钥格式"
            case .auth: return "请检查密钥、认证方式和账单查询权限"
            case .redirect: return "已阻止余额接口跳转，请直接填写正确地址"
            case .unavailable: return "无法查询余额，请检查网络或账单接口"
            case .invalidResponse: return "接口未返回有效的账单 JSON，请检查地址和权限"
            case .rateLimit: return "查询频率过高，请稍后重试"
            case .missing: return "未找到有效余额，请检查字段和换算比例"
            }
        }
    }

    public func endpoint(origin: String) -> URL? {
        guard ["GET", "POST"].contains(method),
              ["bearer", "x-api-key"].contains(auth),
              (2...192).contains(path.utf8.count),
              path.hasPrefix("/"),
              !path.contains("//") else { return nil }
        let raw = origin + path
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text == raw,
              text.utf8.count <= 512,
              !text.contains(where: { $0.isWhitespace }),
              !text.contains("%"),
              !text.contains("\\"),
              !text.contains("@"),
              !text.contains("?"),
              !text.contains("#"),
              let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(),
              scheme == "https",
              let host = parts.host?.lowercased(),
              !host.isEmpty,
              parts.user == nil,
              parts.password == nil,
              parts.query == nil,
              parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }

        let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        let permitted = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let blockedPrefixes = ["sk-", "sk_", "xai-", "bearer", "api_key", "api-key", "apikey", "secret", "access_token", "auth-"]
        let segments = parts.path.split(separator: "/") + host.split(separator: ".")
        for segment in segments {
            let name = segment.lowercased()
            guard segment.unicodeScalars.allSatisfy(permitted.contains) || (loopback && name.contains(":")),
                  name != ".",
                  name != "..",
                  segment.utf8.count <= 32,
                  !blockedPrefixes.contains(where: { name.hasPrefix($0) }) else { return nil }
        }
        guard let url = parts.url,
              url.absoluteString == raw,
              url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    public static func isValidPath(_ path: String) -> Bool {
        guard (1...192).contains(path.utf8.count) else { return false }
        let parts = path.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count <= 8 && parts.allSatisfy { part in
            if let i = Int(part), (0..<100).contains(i), String(i) == part { return true }
            return Self.publicName(String(part))
        }
    }

    public var isValid: Bool {
        guard endpoint(origin: "https://example.invalid") != nil,
              ["¥", "$", "积分"].contains(unit),
              divisor.isFinite,
              divisor > 0,
              Self.isValidPath(field),
              (usedField.isEmpty || Self.isValidPath(usedField)),
              (totalField.isEmpty || Self.isValidPath(totalField)) else { return false }
        return true
    }

    private static func publicName(_ name: String) -> Bool {
        guard (1...32).contains(name.utf8.count), let first = name.first, !first.isNumber,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return false }
        let flat = name.lowercased().filter { $0.isLetter || $0.isNumber }
        if ["tokenbalance", "remainingtokens", "availabletokens", "tokenquota", "tokensleft",
            "totaltokens", "usedtokens", "tokenremaining", "tokenavailable"].contains(flat) {
            return true
        }
        guard !flat.isEmpty, !name.lowercased().hasPrefix("sk-"), !name.lowercased().hasPrefix("sk_"),
              !name.lowercased().hasPrefix("xai-"),
              !["key", "secret", "password", "passwd", "token", "bearer", "auth", "cookie", "session",
                "credential", "signature", "email", "phone", "mobile", "address", "username", "private"]
                .contains(where: flat.contains) else { return false }
        return !["id", "uid", "userid", "accountid", "code", "status", "timestamp", "time", "error"].contains(flat)
    }

    // 不序列化原始响应，仅暴露有限的字段路径给选择器。数字下标只匹配数组。
    static func amounts(in root: Any, key: String) throws -> [String: Double] {
        var fields: [String: Double] = [:]
        var remaining = 2048
        func visit(_ node: Any, path: String, depth: Int) throws {
            guard remaining > 0 else { throw QueryError.invalidResponse }
            remaining -= 1
            guard depth <= 8, path.utf8.count <= 192 else { return }
            if let object = node as? [String: Any] {
                guard object.count <= 512 else { throw QueryError.invalidResponse }
                for (name, value) in object where publicName(name) && !name.localizedCaseInsensitiveContains(key) {
                    try visit(value, path: path.isEmpty ? name : path + "." + name, depth: depth + 1)
                }
            } else if let array = node as? [Any] {
                for (index, value) in array.prefix(100).enumerated() {
                    try visit(value, path: (path.isEmpty ? "" : path + ".") + String(index), depth: depth + 1)
                }
            } else if !path.isEmpty, let value = UsageNumber.value(node), value >= 0,
                      value != Double(key), node as? String != key {
                fields[path] = value
            }
        }
        try visit(root, path: "", depth: 0)
        return fields
    }

    static func candidates(_ fields: [String: Double]) -> [String] {
        let terms = ["balance", "available", "remaining", "credit", "quota", "amount", "wallet", "left"]
        func rank(_ path: String) -> Int {
            let leaf = path.split(separator: ".").last?.lowercased() ?? ""
            return terms.firstIndex(where: leaf.contains) ?? terms.count
        }
        return Array(fields.keys.sorted { (rank($0), $0) < (rank($1), $1) }.prefix(48))
    }
}
