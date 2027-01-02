# Changelog

All notable changes to TokenNotch are documented in this file.

## [0.2.0] - 2027-01-02

### Added
- **Dual Quota Forecast Modes (Steady Pace default):** Added a Forecast Mode selector under **Settings → Appearance → Ring Order & Usage Planning**:
  - **Steady Pace (default):** Compares remaining quota directly against remaining time in the cycle (fixed 1/7 per day for weekly limits, 1/5 per hour for 5-hour limits, 1/30 per day for monthly limits), placing the white guide tick at the steady-pace mark and displaying buffer or amber overdraft labels.
  - **Dynamic Daily:** Rebalances remaining quota across remaining days/hours to show the updated daily or hourly target.
- **Over-Quota Auto-Popup & System Sound Alerts:** Automatically unfolds the panel (including rings folded under More), highlights the triggering ring card, and plays a native macOS system sound (`Glass`, `Pop`, `Ping`, `Funk`, or popup-only `Silent`) when usage exceeds pace/plan or drops below the low-quota threshold.
  - **Rate-limited & persisted:** Alerts trigger at most **once per 5-hour cycle** for 5-hour limits and **once per calendar day** for weekly/monthly/balance limits, persisted in `alert-history.json` to prevent duplicate alerts across refreshes or app restarts. Automatically muted and suppressed in Recording Mode and Demo Mode.
  - Added an inline **Preview** button in Settings to test the sound and auto-popup animation immediately.
- **Bilingual Documentation:** Added [README.en.md](README.en.md) alongside [README.md](README.md) with demo screenshots in `assets/`.

### Fixed
- **Missing weekly guide line on day rollover:** Fixed an issue where weekly quota windows (such as Codex) omitted the white pace marker on a new day before the first local session of that day was recorded.

## [0.1.0] - 2027-01-01

### Added
- Initial release of TokenNotch for macOS 13+ (Apple Silicon): floating screen-edge Liquid Glass / Obsidian Dark panel, dual-ring gauges, 7-day & hourly local token charts, bilingual ZH/EN settings, and support for Codex, Claude Code, Antigravity (`agy`), DeepSeek, OpenRouter, and custom third-party relays.
