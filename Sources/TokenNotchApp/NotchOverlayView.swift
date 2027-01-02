import SwiftUI
import AppKit
import TokenNotchCore

/// macOS 原生背景模糊视图：直接用 Shape 生成精确 maskImage 给 NSVisualEffectView，彻底消除圆角与尖角外的矩形灰框！
private struct VisualEffectGlassBackdrop<S: Shape>: NSViewRepresentable {
    let shape: S
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    final class MaskedVisualEffectView: NSVisualEffectView {
        var maskPathProvider: ((CGRect) -> CGPath)?
        private var lastMaskPath: CGPath?

        override func layout() {
            super.layout()
            updateMaskIfNeeded()
        }

        func updateMaskIfNeeded() {
            let size = bounds.size
            guard size.width > 1, size.height > 1 else { return }
            guard let cgPath = maskPathProvider?(CGRect(origin: .zero, size: size)),
                  lastMaskPath != cgPath else { return }
            lastMaskPath = cgPath

            let image = NSImage(size: size, flipped: true) { _ in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
                ctx.clear(CGRect(origin: .zero, size: size))
                // 单独柔化背景模糊层的边缘，文字、图标和图表仍保持原有不透明度。
                ctx.addPath(cgPath)
                ctx.clip()
                ctx.setFillColor(gray: 0, alpha: 0.90)
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.setBlendMode(.copy)
                ctx.setLineJoin(.round)
                for step in (1...12).reversed() {
                    let t = CGFloat(step - 1) / 12
                    ctx.setStrokeColor(gray: 0, alpha: 0.28 + 0.62 * t * (2 - t))
                    ctx.setLineWidth(CGFloat(step))
                    ctx.addPath(cgPath)
                    ctx.strokePath()
                }
                return true
            }
            image.capInsets = NSEdgeInsetsZero
            image.resizingMode = .stretch
            self.maskImage = image
        }
    }

    func makeNSView(context: Context) -> MaskedVisualEffectView {
        let view = MaskedVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.isEmphasized = false
        view.maskPathProvider = { rect in shape.path(in: rect).cgPath }
        return view
    }

    func updateNSView(_ nsView: MaskedVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
        nsView.appearance = NSAppearance(named: .darkAqua)
        nsView.maskPathProvider = { rect in shape.path(in: rect).cgPath }
        nsView.updateMaskIfNeeded()
    }
}

/// 顶部/边缘水滴专用液态玻璃表面：精确贴形遮罩（零多余灰框）+ 上黑下透亮渐变
struct SoftLiquidGlassBackground<S: Shape>: View {
    @Environment(\.panelPreferences) private var preferences
    let shape: S
    let style: SurfaceStyle
    var isDetailCard: Bool = false
    var accentHint: Color = Color(red: 0.22, green: 0.78, blue: 0.92)

    var body: some View {
        switch style {
        case .liquidGlass:
            let strength = Double(preferences.glassTransparency)
            let solid = max(0, (35 - strength) / 35)
            let fade = max(0, (strength - 35) / 50)
            ZStack {
                VisualEffectGlassBackdrop(shape: shape)
                shape.fill(Color(red: 0.075, green: 0.08, blue: 0.11).opacity(solid))
                ZStack {
                    shape.fill(
                        LinearGradient(
                            stops: isDetailCard ? [
                                .init(color: Color(red: 0.07, green: 0.08, blue: 0.11).opacity(0.64), location: 0),
                                .init(color: Color(red: 0.10, green: 0.11, blue: 0.14).opacity(0.56), location: 0.56),
                                .init(color: Color(red: 0.07, green: 0.09, blue: 0.12).opacity(0.62), location: 1)
                            ] : [
                                .init(color: Color.black.opacity(0.44), location: 0),
                                .init(color: Color(red: 0.07, green: 0.08, blue: 0.12).opacity(0.26), location: 0.52),
                                .init(color: Color(red: 0.10, green: 0.12, blue: 0.18).opacity(0.18), location: 0.9),
                                .init(color: Color.white.opacity(0.05), location: 1)
                            ],
                            startPoint: isDetailCard ? .topLeading : .top,
                            endPoint: isDetailCard ? .bottomTrailing : .bottom
                        )
                    )
                    shape.fill(
                        RadialGradient(
                            colors: [accentHint.opacity(isDetailCard ? 0.07 : 0.12), Color.clear],
                            center: isDetailCard ? .topLeading : .bottom,
                            startRadius: 5, endRadius: isDetailCard ? 142 : 96
                        )
                    )
                }
                .mask {
                    shape.fill(.white)
                        .overlay {
                            shape.stroke(.black.opacity(0.75), lineWidth: 7)
                                .blur(radius: 2.3)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                }
                shape.stroke(
                    LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.06), .white.opacity(0.19)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.6
                )
            }
            // 只调节底托。详情的最大透明度收敛一些，保留浅色桌面上的正文对比度。
            .opacity(1 - fade * (isDetailCard ? 0.38 : 0.65))

        case .obsidianDark:
            shape
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.04, green: 0.045, blue: 0.06).opacity(0.96),
                            Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.94)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }
}

/// 悬浮刘海 / 边缘抽屉主视图：
/// - 贴边处采用凹面反圆角（类似水滴靠表面张力吸在屏幕边缘），零硬边界
/// - 一级液态水滴只放纯净同心圆环与简洁读数，无多余横线和底栏
/// - 悬停圆环时下方长出水滴尖角液态玻璃详情卡片
struct NotchOverlayView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let shadowMargin: CGFloat = 8
    private let earRadius: CGFloat = 13

    private var ambientAccentColor: Color {
        if let active = activeDetailSnapshot, let frac = active.lowestRemainingFraction {
            return viewModel.settings.ringAppearance.indicator(for: frac)
        }
        return viewModel.settings.ringAppearance.indicator(for: viewModel.lowestRemainingFraction)
    }

    private var activeDetailSnapshot: QuotaSnapshot? {
        guard viewModel.isExpanded, !viewModel.isDraggingPanel, !viewModel.settings.panel.recordingMode,
              let id = viewModel.hoveredRingID else { return nil }
        return viewModel.panelSnapshots.first(where: { $0.id == id })
    }

    private var hoveredRingOffset: CGFloat {
        let settings = viewModel.settings
        guard let id = viewModel.hoveredRingID,
              let index = viewModel.panelSnapshots.firstIndex(where: { $0.id == id }) else { return 0 }
        let relative = CGFloat(index) - CGFloat(viewModel.panelSlotCount - 1) / 2
        if settings.edgePosition.isHorizontal { return relative * settings.panel.density.horizontalStep }
        return relative * settings.panel.density.verticalStep(showsValues: settings.showsPanelValues)
            + viewModel.ringStripOffset
    }

    private var indicatorTint: Color {
        let settings = viewModel.settings
        let lowest = viewModel.lowestRemainingFraction
        if let lowest, settings.ringAppearance.isLow(lowest) { return RingInk.warning.start }
        return settings.panel.indicatorColor.tint(automatic: settings.ringAppearance.indicator(for: lowest))
    }

    var body: some View {
        let edge = viewModel.panelDrag.edge ?? viewModel.settings.edgePosition
        ZStack(alignment: panelAlignment(for: edge)) {
            if viewModel.panelDrag == .floating {
                floatingStrip(edge: edge)
            } else {
                // 收起与展开共享同一个底托，详情卡单独排版，不参与外壳的动画。
                expandedContent(for: edge)
                    .padding(shadowPadding(for: edge))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment(for: edge))
        .environment(\.ringAppearance, viewModel.settings.ringAppearance)
        .environment(\.panelPreferences, viewModel.settings.panel)
    }

    private func shadowPadding(for edge: EdgePosition) -> EdgeInsets {
        switch edge {
        case .top:
            return EdgeInsets(top: 0, leading: shadowMargin, bottom: shadowMargin, trailing: shadowMargin)
        case .bottom:
            return EdgeInsets(top: shadowMargin, leading: shadowMargin, bottom: 0, trailing: shadowMargin)
        case .left:
            return EdgeInsets(top: shadowMargin, leading: 0, bottom: shadowMargin, trailing: shadowMargin)
        case .right:
            return EdgeInsets(top: shadowMargin, leading: shadowMargin, bottom: shadowMargin, trailing: 0)
        }
    }

    private var ringSpacing: CGFloat { viewModel.settings.panel.density.spacing }

    private func floatingStrip(edge: EdgePosition) -> some View {
        let layout = edge.isHorizontal ? AnyLayout(HStackLayout(spacing: ringSpacing)) : AnyLayout(VStackLayout(spacing: ringSpacing))
        return layout {
            if viewModel.snapshots.isEmpty { emptyRingsNotice } else { ringTiles }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            SoftLiquidGlassBackground(
                shape: RoundedRectangle(cornerRadius: 23, style: .continuous),
                style: viewModel.settings.surfaceStyle,
                isDetailCard: true,
                accentHint: ambientAccentColor
            )
        )
        .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
        .padding(PanelDocking.floatingMargin)
    }

    private func expandedContent(for edge: EdgePosition) -> some View {
        DockedStripLayout(edge: edge, stripOffset: viewModel.ringStripOffset) {
            if edge.isHorizontal {
                horizontalDroplet(edge: edge)
            } else {
                verticalDroplet(edge: edge)
            }
            if let detail = activeDetailSnapshot {
                detailCard(detail, edge: edge)
            }
        }
    }

    @ViewBuilder private var ringTiles: some View {
        ForEach(viewModel.panelSnapshots) { snapshot in
            HorizontalDropletRingTile(
                snapshot: snapshot,
                mapping: viewModel.settings.ringMapping,
                isActive: viewModel.hoveredRingID == snapshot.id,
                language: viewModel.settings.language
            )
            .onHover { hovering in viewModel.hoverRing(snapshot.id, inside: hovering) }
            .onTapGesture { viewModel.activateRing(snapshot.id) }
        }
        if !viewModel.otherSnapshots.isEmpty { moreButton }
    }

    private var moreButton: some View {
        let expanded = viewModel.showingAllRings
        let settings = viewModel.settings
        let label = expanded ? L10n.t("收起", "Less", lang: settings.language)
                             : L10n.t("更多", "More", lang: settings.language)
        let low = viewModel.otherSnapshots.contains {
            $0.lowestRemainingFraction.map(settings.ringAppearance.isLow) ?? false
        }
        return Button { viewModel.toggleOtherRings() } label: {
            VStack(spacing: 2) {
                ZStack {
                    Circle()
                        .fill(.black.opacity(0.27))
                        .overlay(Circle().stroke(.white.opacity(0.20), lineWidth: 1.5))
                        .frame(width: 35, height: 35)
                    Image(systemName: expanded ? "chevron.backward.2" : "ellipsis")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    if low && !expanded {
                        Circle().fill(RingInk.warning.end).frame(width: 7, height: 7)
                            .offset(x: 13, y: -13)
                    }
                }
                .frame(width: 42, height: 42)
                if settings.showsPanelValues {
                    Text(label).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 44, height: 13)
                        .modifier(RevealReadout())
                }
            }
            .frame(width: 44, height: settings.showsPanelValues ? 57 : 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .onHover { inside in
            if inside && !viewModel.isDraggingPanel { viewModel.hoveredRingID = nil }
        }
    }

    private func detailCard(_ detail: QuotaSnapshot, edge: EdgePosition) -> some View {
        LiquidTeardropDetailCard(
            snapshot: detail,
            surfaceStyle: viewModel.settings.surfaceStyle,
            pointerEdge: edge,
            target: hoveredRingOffset,
            panelSpan: viewModel.panelAxisLength,
            mapping: viewModel.settings.ringMapping,
            language: viewModel.settings.language,
            enablePrediction: viewModel.settings.enableUsagePrediction,
            isDemo: viewModel.settings.demoModeEnabled,
            isRefreshing: viewModel.isRefreshingRing(detail.id),
            hourly: $viewModel.showsHourlyTokens,
            onRefresh: { viewModel.refreshRing(detail.id) },
            onOpenSettings: { viewModel.openSettings(for: detail) }
        )
        .id(detail.id)
    }

    private func horizontalDroplet(edge: EdgePosition) -> some View {
        let isTop = edge == .top
        let clearance = isTop && viewModel.overlapsNotch ? viewModel.topNotchClearance : 0
        let topPad: CGFloat = isTop ? max(clearance - 2, 4) : 6
        let bottomPad: CGFloat = isTop ? 5 : 4
        return Group {
            if viewModel.snapshots.isEmpty { emptyRingsNotice }
            else { HStack(spacing: ringSpacing) { ringTiles } }
        }
        .padding(.top, topPad)
        .padding(.bottom, bottomPad)
        .padding(.horizontal, earRadius + 8)
        .frame(minWidth: minimumSpan)
        .panelReveal(expanded: viewModel.isExpanded, edge: edge, clearance: clearance,
                     settings: viewModel.settings, accent: ambientAccentColor, tint: indicatorTint,
                     reduceMotion: reduceMotion, restingLine: viewModel.restingLine)
    }

    private var minimumSpan: CGFloat {
        viewModel.settings.idleStyle == .thinIndicatorBar ? CGFloat(viewModel.settings.panel.indicatorLength) : 0
    }

    private func verticalDroplet(edge: EdgePosition) -> some View {
        let isLeft = edge == .left
        return VStack(spacing: ringSpacing) {
            if viewModel.snapshots.isEmpty { emptyRingsNotice } else { ringTiles }
        }
        .padding(.vertical, earRadius + 12)
        .padding(.leading, isLeft ? 7 : 9)
        .padding(.trailing, isLeft ? 9 : 7)
        .frame(minHeight: minimumSpan)
        .panelReveal(expanded: viewModel.isExpanded, edge: edge, clearance: 0,
                     settings: viewModel.settings, accent: ambientAccentColor, tint: indicatorTint,
                     reduceMotion: reduceMotion, restingLine: viewModel.restingLine)
    }

    private var emptyRingsNotice: some View {
        let lang = viewModel.settings.language
        return HStack(spacing: 8) {
            Image(systemName: "circle.dashed")
                .foregroundColor(.white.opacity(0.55))
            Text(L10n.t("去设置启用圆环", "Enable rings in Settings", lang: lang))
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.78))
            Button(L10n.t("设置", "Settings", lang: lang)) {
                viewModel.onOpenSettings?()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .frame(minHeight: 46)
    }

    private func panelAlignment(for edge: EdgePosition) -> Alignment {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        }
    }
}

/// 圆环始终按屏幕边缘定位，卡片单独排版。卡片内容的半点取整不能推移整排圆环。
private struct DockedStripLayout: Layout {
    let edge: EdgePosition
    let stripOffset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let strip = subviews.first else { return }
        let size = strip.sizeThatFits(.unspecified)
        let x = edge.isHorizontal ? bounds.midX - size.width / 2 : (edge == .left ? bounds.minX : bounds.maxX - size.width)
        let y = edge.isHorizontal ? (edge == .top ? bounds.minY : bounds.maxY - size.height)
                                  : bounds.midY - size.height / 2 + stripOffset
        strip.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))

        guard subviews.count == 2 else { return }
        let card = subviews[1]
        let cardSize = card.sizeThatFits(.unspecified)
        let cardX = edge.isHorizontal ? bounds.midX - cardSize.width / 2
            : (edge == .left ? x + size.width + 6 : x - cardSize.width - 6)
        let cardY = edge.isHorizontal ? (edge == .top ? y + size.height + 2 : y - cardSize.height - 2)
            : bounds.midY - cardSize.height / 2
        card.place(at: CGPoint(x: cardX, y: cardY), anchor: .topLeading, proposal: ProposedViewSize(cardSize))
    }
}

// MARK: - Level 1：极简水滴内单个圆环（无多余框线，只留大辨识度双环 + 清晰读数）
struct HorizontalDropletRingTile: View {
    @Environment(\.panelPreferences) private var preferences
    @Environment(\.ringAppearance) private var appearance
    let snapshot: QuotaSnapshot
    let mapping: RingMapping
    let isActive: Bool
    var language: AppLanguage = .zhHans

    var body: some View {
        let spec = snapshot.ringVisual(mapping: mapping)
        VStack(spacing: 2) {
            ConcentricRingGauge(spec: spec, kind: snapshot.config.kind, size: 34, isActive: isActive, representsBalance: snapshot.apiBalance != nil)
                .frame(width: 42, height: 42)
            if appearance.showsValue && !preferences.recordingMode {
                readout(spec)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.73)
                    .frame(width: 44, height: 13)
                    .shadow(color: Color.black.opacity(0.72), radius: 2, y: 1)
                    .modifier(RevealReadout())
            }
        }
        .frame(width: 44, height: appearance.showsValue && !preferences.recordingMode ? 57 : 42)
        .contentShape(Rectangle())
    }

    private func readout(_ spec: RingVisualSpec) -> Text {
        guard spec.mode != .offline else { return Text("—").foregroundColor(.white.opacity(0.65)) }
        if snapshot.isLocalUsage {
            let low = snapshot.dailyRemaining.map { appearance.isLow($0) } ?? false
            return Text(spec.compactValueText).foregroundColor(low ? RingInk.warning.start : .white)
        }
        func value(_ remaining: Double, amount: String? = nil) -> Text {
            Text(amount ?? appearance.formattedPercent(remaining))
                .foregroundColor(appearance.isLow(remaining) ? RingInk.warning.start : .white)
        }
        let outer = value(spec.outerFraction, amount: snapshot.apiBalance?.formattedBalance(language: language))
        guard let inner = spec.innerFraction else { return outer }
        return outer + Text("/").foregroundColor(.white.opacity(0.72)) + value(inner)
    }
}

// MARK: - Level 2：带水滴尖角（Teardrop Beak）的液态玻璃详情卡片
private struct LiquidTeardropDetailCard: View {
    @Environment(\.ringAppearance) private var appearance
    let snapshot: QuotaSnapshot
    let surfaceStyle: SurfaceStyle
    let pointerEdge: EdgePosition
    let target: CGFloat
    let panelSpan: CGFloat
    let mapping: RingMapping
    let language: AppLanguage
    let enablePrediction: Bool
    let isDemo: Bool
    let isRefreshing: Bool
    @Binding var hourly: Bool
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    private let beakSize: CGFloat = 9

    private var heading: String {
        let showUsage = snapshot.apiBalance == nil && (snapshot.config.kind.isSubscription || snapshot.weeklyTokens != nil)
        let label = showUsage ? L10n.t("用量", "Usage", lang: language) : L10n.t("余额", "Balance", lang: language)
        return snapshot.config.displayName + " " + label
    }

    private var sourceLabel: String {
        if isDemo { return L10n.t("演示预览数据", "Sample data", lang: language) }
        if snapshot.isLocalUsage { return L10n.t("本机会话 · 含缓存", "Local sessions · Incl. cache", lang: language) }
        if let note = snapshot.sourceNote {
            if note == "agy usage" {
                return L10n.t("来自 Antigravity 官方 CLI", "Antigravity official CLI", lang: language)
            }
            if language == .en {
                if note == "API · 余额" { return "API · Balance" }
                if note == "API · 账户余额" { return "API · Account balance" }
                if note == "API · 账户点数" { return "API · Account credits" }
                if note == "API · Key 额度" { return "API · Key quota" }
                if note == "API · 令牌额度" { return "API · Token quota" }
                if note.hasPrefix("API · 令牌额度") {
                    return "API · Token quota" + note.dropFirst("API · 令牌额度".count)
                }
                if note == "API · 自定义余额" { return "API · Custom balance" }
                switch note {
                case "来自 Codex 本地会话日志": return "Local Codex sessions"
                case "来自 Claude Code 状态行同步": return "Claude Code status line"
                case "来自本地额度同步文件": return "Local quota file"
                case "来自 Gemini CLI 本地会话": return "Local Gemini CLI sessions"
                default: break
                }
            }
            return note
        }
        if !snapshot.status.isHealthyConnection {
            return L10n.t("等待用量数据", "Waiting for usage", lang: language)
        }
        return L10n.ringMappingName(mapping, lang: language)
    }

    var body: some View {
        let anchor = DetailCardAnchor(edge: pointerEdge, target: target, panelSpan: panelSpan)
        let shape = LiquidTeardropCardShape(
            anchor: anchor,
            cornerRadius: 17,
            beakLength: beakSize,
            beakHalfWidth: 12
        )

        VStack(alignment: .leading, spacing: 8) {
            // 顶部品牌标 + 标题
            HStack(spacing: 7) {
                ProviderBrandIcon(kind: snapshot.config.kind, size: 14, tint: .white.opacity(0.96))
                Text(heading)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.96))
                Spacer()
                if isDemo {
                    Text(L10n.t("演示", "Demo", lang: language))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.98, green: 0.75, blue: 0.15))
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.09))
                        .clipShape(Capsule())
                }
            }

            switch snapshot.status {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("正在读取额度…", "Loading usage…", lang: language))
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.76))
                }
                .padding(.vertical, 8)
            case .connected:
                if snapshot.isLocalUsage, let tokens = snapshot.weeklyTokens {
                    localUsageCard(tokens)
                } else if let balance = snapshot.apiBalance {
                    apiBalanceCard(balance)
                } else {
                    ForEach(snapshot.displayGroups) { group in
                        quotaGroupSection(group)
                    }
                }

            case .disconnected(let reason):
                if snapshot.config.kind == .gemini {
                    let msg: String = {
                        guard language == .en else { return reason }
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
                    disconnectedBox(message: msg)
                } else if snapshot.config.kind == .doubaoDesktop {
                    let installed = reason.hasPrefix("已检测到豆包工作桌面版")
                    disconnectedBox(message: L10n.t(reason,
                        installed
                            ? "Doubao desktop app found. Open its official quota page; TokenNotch does not read it automatically."
                            : "Doubao desktop app not found. Installing it does not provide Volcengine Ark plan quota.",
                        lang: language))
                } else if snapshot.config.kind.supportsSessionMode && snapshot.config.sessionMode == .automatic {
                    disconnectedBox(message: L10n.t("近 7 天暂无本机会话用量。使用后会自动更新。", "No local usage in the last 7 days. Updates after a session.", lang: language))
                } else {
                    disconnectedBox(message: reason)
                }

            case .error(let message):
                disconnectedBox(message: message)
            }

            // 近 7 天每日 Token 消耗柱状图（支持中英文）
            if let weeklyTokens = snapshot.weeklyTokens {
                WeeklyTokenChartSection(summary: weeklyTokens, language: language, hourly: $hourly,
                                        localKind: !isDemo && snapshot.config.kind.hasLocalHistory ? snapshot.config.kind : nil)
            }

            // 极简底部状态与操作（无生硬分割线）
            HStack(spacing: 6) {
                Text(sourceLabel)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.50))
                    .lineLimit(1)

                Spacer()

                Button(action: onRefresh) {
                    Image(systemName: isRefreshing ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                }
                .buttonStyle(.plain)
                .help(L10n.t("立即刷新", "Refresh now", lang: language))

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                }
                .buttonStyle(.plain)
                .help(L10n.t("打开设置", "Open settings", lang: language))
            }
            .padding(.top, 2)
        }
        .padding(.top, pointerEdge == .top ? beakSize + 8 : 8)
        .padding(.bottom, pointerEdge == .bottom ? beakSize + 8 : 8)
        .padding(.leading, pointerEdge == .left ? beakSize + 9 : 9)
        .padding(.trailing, pointerEdge == .right ? beakSize + 9 : 9)
        .frame(width: pointerEdge.isHorizontal ? 228 : 244)
        .background(
            SoftLiquidGlassBackground(
                shape: shape,
                style: surfaceStyle,
                isDetailCard: true,
                accentHint: appearance.indicator(for: snapshot.lowestRemainingFraction)
            )
        )
        .shadow(color: Color.black.opacity(0.24), radius: 7, y: 3)
        .modifier(anchor)
    }

    @ViewBuilder
    private func quotaGroupSection(_ group: QuotaGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !group.title.isEmpty {
                HStack(spacing: 6) {
                    Text(group.localizedTitle(language))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.88))
                        .lineLimit(1)
                    if snapshot.config.kind == .antigravity, snapshot.groups.count > 1,
                       snapshot.groups.first?.id == group.id {
                        Text(L10n.t("主环", "Primary", lang: language))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.white.opacity(0.76))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                            .fixedSize()
                    }
                }
            }

            let dual = group.fiveHourWindow != nil && group.weeklyWindow != nil
            VStack(spacing: 11) {
                if let fiveHour = group.fiveHourWindow {
                    quotaBarRow(title: L10n.t("5 小时额度", "5-Hour Limit", lang: language),
                                isInner: dual && mapping == .outerWeeklyInnerFiveHour, window: fiveHour,
                                plan: forecast(.fiveHour, group.id))
                }
                if let weekly = group.weeklyWindow {
                    quotaBarRow(title: L10n.t("每周额度", "Weekly Limit", lang: language),
                                isInner: dual && mapping == .outerFiveHourInnerWeekly, window: weekly,
                                plan: forecast(.weekly, group.id))
                }
                if let monthly = group.monthlyWindow {
                    quotaBarRow(title: L10n.t("每月额度", "Monthly Limit", lang: language),
                                isInner: false, window: monthly, plan: forecast(.monthly, group.id))
                }
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.black.opacity(0.16))
            )
        }
    }

    private func forecast(_ period: ForecastPeriod, _ id: String = "") -> ForecastLine? {
        enablePrediction ? snapshot.forecasts.line(for: period, groupID: id) : nil
    }

    private func forecastText(_ plan: ForecastLine) -> some View {
        Text(plan.text(language))
            .font(.system(size: 10, weight: plan.isWarning ? .medium : .regular))
            .monospacedDigit()
            .foregroundColor(plan.isWarning ? Color(red: 1.0, green: 0.62, blue: 0.22) : .white.opacity(0.78))
            .lineLimit(1)
            .minimumScaleFactor(0.80)
            .help(plan.help(language))
            .accessibilityHint(plan.help(language))
    }

    private func quotaBarRow(title: String, isInner: Bool, window: QuotaWindow, plan: ForecastLine?) -> some View {
        let progress = window.progressFraction
        let bar = appearance.ink(for: progress, inner: isInner)
        let leftValue = appearance.formattedPercent(progress, mode: .remaining)
        let usedValue = appearance.formattedPercent(progress, mode: .used)
        let left = language == .en ? "\(leftValue) left" : "剩余 \(leftValue)"
        let used = language == .en ? "\(usedValue) used" : "已用 \(usedValue)"
        let caption = appearance.display == .remaining ? "\(left) · \(used)" : "\(used) · \(left)"

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                Spacer()
                if let resetsAt = window.resetsAt {
                    Text(L10n.resetDescription(for: resetsAt, lang: language))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.58))
                        .monospacedDigit()
                }
            }

            AnimatedQuotaBar(
                fraction: appearance.display.fraction(progress),
                paceMarkerFraction: plan?.targetRemainingFraction.map(appearance.display.fraction),
                barGradient: bar.gradient,
                glowColor: bar.start
            )

            Text(caption)
                .foregroundColor(appearance.isLow(progress) ? RingInk.warning.start : .white.opacity(0.90))
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
            if let plan { forecastText(plan) }
        }
    }

    private func localUsageCard(_ tokens: WeeklyTokenSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("今日 Token", "Tokens today", lang: language))
                    .font(.system(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.90))
                Spacer()
                Text(WeeklyTokenSummary.formatTokenCount(tokens.todayTokens))
                    .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundColor(snapshot.dailyRemaining.map { appearance.ink(for: $0).start } ?? appearance.palette.outer.start)
                    .help(String(tokens.todayTokens))
            }
            if let left = snapshot.dailyRemaining, let limit = snapshot.config.dailyTokenBudget {
                let ink = appearance.ink(for: left)
                AnimatedQuotaBar(fraction: appearance.display.fraction(left), paceMarkerFraction: nil,
                                 barGradient: ink.gradient, glowColor: ink.start)
                let budget = WeeklyTokenSummary.formatTokenCount(limit)
                let remaining = appearance.formattedPercent(left, mode: .remaining)
                Text(language == .en ? "Daily budget \(budget) · \(remaining) left" : "每日预算 \(budget) · 剩余 \(remaining)")
                    .font(.system(size: 10)).foregroundColor(appearance.isLow(left) ? RingInk.warning.start : .white.opacity(0.78))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color.black.opacity(0.16)))
    }

    private func apiBalanceCard(_ balance: APIBalanceInfo) -> some View {
        let barColor = appearance.ink(for: balance.progressFraction).start
        let pct = Int((balance.progressFraction * 100).rounded())
        let formattedCurrent = balance.formattedBalance(language: language)
        let isKeyQuota = snapshot.sourceNote?.hasPrefix("API · 令牌额度") == true ||
            snapshot.sourceNote == "API · OpenRouter Key" || snapshot.sourceNote == "API · Key 额度"

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(isKeyQuota ? L10n.t("当前令牌额度", "Key quota", lang: language) : L10n.t("当前可用余额", "Available Balance", lang: language))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.90))
                Spacer()
                Text(formattedCurrent)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundColor(barColor)
                    .monospacedDigit()
            }

            AnimatedQuotaBar(
                fraction: balance.progressFraction,
                paceMarkerFraction: nil,
                barGradient: appearance.ink(for: balance.progressFraction).gradient,
                glowColor: barColor
            )

            HStack {
                if balance.isUnlimited {
                    Text(L10n.t("不限额（无限额度）", "Unlimited quota", lang: language))
                } else if balance.usesCustomTotal {
                    Text(L10n.t("剩余 \(formattedCurrent) / 总额 \(balance.formattedTotal)（\(pct)%）",
                                "Left \(formattedCurrent) / Total \(balance.formattedTotal) (\(pct)%)", lang: language))
                } else if balance.isAutoPeakTotal {
                    Text(L10n.t("剩余 \(formattedCurrent) / 本轮 \(balance.formattedTotal)（\(pct)%）",
                                "Left \(formattedCurrent) / Cycle \(balance.formattedTotal) (\(pct)%)", lang: language))
                } else if let top = balance.toppedUpBalance, let grant = balance.grantedBalance {
                    Text(L10n.t(
                        String(format: "充值 %@%.2f · 赠送 %@%.2f", balance.currencySymbol, top, balance.currencySymbol, grant),
                        String(format: "Topped up %@%.2f · Bonus %@%.2f", balance.currencySymbol, top, balance.currencySymbol, grant),
                        lang: language
                    ))
                } else if let used = balance.usedAmount, let granted = balance.totalGranted {
                    Text(L10n.t(
                        String(format: "已用 %@%.2f · 总额 %@%.2f", balance.currencySymbol, used, balance.currencySymbol, granted),
                        String(format: "Used %@%.2f · Total %@%.2f", balance.currencySymbol, used, balance.currencySymbol, granted),
                        lang: language
                    ))
                } else {
                    Text(L10n.t(
                        String(format: "参考上限 %@%.0f（剩余 %d%%）", balance.currencySymbol, balance.referenceBudget, pct),
                        String(format: "Ref limit %@%.0f (%d%% left)", balance.currencySymbol, balance.referenceBudget, pct),
                        lang: language
                    ))
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 10))
            .foregroundColor(.white.opacity(0.68))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .monospacedDigit()
            if let plan = forecast(.balance) { forecastText(plan) }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.24))
        )
    }

    private func disconnectedBox(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.76))
                .fixedSize(horizontal: false, vertical: true)

            if snapshot.config.kind != .doubaoDesktop {
                Button(L10n.t("设置用量来源", "Open Settings", lang: language)) {
                    onOpenSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.22))
        )
    }
}

/// 今日与近七天共用一个固定高度的图表区域。
private struct WeeklyTokenChartSection: View {
    @Environment(\.ringAppearance) private var appearance
    let summary: WeeklyTokenSummary
    let language: AppLanguage
    @Binding var hourly: Bool
    let localKind: ProviderKind?
    @State private var hoveredDayKey: String? = nil
    @State private var hoveredHour: Int?
    private var byHour: Bool { hourly && summary.todayHours.count == 24 }
    private var hoveredBucket: DailyTokenBucket? {
        if byHour {
            guard let index = hoveredHour, index <= Calendar.current.component(.hour, from: Date()) else { return nil }
            return summary.todayHours[index]
        }
        return summary.days.first(where: { $0.dayKey == hoveredDayKey })
    }

    private func tab(_ title: String, hours: Bool) -> some View {
        Button {
            hoveredDayKey = nil
            hoveredHour = nil
            hourly = hours
        } label: {
            Text(title).font(.system(size: 10, weight: .semibold))
                .foregroundColor(byHour == hours ? .white : .white.opacity(0.62))
                .padding(.horizontal, 5).frame(height: 17)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(byHour == hours ? 0.16 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(byHour == hours ? .isSelected : [])
    }

    private var hoursChart: some View {
        let current = Calendar.current.component(.hour, from: Date())
        let peak = max(1, summary.todayHours.map(\.totalTokens).max() ?? 0)
        return GeometryReader { proxy in
            let step = proxy.size.width / 24
            ZStack(alignment: .topLeading) {
                ForEach(0..<24, id: \.self) { index in
                    let b = summary.todayHours[index]
                    let future = index > current
                    let hover = hoveredHour == index && !future
                    let h: CGFloat = future ? 1 : b.totalTokens == 0 ? 2 : max(4, 31 * CGFloat(b.totalTokens) / CGFloat(peak))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barFill(isToday: index == current, isHovered: hover, isEmpty: b.totalTokens == 0))
                        .frame(width: max(1, step - 2), height: h)
                        .opacity(future ? 0.45 : 1)
                        .position(x: step * (CGFloat(index) + 0.5), y: 31 - h / 2)
                        .accessibilityLabel(Text(b.fullDateLabel + " · " + String(b.totalTokens) + " Tokens"))
                        .accessibilityHidden(future)
                }
                ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                    Text(String(format: "%02d", hour))
                        .font(.system(size: 9).monospacedDigit()).foregroundStyle(.white.opacity(0.57))
                        .position(x: min(proxy.size.width - 6, max(6, CGFloat(hour) * step)), y: 41)
                }
            }
            .frame(width: proxy.size.width, height: 46)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let index = Int(point.x / max(1, step))
                    hoveredHour = (0...current).contains(index) ? index : nil
                case .ended: hoveredHour = nil
                }
            }
        }.frame(height: 46)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                if summary.todayHours.count == 24 {
                    HStack(spacing: 0) {
                        tab(language == .en ? "Today" : "今日", hours: true)
                        tab(language == .en ? "7d" : "7 天", hours: false)
                    }.fixedSize().background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.18)))
                } else {
                    Text(L10n.t("近 7 天 Token", "7-Day Tokens", lang: language))
                        .font(.system(size: 11, weight: .semibold))
                }
                if let localKind {
                    let tip = localKind == .antigravity
                        ? L10n.t("按本机时间统计全部模型的会话日志，包含缓存读取。切换主环不影响统计。", "All local model groups, local time, including cache reads. Changing the primary group does not affect totals.", lang: language)
                        : L10n.t("按本机时间统计会话日志，包含缓存读取。其他设备的用量不计入。", "Local session logs, local time, including cache reads. Other devices are excluded.", lang: language)
                    Image(systemName: "info.circle").font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.68)).help(tip).accessibilityLabel(tip)
                }
                Spacer()

                if let b = hoveredBucket {
                    let label = byHour || language != .en ? b.fullDateLabel : String(b.dayKey.suffix(5))
                    Text("\(label) · \(WeeklyTokenSummary.formatTokenCount(b.totalTokens))")
                        .foregroundColor(appearance.palette.inner.start)
                } else {
                    let total = byHour ? summary.todayTokens : summary.weekTotalTokens
                    Text("\(WeeklyTokenSummary.formatTokenCount(total)) Tokens")
                        .foregroundColor(.white.opacity(0.8))
                }
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
            .frame(height: 17)

            if byHour {
                hoursChart
            } else {
                daysChart
            }

            if let b = hoveredBucket {
                Text(language == .en
                     ? "In \(WeeklyTokenSummary.formatTokenCount(b.inputTokens)) · Out \(WeeklyTokenSummary.formatTokenCount(b.outputTokens)) · Cache \(WeeklyTokenSummary.formatTokenCount(b.cachedTokens))"
                     : "输入 \(WeeklyTokenSummary.formatTokenCount(b.inputTokens)) · 输出 \(WeeklyTokenSummary.formatTokenCount(b.outputTokens)) · 缓存 \(WeeklyTokenSummary.formatTokenCount(b.cachedTokens))")
                    .font(.system(size: 9.5)).foregroundColor(.white.opacity(0.78))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.80).frame(height: 12)
            } else {
                Text(byHour
                     ? L10n.t("悬停查看每小时用量", "Hover for hourly details", lang: language)
                     : L10n.t("今日 \(WeeklyTokenSummary.formatTokenCount(summary.todayTokens)) · 悬停查看每日明细", "Today \(WeeklyTokenSummary.formatTokenCount(summary.todayTokens)) · Hover for details", lang: language))
                    .font(.system(size: 9.5)).foregroundColor(.white.opacity(0.68))
                    .frame(height: 12)
            }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.22)))
    }

    private var daysChart: some View {
        let maxVal = max(summary.maxDayTokens, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(summary.days) { bucket in
                let isToday = (bucket.dayKey == summary.days.last?.dayKey)
                let isHovered = (hoveredDayKey == bucket.dayKey)
                let ratio = Double(bucket.totalTokens) / Double(maxVal)
                let barHeight: CGFloat = bucket.totalTokens == 0 ? 3 : max(5, CGFloat(ratio) * 31)

                VStack(spacing: 4) {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(barFill(isToday: isToday, isHovered: isHovered, isEmpty: bucket.totalTokens == 0))
                        .frame(height: barHeight)
                        .shadow(color: (isHovered || isToday) && bucket.totalTokens > 0
                                ? appearance.palette.outer.start.opacity(0.45)
                                : .clear,
                                radius: 3)

                    Text(language == .en && bucket.shortLabel == "今" ? "Now" : bucket.shortLabel)
                        .font(.system(size: 9, weight: isToday || isHovered ? .semibold : .regular))
                        .foregroundColor(isHovered ? .white : (isToday ? .white.opacity(0.88) : .white.opacity(0.46)))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        hoveredDayKey = bucket.dayKey
                    } else if hoveredDayKey == bucket.dayKey {
                        hoveredDayKey = nil
                    }
                }
            }
        }
    }

    private func barFill(isToday: Bool, isHovered: Bool, isEmpty: Bool) -> LinearGradient {
        if isEmpty {
            return LinearGradient(
                colors: [Color.white.opacity(0.14), Color.white.opacity(0.10)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        if isHovered {
            return appearance.palette.inner.gradient
        }
        if isToday {
            return appearance.palette.outer.gradient
        }
        return LinearGradient(
            colors: [Color.white.opacity(0.46), Color.white.opacity(0.24)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// 白线表示按当日计划使用结束时的位置，随剩余 / 已用显示方向翻转。
private struct AnimatedQuotaBar: View {
    @Environment(\.panelPreferences) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: Double
    let paceMarkerFraction: Double?
    let barGradient: LinearGradient
    let glowColor: Color

    @State private var hasAppeared = false

    private var animates: Bool { preferences.motion == .flowing && !reduceMotion }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))

                Capsule()
                    .fill(barGradient)
                    .frame(width: max(0, geo.size.width * CGFloat(!animates || hasAppeared ? fraction : 0)))
                    .shadow(color: glowColor.opacity(0.40), radius: 2.5)
                    .animation(animates ? .easeOut(duration: 0.24) : nil, value: hasAppeared)
                    .animation(animates ? .easeInOut(duration: 0.20) : nil, value: fraction)

                if let pace = paceMarkerFraction {
                    RoundedRectangle(cornerRadius: 1.2)
                        .fill(Color.white)
                        .frame(width: 2.2, height: 10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 1.2)
                                .stroke(Color.black.opacity(0.65), lineWidth: 0.7)
                        )
                        .offset(x: max(0, min(geo.size.width - 2.2, geo.size.width * CGFloat(pace) - 1.1)))
                }
            }
        }
        .frame(height: 6.5)
        .onAppear { hasAppeared = true }
    }
}


/// 位置和尖角都按本帧的实际尺寸计算，切换长短卡时不再先使用上一张卡的高度。
private struct DetailCardAnchor: GeometryEffect {
    let edge: EdgePosition
    let target: CGFloat
    let panelSpan: CGFloat

    func placement(for size: CGSize) -> (offset: CGFloat, pointerRatio: CGFloat) {
        PanelDocking.detailPlacement(target: target, panelSpan: panelSpan,
                                     cardSpan: edge.isHorizontal ? size.width : size.height)
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let shift = placement(for: size).offset
        return ProjectionTransform(CGAffineTransform(translationX: edge.isHorizontal ? shift : 0,
                                                     y: edge.isHorizontal ? 0 : shift))
    }
}

// MARK: - 带弧形水滴尖角的详情卡片轮廓
private struct LiquidTeardropCardShape: Shape {
    let anchor: DetailCardAnchor
    let cornerRadius: CGFloat
    let beakLength: CGFloat
    let beakHalfWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let pointerEdge = anchor.edge
        let pointerRatio = anchor.placement(for: rect.size).pointerRatio
        let b = beakLength
        let hw = beakHalfWidth
        let r = cornerRadius

        let bodyRect: CGRect
        switch pointerEdge {
        case .top:
            bodyRect = CGRect(x: rect.minX, y: rect.minY + b, width: rect.width, height: rect.height - b)
        case .bottom:
            bodyRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - b)
        case .left:
            bodyRect = CGRect(x: rect.minX + b, y: rect.minY, width: rect.width - b, height: rect.height)
        case .right:
            bodyRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width - b, height: rect.height)
        }

        let cr = min(r, min(bodyRect.width, bodyRect.height) / 2)
        var p = Path()

        switch pointerEdge {
        case .top:
            let tipX = min(max(bodyRect.minX + bodyRect.width * pointerRatio, bodyRect.minX + cr + hw), bodyRect.maxX - cr - hw)
            let topY = bodyRect.minY
            p.move(to: CGPoint(x: bodyRect.minX + cr, y: topY))
            p.addLine(to: CGPoint(x: tipX - hw, y: topY))
            // 柔和弧形水滴尖角（左弧上升 -> 尖端 -> 右弧回落）
            p.addCurve(
                to: CGPoint(x: tipX, y: rect.minY),
                control1: CGPoint(x: tipX - hw * 0.35, y: topY),
                control2: CGPoint(x: tipX - 1.5, y: rect.minY + b * 0.35)
            )
            p.addCurve(
                to: CGPoint(x: tipX + hw, y: topY),
                control1: CGPoint(x: tipX + 1.5, y: rect.minY + b * 0.35),
                control2: CGPoint(x: tipX + hw * 0.35, y: topY)
            )
            p.addLine(to: CGPoint(x: bodyRect.maxX - cr, y: topY))
            p.addQuadCurve(to: CGPoint(x: bodyRect.maxX, y: topY + cr), control: CGPoint(x: bodyRect.maxX, y: topY))
            p.addLine(to: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY - cr))
            p.addQuadCurve(to: CGPoint(x: bodyRect.maxX - cr, y: bodyRect.maxY), control: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY))
            p.addLine(to: CGPoint(x: bodyRect.minX + cr, y: bodyRect.maxY))
            p.addQuadCurve(to: CGPoint(x: bodyRect.minX, y: bodyRect.maxY - cr), control: CGPoint(x: bodyRect.minX, y: bodyRect.maxY))
            p.addLine(to: CGPoint(x: bodyRect.minX, y: topY + cr))
            p.addQuadCurve(to: CGPoint(x: bodyRect.minX + cr, y: topY), control: CGPoint(x: bodyRect.minX, y: topY))
            p.closeSubpath()

        case .bottom:
            let tipX = min(max(bodyRect.minX + bodyRect.width * pointerRatio, bodyRect.minX + cr + hw), bodyRect.maxX - cr - hw)
            let botY = bodyRect.maxY
            p.move(to: CGPoint(x: bodyRect.minX + cr, y: bodyRect.minY))
            p.addLine(to: CGPoint(x: bodyRect.maxX - cr, y: bodyRect.minY))
            p.addQuadCurve(to: CGPoint(x: bodyRect.maxX, y: bodyRect.minY + cr), control: CGPoint(x: bodyRect.maxX, y: bodyRect.minY))
            p.addLine(to: CGPoint(x: bodyRect.maxX, y: botY - cr))
            p.addQuadCurve(to: CGPoint(x: bodyRect.maxX - cr, y: botY), control: CGPoint(x: bodyRect.maxX, y: botY))
            p.addLine(to: CGPoint(x: tipX + hw, y: botY))
            p.addCurve(
                to: CGPoint(x: tipX, y: rect.maxY),
                control1: CGPoint(x: tipX + hw * 0.35, y: botY),
                control2: CGPoint(x: tipX + 1.5, y: rect.maxY - b * 0.35)
            )
            p.addCurve(
                to: CGPoint(x: tipX - hw, y: botY),
                control1: CGPoint(x: tipX - 1.5, y: rect.maxY - b * 0.35),
                control2: CGPoint(x: tipX - hw * 0.35, y: botY)
            )
            p.addLine(to: CGPoint(x: bodyRect.minX + cr, y: botY))
            p.addQuadCurve(to: CGPoint(x: bodyRect.minX, y: botY - cr), control: CGPoint(x: bodyRect.minX, y: botY))
            p.addLine(to: CGPoint(x: bodyRect.minX, y: bodyRect.minY + cr))
            p.addQuadCurve(to: CGPoint(x: bodyRect.minX + cr, y: bodyRect.minY), control: CGPoint(x: bodyRect.minX, y: bodyRect.minY))
            p.closeSubpath()

        case .left:
            let tipY = min(max(bodyRect.minY + bodyRect.height * pointerRatio, bodyRect.minY + cr + hw), bodyRect.maxY - cr - hw)
            let leftX = bodyRect.minX
            p.move(to: CGPoint(x: leftX + cr, y: bodyRect.minY))
            p.addLine(to: CGPoint(x: bodyRect.maxX - cr, y: bodyRect.minY))
            p.addQuadCurve(to: CGPoint(x: bodyRect.maxX, y: bodyRect.minY + cr), control: CGPoint(x: bodyRect.maxX, y: bodyRect.minY))
            p.addLine(to: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY - cr))
            p.addQuadCurve(to: CGPoint(x: bodyRect.maxX - cr, y: bodyRect.maxY), control: CGPoint(x: bodyRect.maxX, y: bodyRect.maxY))
            p.addLine(to: CGPoint(x: leftX + cr, y: bodyRect.maxY))
            p.addQuadCurve(to: CGPoint(x: leftX, y: bodyRect.maxY - cr), control: CGPoint(x: leftX, y: bodyRect.maxY))
            p.addLine(to: CGPoint(x: leftX, y: tipY + hw))
            p.addCurve(
                to: CGPoint(x: rect.minX, y: tipY),
                control1: CGPoint(x: leftX, y: tipY + hw * 0.35),
                control2: CGPoint(x: rect.minX + b * 0.35, y: tipY + 1.5)
            )
            p.addCurve(
                to: CGPoint(x: leftX, y: tipY - hw),
                control1: CGPoint(x: rect.minX + b * 0.35, y: tipY - 1.5),
                control2: CGPoint(x: leftX, y: tipY - hw * 0.35)
            )
            p.addLine(to: CGPoint(x: leftX, y: bodyRect.minY + cr))
            p.addQuadCurve(to: CGPoint(x: leftX + cr, y: bodyRect.minY), control: CGPoint(x: leftX, y: bodyRect.minY))
            p.closeSubpath()

        case .right:
            let tipY = min(max(bodyRect.minY + bodyRect.height * pointerRatio, bodyRect.minY + cr + hw), bodyRect.maxY - cr - hw)
            let rightX = bodyRect.maxX
            p.move(to: CGPoint(x: bodyRect.minX + cr, y: bodyRect.minY))
            p.addLine(to: CGPoint(x: rightX - cr, y: bodyRect.minY))
            p.addQuadCurve(to: CGPoint(x: rightX, y: bodyRect.minY + cr), control: CGPoint(x: rightX, y: bodyRect.minY))
            p.addLine(to: CGPoint(x: rightX, y: tipY - hw))
            p.addCurve(
                to: CGPoint(x: rect.maxX, y: tipY),
                control1: CGPoint(x: rightX, y: tipY - hw * 0.35),
                control2: CGPoint(x: rect.maxX - b * 0.35, y: tipY - 1.5)
            )
            p.addCurve(
                to: CGPoint(x: rightX, y: tipY + hw),
                control1: CGPoint(x: rect.maxX - b * 0.35, y: tipY + 1.5),
                control2: CGPoint(x: rightX, y: tipY + hw * 0.35)
            )
            p.addLine(to: CGPoint(x: rightX, y: bodyRect.maxY - cr))
            p.addQuadCurve(to: CGPoint(x: rightX - cr, y: bodyRect.maxY), control: CGPoint(x: rightX, y: bodyRect.maxY))
            p.addLine(to: CGPoint(x: bodyRect.minX + cr, y: bodyRect.maxY))
            p.addQuadCurve(to: CGPoint(x: bodyRect.minX, y: bodyRect.maxY - cr), control: CGPoint(x: bodyRect.minX, y: bodyRect.maxY))
            p.addLine(to: CGPoint(x: bodyRect.minX, y: bodyRect.minY + cr))
            p.addQuadCurve(to: CGPoint(x: bodyRect.minX + cr, y: bodyRect.minY), control: CGPoint(x: bodyRect.minX, y: bodyRect.minY))
            p.closeSubpath()
        }

        return p
    }
}
