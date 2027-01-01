import SwiftUI
import TokenNotchCore

/// 使用固定示例，调节外观时不触发用量查询。
struct PersonalizationSettings: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var adjusting = false
    @State private var expanded = true
    @State private var replayID = 0

    private var panel: PanelPreferences { viewModel.settings.panel }
    private var hasIndicator: Bool { viewModel.settings.idleStyle == .thinIndicatorBar }
    private var hasGlass: Bool { viewModel.settings.surfaceStyle == .liquidGlass }
    private func t(_ cn: String, _ en: String) -> String { L10n.t(cn, en, lang: viewModel.settings.language) }

    private static let samples = [ProviderKind.codex, .antigravity, .claude].map {
        QuotaAggregator.demoSnapshot(for: RingItemConfig(id: $0.rawValue, kind: $0))
    }

    var body: some View {
        VStack(spacing: 10) {
            preview
            panelControls
            indicatorControls
        }
        .onDisappear {
            if adjusting { viewModel.saveSettings(needsLayoutUpdate: true) }
        }
    }

    // MARK: - 预览
    private var preview: some View {
        let appearance = viewModel.settings.ringAppearance
        let remaining = Self.samples.compactMap(\.lowestRemainingFraction).min()
        let automatic = appearance.indicator(for: remaining)
        let warning = remaining.map(appearance.isLow) ?? false
        let tint = warning ? RingInk.warning.start : panel.indicatorColor.tint(automatic: automatic)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 0) {
            VStack(spacing: 6) {
                HStack(spacing: panel.density.spacing) {
                    ForEach(Self.samples) { sample in
                        HorizontalDropletRingTile(snapshot: sample, mapping: viewModel.settings.ringMapping,
                                                 isActive: sample.config.kind == .antigravity)
                    }
                }
                .padding(.horizontal, 21).padding(.top, 4).padding(.bottom, 5)
                .panelReveal(expanded: expanded, edge: .top, clearance: 0,
                             settings: viewModel.settings, accent: automatic, tint: tint, reduceMotion: reduceMotion)
                .frame(height: 68, alignment: .top)
                .accessibilityHidden(true)
                Button {
                    replayID += 1
                } label: {
                    Label(t("重播展开", "Replay expansion"), systemImage: "arrow.clockwise")
                        .foregroundColor(.white.opacity(0.94))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t("使用示例数据重播收起及展开效果", "Replay the collapse and expansion with sample data"))
                .task(id: replayID) {
                    guard replayID > 0 else { return }
                    expanded = false
                    let delay = panel.motion.effective(reduceMotion: reduceMotion).duration(opening: false) + 0.18
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if !Task.isCancelled { expanded = true }
                }
            }
            .frame(maxWidth: .infinity)
            Divider().frame(height: 56)
            VStack(spacing: 6) {
                Group {
                    if hasIndicator {
                        Capsule()
                            .fill(tint.opacity(Double(panel.indicatorBrightness) / 100))
                            .frame(width: CGFloat(panel.indicatorLength), height: 2.5)
                            .shadow(color: tint.opacity(0.5), radius: 4, y: 1)
                    } else {
                        Image(systemName: "eye.slash").font(.system(size: 16))
                    }
                }
                .frame(height: 68)
                Text(hasIndicator ? (warning ? t("低额度提醒", "Low quota") : t("收起", "Collapsed")) : t("彻底隐身", "Fully Hidden"))
            }
            .frame(width: 190)
        }
        .environment(\.ringAppearance, appearance)
        .environment(\.panelPreferences, panel)
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(.white.opacity(0.78))
        .padding(.bottom, 10)
        .background(
            LinearGradient(colors: [appearance.palette.outer.end.opacity(0.36),
                                    appearance.palette.inner.end.opacity(0.23), Color.white.opacity(0.025)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(0.1), lineWidth: 0.8))
    }

    // MARK: - 面板
    private var panelControls: some View {
        let density = t("圆环密度", "Ring spacing")
        let motion = t("动画效果", "Motion")
        let glass = t("玻璃透明度", "Glass transparency")
        let recording = t("录屏模式", "Recording mode")
        return SettingsGroupCard {
            row(density) {
                Picker(density, selection: preference(\.density)) {
                    Text(t("紧凑", "Compact")).tag(RingDensity.compact)
                    Text(t("标准", "Standard")).tag(RingDensity.standard)
                    Text(t("宽松", "Spacious")).tag(RingDensity.spacious)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 251)
            }
            divider
            row(motion) {
                Picker(motion, selection: preference(\.motion)) {
                    Text(t("流光", "Flow")).tag(PanelMotion.flowing)
                    Text(t("静态", "Static")).tag(PanelMotion.static)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 251)
                .help(t("流光模式会柔和展开，静态模式立即切换。系统开启减少动态效果时，流光只保留短暂淡入淡出。",
                        "Flow opens smoothly; Static switches instantly. macOS Reduce Motion changes Flow to a short fade."))
            }
            if reduceMotion && panel.motion == .flowing {
                note(t("系统已开启「减少动态效果」，当前只保留淡入淡出。", "macOS Reduce Motion is on, so only fades are used."))
            }
            divider
            if hasGlass {
                slider(glass, \.glassTransparency, range: 0...85, unit: "%")
            } else {
                row(glass) {
                    Text(t("当前为纯黑曜石", "Obsidian is opaque")).foregroundStyle(.secondary)
                    Button(t("改用液态玻璃", "Use Liquid Glass")) {
                        viewModel.settings.surfaceStyle = .liquidGlass
                        viewModel.saveSettings(needsLayoutUpdate: true)
                    }.controlSize(.small)
                }
            }
            divider
            row(recording) {
                Text(t("隐藏余额、用量数字和悬停详情", "Hide amounts, usage numbers and hover details"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Toggle(recording, isOn: Binding(
                    get: { panel.recordingMode },
                    set: { viewModel.setRecordingMode($0) }
                )).toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
        }
    }

    // MARK: - 提示线
    private var indicatorControls: some View {
        SettingsGroupCard {
            if hasIndicator {
                slider(t("提示线长度", "Indicator length"), \.indicatorLength, range: 24...120, unit: " pt")
                divider
                slider(t("提示线亮度", "Indicator brightness"), \.indicatorBrightness, range: 20...100, unit: "%")
                divider
                row(t("提示线颜色", "Indicator color")) {
                    HStack(spacing: 9) {
                        ForEach(IndicatorColor.allCases, id: \.self) { color in
                            swatch(color)
                        }
                    }
                    .help(t("低额度提醒会优先显示红色。", "Low quota alerts override the color with red."))
                }
            } else {
                row(t("提示线", "Indicator")) {
                    Text(t("收起时已设为彻底隐身", "Fully hidden when collapsed")).foregroundStyle(.secondary)
                    Button(t("显示极细提示线", "Show Thin Indicator")) {
                        viewModel.settings.idleStyle = .thinIndicatorBar
                        viewModel.saveSettings(needsLayoutUpdate: true)
                    }.controlSize(.small)
                }
            }
        }
    }

    private func swatch(_ color: IndicatorColor) -> some View {
        let selected = panel.indicatorColor == color
        let name: String
        switch color {
        case .automatic: name = t("自动", "Auto")
        case .mint: name = t("薄荷绿", "Mint")
        case .sky: name = t("天蓝", "Sky blue")
        case .violet: name = t("紫罗兰", "Violet")
        case .amber: name = t("琥珀色", "Amber")
        case .white: name = t("白色", "White")
        }
        return Button {
            preference(\.indicatorColor).wrappedValue = color
        } label: {
            if color == .automatic {
                Text(name)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 52, height: 22)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(selected ? 0.15 : 0.045)))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(selected ? 0.86 : 0.18), lineWidth: 1))
            } else {
                Circle()
                    .fill(color.tint(automatic: .white))
                    .frame(width: 16, height: 16)
                    .frame(width: 23, height: 23)
                    .overlay(Circle().stroke(Color.white.opacity(selected ? 0.94 : 0), lineWidth: 1.3))
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(color == .automatic ? t("跟随圆环配色", "Follow the ring palette") : name)
    }

    private var divider: some View {
        Color.white.opacity(0.065).frame(height: 1).padding(.leading, 14)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.bottom, 7)
    }

    private func row<Controls: View>(_ title: String, @ViewBuilder controls: () -> Controls) -> some View {
        HStack(spacing: 9) {
            Text(title).font(.system(size: 12.5, weight: .medium)).layoutPriority(1)
            Spacer(minLength: 0)
            controls()
        }
        .font(.system(size: 12))
        .frame(minHeight: 34)
        .padding(.horizontal, 14)
    }

    private func preference<Value: Equatable>(_ key: WritableKeyPath<PanelPreferences, Value>) -> Binding<Value> {
        Binding(get: { viewModel.settings.panel[keyPath: key] }, set: { newValue in
            guard viewModel.settings.panel[keyPath: key] != newValue else { return }
            viewModel.settings.panel[keyPath: key] = newValue
            viewModel.saveSettings(needsLayoutUpdate: true)
        })
    }

    /// 拖动时只更新预览和面板，松开才写入磁盘。键盘操作则立即保存。
    private func slider(_ label: String, _ key: WritableKeyPath<PanelPreferences, Int>,
                        range: ClosedRange<Double>, unit: String) -> some View {
        let text = "\(panel[keyPath: key])\(unit)"
        return row(label) {
            HStack(spacing: 9) {
                Slider(value: Binding(
                    get: { Double(viewModel.settings.panel[keyPath: key]) },
                    set: { raw in
                        let value = Int(raw.rounded())
                        guard viewModel.settings.panel[keyPath: key] != value else { return }
                        viewModel.settings.panel[keyPath: key] = value
                        if !adjusting { viewModel.saveSettings(needsLayoutUpdate: true) }
                    }
                ), in: range, onEditingChanged: { editing in
                    adjusting = editing
                    if !editing { viewModel.saveSettings(needsLayoutUpdate: true) }
                })
                .controlSize(.small)
                .accessibilityLabel(label)
                .accessibilityValue(text)
                Text(text).font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit().frame(width: 46, alignment: .trailing)
            }
            .frame(width: 251)
        }
    }
}
