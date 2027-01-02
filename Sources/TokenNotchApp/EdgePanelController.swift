import AppKit
import SwiftUI
import TokenNotchCore

/// 收起时只接管提示线本身的点击，避免透明的整块面板遮住菜单栏。
@MainActor
private final class IndicatorTarget: NSPanel {
    var onPress: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            onPress?()
        } else {
            super.sendEvent(event)
        }
    }
}

/// 仅跟踪本面板收到的鼠标序列。普通点击和按钮事件仍交给原来的 SwiftUI 手势。
@MainActor
private final class RingPanel: NSPanel {
    var onPointer: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .leftMouseDragged {
            onPointer?(event)
        }
        super.sendEvent(event)
        // 保持 isDraggingPanel 至原始鼠标抬起事件分发完成，以免拖动同时触发点击。
        if event.type == .leftMouseUp { onPointer?(event) }
    }
}

/// 贴边浮窗控制器：单实例 NSHostingView、四边精确留白防裁切、拖拽不误触、菜单栏手动展开驻留
@MainActor
final class EdgePanelController {
    private let viewModel: AppViewModel
    private nonisolated(unsafe) let panel: RingPanel
    private nonisolated(unsafe) let hostingView: NSHostingView<NotchOverlayView>
    private nonisolated(unsafe) var globalMouseMonitor: Any?
    private nonisolated(unsafe) var localMouseMonitor: Any?
    private nonisolated(unsafe) var expandTask: Task<Void, Never>?
    private nonisolated(unsafe) var collapseTask: Task<Void, Never>?
    private nonisolated(unsafe) var revealTask: Task<Void, Never>?
    private nonisolated(unsafe) var alertDismissTask: Task<Void, Never>?
    private nonisolated(unsafe) var indicatorTarget: IndicatorTarget?
    private(set) var lineHitRect: CGRect = .zero
    private nonisolated(unsafe) var screenObserver: NSObjectProtocol?

    private struct Grab {
        let down: CGPoint
        let frame: CGRect
        let strip: CGRect
        let logicalSize: CGSize
        let edge: EdgePosition
        let slot: CGFloat
    }
    private var grab: Grab?
    private(set) var stripRect: CGRect = .zero
    private var triggerRect: CGRect = .zero
    private var expandedHitRect: CGRect = .zero
    /// 从菜单栏手动点“展开”时，等鼠标先进入面板一次再启用自动收起，防止立刻关掉
    private var pinnedUntilHovered: Bool = false

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel

        let panel = RingPanel(
            contentRect: CGRect(x: 0, y: 0, width: 380, height: 190),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        self.panel = panel

        // 只创建一次 NSHostingView，后续仅更新 frame 和 viewModel 属性，保证动画与 hover 零中断
        let host = NSHostingView(rootView: NotchOverlayView(viewModel: viewModel))
        host.sizingOptions = []
        let content = NSView(frame: panel.contentLayoutRect)
        content.addSubview(host)
        panel.contentView = content
        self.hostingView = host
        panel.onPointer = { [weak self] in self?.trackPointer($0) }

        rebuildLayout()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.cancelGrab()
                self?.rebuildLayout()
            }
        }
    }

    deinit {
        expandTask?.cancel()
        collapseTask?.cancel()
        revealTask?.cancel()
        alertDismissTask?.cancel()
        if Thread.isMainThread {
            if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
            if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
            if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
            if let target = indicatorTarget {
                MainActor.assumeIsolated { target.orderOut(nil) }
            }
        } else {
            final class CleanupBox: @unchecked Sendable {
                let globalMonitor: Any?
                let localMonitor: Any?
                let observer: NSObjectProtocol?
                let target: IndicatorTarget?
                let panel: RingPanel
                let hostingView: NSHostingView<NotchOverlayView>
                init(globalMonitor: Any?, localMonitor: Any?, observer: NSObjectProtocol?,
                     target: IndicatorTarget?, panel: RingPanel, hostingView: NSHostingView<NotchOverlayView>) {
                    self.globalMonitor = globalMonitor
                    self.localMonitor = localMonitor
                    self.observer = observer
                    self.target = target
                    self.panel = panel
                    self.hostingView = hostingView
                }
            }
            let box = CleanupBox(
                globalMonitor: globalMouseMonitor,
                localMonitor: localMouseMonitor,
                observer: screenObserver,
                target: indicatorTarget,
                panel: panel,
                hostingView: hostingView
            )
            DispatchQueue.main.async {
                if let m = box.globalMonitor { NSEvent.removeMonitor(m) }
                if let m = box.localMonitor { NSEvent.removeMonitor(m) }
                if let o = box.observer { NotificationCenter.default.removeObserver(o) }
                box.target?.orderOut(nil)
                _ = box.panel
                _ = box.hostingView
            }
        }
    }

    func cleanup() {
        cancelGrab()
        panel.onPointer = nil
        cancelPendingTransitions()
        revealTask?.cancel()
        alertDismissTask?.cancel()
        alertDismissTask = nil
        indicatorTarget?.orderOut(nil)
        indicatorTarget = nil
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    func show() {
        if globalMouseMonitor == nil && localMouseMonitor == nil { installMouseMonitors() }
        rebuildLayout()
        panel.orderFrontRegardless()
        updateIndicatorTarget()
    }

    func toggleManualExpand() {
        cancelPendingTransitions()
        alertDismissTask?.cancel()
        alertDismissTask = nil
        if viewModel.isExpanded {
            pinnedUntilHovered = false
            setExpanded(false)
        } else {
            pinnedUntilHovered = true
            setExpanded(true)
        }
    }

    func collapseImmediately() {
        cancelPendingTransitions()
        alertDismissTask?.cancel()
        alertDismissTask = nil
        pinnedUntilHovered = false
        setExpanded(false)
    }

    /// 用量超额/透支或低于警戒线时主动弹出面板、展开对应圆环详情卡，并播放系统提示音；5.5 秒后若鼠标未停留在面板上自动收回。
    func presentAlert(for ringID: String) {
        guard !viewModel.settings.panel.recordingMode else { return }
        playAlertSound(viewModel.settings.alertSound)
        cancelPendingTransitions()
        alertDismissTask?.cancel()
        alertDismissTask = nil
        if viewModel.otherSnapshots.contains(where: { $0.id == ringID }) {
            viewModel.unfoldAllRingsForAlert()
        }
        pinnedUntilHovered = true
        let wasExpanded = viewModel.isExpanded
        if !wasExpanded {
            setExpanded(true)
        }
        let openDelay: UInt64 = wasExpanded ? 0 : 320_000_000
        alertDismissTask = Task { @MainActor [weak self] in
            if openDelay > 0 {
                try? await Task.sleep(nanoseconds: openDelay)
            }
            guard let self, !Task.isCancelled, self.viewModel.isExpanded else { return }
            self.viewModel.cancelDeferredHover()
            if self.viewModel.panelSnapshots.contains(where: { $0.id == ringID }) {
                self.viewModel.hoveredRingID = ringID
            }
            try? await Task.sleep(nanoseconds: 5_500_000_000)
            guard !Task.isCancelled, self.viewModel.isExpanded else { return }
            let loc = NSEvent.mouseLocation
            if !self.expandedHitRect.contains(loc) && !self.isTrigger(loc) {
                self.pinnedUntilHovered = false
                self.setExpanded(false)
            }
            self.alertDismissTask = nil
        }
    }

    private func playAlertSound(_ sound: AlertSound) {
        guard sound != .silent else { return }
        if let effect = NSSound(named: NSSound.Name(sound.rawValue)) {
            effect.play()
        } else {
            NSSound.beep()
        }
    }

    func rebuildLayout() {
        // 拖动期间原点只受指针控制，后台刷新与悬停事件不得把面板拉回旧位置。
        guard grab == nil, let screen = targetScreen() else { return }
        let edge = viewModel.settings.edgePosition
        let layout = dockedLayout(on: screen, edge: edge, fraction: viewModel.settings.dockFraction)
        applyDockedLayout(layout, on: screen, edge: edge)
    }

    private func dockedLayout(on screen: NSScreen, edge: EdgePosition, fraction: Double?,
                              grabbedSlot: CGFloat = 0, folded: Bool = false) -> PanelDocking {
        let settings = viewModel.settings
        let notch = cameraCutout(on: screen)
        var detailHeight: CGFloat = 0
        var tallest: CGFloat = 0
        let pins = settings.pinnedRingIDs
        for snapshot in viewModel.panelSnapshots where !settings.panel.recordingMode {
            if folded && !pins.isEmpty && !pins.contains(snapshot.id) { continue }
            let height = estimatedDetailCardHeight(for: snapshot)
            tallest = max(tallest, height)
            if !folded && snapshot.id == viewModel.hoveredRingID { detailHeight = height }
        }
        return PanelDocking.layout(screen: screen.frame, edge: edge,
                                   fraction: fraction, alignment: settings.topAlignment,
                                   notch: notch, ringCount: folded ? viewModel.foldedSlotCount : viewModel.panelSlotCount,
                                   showsValues: settings.showsPanelValues,
                                   detailHeight: detailHeight, tallestDetailHeight: tallest,
                                   grabbedSlot: grabbedSlot, density: settings.panel.density)
    }

    private func applyDockedLayout(_ layout: PanelDocking, on screen: NSScreen, edge: EdgePosition) {
        let notch = cameraCutout(on: screen)
        let scale = layout.frame.width / layout.logicalSize.width
        let clearance = (notch?.height ?? 0) / scale
        let axis = edge.isHorizontal ? layout.logicalSize.width : layout.logicalSize.height
        if viewModel.topNotchClearance != clearance { viewModel.topNotchClearance = clearance }
        if viewModel.hasHardwareNotch != (notch != nil) { viewModel.hasHardwareNotch = notch != nil }
        if viewModel.overlapsNotch != layout.overlapsNotch { viewModel.overlapsNotch = layout.overlapsNotch }
        if viewModel.panelAxisLength != axis { viewModel.panelAxisLength = axis }
        stripRect = layout.strip
        triggerRect = layout.trigger
        expandedHitRect = layout.frame.insetBy(dx: -12, dy: -12)
        setPanelFrame(layout.frame, logicalSize: layout.logicalSize)
        // NSPanel 可能取整窗口原点。用实际中心校准侧边圆环，避免开关详情时跳一像素。
        let offset = edge.isHorizontal ? 0 : (panel.frame.midY - layout.strip.midY) / scale
        if viewModel.ringStripOffset != offset { viewModel.ringStripOffset = offset }
        panel.ignoresMouseEvents = !viewModel.isExpanded
        let willFold = viewModel.showingAllRings && !viewModel.otherSnapshots.isEmpty
        let resting = willFold ? dockedLayout(on: screen, edge: edge, fraction: layout.dockFraction, folded: true) : layout
        let strip = resting.strip
        let lineScale = resting.frame.width / resting.logicalSize.width
        let half = CGFloat(viewModel.settings.panel.indicatorLength) * lineScale / 2
        let inset = resting.overlapsNotch ? (notch?.height ?? 0) : 0
        let hitWidth = max(6, 7 * lineScale)
        let shift = edge.isHorizontal ? strip.midX - layout.strip.midX : layout.strip.midY - strip.midY
        let line = willFold ? RestingLine(offset: shift / scale, clearance: inset / scale, scale: lineScale / scale) : nil
        if viewModel.restingLine != line { viewModel.restingLine = line }
        if edge.isHorizontal {
            let y = edge == .top ? strip.maxY - inset - hitWidth : strip.minY
            lineHitRect = CGRect(x: strip.midX - half, y: y, width: 2 * half, height: hitWidth)
        } else {
            let x = edge == .left ? strip.minX : strip.maxX - hitWidth
            lineHitRect = CGRect(x: x, y: strip.midY - half, width: hitWidth, height: 2 * half)
        }
        updateIndicatorTarget()
    }

    private func updateIndicatorTarget() {
        guard panel.isVisible, !viewModel.isExpanded,
              viewModel.settings.idleStyle == .thinIndicatorBar, !lineHitRect.isEmpty else {
            if indicatorTarget?.isVisible == true { indicatorTarget?.orderOut(nil) }
            return
        }
        if indicatorTarget == nil {
            let target = IndicatorTarget(contentRect: lineHitRect, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
            target.isOpaque = false
            target.backgroundColor = NSColor.black.withAlphaComponent(0.004)
            target.hasShadow = false
            target.hidesOnDeactivate = false
            target.isReleasedWhenClosed = false
            target.level = panel.level
            target.collectionBehavior = panel.collectionBehavior
            target.acceptsMouseMovedEvents = true
            target.onPress = { [weak self] in self?.activateLine() }
            indicatorTarget = target
        }
        if indicatorTarget?.frame != lineHitRect.integral {
            indicatorTarget?.setFrame(lineHitRect.integral, display: false, animate: false)
        }
        if indicatorTarget?.isVisible != true { indicatorTarget?.orderFrontRegardless() }
    }

    func activateLine() {
        guard !viewModel.isExpanded, viewModel.settings.idleStyle == .thinIndicatorBar else { return }
        cancelPendingTransitions()
        setExpanded(true)
    }

    private func setPanelFrame(_ frame: CGRect, logicalSize: CGSize) {
        // AppKit 同时改尺寸和只移动原点时，可能分别向下取整和四舍五入。
        // 先对齐同一个落点，预览与松手才不会相差一点。
        let origin = CGPoint(x: frame.minX.rounded(), y: frame.minY.rounded())
        if panel.frame.size != frame.size {
            panel.setFrame(CGRect(origin: origin, size: frame.size), display: false, animate: false)
        } else if panel.frame.origin != origin {
            panel.setFrameOrigin(origin)
        }
        let bounds = CGRect(origin: .zero, size: logicalSize)
        if panel.contentView?.bounds != bounds { panel.contentView?.bounds = bounds }
        if hostingView.frame != bounds { hostingView.frame = bounds }
    }

    private func cameraCutout(on screen: NSScreen) -> CGRect? {
        let height = screen.safeAreaInsets.top
        guard height > 0 else { return nil }
        let start = screen.auxiliaryTopLeftArea?.maxX ?? screen.frame.minX
        let end = screen.auxiliaryTopRightArea?.minX ?? screen.frame.maxX
        return CGRect(x: start, y: screen.frame.maxY - height, width: end - start, height: height)
    }

    private func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func trackPointer(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            beginDrag(at: panel.convertPoint(toScreen: event.locationInWindow))
        case .leftMouseDragged:
            continueDrag(to: NSEvent.mouseLocation)
        case .leftMouseUp:
            finishGrab(at: NSEvent.mouseLocation)
        default: break
        }
    }

    /// 下列三个动作只接收屏幕全局坐标，不依赖事件来源或面板是否已经显示。
    @discardableResult
    func beginDrag(at point: CGPoint) -> Bool {
        viewModel.cancelDeferredHover()
        guard grab == nil, !viewModel.settings.lockPosition, viewModel.isExpanded,
              stripRect.contains(point) else { return false }
        cancelPendingTransitions()
        let settings = viewModel.settings
        let scale = panel.frame.width / max(1, hostingView.frame.width)
        let lifted = PanelDocking.floatingStrip(
            from: stripRect, edge: settings.edgePosition, scale: scale,
            clearance: viewModel.overlapsNotch ? viewModel.topNotchClearance : 0,
            ringCount: viewModel.panelSlotCount, showsValues: settings.showsPanelValues,
            density: settings.panel.density
        )
        let slot = PanelDocking.grabSlot(at: point, strip: stripRect, edge: settings.edgePosition,
                                         scale: scale, showsValues: settings.showsPanelValues,
                                         density: settings.panel.density)
        grab = Grab(down: point, frame: lifted.frame, strip: lifted.strip,
                    logicalSize: lifted.logicalSize, edge: settings.edgePosition, slot: slot)
        return true
    }

    /// 拖动预览与松手共用落点计算。横竖切换时，将抓住的圆环沿新边对准指针。
    private func destination(_ grab: Grab, at point: CGPoint, screen: NSScreen, releasing: Bool)
        -> (edge: EdgePosition, layout: PanelDocking)? {
        let preview = PanelDocking.previewEdge(at: point, in: screen.frame, previous: viewModel.panelDrag.edge, source: grab.edge)
        guard releasing || preview != nil else { return nil }
        let edge = preview ?? PanelDocking.nearestEdge(to: point, in: screen.frame, preferring: grab.edge)
        let fraction = PanelDocking.fraction(for: point, edge: edge, in: screen.frame)
        return (edge, dockedLayout(on: screen, edge: edge, fraction: fraction, grabbedSlot: grab.slot))
    }

    func continueDrag(to point: CGPoint) {
        guard let grab else { return }
        let screens = NSScreen.screens
        guard let index = PanelDocking.screenIndex(for: point, in: screens.map(\.frame)) else { return }
        let screen = screens[index]
        if !viewModel.isDraggingPanel {
            guard PanelDocking.shouldBeginDrag(from: grab.down, to: point) else { return }
            pinnedUntilHovered = false
            viewModel.hoveredRingID = nil
        }
        if let dock = destination(grab, at: point, screen: screen, releasing: false) {
            if viewModel.panelDrag != .preview(dock.edge) { viewModel.panelDrag = .preview(dock.edge) }
            applyDockedLayout(dock.layout, on: screen, edge: dock.edge)
        } else {
            if viewModel.panelDrag != .floating { viewModel.panelDrag = .floating }
            let preview = PanelDocking.dragPreview(frame: grab.frame, strip: grab.strip, down: grab.down,
                                                   to: point, in: screen.frame)
            setPanelFrame(preview.frame, logicalSize: grab.logicalSize)
            stripRect = preview.strip
        }
    }

    func finishGrab(at point: CGPoint) {
        guard let grab else { return }
        self.grab = nil
        let moved = viewModel.isDraggingPanel
        let screens = NSScreen.screens
        if moved, !viewModel.settings.lockPosition,
           let index = PanelDocking.screenIndex(for: point, in: screens.map(\.frame)),
           let dock = destination(grab, at: point, screen: screens[index], releasing: true) {
            let screen = screens[index]
            var settings = viewModel.settings
            settings.edgePosition = dock.edge
            settings.dockFraction = dock.layout.dockFraction
            settings.dockScreenID = displayID(screen)
            viewModel.settings = settings
            viewModel.saveSettings(needsLayoutUpdate: true)
        } else {
            // 点击可能已经切换详情卡，补上按下期间延迟的重排。
            rebuildLayout()
        }
        if moved { viewModel.panelDrag = .idle }
        if panel.isVisible { handleMouseLocation(point) }
    }

    private func cancelGrab() {
        grab = nil
        if viewModel.isDraggingPanel { viewModel.panelDrag = .idle }
    }

    private func estimatedDetailCardHeight(for snap: QuotaSnapshot) -> CGFloat {
        let tokenChartExtra: CGFloat = (snap.weeklyTokens != nil) ? 128 : 0
        guard snap.status.isHealthyConnection else {
            let message: String
            switch snap.status {
            case .disconnected(let reason):
                if snap.config.kind.supportsSessionMode && snap.config.sessionMode == .automatic {
                    message = "近 7 天暂无本机会话用量。使用后会自动更新。"
                } else {
                    message = reason
                }
            case .error(let reason):
                message = reason
            case .loading:
                return 134 + tokenChartExtra
            case .connected:
                message = ""
            }
            let lines = max(2, Int(ceil(Double(message.count) / 20.0)))
            return 124 + CGFloat(lines) * 15 + tokenChartExtra
        }
        if snap.isLocalUsage { return (snap.dailyRemaining == nil ? 122 : 156) + tokenChartExtra }
        if snap.apiBalance != nil {
            let hasForecast = viewModel.settings.enableUsagePrediction && snap.forecasts.line(for: .balance) != nil
            return 174 + tokenChartExtra + (hasForecast ? 24 : 0)
        }
        let groups = snap.displayGroups
        let rowHeight: CGFloat = 52
        var total: CGFloat = 74 + tokenChartExtra
        for g in groups {
            if !g.title.isEmpty { total += 20 }
            let rows = [g.fiveHourWindow, g.weeklyWindow, g.monthlyWindow].compactMap { $0 }.count
            total += CGFloat(max(rows, 1)) * rowHeight + 22
            if viewModel.settings.enableUsagePrediction {
                for period in [ForecastPeriod.fiveHour, .weekly, .monthly] {
                    if snap.forecasts.line(for: period, groupID: g.id) != nil { total += 18 }
                }
            }
        }
        return total
    }

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        if let preferred = viewModel.settings.dockScreenID,
           let match = screens.first(where: { displayID($0) == preferred }) { return match }
        // 优先带硬件刘海的内置屏，其次固定主显示器（origin == .zero），避免多屏切换焦点时乱跳
        if let notched = screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return screens.first(where: { $0.frame.origin == .zero }) ?? screens.first
    }

    private func installMouseMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleMouseLocation(NSEvent.mouseLocation)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleMouseLocation(NSEvent.mouseLocation)
                }
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleMouseLocation(NSEvent.mouseLocation)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleMouseLocation(NSEvent.mouseLocation)
                }
            }
            return event
        }
    }

    private func isTrigger(_ point: NSPoint) -> Bool {
        point.x >= triggerRect.minX && point.x <= triggerRect.maxX
            && point.y >= triggerRect.minY && point.y <= triggerRect.maxY
    }

    private func handleMouseLocation(_ point: NSPoint) {
        if grab != nil {
            // 在切换桌面等情况下系统可能接管抬起事件，指针恢复移动后退出跟踪。
            if NSEvent.pressedMouseButtons & 1 == 0 { finishGrab(at: point) }
            return
        }
        // 正在拖拽窗口/标签页时不触发自动展开，避免抢占鼠标
        if !viewModel.isExpanded {
            guard NSEvent.pressedMouseButtons == 0 else {
                expandTask?.cancel()
                expandTask = nil
                return
            }
            if viewModel.settings.idleStyle == .thinIndicatorBar && lineHitRect.contains(point) {
                activateLine()
            } else if isTrigger(point) {
                scheduleExpand()
            } else {
                expandTask?.cancel()
                expandTask = nil
            }
        } else {
            let inside = expandedHitRect.contains(point) || isTrigger(point)
            if inside {
                pinnedUntilHovered = false
                alertDismissTask?.cancel()
                alertDismissTask = nil
                collapseTask?.cancel()
                collapseTask = nil
            } else if !pinnedUntilHovered {
                scheduleCollapse()
            }
        }
    }

    private func scheduleExpand() {
        guard expandTask == nil else { return }
        collapseTask?.cancel()
        collapseTask = nil

        expandTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard let self, !Task.isCancelled else { return }
            self.expandTask = nil
            if NSEvent.pressedMouseButtons == 0 && self.isTrigger(NSEvent.mouseLocation) {
                self.setExpanded(true)
            }
        }
    }

    private func scheduleCollapse() {
        guard collapseTask == nil else { return }
        collapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 270_000_000)
            guard let self, !Task.isCancelled else { return }
            self.collapseTask = nil
            let loc = NSEvent.mouseLocation
            if !self.expandedHitRect.contains(loc) && !self.isTrigger(loc) {
                self.setExpanded(false)
            }
        }
    }

    private func cancelPendingTransitions() {
        expandTask?.cancel()
        expandTask = nil
        collapseTask?.cancel()
        collapseTask = nil
    }

    private func setExpanded(_ expanded: Bool) {
        guard viewModel.isExpanded != expanded else { return }
        if grab != nil {
            cancelGrab()
            rebuildLayout()
        }
        revealTask?.cancel()
        let motion = viewModel.settings.panel.motion.effective(
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        let duration = motion.duration(opening: expanded)
        viewModel.isExpanded = expanded
        viewModel.deferRingHover(expanded && duration > 0)
        if !expanded {
            viewModel.hoveredRingID = nil
        }
        panel.ignoresMouseEvents = !expanded
        updateIndicatorTarget()
        // 让外壳先铺开再显示悬停详情。反向切换时取消上一次收尾任务。
        if duration == 0 {
            if !expanded { viewModel.foldOtherRings() }
        } else {
            let delay = expanded ? duration * 0.72 : duration + 0.04
            revealTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self, self.viewModel.isExpanded == expanded else { return }
                if expanded { self.viewModel.deferRingHover(false) }
                else { self.viewModel.foldOtherRings() }
                self.revealTask = nil
            }
        }
    }
}
