import SwiftUI
import TokenNotchCore

struct UsageConnectionCard: View {
    let ring: RingItemConfig
    @ObservedObject var viewModel: AppViewModel

    private var language: AppLanguage { viewModel.settings.language }
    private var recording: Bool { viewModel.settings.panel.recordingMode }
    private func t(_ cn: String, _ en: String) -> String { L10n.t(cn, en, lang: language) }
    private func edit(_ mutate: (inout RingItemConfig) -> Void) {
        viewModel.updateRing(id: ring.id, mutate: mutate, debouncedRefresh: ring.isEnabled)
    }

    private var description: String {
        switch ring.kind {
        case .gemini: return t("被动读取 Gemini CLI 本地会话日志，或切换第三方中转站 API 查余额。", "Reads local Gemini CLI session logs, or switch to a third-party relay API.")
        case .grok: return t("查询 xAI 团队 API 余额需要账单管理密钥；Grok Build 订阅额度与此不同。", "xAI team API balance needs a billing management key; Grok Build subscription usage is separate.")
        case .grokBuild: return t("通过已登录的 Grok Build 2.x 官方 CLI 查询每周订阅额度。", "Read weekly plan quota with the signed-in official Grok Build 2.x CLI.")
        case .minimax: return t("通过已登录的 MiniMax 官方 mmx CLI 查询套餐额度。", "Read plan quota with the signed-in official MiniMax mmx CLI.")
        case .qwen: return t("通过已登录的百炼官方 CLI 查询套餐额度。", "Read plan quota with the signed-in official Bailian CLI.")
        case .doubao: return t("通过已登录的火山方舟官方 CLI 查询套餐额度。", "Read plan quota with the signed-in official Volcengine Ark CLI.")
        case .doubaoDesktop: return t("识别已安装的豆包工作客户端；额度可在官方页面查看。", "Detects Doubao desktop; quota is available on its official page.")
        case .kimi: return t("留空地址查 Moonshot 官方余额，或填第三方中转站地址。", "Blank URL queries Moonshot official, or enter any relay URL.")
        case .openRouter: return t("留空地址查 OpenRouter 官方点数，或填第三方中转站地址。", "Blank URL queries OpenRouter official, or enter any relay URL.")
        case .deepseek: return t("留空地址查 DeepSeek 官方余额，或直接填第三方中转站地址。", "Blank URL queries DeepSeek official, or enter any relay URL.")
        case .relayAPI: return t("直接填写中转站 API 地址与 Key，自动识别余额格式。", "Enter relay API URL and key for automatic balance detection.")
        default: return ring.displayName
        }
    }

    private func sourceTitle(_ source: UsageSource) -> String {
        switch source {
        case .officialCLI: return t("官方 CLI", "Official CLI")
        case .apiKey: return t("API / 中转站", "API / Relay")
        }
    }

    var body: some View {
        SettingsGroupCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(description)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.93))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Toggle(t("启用", "Enable"), isOn: Binding(
                        get: { ring.isEnabled },
                        set: { viewModel.toggleRingEnabled(id: ring.id, enabled: $0) }
                    ))
                    .toggleStyle(.switch).controlSize(.small).fixedSize()
                }

                if ring.allowedSources.count > 1 {
                    Picker(t("来源", "Source"), selection: Binding(
                        get: { ring.activeSource },
                        set: { source in edit { $0.usageSource = source } }
                    )) {
                        ForEach(ring.allowedSources, id: \.self) { source in
                            Text(sourceTitle(source)).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if (ring.kind == .qwen || ring.kind == .doubao) && ring.activeSource == .officialCLI {
                    planPicker
                }

                switch ring.activeSource {
                case .officialCLI:
                    cliHelp
                case .apiKey:
                    if recording {
                        Label(t("录屏模式已隐藏 API 地址与密钥。", "Recording mode hides API URL and keys."), systemImage: "eye.slash")
                            .foregroundColor(.white.opacity(0.72))
                    } else {
                        BalanceKeyControls(ring: ring, viewModel: viewModel).id(ring.id)
                    }
                }

                if ring.isEnabled { sourceStatus }
            }
            .font(.system(size: 11.5))
            .foregroundColor(.white.opacity(0.75))
            .padding(14)
        }
    }

    private var planPicker: some View {
        let bailian = ring.kind == .qwen
        return Picker(t("套餐", "Plan"), selection: Binding(
            get: { ring.planCode },
            set: { value in edit { $0.planID = value } }
        )) {
            Text("Coding Plan").tag("coding-plan")
            Text(bailian ? "Token Plan" : "Agent Plan").tag(bailian ? "token-plan" : "agent-plan")
        }.pickerStyle(.menu).controlSize(.small).frame(maxWidth: 205)
    }

    @ViewBuilder private var cliHelp: some View {
        if ring.kind == .doubaoDesktop {
            Text(t("桌面客户端与火山方舟套餐是不同产品。TokenNotch 目前仅检测安装状态。",
                   "The desktop app and Volcengine Ark plan are separate products. TokenNotch currently detects installation only."))
        } else {
            planCLIHelp
        }
    }

    private var planCLIHelp: some View {
        let command: String
        let url: String
        switch ring.kind {
        case .grokBuild:
            command = "grok login"
            url = "https://docs.grok.com/build/whats-new"
        case .qwen:
            command = "bl auth login --oauth"
            url = "https://help.aliyun.com/zh/model-studio/cli/installation"
        case .doubao:
            command = "arkcli auth login"
            url = "https://docs.volcengine.com/docs/ark/auth-and-configuration?lang=zh"
        default:
            command = "mmx auth login"
            url = "https://platform.minimax.cn/docs/m-plan/minimax-cli"
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(ring.allowedSources.contains(.apiKey)
                 ? t("已登录的官方工具可直接查询；已有第三方配置仍可切换。新的中转站请添加独立圆环。",
                     "Use the signed-in official CLI. Existing relay setup remains available; add a separate ring for a new relay.")
                 : t("已登录的官方工具可直接查询；中转站余额请添加独立「中转站 API」圆环。",
                     "Use the signed-in official CLI. Add a separate Relay API ring for a relay balance."))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(command).font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled).foregroundStyle(.white.opacity(0.95))
                Spacer()
                if let destination = URL(string: url) {
                    Link(t("官方说明 ↗", "Official guide ↗"), destination: destination)
                }
            }
        }
    }

    private func localizedSourceNote(_ note: String?) -> String {
        let raw = note ?? "API"
        guard language == .en else { return raw }
        if raw == "API · 余额" { return "API · Balance" }
        if raw == "API · 令牌额度" { return "API · Token quota" }
        if raw.hasPrefix("API · 令牌额度") {
            return "API · Token quota" + raw.dropFirst("API · 令牌额度".count)
        }
        if raw == "API · 自定义余额" { return "API · Custom balance" }
        return raw
    }

    private func localizedReason(_ reason: String) -> String {
        guard language == .en else { return reason }
        switch reason {
        case "未配置":
            return "Not configured"
        case "请在设置中填写 API 地址和 Key", "请先配置 API Key", "请先输入 API Key", "未检测到已保存的 API Key":
            return "Configure API URL and key in Settings"
        case "未填写 API 地址（例如 https://relay.example.com/v1）", "请填写 API 地址（例如 https://relay.example.com/v1）":
            return "Enter an API URL (e.g. https://relay.example.com/v1)"
        case "API 地址格式无效，请检查网址":
            return "Invalid API URL format"
        case "API Key 格式无效":
            return "Invalid API key format"
        case "已在 Gemini CLI 登录/初始化，等待会话产生 Token 记录":
            return "Gemini CLI initialized. Waiting for session token logs."
        case "未检测到 Gemini CLI 本地会话记录":
            return "No local Gemini CLI session logs found."
        case "无法连接中转站，请检查网络或地址":
            return "Unable to connect to relay. Check network or URL."
        case "密钥无效或没有余额查询权限":
            return "Invalid key or missing balance permission"
        case "查询频率过高，请稍后重试":
            return "Rate limited. Please retry later."
        default:
            return reason
        }
    }

    @ViewBuilder private var sourceStatus: some View {
        let current = viewModel.snapshots.first { $0.id == ring.id }
        HStack(alignment: .center, spacing: 8) {
            if viewModel.settings.demoModeEnabled {
                Text(t("演示模式，暂停实际查询", "Demo mode. Live queries paused."))
            } else if let current {
                switch current.status {
                case .connected:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint)
                    if let balance = current.apiBalance {
                        Text(localizedSourceNote(current.sourceNote) + " · " + balance.formattedBalance(language: language))
                            .foregroundStyle(.white.opacity(0.92))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 4)
                    Text(current.updatedAt.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.white.opacity(0.48))
                        .monospacedDigit()
                case .disconnected(let reason), .error(let reason):
                    Text(recording ? t("读取失败，录屏模式已隐藏详情。", "Read failed. Recording mode hides details.") : localizedReason(reason))
                        .foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                case .loading: Text(t("正在读取…", "Loading…"))
                }
            } else {
                Text(t("等待更新…", "Waiting for update…"))
            }
            Spacer(minLength: 4)
        }
    }
}
