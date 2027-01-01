# TokenNotch

[简体中文](README.md) | English

A macOS screen-edge monitor for AI subscription quotas, API balances, and local Token usage.

**Requires macOS 13 or later and Apple Silicon (M-series).** The current package is arm64 only and has been verified on the developer’s Apple Silicon Mac. Intel Macs have not been built or tested and cannot run this package. Other models and macOS versions have not been individually verified.

## Screenshots

<img src="assets/today-hours.png" alt="Hourly usage demo" width="320"> <img src="assets/week-days.png" alt="Seven-day usage demo" width="320">

Rendered from the current version with demo data; no real account or balance is shown.

## Why TokenNotch

- Native macOS experience, built with Swift and SwiftUI, with screen-edge docking and customizable rings.
- A compact overview of supported quotas, balances and available local Token history.
- Local-first session statistics for Codex and Claude Code; Antigravity uses the signed-in `agy` tool.
- Small package: the tested ZIP is about 1.44 MiB. Runtime usage depends on configuration.

## Resource usage

On a MacBook Air (Apple M3, 24 GB unified memory), macOS 26.7.3, six background `ps` samples taken five seconds apart after around 34 minutes showed **79.2–91.0 MiB RSS** and **0.0–0.4% instantaneous CPU**. Panel and refresh state were not confirmed. These are not peaks, averages or guarantees. RSS differs from Activity Monitor memory and excludes some shared GPU memory. No reliable per-app GPU memory measurement was available. The tested ZIP is about **1.44 MiB** and the extracted app uses about **5.7 MiB** of disk space; sizes vary by version.

## Installation

Download `TokenNotch-macos.zip` from [Releases](../../releases), unzip it and move TokenNotch.app to Applications. The app is ad-hoc signed and not notarized by Apple. Verify the download source and follow [Apple’s instructions](https://support.apple.com/en-us/102445) if macOS blocks the first launch.

## Sources and privacy

Codex and Claude Code read local session logs; Antigravity calls the installed and signed-in `agy usage --json`. Today and seven-day charts require local session data. DeepSeek, OpenRouter and custom relays currently provide balances rather than hourly Token history.

Default sources do not require Accessibility, Screen Recording, Notifications or Full Disk Access. Optional Claude status-line integration modifies `~/.claude/settings.json` after confirmation.

API keys for balance queries are stored in `~/Library/Application Support/TokenNotch/api_keys.json` with 0600 permissions. **They are not encrypted or stored in Keychain**; programs running as the same macOS user can read them. Prefer read-only or limited keys.

Enabled sources refresh at startup and every 60 seconds by default. Settings allow customization of rings, sources and appearance.

## Build and contribute

Requires macOS 13+ and Swift 5.10 developer tools. Run `swift build -c release`, then `bash scripts/build_app.sh`. Run `swift run TokenNotchTestRunner` for tests. Intel builds are not currently provided.

Please share bugs and ideas in [Issues](../../issues); remove API keys and private data from reports. See [CONTRIBUTING.md](CONTRIBUTING.md). Licensed under [MIT](LICENSE); third-party notices are in [ThirdPartyNotices.txt](ThirdPartyNotices.txt).
