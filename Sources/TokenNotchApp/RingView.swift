import SwiftUI
import TokenNotchCore

/// 配色只决定正常状态；告警色始终依据真实剩余量，避免反转用量后误报。
struct RingInk {
    let start: Color
    let end: Color

    init(_ first: UInt32, _ second: UInt32) {
        func color(_ rgb: UInt32) -> Color {
            Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
        }
        start = color(first)
        end = color(second)
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let warning = RingInk(0xFF8188, 0xFF3654)
}

extension RingPalette {
    var outer: RingInk {
        switch self {
        case .lagoon: return RingInk(0x2EEBA8, 0x38C7F5)
        case .iris:   return RingInk(0xC3A4FF, 0x9170FF)
        case .sunset: return RingInk(0xFFDF78, 0xFFA44D)
        case .silver: return RingInk(0xFAFCFF, 0xC9D3E3)
        }
    }

    var inner: RingInk {
        switch self {
        case .lagoon: return RingInk(0x52C2FF, 0x8A8AFF)
        case .iris:   return RingInk(0xFFABD9, 0xE574CF)
        case .sunset: return RingInk(0xAEBDFF, 0x8584EF)
        case .silver: return RingInk(0x9FB8D4, 0x718CB5)
        }
    }

    func name(_ language: AppLanguage) -> String {
        switch self {
        case .lagoon: return L10n.t("海风", "Lagoon", lang: language)
        case .iris:   return L10n.t("鸢尾", "Iris", lang: language)
        case .sunset: return L10n.t("落日", "Sunset", lang: language)
        case .silver: return L10n.t("月银", "Silver", lang: language)
        }
    }
}

extension RingAppearance {
    func ink(for remaining: Double, inner: Bool = false) -> RingInk {
        if isLow(remaining) { return .warning }
        return inner ? palette.inner : palette.outer
    }

    func indicator(for remaining: Double?) -> Color {
        guard let remaining else { return Color.white.opacity(0.35) }
        return ink(for: remaining).start
    }
}

extension IndicatorColor {
    func tint(automatic: Color) -> Color {
        switch self {
        case .automatic: return automatic
        case .mint: return Color(red: 0.20, green: 0.92, blue: 0.71)
        case .sky: return Color(red: 0.35, green: 0.78, blue: 1.00)
        case .violet: return Color(red: 0.74, green: 0.63, blue: 1.00)
        case .amber: return Color(red: 1.00, green: 0.75, blue: 0.32)
        case .white: return .white
        }
    }
}

private struct PanelPreferencesKey: EnvironmentKey {
    static let defaultValue = PanelPreferences()
}

private struct RingAppearanceKey: EnvironmentKey {
    static let defaultValue = RingAppearance()
}

extension EnvironmentValues {
    var panelPreferences: PanelPreferences {
        get { self[PanelPreferencesKey.self] }
        set { self[PanelPreferencesKey.self] = newValue }
    }

    var ringAppearance: RingAppearance {
        get { self[RingAppearanceKey.self] }
        set { self[RingAppearanceKey.self] = newValue }
    }
}

/// 进度和图标直接绘制在固定位置。悬停只改变局部亮度和高光。
struct ConcentricRingGauge: View {
    @Environment(\.ringAppearance) private var appearance
    @Environment(\.panelPreferences) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let spec: RingVisualSpec
    let kind: ProviderKind
    let size: CGFloat
    var isActive: Bool = false

    private var outerLineWidth: CGFloat { max(2.8, size * 0.098) }
    private var innerLineWidth: CGFloat { max(2.2, size * 0.075) }
    private var innerDiameter: CGFloat { size - outerLineWidth * 2 - 3.4 }

    var representsBalance = false
    private var display: QuotaDisplay { representsBalance ? .remaining : appearance.displayMode(for: kind) }

    private var effectiveOuter: CGFloat {
        CGFloat(display.fraction(spec.outerFraction))
    }

    private var effectiveInner: CGFloat {
        CGFloat(display.fraction(spec.innerFraction ?? 0))
    }

    @ViewBuilder private var highlight: some View {
        if isActive && preferences.motion == .flowing && !reduceMotion && effectiveOuter > 0.15 {
            Circle()
                .trim(from: 0, to: 0.15)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.0), Color.white.opacity(0.88)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: outerLineWidth * 0.72, lineCap: .round)
                )
                .modifier(RingOrbit())
                .frame(width: size, height: size)
        }
    }

    var body: some View {
        let outerInk = appearance.ink(for: spec.outerFraction)
        let innerInk = appearance.ink(for: spec.innerFraction ?? 1, inner: true)
        let outerTint = outerInk.start
        let innerTint = innerInk.start
        let outerTrack: Color = appearance.isLow(spec.outerFraction)
            ? outerTint.opacity(0.42) : Color.white.opacity(isActive ? 0.20 : 0.14)
        let innerTrack: Color = appearance.isLow(spec.innerFraction ?? 1)
            ? innerTint.opacity(0.42) : Color.white.opacity(isActive ? 0.16 : 0.11)

        ZStack {
            // 柔和深色圆底托：确保在浅色透光玻璃上，圆环和图标依然锐利清晰
            Circle()
                .fill(Color.black.opacity(spec.mode == .offline ? 0.22 : 0.34))
                .frame(width: size + outerLineWidth + 2, height: size + outerLineWidth + 2)

            if isActive && spec.mode != .offline {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [outerTint.opacity(0.30), Color.clear],
                            center: .center,
                            startRadius: 2,
                            endRadius: size * 0.78
                        )
                    )
                    .frame(width: size * 1.4, height: size * 1.4)
            }

            switch spec.mode {
            case .dual:
                Circle()
                    .stroke(outerTrack, lineWidth: outerLineWidth)
                    .frame(width: size, height: size)

                Circle()
                    .trim(from: 0, to: effectiveOuter)
                    .stroke(
                        outerInk.gradient,
                        style: StrokeStyle(lineWidth: outerLineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: size, height: size)
                    .shadow(color: isActive ? outerTint.opacity(0.65) : outerTint.opacity(0.22), radius: isActive ? 5 : 2)

                highlight

                if spec.innerFraction != nil {
                    Circle()
                        .stroke(innerTrack, lineWidth: innerLineWidth)
                        .frame(width: innerDiameter, height: innerDiameter)

                    Circle()
                        .trim(from: 0, to: effectiveInner)
                        .stroke(
                            innerInk.gradient,
                            style: StrokeStyle(lineWidth: innerLineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: innerDiameter, height: innerDiameter)
                        .shadow(color: isActive ? innerTint.opacity(0.60) : .clear, radius: isActive ? 4 : 0)
                }

                ProviderBrandIcon(
                    kind: kind,
                    size: max(12.5, innerDiameter * 0.62),
                    tint: .white.opacity(isActive ? 1.0 : 0.94)
                )

            case .single:
                Circle()
                    .stroke(outerTrack, lineWidth: outerLineWidth)
                    .frame(width: size, height: size)

                Circle()
                    .trim(from: 0, to: effectiveOuter)
                    .stroke(
                        outerInk.gradient,
                        style: StrokeStyle(lineWidth: outerLineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: size, height: size)
                    .shadow(color: isActive ? outerTint.opacity(0.65) : outerTint.opacity(0.22), radius: isActive ? 5 : 2)

                highlight

                ProviderBrandIcon(
                    kind: kind,
                    size: max(15, size * 0.50),
                    tint: .white.opacity(isActive ? 1.0 : 0.94)
                )

            case .activity:
                // 无预算时仅用细实线标记已接入，不暗示剩余比例。
                Circle().stroke(outerTint.opacity(isActive ? 0.92 : 0.65), lineWidth: outerLineWidth * 0.52)
                    .frame(width: size, height: size)
                ProviderBrandIcon(kind: kind, size: max(15, size * 0.50), tint: .white)
            case .offline:
                Circle()
                    .stroke(
                        Color.white.opacity(isActive ? 0.30 : 0.18),
                        style: StrokeStyle(lineWidth: outerLineWidth * 0.80, dash: [2.5, 2.5])
                    )
                    .frame(width: size, height: size)

                ProviderBrandIcon(
                    kind: kind,
                    size: max(14.5, size * 0.48),
                    tint: .white.opacity(isActive ? 0.72 : 0.50)
                )
            }
        }
        .frame(width: size + outerLineWidth + 4, height: size + outerLineWidth + 4)
    }
}

/// 循环动画只绑定到白色弧光，避免在窗口变高或变宽时带动圆环、图标和读数。
private struct RingOrbit: ViewModifier {
    @State private var spinning = false

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(spinning ? 270 : -90))
            .animation(spinning ? .linear(duration: 2).repeatForever(autoreverses: false) : nil, value: spinning)
            .onAppear { spinning = true }
    }
}
