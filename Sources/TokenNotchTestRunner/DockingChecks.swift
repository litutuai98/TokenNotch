import Foundation
import TokenNotchCore

func testGrabbedRingAcrossDisplays() throws {
    let large = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let small = CGRect(x: -960, y: -124, width: 960, height: 455)
    for shows in [true, false] {
        for (from, to) in [(large, small), (small, large)] {
            for source in EdgePosition.allCases {
                let target: EdgePosition = source.isHorizontal ? .left : .top
                func layout(_ screen: CGRect, _ edge: EdgePosition, _ fraction: Double?, _ slot: CGFloat = 0) -> PanelDocking {
                    PanelDocking.layout(screen: screen, edge: edge, fraction: fraction, alignment: .center,
                                        notch: nil, ringCount: 11, showsValues: shows, detailHeight: 0,
                                        tallestDetailHeight: 476, grabbedSlot: slot)
                }
                let old = layout(from, source, 0.5)
                let next = layout(to, target, 0.5)
                let oldScale = old.frame.width / old.logicalSize.width
                let newScale = next.frame.width / next.logicalSize.width
                let step: CGFloat = shows ? 65 : 50
                // 包括首尾环内缘、中心和略偏离中心的抓取点。
                for index: CGFloat in [-5, -4.72, -2, 0, 0.21, 2, 4.72, 5] {
                    let down = CGPoint(x: old.strip.midX + (source.isHorizontal ? index * 52 * oldScale : 0),
                                       y: old.strip.midY - (source.isHorizontal ? 0 : index * step * oldScale))
                    let slot = PanelDocking.grabSlot(at: down, strip: old.strip, edge: source,
                                                     scale: oldScale, showsValues: shows)
                    try expectNear(slot, index)
                    let pointer = CGPoint(x: target.isHorizontal ? to.midX + index * 52 * newScale : to.minX + 8,
                                          y: target.isHorizontal ? to.maxY - 8 : to.midY - index * step * newScale)
                    let fraction = PanelDocking.fraction(for: pointer, edge: target, in: to)
                    let preview = layout(to, target, fraction, slot)
                    try expectNear(preview.dockFraction ?? -1, 0.5)
                    try expectEqual(preview, layout(to, target, preview.dockFraction))
                }
            }
        }
    }
}

func testFloatingPanelMotion() throws {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let notch = CGRect(x: 650, y: 924, width: 170, height: 32)
    for showsValue in [true, false] {
        for count in [1, 3, 11] {
            for edge in EdgePosition.allCases {
                let dock = PanelDocking.layout(screen: screen, edge: edge, fraction: 0.5, alignment: .center,
                                               notch: notch, ringCount: count, showsValues: showsValue, detailHeight: 476)
                let lifted = PanelDocking.floatingStrip(from: dock.strip, edge: edge, scale: 1,
                                                        clearance: dock.overlapsNotch ? notch.height : 0,
                                                        ringCount: count, showsValues: showsValue)
                let down = CGPoint(x: lifted.strip.midX + 9, y: lifted.strip.midY - 6)
                let to = CGPoint(x: screen.midX, y: screen.midY)
                let preview = PanelDocking.dragPreview(frame: lifted.frame, strip: lifted.strip, down: down, to: to, in: screen)
                try expectNear(preview.strip.midX + 9, to.x)
                try expectNear(preview.strip.midY - 6, to.y)
                try expect(preview.frame.contains(preview.strip.insetBy(dx: -7, dy: -7)), "Floating glass needs shadow room on all edges")
                if edge == .top {
                    let firstCenter = screen.maxY - (notch.height - 2) - (showsValue ? 28.5 : 21)
                    try expectNear(lifted.strip.midY, firstCenter)
                    try expect(lifted.strip.height < 75, "Detached strip should not carry the camera gap")
                }
            }
        }
    }
    // 切换边缘预览时应有回差，微小抖动不得在两个方向间来回切换。
    func preview(_ x: Double, _ y: Double, _ previous: EdgePosition? = nil) -> EdgePosition? {
        PanelDocking.previewEdge(at: CGPoint(x: x, y: y), in: screen, previous: previous, source: .top)
    }
    try expectEqual(preview(60, 450), nil)
    try expectEqual(preview(12, 450), .left)
    try expectEqual(preview(28, 450, .left), .left)
    try expectEqual(preview(45, 450, .left), nil)
    try expectEqual(preview(11, 10, .left), .left)
    try expectEqual(preview(21, 2, .left), .bottom)
    try expectEqual(preview(1468, 570), .right)
    try expectEqual(preview(850, 950), .top)
}

func testDragPreviewBounds() throws {
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let external = CGRect(x: -1280, y: -180, width: 1280, height: 720)
    let size = CGSize(width: 216, height: 76)
    let middle = CGPoint(x: 125, y: 340)
    let frame = CGRect(origin: middle, size: size)
    let strip = frame.insetBy(dx: 8, dy: 4)
    let down = CGPoint(x: strip.midX, y: strip.midY)
    let stationary = PanelDocking.dragPreview(frame: frame, strip: strip, down: down, to: down, in: primary)
    try expectEqual(stationary.frame, frame)
    try expectEqual(stationary.strip, strip)
    for screen in [primary, external] {
        for x in [screen.minX, screen.midX, screen.maxX] {
            for y in [screen.minY, screen.midY, screen.maxY] {
                let preview = PanelDocking.dragPreview(frame: frame, strip: strip, down: down,
                                                       to: CGPoint(x: x, y: y), in: screen)
                try expect(screen.contains(preview.frame) && preview.frame.contains(preview.strip), "Drag preview leaves display")
            }
        }
    }

    let tall = PanelDocking.layout(screen: primary, edge: .left, fraction: 0.5, alignment: .center,
                                   notch: nil, ringCount: 11, showsValues: true, detailHeight: 0)
    let handle = CGPoint(x: tall.strip.midX + 9, y: tall.strip.midY)
    let point = CGPoint(x: external.midX, y: external.midY)
    let preview = PanelDocking.dragPreview(frame: tall.frame, strip: tall.strip, down: handle,
                                           to: point, in: external)
    try expect(external.contains(preview.frame), "11 rings must fit while crossing to a shorter display")
    try expectNear((point.x - preview.strip.midX) / preview.strip.width, 9 / tall.strip.width)
    try expectNear(point.y, preview.strip.midY)
}

func testPanelAnchorOnShortScreens() throws {
    for screen in [CGRect(x: 0, y: 0, width: 1024, height: 480),
                   CGRect(x: -300, y: 214, width: 300, height: 600)] {
        for edge in EdgePosition.allCases {
            for count in [1, 3, 8] {
                for fraction in [0.01, 0.5, 0.98] {
                    let layouts = [0, 476, 144, 248, 476].map { height in
                        PanelDocking.layout(screen: screen, edge: edge, fraction: fraction, alignment: .center,
                                            notch: nil, ringCount: count, showsValues: true,
                                            detailHeight: CGFloat(height), tallestDetailHeight: 476)
                    }
                    let compact = layouts[0]
                    for layout in layouts {
                        try expectEqual(layout.strip, compact.strip)
                        try expectNear(layout.frame.width / layout.logicalSize.width,
                                       compact.frame.width / compact.logicalSize.width)
                        try expect(screen.insetBy(dx: -0.001, dy: -0.001).contains(layout.frame), "Clipped panel")
                    }
                    try expect(layouts[1].frame != compact.frame, "Hidden details must not intercept clicks")
                }
            }
        }
    }
}

func testPanelDocking() throws {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let external = CGRect(x: -1280, y: -180, width: 1280, height: 720)
    let notch = CGRect(x: 640, y: 863, width: 160, height: 37)
    try expect(!PanelDocking.shouldBeginDrag(from: .zero, to: CGPoint(x: 4, y: 0)), "Small moves stay taps")
    try expect(PanelDocking.shouldBeginDrag(from: .zero, to: CGPoint(x: 3, y: 4)), "Drag threshold uses both axes")

    let point = CGPoint(x: -960, y: -177)
    try expectEqual(PanelDocking.screenIndex(for: point, in: [screen, external]), 1)
    try expectEqual(PanelDocking.nearestEdge(to: point, in: external, preferring: .top), .bottom)
    try expectEqual(PanelDocking.nearestEdge(to: .zero, in: screen, preferring: .left), .left)
    try expectNear(PanelDocking.fraction(for: point, edge: .bottom, in: external), 0.25)
    try expectNear(PanelDocking.center(for: 0.25, edge: .bottom, in: screen, span: 216), 360)

    for anchor: Double? in [nil, 0.5] {
        let layout = PanelDocking.layout(screen: screen, edge: .top, fraction: anchor, alignment: .notchLeft,
                                         notch: notch, ringCount: 3, showsValues: true, detailHeight: 0)
        try expectEqual(layout.overlapsNotch, anchor != nil)
        if layout.overlapsNotch {
            try expect(layout.trigger.minY < notch.minY, "The trigger must be reachable below the camera")
        } else {
            try expect(layout.strip.maxX <= notch.minX, "Left preset must clear the camera")
        }
    }

    // 手动停靠后，增加圆环只应向同侧空位让开，不应整排掉到摄像头下方。
    for anchor in [0.326, 0.674] {
        for density in RingDensity.allCases {
            for count in [3, 6, 9, 3] {
                for detail: CGFloat in [0, 480] {
                    let dock = PanelDocking.layout(screen: screen, edge: .top, fraction: anchor,
                        alignment: .center, notch: notch, ringCount: count, showsValues: true,
                        detailHeight: detail, tallestDetailHeight: 480, density: density)
                    try expect(!dock.overlapsNotch, "Wide rows should slide beside the camera")
                    try expectNear(dock.strip.height, 68)
                    try expectNear(dock.strip.maxY, screen.maxY)
                    try expectEqual(dock.dockFraction, anchor)
                    try expect(screen.contains(dock.frame), "Keep the strip on screen")
                    if count == 3 { try expectNear(dock.strip.midX, anchor * screen.width) }
                }
            }
        }
    }

    // 详情卡向内避让时，用户手下的圆环仍位于原来的屏幕坐标。
    let side = [0, 480].map { height in
        PanelDocking.layout(screen: external, edge: .right, fraction: 0.98, alignment: .center,
                            notch: nil, ringCount: 1, showsValues: true, detailHeight: CGFloat(height))
    }
    try expectEqual(side[0].strip, side[1].strip)
    try expectNear(side[1].frame.midY - side[1].ringStripOffset, side[0].strip.midY)

    for edge in EdgePosition.allCases {
        let small = CGRect(x: 0, y: 900, width: 512, height: 568)
        let layout = PanelDocking.layout(screen: small, edge: edge, fraction: 0, alignment: .center,
                                         notch: nil, ringCount: 10, showsValues: true, detailHeight: 480)
        try expect(small.contains(layout.frame), "Panel leaves the display on \(edge)")
        try expect(layout.frame.contains(layout.strip) && layout.frame.contains(layout.trigger), "Hit areas leave panel on \(edge)")
        try expectNear(layout.frame.width / layout.logicalSize.width, layout.frame.height / layout.logicalSize.height)
    }

    for count in 1...15 {
        let span = max(244, CGFloat(count * 52 + 60))
        for index in 0..<count {
            let target = CGFloat(2 * index - count + 1) * 26
            let p = PanelDocking.detailPlacement(target: target, panelSpan: span, cardSpan: 228)
            try expect(abs(p.offset) + 114 <= span / 2 - 8, "Card must stay inside panel")
            try expectNear(p.offset + 228 * (p.pointerRatio - 0.5), target)
        }
    }
    let vertical = PanelDocking.detailPlacement(target: -292.5, panelSpan: 708, cardSpan: 130)
    try expectNear(vertical.offset + 130 * (vertical.pointerRatio - 0.5), -292.5)

    let settings = AppSettings(edgePosition: .left, dockFraction: 0.25, dockScreenID: 42, lockPosition: true)
    let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    try expectEqual(saved.edgePosition, .left)
    try expectEqual(saved.dockFraction, 0.25)
    try expectEqual(saved.dockScreenID, 42)
    try expect(saved.lockPosition, "Position lock must survive reopening")
}
