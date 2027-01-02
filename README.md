# TokenNotch

简体中文 | [English](README.en.md)

贴在 macOS 屏幕边缘的 AI 额度与余额监控工具。展开圆环即可查看剩余额度、重置时间、余额和已支持来源的 Token 用量。

**系统要求：macOS 13 或更新版本，Apple Silicon（M 系列芯片）。** 当前安装包仅包含 arm64 架构，已在开发者的 Apple Silicon Mac 上验证；Intel Mac 尚未构建或测试，不能使用此安装包。其他系统版本和机型尚未逐一验证。本项目使用 Swift 和 SwiftUI 构建，当前版本为 0.2.0（查看 [更新日志](CHANGELOG.md)）。

## 界面展示

今日逐小时用量和近 7 天用量：

<img src="assets/today-hours.png" alt="今日逐小时用量演示" width="320"> <img src="assets/week-days.png" alt="近七天用量演示" width="320">

图片使用当前版本的演示数据，不包含真实账号或余额。

## 为什么选择 TokenNotch

- **原生 macOS 体验**：使用 Swift 与 SwiftUI 开发，支持贴边收起、圆环概览和个性化外观。
- **信息集中**：在一个面板查看受支持来源的额度、余额，以及有本地记录的 Token 用量。
- **本机优先**：Codex、Claude Code 的会话统计来自本机日志；Antigravity 使用已登录的 `agy` 查询。
- **包体小巧**：本次构建的安装 ZIP 约 1.44 MiB。实际运行占用请参考下面的采样，结果会随配置变化。

## 资源占用参考

本机一次后台运行采样：MacBook Air（Apple M3、24 GB 统一内存）、macOS 26.7.3；进程已运行约 34 分钟，6 次采样间隔 5 秒。`ps` 显示驻留内存（RSS）约 **79.2–91.0 MiB**，CPU 瞬时读数为 **0.0–0.4%**。采样时未确认面板展开和刷新状态，因此这些数字不是峰值、平均值或性能保证，使用情况不同会变化。RSS 不等于“活动监视器”的内存占用，也不包含所有 GPU 共享内存。

Apple Silicon 使用统一内存，本次没有取得可靠的应用级独立显存数字，暂不列出显存占用。本机安装包 ZIP 约 **1.44 MiB**，解压后的应用约 **5.7 MiB**（文件系统占用；版本不同会变化）。

## 下载与安装

从 [Releases](../../releases) 下载 `TokenNotch-macos.zip`，解压后把 `TokenNotch.app` 拖入“应用程序”，然后打开。首次运行会在屏幕顶部显示极细提示线，点击或悬停即可展开圆环。设置窗口可以调整停靠位置、圆环顺序、来源和外观。

目前发布包采用临时签名，**尚未经过 Apple 公证**。如果 macOS 阻止首次打开，请先确认下载来自本仓库，再在“系统设置 → 隐私与安全性”中使用“仍要打开”；参见 [Apple 官方说明](https://support.apple.com/zh-cn/102445)。不要关闭整个系统的安全检查。

### 权限与数据

- 默认无需授予辅助功能、屏幕录制、通知或全盘访问权限。“录屏模式”只隐藏界面中的数字，不会录屏。
- Codex 读取本机 `~/.codex/sessions` 会话记录；Claude Code 读取 `~/.claude/projects` 会话记录。若启用 Claude 的状态行接入，应用经用户确认后配置 `~/.claude/settings.json` 来同步额度。Antigravity 调用**已安装且已登录**的官方 `agy usage --json`。这些默认来源一般不触发 macOS 隐私权限弹窗。若用户把数据源设在受保护目录，系统可能单独请求文件夹权限。
- DeepSeek、OpenRouter 和自定义中转站的余额查询需要用户自行输入 API 地址与 Key。只向用户确认的站点发送查询请求。Key 保存在本机 `~/Library/Application Support/TokenNotch/api_keys.json`，权限为 `0600`，**不是系统钥匙串，也不是加密存储**。同一 macOS 用户身份运行的程序可以读取该文件。建议使用只读或限额 Key。TokenNotch 不读取其他应用保存的密钥。
- 设置和缓存保存在本机。演示模式暂停真实查询。

## 支持的来源

| 来源 | 圆环显示 | 今日 / 7 天 Token 图 |
| --- | --- | --- |
| Codex | 官方订阅额度，或自选第三方 API 余额 | 本机 Codex 会话日志 |
| Claude Code | 官方订阅额度，或自选第三方 API 余额 | 本机 Claude Code 会话日志 |
| Antigravity | `agy usage --json` 返回的 5 小时和每周额度 | 本机 Antigravity 会话日志 |
| DeepSeek | 开放平台可用余额 | 暂无逐时 Token 数据 |
| OpenRouter | 可用点数 | 暂无逐时 Token 数据 |
| 自定义中转站 | 兼容账单接口返回的余额 | 暂无统一 Token 历史接口 |

**余额与 Token 用量是两种不同数据。** [DeepSeek 的余额接口](https://api-docs.deepseek.com/api/get-user-balance/)返回当前余额，不提供每次请求的时间和 Token 数量。当前 OpenRouter 接入也只读取余额；其更详细的 [Activity API](https://openrouter.ai/docs/guides/features/activity)需要单独的 Management API Key，尚未接入。中转站的账单格式各不相同。应用不会把余额差额换算为 Token 图，也无法补齐接入前的历史。Codex 或 Claude 切到第三方 API 余额模式时，若本机会话日志存在，图表仍统计对应客户端的**全部本机会话**，不保证只属于当前 Key 或中转站。

默认启用 Codex、Antigravity 和 Claude Code。DeepSeek、OpenRouter 和自定义中转站可在“圆环”里启用。新增中转站请到“用量来源”，填写 API 地址与 Key，先测试连接，再保存。余额接口可自动识别常见格式；特殊站点可展开高级设置手动指定只读账单路径及字段。只有模型调用接口而没有账单接口的地址无法查询余额。

## 显示与刷新

默认使用液态玻璃、落日配色、紧凑圆环、流光动画，以及长度 38 pt 的极细提示线。三个核心圆环默认固定在面板，其他已启用来源收在“更多”。圆环默认显示**剩余**百分比；实际剩余低于 20% 时标红。所有设置都可在应用内修改；已有用户的显式选择不会因更新被覆盖。

启动时读取启用的来源，之后默认每 60 秒刷新。悬停只显示最近结果，发送消息不会立即触发查询；详情卡和设置页可手动刷新。今日 / 7 天 Token 图只在有可用会话记录时出现，日志须由相应客户端写入后才会更新。

## 从源码构建

需要 macOS 13+ 和可运行 Swift 5.10 Package 的 Xcode 开发工具：

```bash
swift build -c release
./scripts/build_app.sh
open dist/TokenNotch.app
```

构建产物在 `dist/TokenNotch.app`。运行校验：

```bash
swift run TokenNotchTestRunner
```

## 反馈与贡献

欢迎在 [Issues](../../issues) 报告错误、提出来源接入建议，或分享你希望怎样查看用量。请写明 macOS 版本、来源、预期与实际结果；可以附截图，但**请先遮盖 API Key、账号、余额接口私有地址和会话内容**。贡献代码前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

本项目采用 [MIT License](LICENSE)。服务商名称和商标属于各自所有者；第三方图标署名见 [ThirdPartyNotices.txt](ThirdPartyNotices.txt)。
