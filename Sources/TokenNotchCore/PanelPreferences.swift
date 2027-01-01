import CoreGraphics
import Foundation

/// 只调整圆环之间的间距，单个圆环与读数的尺寸保持不变。
public enum RingDensity: String, Codable, CaseIterable, Sendable {
    case compact, standard, spacious

    public var spacing: CGFloat {
        switch self {
        case .compact: return 4
        case .standard: return 8
        case .spacious: return 14
        }
    }

    public var horizontalStep: CGFloat { 44 + spacing }

    public func verticalStep(showsValues: Bool) -> CGFloat {
        (showsValues ? 57 : 42) + spacing
    }

    func step(on edge: EdgePosition, showsValues: Bool) -> CGFloat {
        edge.isHorizontal ? horizontalStep : verticalStep(showsValues: showsValues)
    }

    func span(count: Int, on edge: EdgePosition, showsValues: Bool) -> CGFloat {
        CGFloat(max(1, count)) * step(on: edge, showsValues: showsValues) - spacing
    }
}

public enum IndicatorColor: String, Codable, CaseIterable, Sendable {
    case automatic, mint, sky, violet, amber, white
}

public enum PanelMotion: String, Codable, CaseIterable, Sendable {
    case flowing, `static`, reduced
}

public struct PanelPreferences: Codable, Equatable, Sendable {
    public var density: RingDensity = .compact
    public var glassTransparency = 46 {
        didSet { glassTransparency = min(85, max(0, glassTransparency)) }
    }
    public var indicatorLength = 38 {
        didSet { indicatorLength = min(120, max(24, indicatorLength)) }
    }
    public var indicatorBrightness = 48 {
        didSet { indicatorBrightness = min(100, max(20, indicatorBrightness)) }
    }
    public var indicatorColor: IndicatorColor = .sky
    public var motion: PanelMotion = .flowing
    public var recordingMode = false
    public var pinnedIDs: [String] = ["codex", "antigravity", "claude"]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 经由普通赋值统一校正滑块范围。新旧字段各自容错，避免其他外观项失效。
        var value = Self()
        value.density = (try? c.decode(RingDensity.self, forKey: .density)) ?? value.density
        value.glassTransparency = (try? c.decode(Int.self, forKey: .glassTransparency)) ?? value.glassTransparency
        value.indicatorLength = (try? c.decode(Int.self, forKey: .indicatorLength)) ?? value.indicatorLength
        value.indicatorBrightness = (try? c.decode(Int.self, forKey: .indicatorBrightness)) ?? value.indicatorBrightness
        value.indicatorColor = (try? c.decode(IndicatorColor.self, forKey: .indicatorColor)) ?? value.indicatorColor
        let savedMotion = (try? c.decode(PanelMotion.self, forKey: .motion)) ?? value.motion
        value.motion = savedMotion == .reduced ? .static : savedMotion
        value.recordingMode = (try? c.decode(Bool.self, forKey: .recordingMode)) ?? value.recordingMode
        value.pinnedIDs = (try? c.decode([String].self, forKey: .pinnedIDs)) ?? value.pinnedIDs
        self = value
    }
}

extension AppSettings {
    /// 退出录屏模式后恢复原先的数字显示偏好。
    public var showsPanelValues: Bool { ringAppearance.showsValue && !panel.recordingMode }

    /// 空集合表示展示全部已启用圆环。暂时停用某个平台时保留它的固定偏好。
    public var pinnedRingIDs: Set<String> {
        Set(panel.pinnedIDs).intersection(rings.lazy.filter(\.isEnabled).map(\.id))
    }
}
