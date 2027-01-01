import AppKit
import SwiftUI
import TokenNotchCore

private final class CountingQuotaSource: QuotaProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String: Int] = [:]
    func count(_ id: String) -> Int { lock.withLock { calls[id, default: 0] } }
    func fetch(config: RingItemConfig) async -> QuotaSnapshot {
        lock.withLock { calls[config.id, default: 0] += 1 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        return QuotaAggregator.demoSnapshot(for: config)
    }
}

/// 纯几何单测无法发现 NSPanel 和 SwiftUI 各自动画引起的中间帧错位。
@main @MainActor
struct PanelMotionChecks {
    private static func backgrounds(in view: NSView) -> [NSView] {
        if view is NSVisualEffectView { return [view] }
        return view.subviews.flatMap { backgrounds(in: $0) }
    }

    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else {
            print("需要可用的 macOS 屏幕")
            exit(2)
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/panel-motion/" + UUID().uuidString)
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        defer { try? FileManager.default.removeItem(at: root) }
        let rings = [ProviderKind.codex, .antigravity, .claude].map { RingItemConfig(id: $0.rawValue, kind: $0) }
        var settings = AppSettings(rings: rings, demoModeEnabled: true)
        settings.ringAppearance.palette = .sunset
        settings.dockScreenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        try store.save(settings)
        let model = AppViewModel(settingsStore: store)
        let controller = EdgePanelController(viewModel: model)
        defer { controller.cleanup() }
        model.onLayoutChanged = { [weak controller] in controller?.rebuildLayout() }
        guard let host = NSApp.windows.compactMap({ $0.contentView?.subviews.first as? NSHostingView<NotchOverlayView> }).first,
              let panel = host.window, !panel.isVisible else {
            print("未找到离屏面板")
            exit(2)
        }

        func frame(_ dt: Double = 0.018) {
            RunLoop.main.run(until: Date().addingTimeInterval(dt))
            host.layoutSubtreeIfNeeded()
        }

        var errors = Set<String>()
        func check(_ ok: Bool, _ message: String) {
            if !ok { errors.insert("\(model.settings.edgePosition.rawValue) \(message)") }
        }

        // 背景和命中框不动时，SwiftUI 仍可能把某个环画到百分比或卡片上。
        // 在三个演示环的右半圈取样，最高点、右端和下半圈必须同时有颜色。
        func checkTopRings() {
            guard model.settings.edgePosition == .top, !model.overlapsNotch else { return }
            guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                check(false, "无法读取离屏圆环")
                return
            }
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / host.bounds.width
            for i in -1...1 {
                let x = host.bounds.midX + CGFloat(i) * model.settings.panel.density.horizontalStep
                var hits = 0
                for angle in stride(from: 15, through: 165, by: 15) {
                    let radians = Double(angle) * .pi / 180
                    let px = Int((x + sin(radians) * 17) * scale)
                    let py = Int((25 - cos(radians) * 17) * scale)
                    // 正常弧段是金色，绕行的高光会使它接近白色。
                    if let color = image.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB),
                       color.redComponent > 0.72 && color.greenComponent > 0.46 {
                        hits += 1
                    }
                }
                check(hits >= 10, "第 \(i + 2) 个环在切换时消失、缩放或偏移")
            }
        }

        // 将玻璃层逐帧换算到屏幕坐标，检查真实位置而非目标布局。
        func checkHover(_ id: String, frames: Int) {
            let horizontal = model.settings.edgePosition.isHorizontal
            let anchor = controller.stripRect
            model.hoveredRingID = id
            var sampled = 0
            var firstCard: CGRect?
            for i in 0..<frames {
                frame()
                let rects = backgrounds(in: host).map { panel.convertToScreen($0.convert($0.bounds, to: nil)) }
                    .sorted { horizontal ? $0.height < $1.height : $0.width < $1.width }
                guard rects.count == 2 else { continue }
                sampled += 1
                if i < 2 || i == frames - 1 { checkTopRings() }
                let strip = rects[0], card = rects[1]
                let safe = panel.frame.insetBy(dx: -1, dy: -1)
                check(safe.contains(strip) && safe.contains(card), "\(id) 内容超出窗口")
                check(screen.frame.insetBy(dx: -1, dy: -1).contains(panel.frame), "\(id) 窗口超出屏幕")
                check(anchor.insetBy(dx: -2, dy: -2).contains(strip), "\(id) 圆环离开悬停区域")
                if let firstCard {
                    check(abs(card.minX - firstCard.minX) < 2 && abs(card.minY - firstCard.minY) < 2,
                          "\(id) 卡片发生跳动")
                } else { firstCard = card }
                if i == 5 { controller.rebuildLayout() }
            }
            check(sampled >= frames - 2, "\(id) 可见帧不足 \(sampled)/\(frames)")
        }

        // 在真实窗口渲染上取样。展开过程中应依次出现细线、中间轮廓、完整圆环。
        func visibleArea() -> Int {
            guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return -1 }
            host.cacheDisplay(in: host.bounds, to: image)
            guard let pixels = image.bitmapData, image.bitsPerPixel == 32 else { return -1 }
            let alpha = image.bitmapFormat.contains(.alphaFirst) ? 0 : 3
            var result = 0
            for y in stride(from: 0, to: image.pixelsHigh, by: 2) {
                let row = pixels + y * image.bytesPerRow
                for x in stride(from: 0, to: image.pixelsWide, by: 2) where row[x * 4 + alpha] > 60 {
                    result += 1
                }
            }
            return result
        }

        frame(0.18)
        for snapshot in model.snapshots {
            for group in snapshot.displayGroups {
                for window in [ForecastPeriod.fiveHour, .weekly] {
                    check(snapshot.forecasts.line(for: window, groupID: group.id) != nil,
                          "\(snapshot.id) 的 \(group.id) 缺少 \(window) 规划")
                }
            }
        }
        model.settings.enableUsagePrediction = false
        model.saveSettings(needsLayoutUpdate: true)
        check(model.snapshots.allSatisfy { $0.forecasts == QuotaForecasts() }, "关闭预测后仍可见")
        model.settings.enableUsagePrediction = true
        model.saveSettings(needsLayoutUpdate: true)
        check(model.snapshots.allSatisfy { $0.forecasts.line(for: .weekly) != nil }, "重新打开预测没有即时生效")
        let area = visibleArea()
        let originalFrame = panel.frame
        check(area > 0 && !model.isExpanded, "提示线不可见")
        controller.activateLine()
        model.hoverRing("antigravity", inside: true)
        check(model.hoveredRingID == nil, "展开首帧过早打开详情")
        model.activateRing("antigravity")
        model.activateRing("antigravity")
        check(model.hoveredRingID == nil, "早期手动关闭失效")
        var opening: [Int] = []
        let startTime = Date()
        repeat {
            frame(0.016)
            opening.append(visibleArea())
            check(panel.frame == originalFrame, "展开时窗口随动画跳动")
        } while Date().timeIntervalSince(startTime) < 0.55
        let full = opening.last ?? 0
        check(full > area * 5 && model.isExpanded && model.hoveredRingID == nil, "提示线展开或手动关闭被延迟悬停覆盖")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let intermediate = Set(opening.filter { $0 > area * 2 && $0 < full * 98 / 100 })
            check(intermediate.count >= 3, "缺少提示线与面板间的连续过渡")
            check(zip(opening, opening.dropFirst()).allSatisfy { $1 >= $0 - full / 30 }, "展开轮廓中途回退")
        }
        checkTopRings()
        controller.collapseImmediately()
        frame(0.11)
        controller.activateLine()
        frame(0.52)
        check(model.isExpanded && visibleArea() == full, "快速折返后未能完整展开")
        controller.collapseImmediately()
        frame(0.42)
        check(abs(visibleArea() - area) <= 2, "收起后与原提示线不同")
        model.settings.idleStyle = .completelyHidden
        controller.rebuildLayout()
        frame(0.05)
        check(visibleArea() == 0, "隐身时仍有内容")
        controller.activateLine()
        check(!model.isExpanded, "隐身状态出现错误的提示线点击目标")
        model.settings.idleStyle = .thinIndicatorBar
        model.settings.panel.motion = .static
        controller.activateLine()
        frame(0.04)
        check(visibleArea() == full, "静态模式仍在播放展开动画")
        model.settings.panel.motion = .flowing
        checkTopRings()
        let loaded = model.snapshots
        model.hoveredRingID = "antigravity"
        model.snapshots = loaded.map { QuotaSnapshot(id: $0.id, config: $0.config, status: .loading) }
        controller.rebuildLayout()
        frame(0.08)
        model.snapshots = loaded
        controller.rebuildLayout()
        for _ in 0..<3 {
            frame()
            checkTopRings()
        }
        model.hoveredRingID = nil
        frame()
        let rect = screen.frame
        let stops: [(EdgePosition, CGPoint)] = [
            (.left, CGPoint(x: rect.minX + 7, y: rect.minY + 0.718 * rect.height)),
            (.bottom, CGPoint(x: rect.midX, y: rect.minY + 4)),
            (.right, CGPoint(x: rect.maxX - 4, y: rect.minY + 0.12 * rect.height)),
            (.top, CGPoint(x: rect.midX, y: rect.maxY - 3))
        ]
        for (edge, point) in stops {
            let original = model.settings.edgePosition
            checkHover("antigravity", frames: 30)
            checkHover("codex", frames: 8)
            checkHover("claude", frames: 8)
            checkHover("antigravity", frames: 12)
            let strip = controller.stripRect
            // 在首尾环偏离中心的位置按下，覆盖横竖方向转换和含小数的落点。
            let start = original.isHorizontal
                ? CGPoint(x: strip.midX + 52 - 12.25, y: strip.midY - 2)
                : CGPoint(x: strip.midX - 4, y: strip.midY + 65 - 13.75)
            check(controller.beginDrag(at: start), "圆环无法开始拖动")
            controller.continueDrag(to: CGPoint(x: start.x + 3, y: start.y))
            check(!model.isDraggingPanel && model.hoveredRingID == "antigravity", "微小抖动误触拖动")
            let middle = CGPoint(x: rect.midX, y: rect.midY)
            controller.continueDrag(to: middle)
            frame()
            check(model.panelDrag == .floating && model.hoveredRingID == nil, "未进入独立悬浮状态")
            check(backgrounds(in: host).count == 1, "浮动时有残留详情")
            if let glass = backgrounds(in: host).first {
                let bounds = glass.convert(glass.bounds, to: host)
                check(host.bounds.insetBy(dx: 6, dy: 6).contains(bounds), "离开屏幕边缘仍带有贴边外框")
                if original.isHorizontal { check(bounds.height <= 70, "仍保留摄像头空白") }
            }
            let lifted = controller.stripRect
            controller.continueDrag(to: CGPoint(x: middle.x + 25, y: middle.y - 20))
            check(abs(controller.stripRect.midX - lifted.midX - 25) < 0.01
                  && abs(controller.stripRect.midY - lifted.midY + 20) < 0.01, "拖动未跟随抓取点")
            controller.continueDrag(to: point)
            frame()
            let moving = controller.stripRect
            let beforeDrop = panel.frame
            controller.rebuildLayout()
            check(model.isDraggingPanel && model.hoveredRingID == nil, "拖动仍显示详情")
            check(model.panelDrag == .preview(edge), "靠边时未预览目标布局")
            if rect.width > 900, rect.height > 750 {
                let slot = original.isHorizontal ? (start.x - strip.midX) / 52 : (strip.midY - start.y) / 65
                let target = edge.isHorizontal ? moving.midX + slot * 52 : moving.midY - slot * 65
                let pointer = edge.isHorizontal ? point.x : point.y
                check(abs(target - pointer) < 1, "换向后抓取点偏移")
            }
            check(model.settings.edgePosition == original && store.load().edgePosition == original, "松手前修改了停靠设置")
            check(rect.insetBy(dx: -1, dy: -1).contains(panel.frame), "松手前窗口越出屏幕")
            check(controller.stripRect == moving, "刷新打断拖动")
            controller.finishGrab(at: point)
            frame()
            check(panel.frame == beforeDrop && controller.stripRect == moving, "预览位置和实际落点不一致")
            check(store.load().edgePosition == edge && !model.isDraggingPanel, "松手位置错误")
            check(!panel.isVisible, "测试不应显示窗口")
        }
        model.settings.dockFraction = nil
        model.settings.topAlignment = .notchLeft
        model.togglePin(id: "antigravity")
        frame()
        let foldedLine = controller.lineHitRect
        check(model.panelSnapshots.map(\.id) == ["antigravity"] && model.panelSlotCount == 2, "固定项折叠顺序错误")
        check(model.otherSnapshots.count == 2 && model.snapshots.count == 3, "折叠丢失监控数据")
        model.toggleOtherRings()
        frame()
        check(controller.lineHitRect == foldedLine, "展开更多后提示线落点错误")
        if let rest = model.restingLine {
            let physicalScale = panel.frame.width / host.bounds.width
            let final = RevealGeometry(edge: .top, length: 56, clearance: 0, progress: 0, restingLine: rest)
                .frame(in: host.bounds)
            check(abs(panel.frame.minX + final.midX * physicalScale - foldedLine.midX) < 1,
                  "展开更多后收拢到错误的横向位置")
        } else { check(false, "缺失折叠锚点") }
        check(model.panelSnapshots.map(\.id) == ["antigravity", "codex", "claude"] && model.panelSlotCount == 4, "更多未展开")
        model.hoverRing("antigravity", inside: true)
        frame()
        model.setRecordingMode(true)
        model.hoverRing("codex", inside: true)
        frame(0.06)
        check(model.hoveredRingID == nil && !model.settings.showsPanelValues && backgrounds(in: host).count == 1,
              "录屏时仍显示敏感读数或详情")
        model.setRecordingMode(false)
        check(model.settings.showsPanelValues, "关闭录屏未恢复原始读数偏好")
        controller.collapseImmediately()
        frame(0.45)
        check(!model.showingAllRings && model.panelSlotCount == 2, "收起后未折叠次要平台")
        check(controller.lineHitRect == foldedLine, "折叠提示线二次跳动")
        controller.activateLine()
        frame(0.52)
        model.togglePin(id: "antigravity")
        for density in RingDensity.allCases {
            model.settings.panel.density = density
            controller.rebuildLayout()
            checkHover("antigravity", frames: 5)
            checkHover("claude", frames: 5)
        }
        model.settings.panel.density = .standard
        model.hoveredRingID = "antigravity"
        frame()
        let beforeChart = panel.frame
        model.showsHourlyTokens = true
        frame(0.05)
        check(beforeChart == panel.frame, "时图改变面板位置")
        model.showsHourlyTokens = false
        let originals = model.snapshots
        let extra = model.addCustomRelayRing()
        check(model.snapshots.prefix(originals.count).elementsEqual(originals), "新增中转站清空已有数据")
        frame(0.08)
        model.removeCustomRelayRing(id: extra)
        check(model.snapshots == originals && model.hoveredRingID == "antigravity", "移除中转站重载原平台")
        let counter = CountingQuotaSource()
        let isolated = SettingsStore(fileURL: root.appendingPathComponent("incremental.json"))
        var config = AppSettings(rings: [ProviderKind.deepseek, .kimi, .grok, .openRouter].map {
            RingItemConfig(id: $0.rawValue, kind: $0, isEnabled: $0 != .openRouter, usageSource: .apiKey)
        })
        config.panel.pinnedIDs = config.rings.prefix(3).map(\.id)
        try isolated.save(config)
        let isolatedVM = AppViewModel(settingsStore: isolated, aggregator: QuotaAggregator(keyProvider: counter))
        for _ in 0..<100 {
            frame(0.02)
            if isolatedVM.panelSnapshots.count == 3 && !isolatedVM.isRefreshing { break }
        }
        let pinned = isolatedVM.panelSnapshots
        let otherID = ProviderKind.openRouter.rawValue
        check(pinned.count == 3 && pinned.allSatisfy { $0.status.isHealthyConnection }, "模拟读数未加载")
        isolatedVM.hoveredRingID = pinned.first?.id
        isolatedVM.toggleRingEnabled(id: otherID, enabled: true)
        check(isolatedVM.panelSnapshots == pinned && isolatedVM.isRefreshingRing(otherID), "增量刷新清空固定项")
        frame(0.03)
        isolatedVM.toggleRingEnabled(id: otherID, enabled: false)
        frame(0.15)
        check(isolatedVM.snapshots == pinned && !isolatedVM.isRefreshing, "取消的任务恢复了已停用项")
        isolatedVM.toggleRingEnabled(id: otherID, enabled: true)
        frame(0.22)
        check(isolatedVM.otherSnapshots.first?.status.isHealthyConnection == true, "新增平台未独立加载")
        check(pinned.allSatisfy { counter.count($0.id) == 1 } && isolatedVM.panelSnapshots == pinned,
              "增删其他平台触发了固定项的查询")
        check(isolatedVM.hoveredRingID == pinned.first?.id, "固定项详情被关闭")
        isolatedVM.triggerRefresh()
        check(isolatedVM.panelSnapshots == pinned, "手动刷新时旧读数消失")
        frame(0.22)
        check(pinned.allSatisfy { counter.count($0.id) == 2 }, "全量刷新未再次获取所有平台")
        for id in ["claude", "codex"] {
            let unaffected = model.snapshots.filter { $0.id != id }
            model.updateRing(id: id, mutate: { $0.sessionMode = .thirdParty }, debouncedRefresh: false)
            frame(0.12)
            model.hoveredRingID = id
            frame(0.08)
            check(model.snapshots.first(where: { $0.id == id })?.apiBalance != nil, "第三方 API 未显示余额")
            model.updateRing(id: id, mutate: { $0.sessionMode = .subscription }, debouncedRefresh: false)
            frame(0.12)
            check(model.snapshots.first(where: { $0.id == id })?.weeklyWindow != nil, "订阅额度未恢复")
            check(model.snapshots.filter { $0.id != id } == unaffected, "切换模式影响其他平台")
        }
        model.hoveredRingID = "antigravity"
        frame()
        model.toggleRingEnabled(id: "antigravity", enabled: false)
        frame(0.15)
        let disabledSize = panel.frame.size
        controller.rebuildLayout()
        check(model.hoveredRingID == nil && panel.frame.size == disabledSize, "停用的圆环仍占据详情窗口")
        if !errors.isEmpty {
            errors.sorted().forEach { print("FAIL", $0) }
            exit(1)
        }
        print("PASS 分时切换、增量查询、后台保留读数、展开与反向收起、隐身、静态、圆环绘制、三档密度、四边拖动、固定折叠、录屏与停用清理")
    }
}
