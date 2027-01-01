import CoreGraphics
import Foundation

/// 停靠位置使用屏幕全局坐标（原点在左下），沿边保存相对位置，适应分辨率变化。
public struct PanelDocking: Equatable, Sendable {
    public let frame: CGRect
    public let strip: CGRect
    public let trigger: CGRect
    public let logicalSize: CGSize
    public let overlapsNotch: Bool
    /// 以整排中心为准的停靠位置。预览和保存时使用同一结果。
    public let dockFraction: Double?
    /// SwiftUI 向下为正。详情卡为避开屏幕边界而移动时，圆环仍留在原来的位置。
    public let ringStripOffset: CGFloat

    /// 卡片在面板范围内跟随悬停的圆环。贴近首尾时由尖角补足剩余的距离。
    public static func detailPlacement(target: CGFloat, panelSpan: CGFloat, cardSpan: CGFloat)
        -> (offset: CGFloat, pointerRatio: CGFloat) {
        guard cardSpan > 0 else { return (0, 0.5) }
        let travel = max(0, (panelSpan - 16 - cardSpan) / 2)
        let offset = min(travel, max(-travel, target))
        let inset = min(0.5, 29 / cardSpan)
        let ratio = min(1 - inset, max(inset, 0.5 + (target - offset) / cardSpan))
        return (offset, ratio)
    }

    public static func shouldBeginDrag(from start: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) > 4
    }

    public static let floatingMargin: CGFloat = 8

    /// 按圆环间距记录抓取位置。切换排列方向或屏幕缩放时仍能对准同一个圆环。
    public static func grabSlot(at point: CGPoint, strip: CGRect, edge: EdgePosition,
                                scale: CGFloat, showsValues: Bool, density: RingDensity = .standard) -> CGFloat {
        let offset = edge.isHorizontal ? point.x - strip.midX : strip.midY - point.y
        return offset / (density.step(on: edge, showsValues: showsValues) * scale)
    }

    /// 让浮起前后的圆环中心重合。贴边的反向圆角和摄像头留白不应跟着指针移动。
    public static func floatingStrip(from source: CGRect, edge: EdgePosition, scale: CGFloat,
                                     clearance: CGFloat, ringCount: Int, showsValues: Bool,
                                     density: RingDensity = .standard)
        -> (frame: CGRect, strip: CGRect, logicalSize: CGSize) {
        let tileHeight: CGFloat = showsValues ? 57 : 42
        let contentSpan = density.span(count: ringCount, on: edge, showsValues: showsValues)
        let size: CGSize
        if ringCount == 0 {
            size = CGSize(width: 180, height: 58)
        } else if edge.isHorizontal {
            size = CGSize(width: contentSpan + 24, height: tileHeight + 12)
        } else {
            size = CGSize(width: 44 + 18, height: contentSpan + 24)
        }

        var center = CGPoint(x: source.midX, y: source.midY)
        switch edge {
        case .top: center.y = source.maxY - (max(4, clearance - 2) + tileHeight / 2) * scale
        case .bottom: center.y = source.minY + (4 + tileHeight / 2) * scale
        case .left: center.x = source.minX + (7 + 22) * scale
        case .right: center.x = source.maxX - (7 + 22) * scale
        }
        let strip = CGRect(x: center.x - size.width * scale / 2, y: center.y - size.height * scale / 2,
                           width: size.width * scale, height: size.height * scale)
        let margin = floatingMargin * scale
        return (strip.insetBy(dx: -margin, dy: -margin), strip,
                CGSize(width: size.width + floatingMargin * 2, height: size.height + floatingMargin * 2))
    }

    /// 使用开始拖动时的尺寸和抓取点，跨到小屏后缩小，移回大屏时不累积缩放误差。
    public static func dragPreview(frame: CGRect, strip: CGRect, down: CGPoint, to point: CGPoint,
                                   in screen: CGRect) -> (frame: CGRect, strip: CGRect) {
        let scale = min(1, screen.width / max(1, frame.width), screen.height / max(1, frame.height))
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let dx = point.x - (down.x - frame.minX) * scale
        let dy = point.y - (down.y - frame.minY) * scale
        let x = max(screen.minX, min(dx, screen.maxX - size.width))
        let y = max(screen.minY, min(dy, screen.maxY - size.height))
        let grip = CGRect(x: x + (strip.minX - frame.minX) * scale, y: y + (strip.minY - frame.minY) * scale,
                          width: strip.width * scale, height: strip.height * scale)
        return (CGRect(origin: CGPoint(x: x, y: y), size: size), grip)
    }

    public static func screenIndex(for point: CGPoint, in screens: [CGRect]) -> Int? {
        if let index = screens.firstIndex(where: { $0.contains(point) }) { return index }
        // 屏幕间存在空隙或指针恰好位于 maxX / maxY 时选最近的显示器。
        func distance(_ rect: CGRect) -> CGFloat {
            let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
            let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
            return hypot(dx, dy)
        }
        return screens.indices.min { distance(screens[$0]) < distance(screens[$1]) }
    }

    private static func distance(_ point: CGPoint, to edge: EdgePosition, in screen: CGRect) -> CGFloat {
        switch edge {
        case .top: return screen.maxY - point.y
        case .bottom: return point.y - screen.minY
        case .left: return point.x - screen.minX
        case .right: return screen.maxX - point.x
        }
    }

    public static func nearestEdge(to point: CGPoint, in screen: CGRect, preferring old: EdgePosition) -> EdgePosition {
        EdgePosition.allCases.reduce(old) {
            distance(point, to: $1, in: screen) < distance(point, to: $0, in: screen) ? $1 : $0
        }
    }

    /// 靠近边缘才展示真实停靠布局。进入与退出阈值分开，避免在四角反复横竖切换。
    public static func previewEdge(at point: CGPoint, in screen: CGRect,
                                   previous: EdgePosition?, source: EdgePosition) -> EdgePosition? {
        let nearest = nearestEdge(to: point, in: screen, preferring: previous ?? source)
        let gap = distance(point, to: nearest, in: screen)
        if let previous {
            let previousGap = distance(point, to: previous, in: screen)
            if previousGap <= 40 && (gap > 24 || previousGap <= gap + 8) { return previous }
        }
        return gap <= 24 ? nearest : nil
    }

    public static func fraction(for point: CGPoint, edge: EdgePosition, in screen: CGRect) -> Double {
        let length = edge.isHorizontal ? screen.width : screen.height
        guard length > 0 else { return 0.5 }
        let offset = edge.isHorizontal ? point.x - screen.minX : point.y - screen.minY
        return min(1, max(0, Double(offset / length)))
    }

    public static func center(for fraction: Double?, edge: EdgePosition, in screen: CGRect, span: CGFloat) -> CGFloat {
        let origin = edge.isHorizontal ? screen.minX : screen.minY
        let length = edge.isHorizontal ? screen.width : screen.height
        let inset = min(length / 2, max(0, span / 2))
        let position = CGFloat(fraction ?? 0.5) * length
        return origin + min(length - inset, max(inset, position))
    }

    /// 窄屏按最高的可用卡片统一计算比例。窗口仍只占当前内容的尺寸，
    /// 切换详情时指针下的圆环不能因缩放改变而跳到邻项。
    public static func layout(
        screen: CGRect, edge: EdgePosition, fraction: Double?, alignment: TopAlignment,
        notch: CGRect?, ringCount: Int, showsValues: Bool, detailHeight: CGFloat,
        tallestDetailHeight: CGFloat = 0, grabbedSlot: CGFloat = 0, density: RingDensity = .standard
    ) -> PanelDocking {
        let contentSpan = density.span(count: ringCount, on: edge, showsValues: showsValues)
        let detail = max(0, detailHeight)
        let tallest = max(detail, tallestDetailHeight)
        let available = CGSize(width: max(1, screen.width - 8), height: max(1, screen.height - 8))
        func centerFraction(scale: CGFloat) -> Double? {
            guard let fraction, grabbedSlot != 0 else { return fraction }
            let distance = grabbedSlot * density.step(on: edge, showsValues: showsValues) * scale
            let delta = edge.isHorizontal ? -distance / max(1, screen.width) : distance / max(1, screen.height)
            return min(1, max(0, fraction + Double(delta)))
        }
        if edge.isHorizontal {
            let isTop = edge == .top
            let stripWidth = max(contentSpan + 52, 168)
            let width = max(stripWidth + 16, detail > 0 ? 244 : 184)
            let stripHeight: CGFloat = showsValues ? 68 : 54
            let height = stripHeight + 8 + (detail > 0 ? detail + 8 : 0)
            let cutout = isTop ? notch : nil
            let clearance = cutout?.height ?? 0
            let maxWidth = max(width, tallest > 0 ? 244 : 0)
            let maxHeight = stripHeight + 8 + (tallest > 0 ? tallest + 8 : 0)
            let scale = min(1, available.width / maxWidth, max(1, available.height - clearance) / maxHeight)
            let physicalWidth = width * scale
            let gripWidth = stripWidth * scale
            // 给 228pt 详情卡和两侧阴影预留位置，悬停前后不横向跳动。
            let span = max(244 * scale, physicalWidth) + 8
            let dockFraction = centerFraction(scale: scale)
            var preferred = dockFraction
            if preferred == nil, let cutout {
                let anchor: CGFloat
                switch alignment {
                case .notchLeft: anchor = cutout.minX - gripWidth / 2 - 4
                case .notchRight: anchor = cutout.maxX + gripWidth / 2 + 4
                case .center: anchor = cutout.midX
                }
                preferred = Double((anchor - screen.minX) / max(1, screen.width))
            }
            var x = center(for: preferred, edge: edge, in: screen, span: span)
            // 保留拖动时选定的中心点。整排变宽时优先在原侧平移，缩短后自动复位。
            // 刻意居中或同侧空间不足时，仍保留摄像头下方的安全距离。
            if let cutout {
                let leftLimit = cutout.minX - gripWidth / 2 - 4
                let rightLimit = cutout.maxX + gripWidth / 2 + 4
                if x <= cutout.minX, leftLimit >= screen.minX + span / 2 {
                    x = min(x, leftLimit)
                } else if x >= cutout.maxX, rightLimit <= screen.maxX - span / 2 {
                    x = max(x, rightLimit)
                }
            }
            let overlap = cutout.map { x + gripWidth / 2 > $0.minX && x - gripWidth / 2 < $0.maxX } ?? false
            let extra = overlap ? clearance : 0
            let physicalHeight = height * scale + extra
            let gripHeight = stripHeight * scale + extra
            let frame = CGRect(x: x - physicalWidth / 2, y: isTop ? screen.maxY - physicalHeight : screen.minY,
                               width: physicalWidth, height: physicalHeight)
            let strip = CGRect(x: x - gripWidth / 2, y: isTop ? screen.maxY - gripHeight : screen.minY,
                               width: gripWidth, height: gripHeight)
            let triggerWidth = min(physicalWidth, max(gripWidth, 180))
            let triggerHeight = min(gripHeight, isTop ? max(14, extra + 8) : 10)
            let trigger = CGRect(x: x - triggerWidth / 2, y: isTop ? screen.maxY - triggerHeight : screen.minY,
                                 width: triggerWidth, height: triggerHeight)
            return Self(frame: frame, strip: strip, trigger: trigger, logicalSize: CGSize(width: width, height: height + extra / scale),
                        overlapsNotch: overlap, dockFraction: dockFraction, ringStripOffset: 0)
        }

        let isLeft = edge == .left
        let stripWidth: CGFloat = ringCount == 0 ? 180 : 72
        let stripHeight = contentSpan + 50
        let width = stripWidth + 8 + (detail > 0 ? 250 : 0)
        let height = max(150, stripHeight + 16, detail + 32)
        let maxWidth = stripWidth + 8 + (tallest > 0 ? 250 : 0)
        let scale = min(1, available.width / maxWidth, available.height / max(height, tallest + 32))
        let panelWidth = width * scale
        let panelHeight = height * scale
        let gripWidth = stripWidth * scale
        let gripHeight = stripHeight * scale
        let stripSpan = max(150, stripHeight + 16) * scale
        let dockFraction = centerFraction(scale: scale)
        let y = center(for: dockFraction, edge: edge, in: screen, span: panelHeight + 8)
        let gripY = center(for: dockFraction, edge: edge, in: screen, span: stripSpan + 8)
        let frame = CGRect(x: isLeft ? screen.minX : screen.maxX - panelWidth, y: y - panelHeight / 2,
                           width: panelWidth, height: panelHeight)
        let strip = CGRect(x: isLeft ? screen.minX : screen.maxX - gripWidth, y: gripY - gripHeight / 2,
                           width: gripWidth, height: gripHeight)
        let triggerHeight = min(stripSpan, max(gripHeight * 0.9, 140))
        let triggerWidth = min(10, gripWidth)
        let trigger = CGRect(x: isLeft ? screen.minX : screen.maxX - triggerWidth,
                             y: gripY - triggerHeight / 2, width: triggerWidth, height: triggerHeight)
        return Self(frame: frame, strip: strip, trigger: trigger, logicalSize: CGSize(width: width, height: height),
                    overlapsNotch: false, dockFraction: dockFraction, ringStripOffset: (y - gripY) / scale)
    }
}
