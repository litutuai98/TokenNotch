import Foundation
import TokenNotchCore

func testPanelPreferencesMigration() throws {
    let decoder = JSONDecoder()
    let old = try decoder.decode(AppSettings.self, from: Data(#"{"edgePosition":"left","ringAppearance":{"palette":"iris"}}"#.utf8))
    try expectEqual(old.panel, PanelPreferences())
    try expectEqual(old.edgePosition, .left)
    try expectEqual(old.ringAppearance.palette, .iris)
    try expectEqual(old.panel.density, .compact)
    try expectEqual(old.panel.motion, .flowing)
    try expectEqual(old.panel.glassTransparency, 46)
    try expectEqual(old.panel.indicatorLength, 38)
    try expectEqual(old.panel.indicatorBrightness, 48)
    try expectEqual(old.panel.indicatorColor, .sky)
    try expect(!old.panel.recordingMode, "Recording mode must stay opt-in")
    try expectEqual(old.panel.pinnedIDs, ["codex", "antigravity", "claude"])

    let input = Data(#"""
    {"edgePosition":"right","panel":{"density":"unrecognized","glassTransparency":99,
     "indicatorLength":4,"indicatorBrightness":117,"indicatorColor":"sky","motion":false,
     "recordingMode":true,"pinnedIDs":["claude","codex"]}}
    """#.utf8)
    var config = try decoder.decode(AppSettings.self, from: input)
    try expectEqual(config.edgePosition, .right)
    try expectEqual(config.panel.density, .compact)
    try expectEqual(config.panel.motion, .flowing)
    try expectEqual(config.panel.glassTransparency, 85)
    try expectEqual(config.panel.indicatorLength, 24)
    try expectEqual(config.panel.indicatorBrightness, 100)
    try expectEqual(config.panel.indicatorColor, .sky)
    try expectEqual(config.panel.recordingMode, true)
    try expectEqual(config.panel.pinnedIDs, ["claude", "codex"])
    config.panel.glassTransparency = -2
    config.panel.indicatorLength = 300
    config.panel.indicatorBrightness = 0
    try expectEqual(config.panel.glassTransparency, 0)
    try expectEqual(config.panel.indicatorLength, 120)
    try expectEqual(config.panel.indicatorBrightness, 20)
    config.panel.density = .spacious
    config.panel.motion = .static
    config.panel.indicatorColor = .violet
    let persisted = try JSONEncoder().encode(config)
    try expectEqual(try decoder.decode(AppSettings.self, from: persisted), config)
}

func testPinnedRingsAndPrivacy() throws {
    var config = AppSettings()
    config.panel.pinnedIDs = ["codex", "codex", "grok", "removed-relay"]
    try expectEqual(config.pinnedRingIDs, ["codex"])
    let idx = config.rings.firstIndex { $0.id == "codex" }!
    config.rings[idx].isEnabled = false
    try expect(config.pinnedRingIDs.isEmpty, "Disabled or missing pins must not hide all available rings")
    config.rings[idx].isEnabled = true
    try expectEqual(config.pinnedRingIDs, ["codex"])
    for normallyVisible in [true, false] {
        config.ringAppearance.showsValue = normallyVisible
        config.panel.recordingMode = true
        try expect(!config.showsPanelValues, "Recording must hide values on every ring")
        config.panel.recordingMode = false
        try expectEqual(config.showsPanelValues, normallyVisible)
    }
}

func testDensityAndDragAnchors() throws {
    let screen = CGRect(x: -816, y: 50, width: 816, height: 460)
    for (density, gap) in zip(RingDensity.allCases, [CGFloat(4), 8, 14]) {
        try expectNear(density.spacing, gap)
        for values in [false, true] {
            let height: CGFloat = values ? 57 : 42
            let stepX = 44 + gap, stepY = height + gap
            try expectNear(density.horizontalStep, stepX)
            try expectNear(density.verticalStep(showsValues: values), stepY)
            for edge in EdgePosition.allCases {
                func dock(_ fraction: Double, _ slot: CGFloat, _ detail: CGFloat) -> PanelDocking {
                    PanelDocking.layout(screen: screen, edge: edge, fraction: fraction, alignment: .center, notch: nil,
                                        ringCount: 11, showsValues: values, detailHeight: detail, tallestDetailHeight: 476,
                                        grabbedSlot: slot, density: density)
                }
                let layout = dock(0.5, 0, 0)
                try expectEqual(layout.strip, dock(0.5, 0, 476).strip)
                let scale = layout.frame.width / layout.logicalSize.width
                let lifted = PanelDocking.floatingStrip(from: layout.strip, edge: edge, scale: scale,
                                                        clearance: 0, ringCount: 11, showsValues: values, density: density)
                let span = (edge.isHorizontal ? 11 * stepX : 11 * stepY) - gap
                let dockLength = edge.isHorizontal ? layout.strip.width : layout.strip.height
                let floatLength = edge.isHorizontal ? lifted.strip.width : lifted.strip.height
                try expectNear(dockLength / scale, span + (edge.isHorizontal ? 52 : 50))
                try expectNear(floatLength / scale, span + 24)
                for index: CGFloat in [-5, -0.24, 0, 4.75, 5] {
                    let point = CGPoint(x: layout.strip.midX + (edge.isHorizontal ? index * stepX * scale : 0),
                                        y: layout.strip.midY - (edge.isHorizontal ? 0 : index * stepY * scale))
                    let slot = PanelDocking.grabSlot(at: point, strip: layout.strip, edge: edge,
                                                     scale: scale, showsValues: values, density: density)
                    try expectNear(slot, index)
                    let fraction = PanelDocking.fraction(for: point, edge: edge, in: screen)
                    try expectNear(dock(fraction, slot, 0).dockFraction ?? -1, 0.5)
                }
            }
        }
    }
}

func testLongestIndicatorFits() throws {
    for screen in [CGRect(x: 0, y: 0, width: 1470, height: 956),
                   CGRect(x: -460, y: 450, width: 460, height: 360),
                   CGRect(x: 1500, y: -144, width: 270, height: 360)] {
        let notch = CGRect(x: screen.midX - 80, y: screen.maxY - 38, width: 160, height: 38)
        for edge in EdgePosition.allCases {
            for fraction in [0.0, 0.5, 1.0] {
                for density in RingDensity.allCases {
                    let dock = PanelDocking.layout(screen: screen, edge: edge, fraction: fraction,
                                                   alignment: .center, notch: notch, ringCount: 1,
                                                   showsValues: false, detailHeight: 0, tallestDetailHeight: 476,
                                                   density: density)
                    let scale = dock.frame.width / dock.logicalSize.width
                    let length = 120 * scale, thickness = 2.5 * scale, inset = 2 * scale
                    let line: CGRect
                    if edge.isHorizontal {
                        let top = dock.overlapsNotch ? notch.minY : screen.maxY
                        let y = edge == .top ? top - inset - thickness : screen.minY + inset
                        line = CGRect(x: dock.strip.midX - length / 2, y: y, width: length, height: thickness)
                    } else {
                        let x = edge == .left ? screen.minX + inset : screen.maxX - inset - thickness
                        line = CGRect(x: x, y: dock.strip.midY - length / 2, width: thickness, height: length)
                    }
                    try expect(dock.trigger.contains(line), "Indicator exceeds the active region on \(edge)")
                    try expect(dock.frame.contains(line), "Single-ring window clips the longest indicator on \(edge)")
                    try expect(!line.intersects(notch), "Indicator hidden by the camera cutout")
                }
            }
        }
    }
}
