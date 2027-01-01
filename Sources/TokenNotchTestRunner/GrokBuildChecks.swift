import Foundation
import TokenNotchCore

func testGrokBuildCLI() async throws {
    var existingAPI = RingItemConfig(id: "grok", kind: .grok, isEnabled: true,
                                     usageSource: .apiKey)
    existingAPI.keyRevision = "3B960F36-8D0F-4940-A54E-6A0A4330E7B7"
    existingAPI.keyEndpoint = "https://api.x.ai/v1"
    let migrated = try JSONDecoder().decode(AppSettings.self,
                                            from: JSONEncoder().encode(AppSettings(rings: [existingAPI])))
    try expect(migrated.rings.first(where: { $0.id == "grok" }) == nil,
               "Retired Grok API ring must not remain active after migration")
    let newRing = migrated.rings.first(where: { $0.id == "grokBuild" })
    try expect(newRing == nil, "Grok Build is no longer offered as a ring")
    let restoredAgain = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(migrated))
    try expectEqual(restoredAgain.rings.filter { $0.kind == .grokBuild }.count, 0)

    let config = RingItemConfig(id: "grokBuild", kind: .grokBuild, isEnabled: true)
    let now = ISO8601DateFormatter().date(from: "2030-06-01T12:00:00Z")!
    let valid = Data(#"{"status":"ok","plan":"Pro","period":"weekly","usedPercent":42.5,"resetsAt":"2030-06-08T00:00:00Z","payAsYouGo":{"mode":"disabled"},"partialFailure":null}"#.utf8)
    let parsed = GrokBuildProvider.parse(data: valid, config: config, now: now)
    try expectEqual(parsed?.status, .connected)
    try expectNear(parsed?.weeklyWindow?.remainingPercent ?? -1, 57.5)
    try expect(parsed?.fiveHourWindow == nil && parsed?.apiBalance == nil,
               "Weekly plan output must not fabricate a 5-hour limit or API balance")
    try expect(parsed?.weeklyWindow?.resetsAt != nil, "Reset timestamp must be retained")

    let invalid = [
        #"{"status":"error","period":"weekly","usedPercent":20,"resetsAt":"2030-06-08T00:00:00Z"}"#,
        #"{"status":"ok","period":"daily","usedPercent":20,"resetsAt":"2030-06-08T00:00:00Z"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":true,"resetsAt":"2030-06-08T00:00:00Z"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":"20","resetsAt":"2030-06-08T00:00:00Z"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":101,"resetsAt":"2030-06-08T00:00:00Z"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":-1,"resetsAt":"2030-06-08T00:00:00Z"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":20,"resetsAt":"2030-05-31T00:00:00Z"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":20,"resetsAt":"invalid"}"#,
        #"{"status":"ok","period":"weekly","usedPercent":20,"resetsAt":"2030-06-08T00:00:00Z","partialFailure":{"billing":"unavailable"}}"#,
        #"{"status":"ok","period":"weekly","resetsAt":"2030-06-08T00:00:00Z"}"#
    ]
    for raw in invalid {
        try expect(GrokBuildProvider.parse(data: Data(raw.utf8), config: config, now: now) == nil,
                   "Invalid CLI output must not appear connected: \(raw)")
    }

    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("mock-grok-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let executable = root.appendingPathComponent("grok")
    let marker = root.appendingPathComponent("args")
    let shell = "#!/bin/sh\nprintf '%s\\n' \"$*\" > \"\(marker.path)\"\ncat <<'JSON'\n\(String(decoding: valid, as: UTF8.self))\nJSON\n"
    try shell.write(to: executable, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let result = await GrokBuildProvider(executable: executable.path).fetch(config: config)
    try expectEqual(result.status, .connected)
    try expectEqual(try String(contentsOf: marker).trimmingCharacters(in: .whitespacesAndNewlines), "usage --json")
    try expect(result.weeklyWindow != nil, "Official CLI result should produce a weekly window")

    let oldVersion = "#!/bin/sh\necho 'grok usage cannot show your plan here yet' >&2\nexit 1\n"
    try oldVersion.write(to: executable, atomically: true, encoding: .utf8)
    let old = await GrokBuildProvider(executable: executable.path).fetch(config: config)
    try expect(!old.status.isHealthyConnection && old.weeklyWindow == nil,
               "An old Grok CLI must not inherit a previous successful quota")
}
