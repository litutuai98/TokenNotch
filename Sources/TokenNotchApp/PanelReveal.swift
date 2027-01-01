import SwiftUI
import TokenNotchCore

extension PanelMotion {
    func effective(reduceMotion: Bool) -> PanelMotion {
        reduceMotion && self == .flowing ? .reduced : self
    }

    func duration(opening: Bool) -> TimeInterval {
        switch self {
        case .flowing: return opening ? 0.42 : 0.28
        case .reduced: return 0.13
        case .static: return 0
        }
    }

    func transition(opening: Bool) -> Animation? {
        let seconds = duration(opening: opening)
        switch self {
        case .static: return nil
        case .reduced: return .easeInOut(duration: seconds)
        case .flowing:
            // 先沿屏幕边缘铺开，再柔和减速。反向时沿当前轮廓收拢，不越过目标位置。
            return opening ? .timingCurve(0.23, 0.62, 0.24, 1, duration: seconds)
                           : .timingCurve(0.38, 0.04, 0.34, 1, duration: seconds)
        }
    }
}

/// 「更多」展开后面板可能变宽或跨过摄像头，提前把折叠后的位置换算为当前视图坐标。
struct RestingLine: Equatable {
    let offset: CGFloat
    let clearance: CGFloat
    let scale: CGFloat
}

/// 坐标以 SwiftUI 左上角为原点。只有外壳和透明度变化，命中区域和环心不参与插值。
struct RevealGeometry {
    static let thickness: CGFloat = 2.5
    static let edgeInset: CGFloat = 2

    let edge: EdgePosition
    let length: CGFloat
    let clearance: CGFloat
    let progress: CGFloat
    var restingLine: RestingLine? = nil

    private var p: CGFloat { min(1, max(0, progress)) }

    func frame(in bounds: CGRect) -> CGRect {
        let horizontal = edge.isHorizontal
        let span = horizontal ? bounds.width : bounds.height
        let depth = horizontal ? bounds.height : bounds.width
        let scale = restingLine?.scale ?? 1
        let shift = (restingLine?.offset ?? 0) * (1 - p)
        let gap = Self.edgeInset * scale + (edge == .top ? (restingLine?.clearance ?? clearance) : 0)
        let near = gap * (1 - p)
        let start = gap + Self.thickness * scale
        let far = start + (depth - start) * p * (0.53 + 0.47 * p)
        let size = length * scale + (span - length * scale) * p
        switch edge {
        case .top, .bottom:
            return CGRect(x: bounds.midX + shift - size / 2,
                          y: edge == .top ? bounds.minY + near : bounds.maxY - far,
                          width: size, height: far - near)
        case .left, .right:
            return CGRect(x: edge == .left ? bounds.minX + near : bounds.maxX - far,
                          y: bounds.midY + shift - size / 2, width: far - near, height: size)
        }
    }

    static func fade(_ x: CGFloat, from: CGFloat, to: CGFloat) -> Double {
        let t = min(1, max(0, (x - from) / (to - from)))
        return Double(t * t * (3 - 2 * t))
    }
}

/// 同一条轮廓从胶囊变为贴边圆角，四条边共用沿边和向内两根坐标轴。
struct RevealingNotch: Shape {
    let geometry: RevealGeometry

    func path(in rect: CGRect) -> Path {
        let bounds = geometry.frame(in: rect)
        let edge = geometry.edge
        let span = edge.isHorizontal ? bounds.width : bounds.height
        let depth = edge.isHorizontal ? bounds.height : bounds.width
        guard span > 0, depth > 0 else { return Path() }
        let p = min(1, max(0, geometry.progress))
        let cap = min(depth, span) / 2
        let ear = min(13, min(span, depth) * 0.34)
        let radius = min(24, min(bounds.width - ear * 2.2, bounds.height) * 0.52)

        func point(_ along: CGFloat, _ inward: CGFloat) -> CGPoint {
            switch edge {
            case .top: return CGPoint(x: bounds.minX + along, y: bounds.minY + inward)
            case .bottom: return CGPoint(x: bounds.minX + along, y: bounds.maxY - inward)
            case .left: return CGPoint(x: bounds.minX + inward, y: bounds.minY + along)
            case .right: return CGPoint(x: bounds.maxX - inward, y: bounds.minY + along)
            }
        }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        let a = mix(cap, 0)
        let b = mix(cap * 0.448, ear * 0.72)
        let c = mix(0, ear)
        let d = mix(cap * 0.448, ear + radius * 0.38)
        let e = mix(cap, ear + radius)
        let y1 = mix(depth * 0.224, depth * 0.16)
        let y2 = mix(depth * 0.50, depth * 0.52)
        let y3 = mix(depth * 0.776, depth * 0.90)

        var path = Path()
        path.move(to: point(a, 0))
        path.addLine(to: point(span - a, 0))
        path.addCurve(to: point(span - c, y2), control1: point(span - b, 0), control2: point(span - c, y1))
        path.addCurve(to: point(span - e, depth), control1: point(span - c, y3), control2: point(span - d, depth))
        path.addLine(to: point(e, depth))
        path.addCurve(to: point(c, y2), control1: point(d, depth), control2: point(c, y3))
        path.addCurve(to: point(a, 0), control1: point(c, y1), control2: point(b, 0))
        path.closeSubpath()
        return path
    }
}

/// 进度只驱动这层修饰器。详情卡增减、读数刷新或更换高亮不启动展开动画。
private struct ReadoutOpacityKey: EnvironmentKey {
    static let defaultValue = 1.0
}

extension EnvironmentValues {
    fileprivate var readoutOpacity: Double {
        get { self[ReadoutOpacityKey.self] }
        set { self[ReadoutOpacityKey.self] = newValue }
    }
}

struct RevealReadout: ViewModifier {
    @Environment(\.readoutOpacity) private var opacity
    func body(content: Content) -> some View { content.opacity(opacity) }
}

private struct StripReveal: AnimatableModifier {
    var progress: CGFloat
    let edge: EdgePosition
    let clearance: CGFloat
    let style: SurfaceStyle
    let preferences: PanelPreferences
    let showLine: Bool
    let tint: Color
    let accent: Color
    let motion: PanelMotion
    let restingLine: RestingLine?

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let grow = motion == .flowing
        let base = RevealGeometry(edge: edge,
                                  length: showLine ? CGFloat(preferences.indicatorLength) : 8,
                                  clearance: clearance, progress: grow ? p : 1, restingLine: restingLine)
        let shell = RevealingNotch(geometry: base)
        let line = RevealingNotch(geometry: RevealGeometry(edge: edge, length: base.length,
                                                          clearance: clearance, progress: grow ? p : 0,
                                                          restingLine: restingLine))
        let ink = grow ? RevealGeometry.fade(p, from: 0.49, to: 0.94) : Double(p)
        let glass = grow ? RevealGeometry.fade(p, from: 0, to: 0.35) : Double(p)
        let lineAlpha = (grow ? 1 - RevealGeometry.fade(p, from: 0, to: 0.31) : 1 - Double(p))
            * Double(preferences.indicatorBrightness) / 100

        content
            // 等底边越过整行文字后再淡入，收起时先隐藏，避免切到一半的百分比。
            .environment(\.readoutOpacity, grow ? RevealGeometry.fade(p, from: 0.935, to: 1) : 1)
            .opacity(ink)
            .clipShape(shell)
            .background {
                SoftLiquidGlassBackground(shape: shell, style: style, accentHint: accent)
                    .opacity(glass)
                    .shadow(color: .black.opacity(0.18 * glass), radius: 6,
                            x: edge == .left ? 3 : (edge == .right ? -3 : 0),
                            y: edge == .top ? 3 : (edge == .bottom ? -3 : 0))
            }
            .overlay {
                if showLine {
                    line.fill(tint)
                        .opacity(lineAlpha)
                        .shadow(color: tint.opacity(0.50 * lineAlpha), radius: 4)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityHidden(p < 0.5)
    }
}

extension View {
    func panelReveal(expanded: Bool, edge: EdgePosition, clearance: CGFloat,
                     settings: AppSettings, accent: Color, tint: Color, reduceMotion: Bool,
                     restingLine: RestingLine? = nil) -> some View {
        let motion = settings.panel.motion.effective(reduceMotion: reduceMotion)
        return self
            .transaction { $0.animation = nil }
            .modifier(StripReveal(progress: expanded ? 1 : 0, edge: edge, clearance: clearance,
                                  style: settings.surfaceStyle, preferences: settings.panel,
                                  showLine: settings.idleStyle == .thinIndicatorBar,
                                  tint: tint, accent: accent, motion: motion, restingLine: restingLine))
            .animation(motion.transition(opening: expanded), value: expanded)
            .allowsHitTesting(expanded)
    }
}
