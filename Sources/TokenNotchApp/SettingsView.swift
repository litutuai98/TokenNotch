import SwiftUI
import AppKit
import TokenNotchCore

enum SettingsSection: String, CaseIterable, Identifiable {
    case rings
    case appearance
    case personalization
    case api
    case general

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .rings: return "circle.circle"
        case .appearance: return "paintbrush"
        case .personalization: return "slider.horizontal.3"
        case .api: return "chart.bar.doc.horizontal"
        case .general: return "gearshape"
        }
    }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .rings: return L10n.t("圆环", "Rings", lang: lang)
        case .appearance: return L10n.t("外观", "Appearance", lang: lang)
        case .personalization: return L10n.t("个性化", "Personalization", lang: lang)
        case .api: return L10n.t("用量来源", "Data Sources", lang: lang)
        case .general: return L10n.t("通用", "General", lang: lang)
        }
    }

    func subtitle(_ lang: AppLanguage) -> String {
        switch self {
        case .rings:
            return L10n.t("固定常用圆环后，其余已启用的平台会折叠到「更多」，继续监测用量。", "Pin your favorites. Other active rings move to More and keep updating.", lang: lang)
        case .appearance:
            return L10n.t("选择圆环配色、用量显示、低额度提醒和面板材质。", "Choose ring colors, quota display, low-quota alerts and panel material.", lang: lang)
        case .personalization:
            return L10n.t("用示例数据预览圆环和提示线。调整后立即生效。", "Preview rings and the indicator with sample data. Changes apply instantly.", lang: lang)
        case .api:
            return L10n.t("自动识别本机用量；走第三方中转站直接填 API 地址和 Key，保存后免密自动刷新。", "Local usage is detected automatically. For relays, enter API URL and key once—no password prompts.", lang: lang)
        case .general:
            return L10n.t("切换界面语言（简体中文 / English）、刷新频率与演示预览。", "Switch display language (Chinese / English), refresh cadence, and demo preview.", lang: lang)
        }
    }
}

/// 现代暗色左侧导航分栏设置窗口（极简克制、无多余项，支持中英实时切换）
struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedSection: SettingsSection
    @State private var confirmClaude = false
    @State private var relayToDelete: String?
    @State private var relayDeleteFailed = false
    @State private var claudeConfigured = false
    @State private var claudeFailed = false
    @State private var adjustingThreshold = false
    @State private var setupID: String?
    @State private var renamingRelayID: String?
    @State private var renameDraft = ""

    init(viewModel: AppViewModel, initialSection: SettingsSection = .rings) {
        self.viewModel = viewModel
        _selectedSection = State(initialValue: initialSection)
    }

    private func followUsageLink() {
        guard let id = viewModel.pendingUsageRingID else { return }
        if viewModel.settings.rings.contains(where: { $0.id == id }) {
            setupID = id
            selectedSection = .api
        }
        viewModel.pendingUsageRingID = nil
    }

    private var lang: AppLanguage { viewModel.settings.language }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(width: 1)
            detailPane
        }
        .frame(width: 720, height: 500)
        .background(Color(red: 0.075, green: 0.080, blue: 0.095))
        .preferredColorScheme(.dark)
        .alert(L10n.t("删除中转站和已保存的密钥？", "Remove relay and its saved key?", lang: lang),
               isPresented: Binding(get: { relayToDelete != nil }, set: { if !$0 { relayToDelete = nil } }),
               presenting: relayToDelete) { id in
            Button(L10n.t("取消", "Cancel", lang: lang), role: .cancel) {}
            Button(L10n.t("删除", "Delete", lang: lang), role: .destructive) {
                relayDeleteFailed = !viewModel.removeCustomRelayRing(id: id)
            }
        }
        .alert(L10n.t("无法删除中转站，请重试。", "Could not delete relay.", lang: lang), isPresented: $relayDeleteFailed) {
            Button("OK") {}
        }
        .onAppear { followUsageLink() }
        .onChange(of: viewModel.pendingUsageRingID) { _ in followUsageLink() }
        .onChange(of: viewModel.settings.rings) { rings in
            if let current = setupID, !rings.contains(where: { $0.id == current }) {
                setupID = nil
            }
            if let renaming = renamingRelayID, !rings.contains(where: { $0.id == renaming }) {
                renamingRelayID = nil
                renameDraft = ""
            }
        }
    }

    // MARK: - 左侧暗色导航栏
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 顶部品牌区（为系统红黄绿交通灯留出空间）
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.16, green: 0.84, blue: 0.66), Color(red: 0.24, green: 0.64, blue: 0.98)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 24, height: 24)
                    Circle()
                        .stroke(Color.black.opacity(0.45), lineWidth: 2.2)
                        .frame(width: 14, height: 14)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 4.5, height: 4.5)
                }

                Text("TokenNotch")
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundColor(.white.opacity(0.95))
            }
            .padding(.top, 38)
            .padding(.bottom, 14)
            .padding(.horizontal, 14)

            // 导航项
            VStack(spacing: 3) {
                ForEach(SettingsSection.allCases) { section in
                    let isSelected = (selectedSection == section)
                    Button {
                        withAnimation(viewModel.settings.panel.motion == .flowing && !reduceMotion ? .easeOut(duration: 0.15) : nil) {
                            selectedSection = section
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: section.icon)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(isSelected ? .white : .white.opacity(0.55))
                                .frame(width: 18)

                            Text(section.title(lang))
                                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                .foregroundColor(isSelected ? .white : .white.opacity(0.76))

                            Spacer()

                            if section == .rings {
                                Text("\(viewModel.enabledRingCount)")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundColor(.white.opacity(0.52))
                                    .monospacedDigit()
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.white.opacity(0.11) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // 底部退出与版本号
            VStack(alignment: .leading, spacing: 8) {
                if viewModel.settings.panel.recordingMode {
                    Button {
                        selectedSection = .personalization
                    } label: {
                        Label(L10n.t("录屏模式已开启", "Recording mode on", lang: lang), systemImage: "eye.slash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.mint)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 6)
                }
                Button {
                    NSApp.terminate(nil)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "power")
                            .font(.system(size: 11.5))
                        Text(L10n.t("退出 TokenNotch", "Quit TokenNotch", lang: lang))
                            .font(.system(size: 12))
                    }
                    .foregroundColor(.white.opacity(0.52))
                }
                .buttonStyle(.plain)

                Text("TokenNotch 0.2.0")
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.30))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(width: 192)
        .background(Color(red: 0.095, green: 0.100, blue: 0.118))
    }

    // MARK: - 右侧内容区
    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部大标题头
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(selectedSection.title(lang))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.white.opacity(0.96))
                    if selectedSection == .personalization {
                        Spacer()
                        Button {
                            selectedSection = .rings
                        } label: {
                            Label(L10n.t("固定常用圆环", "Pin Favorite Rings", lang: lang), systemImage: "pin")
                        }
                        .controlSize(.small)
                        .help(L10n.t("在圆环列表中点图钉，其余平台会折叠到「更多」。", "Use the pin in Rings to move other platforms into More.", lang: lang))
                    }
                }

                if selectedSection != .api {
                    Text(selectedSection.subtitle(lang))
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.50))
                }
            }
            .padding(.top, 26)
            .padding(.bottom, 16)
            .padding(.horizontal, 26)

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedSection {
                    case .rings:
                        ringsSection
                    case .appearance:
                        appearanceSection
                    case .personalization:
                        PersonalizationSettings(viewModel: viewModel)
                    case .api:
                        apiSection
                    case .general:
                        generalSection
                    }
                }
                .padding(.vertical, selectedSection == .personalization ? 12 : 20)
                .padding(.horizontal, 26)
            }
            .id(selectedSection)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 1. 圆环管理
    private var ringsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeader(L10n.t("可用圆环", "Available Rings", lang: lang))
                Spacer()
            }

            SettingsGroupCard {
                ForEach(Array(viewModel.settings.rings.enumerated()), id: \.element.id) { index, ring in
                    if index > 0 {
                        cardDivider
                    }
                    HStack(spacing: 9) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(ring.isEnabled ? 0.09 : 0.04))
                                .frame(width: 30, height: 30)
                            ProviderBrandIcon(
                                kind: ring.kind,
                                size: 16,
                                tint: ring.isEnabled ? .white.opacity(0.95) : .white.opacity(0.38)
                            )
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            if ring.kind == .relayAPI && renamingRelayID == ring.id {
                                HStack(spacing: 6) {
                                    TextField(L10n.t("中转站名称", "Relay name", lang: lang), text: $renameDraft)
                                        .textFieldStyle(.roundedBorder)
                                        .controlSize(.small)
                                        .frame(maxWidth: 160)
                                        .onSubmit { commitRelayRename(id: ring.id) }
                                    Button {
                                        commitRelayRename(id: ring.id)
                                    } label: {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.mint)
                                    }
                                    .buttonStyle(.plain)
                                }
                            } else {
                                Text(L10n.ringDisplayName(ring, lang: lang))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white.opacity(ring.isEnabled ? 0.94 : 0.50))
                                ringDetail(for: ring)
                            }
                        }

                        Spacer(minLength: 0)

                        if ring.kind == .relayAPI {
                            Button {
                                if renamingRelayID == ring.id {
                                    commitRelayRename(id: ring.id)
                                } else {
                                    renamingRelayID = ring.id
                                    renameDraft = ring.customName ?? ring.displayName
                                }
                            } label: {
                                Image(systemName: renamingRelayID == ring.id ? "checkmark" : "pencil")
                                    .font(.system(size: 11))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.white.opacity(0.68))
                            .accessibilityLabel(L10n.t("重命名中转站", "Rename relay", lang: lang))
                            .help(L10n.t("重命名中转站", "Rename relay", lang: lang))

                            if ring.id != "relay-default" {
                                Button {
                                    if ring.keyRevision != nil || BalanceKeychain.hasKey(for: ring.id) { relayToDelete = ring.id }
                                    else { viewModel.removeCustomRelayRing(id: ring.id) }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(Color(red: 1.0, green: 0.45, blue: 0.50).opacity(0.85))
                                .accessibilityLabel(L10n.t("删除中转站", "Delete relay", lang: lang))
                                .help(L10n.t("删除中转站", "Delete relay", lang: lang))
                            }
                        }

                        if ring.kind != .doubaoDesktop && (!ring.kind.hasLocalHistory || ring.kind.supportsSessionMode) {
                            Button(L10n.t("来源", "Source", lang: lang)) {
                                setupID = ring.id
                                selectedSection = .api
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(L10n.t("设置用量来源", "Configure usage source", lang: lang))
                        }

                        HStack(spacing: 2) {
                            pinButton(for: ring)

                            Button {
                                viewModel.moveRing(id: ring.id, offset: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(index == 0 ? .white.opacity(0.18) : .white.opacity(0.58))
                            .disabled(index == 0)

                            Button {
                                viewModel.moveRing(id: ring.id, offset: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(index == viewModel.settings.rings.count - 1 ? .white.opacity(0.18) : .white.opacity(0.58))
                            .disabled(index == viewModel.settings.rings.count - 1)
                        }

                        Toggle("", isOn: Binding(
                            get: { ring.isEnabled },
                            set: { viewModel.toggleRingEnabled(id: ring.id, enabled: $0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 14)
                }
            }
        }
    }

    private func pinButton(for ring: RingItemConfig) -> some View {
        let pinned = viewModel.settings.panel.pinnedIDs.contains(ring.id)
        let title = pinned ? L10n.t("取消固定", "Unpin", lang: lang) : L10n.t("固定", "Pin", lang: lang)
        let hint = ring.isEnabled || pinned
            ? "\(title) \(L10n.ringDisplayName(ring, lang: lang))"
            : L10n.t("启用后即可固定", "Enable this ring to pin it", lang: lang)
        return Button {
            viewModel.togglePin(id: ring.id)
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(pinned ? .mint : .white.opacity(ring.isEnabled ? 0.65 : 0.32))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!ring.isEnabled && !pinned)
        .accessibilityLabel(hint)
        .accessibilityAddTraits(pinned ? .isSelected : [])
        .help(hint)
    }

    @ViewBuilder
    private func ringDetail(for ring: RingItemConfig) -> some View {
        if ring.kind == .antigravity, ring.isEnabled,
           let groups = viewModel.snapshots.first(where: { $0.id == ring.id })?.groups,
           groups.count > 1, let primary = groups.first {
            Picker(L10n.t("主环模型组", "Primary group", lang: lang), selection: Binding(
                get: { groups.first(where: { $0.id == ring.antigravityGroupID })?.id ?? primary.id },
                set: { id in
                    viewModel.selectAntigravityGroup(id, ringID: ring.id)
                }
            )) {
                ForEach(groups.sorted { $0.id < $1.id }) { group in
                    Text(group.localizedTitle(lang)).tag(group.id)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 240, alignment: .leading)
        } else {
            Text(ringSubtitle(for: ring))
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.45))
        }
    }

    private func commitRelayRename(id: String) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            viewModel.renameRelay(id: id, name: trimmed)
        }
        renamingRelayID = nil
        renameDraft = ""
    }

    private func ringSubtitle(for ring: RingItemConfig) -> String {
        if ring.activeSource == .apiKey {
            return BalanceKeychain.hasKey(for: ring.id)
                ? L10n.t("API / 中转站 · 已保存", "API / Relay · Saved", lang: lang)
                : L10n.t("API / 中转站 · 待配置", "API / Relay · Not configured", lang: lang)
        }
        switch ring.kind {
        case .claude, .codex:
            switch ring.sessionMode {
            case .automatic: return L10n.t("自动识别订阅额度，保留会话统计", "Auto · Subscription or local usage", lang: lang)
            case .subscription: return L10n.t("官方订阅 · 额度与本机用量", "Subscription · Quota and local usage", lang: lang)
            case .thirdParty: return L10n.t("第三方 API · 余额", "Third-party API · Balance", lang: lang)
            }
        case .gemini:
            switch ring.sessionMode {
            case .automatic: return L10n.t("自动识别本机 Gemini CLI 会话用量", "Auto · Local Gemini CLI session usage", lang: lang)
            case .subscription: return L10n.t("本机 Gemini CLI 会话与 Token 统计", "Local Gemini CLI sessions & tokens", lang: lang)
            case .thirdParty: return L10n.t("第三方 API · 余额", "Third-party API · Balance", lang: lang)
            }
        case .antigravity:
            return L10n.t("官方 agy 额度 · 本机近 7 天 Token", "Quota via agy · 7 days of local tokens", lang: lang)
        case .deepseek:
            return L10n.t("开放平台余额 · 只读结果", "API balance · Read-only report", lang: lang)
        case .grok:
            return L10n.t("xAI 团队预付余额与用量", "xAI team credits and usage", lang: lang)
        case .grokBuild:
            return L10n.t("Grok Build 2.x · 官方 CLI 周额度", "Grok Build 2.x · Official CLI weekly quota", lang: lang)
        case .minimax:
            return "M Plan / Token Plan · mmx"
        case .qwen:
            let name = ring.planCode == "token-plan" ? "Token Plan" : "Coding Plan"
            return L10n.t("百炼 · \(name)", "Bailian · \(name)", lang: lang)
        case .doubao:
            let name = ring.planCode == "agent-plan" ? "Agent Plan" : "Coding Plan"
            return L10n.t("火山方舟 · \(name)", "Volcengine Ark · \(name)", lang: lang)
        case .doubaoDesktop:
            return L10n.t("豆包工作桌面版 · 在官方额度页查看", "Doubao desktop · View quota on official page", lang: lang)
        case .kimi:
            return L10n.t("月之暗面开放平台余额", "Moonshot API balance", lang: lang)
        case .openRouter:
            return L10n.t("API 剩余点数 · 美元", "Remaining API credits · USD", lang: lang)
        case .relayAPI:
            return (ring.relayProtocol ?? .newAPI).displayName
        }
    }

    // MARK: - 2. 外观与位置
    private func paletteButton(_ palette: RingPalette) -> some View {
        let selected = viewModel.settings.ringAppearance.palette == palette
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            guard !selected else { return }
            viewModel.settings.ringAppearance.palette = palette
            viewModel.saveSettings()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().stroke(palette.outer.gradient, lineWidth: 3).frame(width: 24, height: 24)
                    Circle().stroke(palette.inner.gradient, lineWidth: 2.5).frame(width: 14, height: 14)
                }
                Text(palette.name(lang))
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundColor(.white.opacity(selected ? 1 : 0.78))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(shape.fill(selected ? palette.outer.start.opacity(0.10) : Color.white.opacity(0.04)))
            .overlay(shape.stroke(selected ? palette.outer.start : Color.white.opacity(0.08), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12)).foregroundColor(palette.outer.start)
                        .padding(6).accessibilityHidden(true)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var ringDisplaySettings: some View {
        let threshold = viewModel.settings.ringAppearance.alertBelow
        let modeTitle = L10n.t("显示方式", "Display", lang: lang)
        let numberTitle = L10n.t("显示圆环下方的数字", "Show values below rings", lang: lang)
        let alertTitle = L10n.t("剩余额度低于此值时标红", "Turn red below this level", lang: lang)
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader(L10n.t("圆环配色与显示", "Ring Colors & Display", lang: lang))
            SettingsGroupCard {
                HStack(spacing: 8) {
                    ForEach(RingPalette.allCases, id: \.self) { palette in
                        paletteButton(palette)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                cardDivider
                settingsRow(title: modeTitle, subtitle: L10n.t("余额类圆环始终按剩余比例绘制。", "Balance rings always show the remaining share.", lang: lang)) {
                    Picker(modeTitle, selection: Binding(
                        get: { viewModel.settings.ringAppearance.display },
                        set: {
                            viewModel.settings.ringAppearance.display = $0
                            viewModel.saveSettings()
                        }
                    )) {
                        Text(L10n.t("剩余", "Remaining", lang: lang)).tag(QuotaDisplay.remaining)
                        Text(L10n.t("已用", "Used", lang: lang)).tag(QuotaDisplay.used)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                    .labelsHidden()
                }

                cardDivider
                settingsRow(title: numberTitle, subtitle: viewModel.settings.panel.recordingMode
                    ? L10n.t("录屏模式下暂时隐藏，关闭后按此设置显示。", "Hidden during recording mode. Your preference is saved.", lang: lang)
                    : nil) {
                    Toggle(numberTitle, isOn: Binding(
                        get: { viewModel.settings.ringAppearance.showsValue },
                        set: {
                            viewModel.settings.ringAppearance.showsValue = $0
                            viewModel.saveSettings(needsLayoutUpdate: true)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }

                cardDivider
                settingsRow(
                    title: alertTitle,
                    subtitle: L10n.t("显示「已用」时仍按剩余判断。设为 0% 关闭。", "Uses remaining quota even in Used mode. Set to 0% to turn off.", lang: lang)
                ) {
                    HStack(spacing: 8) {
                        Slider(value: Binding(
                            get: { Double(viewModel.settings.ringAppearance.alertBelow) },
                            set: {
                                viewModel.settings.ringAppearance.alertBelow = Int($0.rounded())
                                if !adjustingThreshold { viewModel.saveSettings() }
                            }
                        ), in: 0...100, onEditingChanged: { editing in
                            adjustingThreshold = editing
                            if !editing { viewModel.saveSettings() }
                        })
                        .frame(width: 132)
                        .accessibilityLabel(alertTitle)
                        .accessibilityValue("\(threshold)%")
                        Text(threshold == 0 ? L10n.t("关闭", "Off", lang: lang) : "\(threshold)%")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }

                cardDivider
                ringPreview
            }
        }
    }

    private static let ringSample = QuotaAggregator.demoSnapshot(for: RingItemConfig(id: "preview", kind: .claude))

    private var ringPreview: some View {
        let appearance = viewModel.settings.ringAppearance
        let spec = Self.ringSample.ringVisual(mapping: viewModel.settings.ringMapping)
        let inner = spec.innerFraction ?? 0
        func value(_ fraction: Double) -> Text {
            Text("\(appearance.display.percent(fraction))%")
                .foregroundColor(appearance.isLow(fraction) ? RingInk.warning.start : .white)
        }
        return HStack(spacing: 16) {
            VStack(spacing: 2) {
                ConcentricRingGauge(spec: spec, kind: .claude, size: 34)
                if viewModel.settings.showsPanelValues {
                    (value(spec.outerFraction) + Text("/") + value(inner))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
            .frame(width: 62, height: 60)
            VStack(alignment: .leading, spacing: 5) {
                previewLegend(remaining: spec.outerFraction, inner: false)
                previewLegend(remaining: inner, inner: true)
            }
            Spacer()
            Text(L10n.t("示例数据", "Sample data", lang: lang))
                .foregroundColor(.white.opacity(0.50))
        }
        .environment(\.ringAppearance, viewModel.settings.ringAppearance)
        .font(.system(size: 11.5))
        .padding(.vertical, 8)
        .padding(.horizontal, 14)
    }

    private func previewLegend(remaining: Double, inner: Bool) -> some View {
        let appearance = viewModel.settings.ringAppearance
        let weekly = (viewModel.settings.ringMapping == .outerWeeklyInnerFiveHour) != inner
        let position = inner ? L10n.t("内圈", "Inner", lang: lang) : L10n.t("外圈", "Outer", lang: lang)
        let window = weekly ? L10n.t("周额度", "Weekly", lang: lang) : L10n.t("5 小时", "5-hour", lang: lang)
        let mode = appearance.display == .remaining ? L10n.t("剩余", "remaining", lang: lang) : L10n.t("已用", "used", lang: lang)
        let percent = appearance.display.percent(remaining)
        return HStack(spacing: 6) {
            Circle().fill(appearance.ink(for: remaining, inner: inner).gradient).frame(width: 8, height: 8)
            Text("\(position) · \(window)")
            if !viewModel.settings.panel.recordingMode {
                Text(L10n.t("\(mode) \(percent)%", "\(percent)% \(mode)", lang: lang))
                    .foregroundColor(appearance.isLow(remaining) ? RingInk.warning.start : .white.opacity(0.85))
                    .monospacedDigit()
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            ringDisplaySettings

            // 双环映射与额度规划
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(L10n.t("双环与用量规划", "Ring Order & Usage Planning", lang: lang))
                SettingsGroupCard {
                    settingsRow(title: L10n.t("双环内外圈顺序", "Dual-Ring Mapping", lang: lang)) {
                        Picker("", selection: Binding(
                            get: { viewModel.settings.ringMapping },
                            set: {
                                viewModel.settings.ringMapping = $0
                                viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: false)
                            }
                        )) {
                            ForEach(RingMapping.allCases) { m in
                                Text(L10n.ringMappingName(m, lang: lang)).tag(m)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 220)
                        .labelsHidden()
                    }

                    cardDivider
                    settingsRow(
                        title: L10n.t("额度规划与预测", "Quota Planning & Forecasts", lang: lang),
                        subtitle: L10n.t(
                            "在进度条上显示白色参考线与用量预测；API 余额按实际消耗趋势估算可用时长。",
                            "Show the white guide line and usage forecast on quota bars; API balances estimate days left from spending.",
                            lang: lang
                        )
                    ) {
                        Toggle("", isOn: Binding(
                            get: { viewModel.settings.enableUsagePrediction },
                            set: {
                                viewModel.settings.enableUsagePrediction = $0
                                viewModel.saveSettings(needsLayoutUpdate: true, needsRefresh: false)
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }

                    if viewModel.settings.enableUsagePrediction {
                        cardDivider
                        settingsRow(
                            title: L10n.t("预测算法", "Forecast Mode", lang: lang),
                            subtitle: viewModel.settings.forecastMode == .dynamicDaily
                                ? L10n.t(
                                    "动态日预算：按「剩余额度 ÷ 剩余天数（或小时）」重算，白线标本日建议用完的位置。",
                                    "Dynamic daily: divides remaining quota by remaining days (or hours); white line marks today's target.",
                                    lang: lang
                                )
                                : L10n.t(
                                    "固定匀速线：按天/小时整格阶梯（周每天 1/7、5h 每小时 1/5），白线直接标本日累计上限（如第 2 天 2/7 = 剩 71.4%）。",
                                    "Steady pace: fixed daily/hourly steps (1/7 per day, 1/5 per hour); white line marks the end-of-day cumulative limit (e.g. Day 2 = 71.4% left).",
                                    lang: lang
                                )
                        ) {
                            Picker("", selection: Binding(
                                get: { viewModel.settings.forecastMode },
                                set: {
                                    viewModel.settings.forecastMode = $0
                                    viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: false)
                                }
                            )) {
                                Text(L10n.t("固定匀速线", "Steady Pace", lang: lang)).tag(ForecastMode.steadyPace)
                                Text(L10n.t("动态日预算", "Dynamic Daily", lang: lang)).tag(ForecastMode.dynamicDaily)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                            .labelsHidden()
                        }
                    }

                    cardDivider
                    settingsRow(
                        title: L10n.t("超额主动弹出与声音提醒", "Over-Quota Popup & Sound Alert", lang: lang),
                        subtitle: L10n.t(
                            "用量超匀速线/日计划或低于警戒值时主动弹出并响铃。5 小时额度每周期最多 1 次，周额度每天最多 1 次；录屏模式静音。",
                            "Pops out and plays a sound when over pace/plan or below the alert threshold. At most once per 5h cycle or once per day for weekly limits; muted in recording mode.",
                            lang: lang
                        )
                    ) {
                        Toggle("", isOn: Binding(
                            get: { viewModel.settings.enableOverQuotaAlert },
                            set: {
                                viewModel.settings.enableOverQuotaAlert = $0
                                viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: false)
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }

                    if viewModel.settings.enableOverQuotaAlert {
                        cardDivider
                        settingsRow(
                            title: L10n.t("提醒音效", "Alert Sound", lang: lang),
                            subtitle: L10n.t("使用系统提示音，可点右侧试听并预览主动弹出效果。", "Uses macOS system sounds. Click Preview to test popup and sound.", lang: lang)
                        ) {
                            HStack(spacing: 8) {
                                Picker("", selection: Binding(
                                    get: { viewModel.settings.alertSound },
                                    set: {
                                        viewModel.settings.alertSound = $0
                                        viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: false)
                                    }
                                )) {
                                    Text(L10n.t("清脆 (Glass)", "Glass", lang: lang)).tag(AlertSound.glass)
                                    Text(L10n.t("轻响 (Pop)", "Pop", lang: lang)).tag(AlertSound.pop)
                                    Text(L10n.t("提示 (Ping)", "Ping", lang: lang)).tag(AlertSound.ping)
                                    Text(L10n.t("低沉 (Funk)", "Funk", lang: lang)).tag(AlertSound.funk)
                                    Text(L10n.t("仅弹出（静音）", "Popup only (Silent)", lang: lang)).tag(AlertSound.silent)
                                }
                                .pickerStyle(.menu)
                                .frame(width: 132)
                                .labelsHidden()

                                Button(L10n.t("试听预览", "Preview", lang: lang)) {
                                    viewModel.previewQuotaAlert()
                                }
                                .controlSize(.small)
                                .disabled(viewModel.settings.panel.recordingMode)
                            }
                        }
                    }
                }
            }

            // 停靠与材质
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(L10n.t("停靠与材质", "Placement & Surface", lang: lang))
                SettingsGroupCard {
                    settingsRow(title: L10n.t("停靠边缘", "Screen Edge", lang: lang)) {
                        Picker("", selection: Binding(
                            get: { viewModel.settings.edgePosition },
                            set: {
                                viewModel.settings.edgePosition = $0
                                viewModel.settings.dockFraction = nil
                                viewModel.saveSettings(needsLayoutUpdate: true, needsRefresh: false)
                            }
                        )) {
                            ForEach(EdgePosition.allCases) { edge in
                                Text(L10n.edgeName(edge, lang: lang)).tag(edge)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 230)
                        .labelsHidden()
                    }

                    if viewModel.settings.edgePosition == .top {
                        cardDivider
                        settingsRow(title: L10n.t("顶部对齐", "Top Alignment", lang: lang)) {
                            Picker("", selection: Binding(
                                get: { viewModel.settings.dockFraction == nil ? viewModel.settings.topAlignment.rawValue : "custom" },
                                set: {
                                    guard let preset = TopAlignment(rawValue: $0) else { return }
                                    viewModel.settings.topAlignment = preset
                                    viewModel.settings.dockFraction = nil
                                    viewModel.saveSettings(needsLayoutUpdate: true, needsRefresh: false)
                                }
                            )) {
                                if viewModel.settings.dockFraction != nil {
                                    Text(L10n.t("拖动位置", "Custom", lang: lang)).tag("custom")
                                }
                                ForEach(TopAlignment.allCases) { align in
                                    Text(L10n.topAlignmentName(align, lang: lang)).tag(align.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(width: 150)
                            .labelsHidden()
                        }
                    }

                    cardDivider
                    settingsRow(
                        title: L10n.t("锁定位置", "Lock Position", lang: lang),
                        subtitle: L10n.t("解锁后可按住圆环拖动，松开时吸附到最近的屏幕边缘。", "When unlocked, drag a ring and release to snap to the nearest edge.", lang: lang)
                    ) {
                        Button(L10n.t("恢复默认位置", "Reset Position", lang: lang)) { viewModel.resetDockPosition() }
                            .controlSize(.small)
                        Toggle("", isOn: Binding(
                            get: { viewModel.settings.lockPosition },
                            set: {
                                viewModel.settings.lockPosition = $0
                                viewModel.saveSettings()
                            }
                        )).toggleStyle(.switch).controlSize(.small).labelsHidden()
                    }
                    cardDivider
                    settingsRow(title: L10n.t("收起时显示", "When Collapsed", lang: lang)) {
                        Picker("", selection: Binding(
                            get: { viewModel.settings.idleStyle },
                            set: {
                                viewModel.settings.idleStyle = $0
                                viewModel.saveSettings(needsLayoutUpdate: true, needsRefresh: false)
                            }
                        )) {
                            ForEach(IdleStyle.allCases) { style in
                                Text(L10n.idleStyleName(style, lang: lang)).tag(style)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 150)
                        .labelsHidden()
                    }

                    cardDivider
                    settingsRow(title: L10n.t("外观材质", "Surface Material", lang: lang)) {
                        Picker("", selection: Binding(
                            get: { viewModel.settings.surfaceStyle },
                            set: {
                                viewModel.settings.surfaceStyle = $0
                                viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: false)
                            }
                        )) {
                            ForEach(SurfaceStyle.allCases) { style in
                                Text(L10n.surfaceStyleName(style, lang: lang)).tag(style)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 150)
                        .labelsHidden()
                    }
                }
            }
        }
    }

    // MARK: - 3. 用量来源
    private var apiSection: some View {
        let rings = viewModel.settings.rings
        let validSetupID = setupID.flatMap { id in rings.contains(where: { $0.id == id }) ? id : nil }
        let sources = rings.filter { !$0.kind.hasLocalHistory && $0.kind != .doubaoDesktop }
        let localFirst = rings.contains { $0.id == validSetupID && ($0.kind.hasLocalHistory || $0.kind == .doubaoDesktop) }
        // 本机会话平台在接入状态行内设置。不要在其下方回退显示另一个 API 平台。
        let chosen = localFirst ? nil : (sources.first { $0.id == validSetupID } ?? sources.first { $0.isEnabled } ?? sources.first)
        return VStack(alignment: .leading, spacing: 18) {
            if let selected = rings.first(where: { $0.id == validSetupID && !$0.isEnabled && $0.kind.supportsSessionMode }) {
                Button(L10n.t("启用 ", "Enable ", lang: lang) + L10n.ringDisplayName(selected, lang: lang)) {
                    viewModel.toggleRingEnabled(id: selected.id, enabled: true)
                }
            }
            if localFirst { connectionStatusList }
            HStack {
                sectionHeader(L10n.t("套餐与余额", "Plans & Balances", lang: lang))
                Spacer()
                Button {
                    setupID = viewModel.addCustomRelayRing()
                } label: {
                    Label(L10n.t("添加中转站 API", "Add Relay API", lang: lang), systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Picker("", selection: Binding(
                    get: { chosen?.id ?? "" },
                    set: { setupID = $0 }
                )) {
                    if chosen == nil {
                        Text(L10n.t("选择余额来源", "Choose Balance Source", lang: lang)).tag("")
                    }
                    ForEach(sources) { item in
                        Text(L10n.ringDisplayName(item, lang: lang)).tag(item.id)
                    }
                }.labelsHidden().frame(width: 167)
            }
            .padding(.bottom, -9)
            if let ring = chosen {
                UsageConnectionCard(ring: ring, viewModel: viewModel).id(ring.id)
                if ring.kind == .relayAPI {
                    HStack {
                        if ring.id != "relay-default" {
                            Button(role: .destructive) {
                                if ring.keyRevision != nil || BalanceKeychain.hasKey(for: ring.id) {
                                    relayToDelete = ring.id
                                } else {
                                    _ = viewModel.removeCustomRelayRing(id: ring.id)
                                }
                            } label: {
                                Label(L10n.t("删除当前中转站", "Delete This Relay", lang: lang), systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                    }
                }
            }
            if !localFirst { connectionStatusList }
        }
    }

    private var connectionStatusList: some View {
        let rings = viewModel.settings.rings.filter(\.isEnabled)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionHeader(L10n.t("接入状态", "Connection Status", lang: lang))
                Spacer()
                Button {
                    viewModel.triggerRefresh()
                } label: {
                    Label(L10n.t(viewModel.isRefreshing ? "刷新中…" : "全部刷新",
                                 viewModel.isRefreshing ? "Refreshing…" : "Refresh All", lang: lang),
                          systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(viewModel.isRefreshing || viewModel.enabledRingCount == 0)
                .help(L10n.t("刷新所有已启用的圆环", "Refresh all enabled rings", lang: lang))
            }
            SettingsGroupCard {
                if rings.isEmpty {
                    Text(L10n.t("暂无已启用的平台，请在「圆环」中启用。", "Enable a platform in Rings.", lang:lang)).padding(14)
                }
                ForEach(rings) { ring in
                    if ring.id != rings.first?.id { cardDivider }
                    connectionRow(ring)
                }
            }
        }
        .onAppear { checkClaudeHook() }
        .onChange(of: viewModel.lastUpdatedAt) { _ in checkClaudeHook() }
        .alert(L10n.t("接入 Claude Code？", "Connect Claude Code?", lang: lang), isPresented: $confirmClaude) {
            Button(L10n.t("取消", "Cancel", lang: lang), role: .cancel) {}
            Button(L10n.t("确认接入", "Connect", lang: lang)) {
                claudeFailed = !installClaudeStatusLineHook()
                checkClaudeHook()
                if !claudeFailed, let id = viewModel.settings.rings.first(where: { $0.kind == .claude })?.id { viewModel.refreshRing(id) }
            }
        } message: {
            Text(L10n.t("将修改 ~/.claude/settings.json 的状态行配置并安装本地同步脚本。保留原有命令，仅保存额度字段。支持的会话返回额度后即可显示。",
                        "Updates the status line in ~/.claude/settings.json and installs a local sync script. Existing commands are preserved. Only quota fields are saved when reported by a supported session.", lang: lang))
        }
    }

    private func checkClaudeHook() {
        guard !viewModel.settings.demoModeEnabled,
              viewModel.settings.rings.contains(where: { $0.kind == .claude && $0.isEnabled && $0.sessionMode == .subscription }),
              !viewModel.snapshots.contains(where: { $0.config.kind == .claude && $0.status.isHealthyConnection })
        else { return }
        claudeConfigured = ClaudeStatusLine.isInstalled()
    }

    private func connectionRow(_ ring: RingItemConfig) -> some View {
        func t(_ zh: String, _ en: String) -> String { L10n.t(zh, en, lang: lang) }
        let snapshot = viewModel.snapshots.first { $0.id == ring.id }
        let status = snapshot?.status ?? .loading
        let local = snapshot?.isLocalUsage == true
        let selectable = ring.kind.supportsSessionMode
        let demo = viewModel.settings.demoModeEnabled
        let claude = ring.kind == .claude
        let gemini = ring.kind == .gemini
        let doubaoDesktop = ring.kind == .doubaoDesktop
        let info: (String, Color, String?) = {

            if demo { return (t("演示数据", "Demo data"), .yellow, nil) }
            switch status {
            case .loading: return (t("读取中…", "Checking…"), .secondary, nil)
            case .connected:
                if ring.activeSource == .apiKey {
                    return (selectable ? t("已接入 · 第三方 API", "Connected · API") : t("已接入 · API Key", "Connected · API Key"), .mint, nil)
                }
                if gemini && local {
                    return (t("已接入 · Gemini CLI", "Connected · Gemini CLI"), .mint, nil)
                }
                if selectable {
                    return (local ? t("仅有会话统计", "Session stats only") : t("已接入 · 官方订阅", "Connected · Plan"), .mint, nil)
                }
                return (t("已接入", "Connected"), .mint, nil)
            case .disconnected(let reason):
                if ring.activeSource == .apiKey {
                    return (t("待配置", "Setup needed"), .orange, reason)
                }
                if doubaoDesktop {
                    let installed = reason.hasPrefix("已检测到豆包工作桌面版")
                    let detail = lang == .en
                        ? (installed
                           ? "Doubao desktop app found. Open the official quota page to view usage; TokenNotch does not read it automatically."
                           : "Doubao desktop app not found. Installing it does not provide Volcengine Ark plan quota.")
                        : reason
                    return (installed ? t("桌面版已安装", "Desktop app found") : t("未找到桌面版", "Desktop app not found"),
                            .secondary, detail)
                }
                if gemini {
                    let localizedReason: String = {
                        guard lang == .en else { return reason }
                        switch reason {
                        case "已在 Gemini CLI 登录/初始化，等待会话产生 Token 记录":
                            return "Gemini CLI initialized. Waiting for session token logs."
                        case "未检测到 Gemini CLI 本地会话记录":
                            return "No local Gemini CLI session logs found."
                        case "已找到 Gemini 桌面版；可在官方「设置 → Usage limits」查看额度，TokenNotch 暂未自动读取":
                            return "Gemini desktop app found. View quota in Settings → Usage limits; TokenNotch does not read it automatically."
                        default:
                            return reason
                        }
                    }()
                    let desktopOnly = reason.hasPrefix("已找到 Gemini 桌面版")
                    return (desktopOnly ? t("桌面版已安装", "Desktop app found") : t("等待会话", "Awaiting session"),
                            .secondary, localizedReason)
                }
                if selectable && ring.sessionMode == .automatic {
                    return (t("暂无会话记录", "No recent sessions"), .secondary, nil)
                }
                if claude {
                    if claudeFailed {
                        return (t("配置失败", "Setup failed"), .red, t("请检查状态行配置和文件权限。", "Check status line settings and file permissions."))
                    }
                    if claudeConfigured {
                        return (t("等待额度", "Awaiting quota"), .orange, t("请使用一次支持额度上报的 Claude Code 会话。", "Use a Claude Code session that reports quota."))
                    }
                    return (t("待配置", "Setup needed"), .orange, nil)
                }
                return (t("未接入", "Disconnected"), .orange, reason)
            case .error(let reason): return (t("读取失败", "Read failed"), .red, reason)
            }
        }()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ProviderBrandIcon(kind: ring.kind, size: 15, tint: .white.opacity(0.9))
                Text(claude ? "Claude Code" : (gemini ? "Gemini CLI" : L10n.ringDisplayName(ring, lang: lang)))
                    .fontWeight(.semibold).frame(width: 118, alignment: .leading)
                Circle().fill(info.1).frame(width: 7, height: 7)
                Text(info.0).foregroundColor(info.1)
                Spacer()
                if selectable {
                    Picker(t("监控模式", "Mode"), selection: Binding(get: { ring.sessionMode }, set: { mode in
                        if claude { claudeFailed = false }
                        viewModel.updateRing(id: ring.id, mutate: { $0.sessionMode = mode }, debouncedRefresh: false)
                        if claude && mode == .subscription { checkClaudeHook() }
                    })) {
                        Text(t("自动识别", "Auto")).tag(SessionMode.automatic)
                        Text(gemini ? t("官方 CLI", "Official CLI") : t("官方订阅", "Subscription")).tag(SessionMode.subscription)
                        Text(t("第三方 API", "Third-party API")).tag(SessionMode.thirdParty)
                    }.labelsHidden().frame(width: 113)
                }
            }.frame(minHeight: 22)
            if selectable && !viewModel.settings.panel.recordingMode {
                if ring.sessionMode == .thirdParty {
                    if let balance = snapshot?.apiBalance, !demo {
                        Text(L10n.sourceNote(snapshot?.sourceNote, lang: lang) + " · " + balance.formattedBalance(language: lang))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.leading, 23).monospacedDigit()
                    }
                    BalanceKeyControls(ring: ring, viewModel: viewModel)
                        .id(ring.id)
                        .padding(.leading, 23)
                        .padding(.top, 4)
                    Text(t("图表合并本机会话，可能包含其他账号。", "Charts include local sessions across accounts."))
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, 23)
                } else if gemini {
                    Text(t("读取 ~/.gemini/tmp/*/chats/ 本地会话日志；使用中转站可切换「第三方 API」。",
                           "Reads ~/.gemini/tmp/*/chats/ local logs; switch to Third-party API for relay balance."))
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, 23)
                } else if local && ring.sessionMode == .automatic {
                    Text(t("使用中转站？选择「第三方 API」查询余额。", "Using a relay? Choose Third-party API to check its balance."))
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, 23)
                }
            }
            if ring.isEnabled && claude && !demo && ring.sessionMode == .subscription, case .disconnected = status {
                HStack {
                    Spacer()
                    Button(claudeConfigured ? t("重新配置", "Reconnect") : t("一键接入", "Connect")) {
                        confirmClaude = true
                    }.buttonStyle(.borderedProminent)
                }
            }
            if let detail = info.2, !viewModel.settings.panel.recordingMode {
                Text(L10n.statusMessage(detail, lang: lang)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 23)
            }
            if gemini || doubaoDesktop {
                let url = gemini ? "https://gemini.google.com/" : "https://www.doubao.com/member/quota-management"
                if let destination = URL(string: url) {
                    Link(gemini
                         ? t("打开 Gemini 官网 ↗", "Open Gemini ↗")
                         : t("打开豆包额度页 ↗", "Open Doubao quota page ↗"), destination: destination)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.leading, 23)
                }
                if gemini {
                    Text(t("打开后选择「设置 → Usage limits」。", "Then select Settings → Usage limits."))
                        .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 23)
                }
            }
        }
        .font(.system(size: 12)).controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(setupID == ring.id ? Color.white.opacity(0.06) : Color.clear)
    }

    // MARK: - 4. 通用（含中英文切换）
    private var refreshIntervalRow: some View {
        let current = viewModel.settings.effectiveRefreshSeconds
        let intervals = Set([30, 60, 120, 300, 600, current]).sorted()
        let title = L10n.t("自动刷新频率", "Refresh Interval", lang: lang)
        return settingsRow(
            title: title,
            subtitle: L10n.t(
                "启动后定时刷新，额度重置或进入下一规划时段会再查一次。悬停显示最近一次结果，也可手动刷新。",
                "Checks at launch, on the selected schedule, at reset and at the start of each planning period. Hover for the latest result or refresh manually.",
                lang: lang
            )
        ) {
            Picker(title, selection: Binding(
                get: { viewModel.settings.effectiveRefreshSeconds },
                set: { viewModel.setRefreshInterval($0) }
            )) {
                ForEach(intervals, id: \.self) { seconds in
                    let name = seconds.isMultiple(of: 60)
                        ? L10n.t("每 \(seconds / 60) 分钟", "Every \(seconds / 60) min", lang: lang)
                        : L10n.t("每 \(seconds) 秒", "Every \(seconds) sec", lang: lang)
                    Text(name).tag(seconds)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 146)
            .labelsHidden()
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(L10n.t("语言与刷新", "Language & Refresh", lang: lang))
                SettingsGroupCard {
                    settingsRow(
                        title: L10n.t("界面语言 / Language", "Language / 界面语言", lang: lang),
                        subtitle: L10n.t("切换设置和用量卡片的界面语言。", "Change the language of settings and usage cards.", lang: lang)
                    ) {
                        Picker("", selection: Binding(
                            get: { viewModel.settings.language },
                            set: {
                                viewModel.settings.language = $0
                                viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: false)
                            }
                        )) {
                            ForEach(AppLanguage.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 170)
                        .labelsHidden()
                    }

                    cardDivider
                    refreshIntervalRow

                    cardDivider
                    settingsRow(
                        title: L10n.t("演示预览数据", "Demo Preview Data", lang: lang),
                        subtitle: L10n.t("用模拟数据填满所有已启用圆环，方便直接预览双环、进度条与柱状图效果。", "Populate enabled rings with sample quotas and charts to preview styling.", lang: lang)
                    ) {
                        Toggle("", isOn: Binding(
                            get: { viewModel.settings.demoModeEnabled },
                            set: {
                                viewModel.settings.demoModeEnabled = $0
                                viewModel.saveSettings(needsLayoutUpdate: false, needsRefresh: true)
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                }
            }
        }
    }

    // MARK: - 共用暗色分组组件
    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white.opacity(0.60))
            .padding(.leading, 2)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 1)
            .padding(.leading, 14)
    }

    private func settingsRow<Control: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.46))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
    }

    private func installClaudeStatusLineHook() -> Bool {
        do {
            try ClaudeStatusLine.install()
            return true
        } catch {
            return false
        }
    }
}

struct SettingsGroupCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.115, green: 0.122, blue: 0.142))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.8)
                )
        )
    }
}
