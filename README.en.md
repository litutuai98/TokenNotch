# TokenNotch

[简体中文](README.md) | English

TokenNotch is a macOS screen-edge monitor for AI subscription quotas, API balances, and available local Token usage history.

**Requirements: macOS 13 or later and an Apple Silicon Mac (M-series).** The current installer contains only an arm64 executable and has been verified on the developer's Apple Silicon Mac. An Intel build has not been produced or tested, and this package cannot run on Intel Macs. Other macOS versions and Mac models have not been individually verified. Current version: **0.2.0** (see [CHANGELOG.md](CHANGELOG.md)).

## Screenshots

<img src="assets/today-hours.png" alt="Hourly usage demo" width="320"> <img src="assets/week-days.png" alt="Seven-day usage demo" width="320">

These screenshots use demo data rendered from the current version; no real account data or balances are shown.

## Why TokenNotch

- **Native macOS experience:** built with Swift and SwiftUI, with screen-edge docking, ring overview, and customizable appearance.
- **One compact view:** see supported quotas, balances, and Token usage when local history is available.
- **Local-first sources:** Codex and Claude Code history comes from local logs; Antigravity uses the signed-in `agy` tool.
- **Small package:** the tested ZIP is about 1.44 MiB. Runtime usage depends on settings and workload; see the sample below.

## Resource usage

One background sample on a MacBook Air (Apple M3, 24 GB unified memory), macOS 26.7.3, after approximately 34 minutes of runtime: six `ps` samples taken five seconds apart showed **79.2–91.0 MiB RSS** and **0.0–0.4% instantaneous CPU**. The panel and refresh state were not confirmed; these are not peak or average figures and are not a performance guarantee. RSS differs from Activity Monitor's memory metric and does not include all shared GPU memory.

Apple Silicon uses unified memory; a reliable per-app GPU memory measurement was not available. The local ZIP is approximately **1.44 MiB** and the extracted app uses approximately **5.7 MiB** of disk space; sizes vary by version.

## Installation

Once a release is available, download `TokenNotch-macos.zip` from [Releases](../../releases), unzip it, and drag `TokenNotch.app` into Applications. Click or hover over the thin line at the top of the screen to open the rings. Position, appearance, order, and sources can be changed in Settings.

The package is ad-hoc signed and **not notarized by Apple**. If macOS blocks the first launch, verify that the download came from this repository, then use “Open Anyway” in System Settings → Privacy & Security. See [Apple's instructions](https://support.apple.com/en-us/102445). Do not disable system-wide security checks.

## Permissions and privacy

- The default sources do not require Accessibility, Screen Recording, Notifications, or Full Disk Access. Recording mode hides numbers on screen; it does not record the screen.
- Codex and Claude Code read local session logs from `~/.codex/sessions` and `~/.claude/projects`. Optional Claude status-line integration modifies `~/.claude/settings.json` after confirmation. Antigravity calls the installed, signed-in `agy usage --json` tool. A protected folder chosen as a source may require separate macOS permission.
- DeepSeek, OpenRouter, and custom relay balance queries can use an API address and key supplied by the user. The key is stored locally in `~/Library/Application Support/TokenNotch/api_keys.json` with `0600` permissions. **It is not stored in Keychain and is not encrypted**; programs running as the same macOS user can read it. Prefer read-only or spending-limited keys. TokenNotch does not read other apps' saved keys.
- Settings and caches stay on the Mac. Demo mode pauses live queries.

## Sources and usage charts

| Source | Ring | Today / seven-day Token chart |
| --- | --- | --- |
| Codex | Subscription quota or optional third-party API balance | Local Codex session logs |
| Claude Code | Subscription quota or optional third-party API balance | Local Claude Code session logs |
| Antigravity | Five-hour and weekly quota returned by `agy usage --json` | Local Antigravity session logs |
| DeepSeek | Platform balance | No hourly Token data currently |
| OpenRouter | Available credits | No hourly Token data currently |
| Custom relay | Balance from a compatible billing endpoint | No common Token history interface |

Balance and Token usage are different measurements. The [DeepSeek balance API](https://api-docs.deepseek.com/api/get-user-balance/) does not provide a per-request Token history. TokenNotch's OpenRouter integration currently reads balances only; its [Activity API](https://openrouter.ai/docs/guides/features/activity) requires a separate Management API key and is not integrated. Relay billing formats differ. The app does not infer Token counts from balance changes. Codex and Claude charts represent all available local sessions, not necessarily the current key or relay.

Codex, Antigravity, and Claude Code are enabled by default. Enable DeepSeek, OpenRouter, and custom relays in Rings. For a custom relay, enter its API address and key under Usage Sources, test the connection, and save. Common billing formats are detected automatically; advanced settings allow a custom read-only endpoint and field. A model endpoint without a billing endpoint cannot provide balance information.

## Display and refresh

Defaults include liquid glass, sunset colors, compact rings, animated highlights, and a 38 pt thin indicator. The three core rings are pinned; other enabled sources are under More. Rings show remaining percentage and turn red below 20%. Existing user choices are preserved.

Enabled sources are read at startup and refreshed every 60 seconds by default. Hovering shows the most recent result; sending a message does not itself trigger a refresh. Refresh manually in a detail card or Settings. Usage charts appear only when corresponding local session data is available.

## Build from source

Requires macOS 13+ and Xcode developer tools capable of building a Swift 5.10 package:

```bash
swift build -c release
./scripts/build_app.sh
open dist/TokenNotch.app
```

Run the test runner with `swift run TokenNotchTestRunner`. Intel builds and testing are not currently provided.

## Feedback and contributions

Please share bugs, ideas, and provider requests in [Issues](../../issues). Include your macOS version, source, and expected and actual behavior. Remove API keys, account details, private endpoint addresses, and session content from screenshots and logs. See [CONTRIBUTING.md](CONTRIBUTING.md) before contributing.

The project uses the [MIT License](LICENSE). Trademarks belong to their owners; third-party icon notices are in [ThirdPartyNotices.txt](ThirdPartyNotices.txt).
