import SwiftUI
import AppKit
import TokenNotchCore

/// 圆环和设置列表共用本地单色矢量图标。
struct ProviderBrandIcon: View {
    let kind: ProviderKind
    let size: CGFloat
    let tint: Color

    var body: some View {
        Group {
            switch kind {
            case .claude:
                SVGPathShape(svgPath: OfficialBrandSVGs.claude, viewBox: 24)
                    .fill(tint)
            case .codex:
                SVGPathShape(svgPath: OfficialBrandSVGs.openai, viewBox: 24)
                    .fill(tint)
            case .antigravity:
                SVGPathShape(svgPath: OfficialBrandSVGs.antigravity, viewBox: 24)
                    .fill(tint)
            case .deepseek:
                SVGPathShape(svgPath: OfficialBrandSVGs.deepseek, viewBox: 24)
                    .fill(tint, style: FillStyle(eoFill: true))
            case .doubao:
                Image(systemName: "flame.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(tint)
            case .doubaoDesktop:
                DomesticDoubaoBrandIcon(size: size, tint: tint)
            case .gemini, .grok, .grokBuild, .minimax, .qwen, .kimi, .openRouter:
                UsageBrandMark(kind: kind, tint: tint)
            case .relayAPI:
                RelayNodeMark()
                    .stroke(tint, style: StrokeStyle(lineWidth: max(1.2, size * 0.095), lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
    }
}

/// 国内版豆包客户端使用本机已安装应用的图标，不将客户端图标打包进本应用。
private struct DomesticDoubaoBrandIcon: View {
    let size: CGFloat
    let tint: Color

    private static let installedIcon: NSImage? = {
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.bot.pc.doubao")
            ?? URL(fileURLWithPath: "/Applications/Doubao.app")
        guard Bundle(url: appURL)?.bundleIdentifier == "com.bot.pc.doubao" else { return nil }
        return NSWorkspace.shared.icon(forFile: appURL.path)
    }()

    var body: some View {
        if let icon = Self.installedIcon {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
        } else {
            Text("豆")
                .font(.system(size: size * 0.77, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
        }
    }
}

/// 官方标准 24x24 SVG Path 数据（Claude / OpenAI Codex / Google Antigravity）
enum OfficialBrandSVGs {
    // DeepSeek 官方鲸鱼图形，来源：Lobe Icons deepseek.svg（MIT）。
    static let deepseek = "M23.748 4.482c-.254-.124-.364.113-.512.234-.051.039-.094.09-.137.136-.372.397-.806.657-1.373.626-.829-.046-1.537.214-2.163.848-.133-.782-.575-1.248-1.247-1.548-.352-.156-.708-.311-.955-.65-.172-.241-.219-.51-.305-.774-.055-.16-.11-.323-.293-.35-.2-.031-.278.136-.356.276-.313.572-.434 1.202-.422 1.84.027 1.436.633 2.58 1.838 3.393.137.093.172.187.129.323-.082.28-.18.552-.266.833-.055.179-.137.217-.329.14a5.526 5.526 0 01-1.736-1.18c-.857-.828-1.631-1.742-2.597-2.458a11.365 11.365 0 00-.689-.471c-.985-.957.13-1.743.388-1.836.27-.098.093-.432-.779-.428-.872.004-1.67.295-2.687.684a3.055 3.055 0 01-.465.137 9.597 9.597 0 00-2.883-.102c-1.885.21-3.39 1.102-4.497 2.623C.082 8.606-.231 10.684.152 12.85c.403 2.284 1.569 4.175 3.36 5.653 1.858 1.533 3.997 2.284 6.438 2.14 1.482-.085 3.133-.284 4.994-1.86.47.234.962.327 1.78.397.63.059 1.236-.03 1.705-.128.735-.156.684-.837.419-.961-2.155-1.004-1.682-.595-2.113-.926 1.096-1.296 2.746-2.642 3.392-7.003.05-.347.007-.565 0-.845-.004-.17.035-.237.23-.256a4.173 4.173 0 001.545-.475c1.396-.763 1.96-2.015 2.093-3.517.02-.23-.004-.467-.247-.588zM11.581 18c-2.089-1.642-3.102-2.183-3.52-2.16-.392.024-.321.471-.235.763.09.288.207.486.371.739.114.167.192.416-.113.603-.673.416-1.842-.14-1.897-.167-1.361-.802-2.5-1.86-3.301-3.307-.774-1.393-1.224-2.887-1.298-4.482-.02-.386.093-.522.477-.592a4.696 4.696 0 011.529-.039c2.132.312 3.946 1.265 5.468 2.774.868.86 1.525 1.887 2.202 2.891.72 1.066 1.494 2.082 2.48 2.914.348.292.625.514.891.677-.802.09-2.14.11-3.054-.614zm1-6.44a.306.306 0 01.415-.287.302.302 0 01.2.288.306.306 0 01-.31.307.303.303 0 01-.304-.308zm3.11 1.596c-.2.081-.399.151-.59.16a1.245 1.245 0 01-.798-.254c-.274-.23-.47-.358-.552-.758a1.73 1.73 0 01.016-.588c.07-.327-.008-.537-.239-.727-.187-.156-.426-.199-.688-.199a.559.559 0 01-.254-.078c-.11-.054-.2-.19-.114-.358.028-.054.16-.186.192-.21.356-.202.767-.136 1.146.016.352.144.618.408 1.001.782.391.451.462.576.685.914.176.265.336.537.445.848.067.195-.019.354-.25.452z"

    static let claude = "m4.714 15.956l4.718-2.648l.079-.23l-.08-.128h-.23l-.79-.048l-2.695-.073l-2.337-.097l-2.265-.122l-.57-.121l-.535-.704l.055-.353l.48-.321l.685.06l1.518.104l2.277.157l1.651.098l2.447.255h.389l.054-.158l-.133-.097l-.103-.098l-2.356-1.596l-2.55-1.688l-1.336-.972l-.722-.491L2 6.223l-.158-1.008l.656-.722l.88.06l.224.061l.893.686l1.906 1.476l2.49 1.833l.364.304l.146-.104l.018-.072l-.164-.274l-1.354-2.446l-1.445-2.49l-.644-1.032l-.17-.619a3 3 0 0 1-.103-.729L6.287.133L6.7 0l.995.134l.42.364l.619 1.415L9.735 4.14l1.555 3.03l.455.898l.243.832l.09.255h.159V9.01l.127-1.706l.237-2.095l.23-2.695l.08-.76l.376-.91l.747-.492l.583.28l.48.685l-.067.444l-.286 1.851l-.558 2.903l-.365 1.942h.213l.243-.242l.983-1.306l1.652-2.064l.728-.82l.85-.904l.547-.431h1.032l.759 1.129l-.34 1.166l-1.063 1.347l-.88 1.142l-1.263 1.7l-.79 1.36l.074.11l.188-.02l2.853-.606l1.542-.28l1.84-.315l.832.388l.09.395l-.327.807l-1.967.486l-2.307.462l-3.436.813l-.043.03l.049.061l1.548.146l.662.036h1.62l3.018.225l.79.522l.473.638l-.08.485l-1.213.62l-1.64-.389l-3.825-.91l-1.31-.329h-.183v.11l1.093 1.068l2.003 1.81l2.508 2.33l.127.578l-.321.455l-.34-.049l-2.204-1.657l-.85-.747l-1.925-1.62h-.127v.17l.443.649l2.343 3.521l.122 1.08l-.17.353l-.607.213l-.668-.122l-1.372-1.924l-1.415-2.168l-1.141-1.943l-.14.08l-.674 7.254l-.316.37l-.728.28l-.607-.461l-.322-.747l.322-1.476l.388-1.924l.316-1.53l.285-1.9l.17-.632l-.012-.042l-.14.018l-1.432 1.967l-2.18 2.945l-1.724 1.845l-.413.164l-.716-.37l.066-.662l.401-.589l2.386-3.036l1.439-1.882l.929-1.086l-.006-.158h-.055L4.138 18.56l-1.13.146l-.485-.456l.06-.746l.231-.243l1.907-1.312Z"

    static let openai = "M22.282 9.821a6 6 0 0 0-.516-4.91a6.05 6.05 0 0 0-6.51-2.9A6.065 6.065 0 0 0 4.981 4.18a6 6 0 0 0-3.998 2.9a6.05 6.05 0 0 0 .743 7.097a5.98 5.98 0 0 0 .51 4.911a6.05 6.05 0 0 0 6.515 2.9A6 6 0 0 0 13.26 24a6.06 6.06 0 0 0 5.772-4.206a6 6 0 0 0 3.997-2.9a6.06 6.06 0 0 0-.747-7.073M13.26 22.43a4.48 4.48 0 0 1-2.876-1.04l.141-.081l4.779-2.758a.8.8 0 0 0 .392-.681v-6.737l2.02 1.168a.07.07 0 0 1 .038.052v5.583a4.504 4.504 0 0 1-4.494 4.494M3.6 18.304a4.47 4.47 0 0 1-.535-3.014l.142.085l4.783 2.759a.77.77 0 0 0 .78 0l5.843-3.369v2.332a.08.08 0 0 1-.033.062L9.74 19.95a4.5 4.5 0 0 1-6.14-1.646M2.34 7.896a4.5 4.5 0 0 1 2.366-1.973V11.6a.77.77 0 0 0 .388.677l5.815 3.354l-2.02 1.168a.08.08 0 0 1-.071 0l-4.83-2.786A4.504 4.504 0 0 1 2.34 7.872zm16.597 3.855l-5.833-3.387L15.119 7.2a.08.08 0 0 1 .071 0l4.83 2.791a4.494 4.494 0 0 1-.676 8.105v-5.678a.79.79 0 0 0-.407-.667m2.01-3.023l-.141-.085l-4.774-2.782a.78.78 0 0 0-.785 0L9.409 9.23V6.897a.07.07 0 0 1 .028-.061l4.83-2.787a4.5 4.5 0 0 1 6.68 4.66zm-12.64 4.135l-2.02-1.164a.08.08 0 0 1-.038-.057V6.075a4.5 4.5 0 0 1 7.375-3.453l-.142.08L8.704 5.46a.8.8 0 0 0-.393.681zm1.097-2.365l2.602-1.5l2.607 1.5v2.999l-2.597 1.5l-2.607-1.5Z"

    static let antigravity = "M12.006 3.02q1.736-.02 2.682 1.303q.945 1.323 1.648 2.985q.612 1.46 1.212 3.288q.6 1.829 1.256 3.683q.65 1.779 1.387 3.342q.736 1.564 1.703 2.643q.123.148.118.323t-.13.284q-.142.129-.31.135t-.31-.117q-1.745-1.627-2.933-3.434q-1.189-1.807-2.296-3.02q-.85-.95-1.823-1.51q-.972-.56-2.204-.54q-1.233-.02-2.205.54t-1.822 1.51q-1.108 1.213-2.296 3.02T2.75 20.889q-.14.123-.31.117t-.311-.135q-.123-.11-.129-.284t.117-.323q.967-1.06 1.704-2.633t1.387-3.352q.655-1.854 1.255-3.683t1.212-3.288q.704-1.662 1.649-2.985t2.682-1.304Z"
}

/// 标准 SVG Path 字符串直接渲染为 SwiftUI Shape（支持 M/L/H/V/C/S/Q/T/A/Z 全命令）
struct SVGPathShape: Shape {
    let svgPath: String
    let viewBox: CGFloat

    func path(in rect: CGRect) -> Path {
        let raw = SVGPathParser.parse(svgPath)
        let scale = min(rect.width, rect.height) / viewBox
        let dx = rect.minX + (rect.width - viewBox * scale) / 2
        let dy = rect.minY + (rect.height - viewBox * scale) / 2
        let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return raw.applying(transform)
    }
}

private enum SVGPathParser {
    static func parse(_ d: String) -> Path {
        var path = Path()
        let chars = Array(d.unicodeScalars)
        var idx = 0
        let n = chars.count

        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubicControl: CGPoint? = nil
        var lastQuadControl: CGPoint? = nil
        var command: UnicodeScalar = " "

        func skipSeparators() {
            while idx < n {
                let c = chars[idx]
                if c == " " || c == "\t" || c == "\n" || c == "\r" || c == "," {
                    idx += 1
                } else {
                    break
                }
            }
        }

        func isCommand(_ c: UnicodeScalar) -> Bool {
            ("A"..."Z").contains(c) || ("a"..."z").contains(c)
        }

        func hasMoreNumbers() -> Bool {
            skipSeparators()
            guard idx < n else { return false }
            let c = chars[idx]
            return (c >= "0" && c <= "9") || c == "-" || c == "+" || c == "."
        }

        func readNumber() -> CGFloat? {
            skipSeparators()
            guard idx < n else { return nil }
            let start = idx
            if chars[idx] == "+" || chars[idx] == "-" { idx += 1 }
            var hasDot = false
            while idx < n {
                let c = chars[idx]
                if c >= "0" && c <= "9" {
                    idx += 1
                } else if c == "." && !hasDot {
                    hasDot = true
                    idx += 1
                } else {
                    break
                }
            }
            if idx < n && (chars[idx] == "e" || chars[idx] == "E") {
                idx += 1
                if idx < n && (chars[idx] == "+" || chars[idx] == "-") { idx += 1 }
                while idx < n && chars[idx] >= "0" && chars[idx] <= "9" { idx += 1 }
            }
            guard idx > start else { return nil }
            let str = String(String.UnicodeScalarView(chars[start..<idx]))
            return Double(str).map { CGFloat($0) }
        }

        func readFlag() -> Bool? {
            skipSeparators()
            guard idx < n else { return nil }
            let c = chars[idx]
            if c == "0" { idx += 1; return false }
            if c == "1" { idx += 1; return true }
            return nil
        }

        while idx < n {
            skipSeparators()
            guard idx < n else { break }

            if isCommand(chars[idx]) {
                command = chars[idx]
                idx += 1
            }

            switch command {
            case "M", "m":
                let isRel = (command == "m")
                guard let x = readNumber(), let y = readNumber() else { break }
                let pt = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: pt)
                current = pt
                subpathStart = pt
                lastCubicControl = nil
                lastQuadControl = nil
                command = isRel ? "l" : "L"

            case "L", "l":
                let isRel = (command == "l")
                while hasMoreNumbers() {
                    guard let x = readNumber(), let y = readNumber() else { break }
                    let pt = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addLine(to: pt)
                    current = pt
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case "H", "h":
                let isRel = (command == "h")
                while hasMoreNumbers() {
                    guard let x = readNumber() else { break }
                    let pt = CGPoint(x: isRel ? current.x + x : x, y: current.y)
                    path.addLine(to: pt)
                    current = pt
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case "V", "v":
                let isRel = (command == "v")
                while hasMoreNumbers() {
                    guard let y = readNumber() else { break }
                    let pt = CGPoint(x: current.x, y: isRel ? current.y + y : y)
                    path.addLine(to: pt)
                    current = pt
                }
                lastCubicControl = nil
                lastQuadControl = nil

            case "C", "c":
                let isRel = (command == "c")
                while hasMoreNumbers() {
                    guard let x1 = readNumber(), let y1 = readNumber(),
                          let x2 = readNumber(), let y2 = readNumber(),
                          let x = readNumber(), let y = readNumber() else { break }
                    let c1 = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                    let c2 = isRel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                    let end = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addCurve(to: end, control1: c1, control2: c2)
                    lastCubicControl = c2
                    lastQuadControl = nil
                    current = end
                }

            case "S", "s":
                let isRel = (command == "s")
                while hasMoreNumbers() {
                    guard let x2 = readNumber(), let y2 = readNumber(),
                          let x = readNumber(), let y = readNumber() else { break }
                    let c1: CGPoint
                    if let prev = lastCubicControl {
                        c1 = CGPoint(x: 2 * current.x - prev.x, y: 2 * current.y - prev.y)
                    } else {
                        c1 = current
                    }
                    let c2 = isRel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                    let end = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addCurve(to: end, control1: c1, control2: c2)
                    lastCubicControl = c2
                    lastQuadControl = nil
                    current = end
                }

            case "Q", "q":
                let isRel = (command == "q")
                while hasMoreNumbers() {
                    guard let x1 = readNumber(), let y1 = readNumber(),
                          let x = readNumber(), let y = readNumber() else { break }
                    let ctrl = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                    let end = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addQuadCurve(to: end, control: ctrl)
                    lastQuadControl = ctrl
                    lastCubicControl = nil
                    current = end
                }

            case "T", "t":
                let isRel = (command == "t")
                while hasMoreNumbers() {
                    guard let x = readNumber(), let y = readNumber() else { break }
                    let ctrl: CGPoint
                    if let prev = lastQuadControl {
                        ctrl = CGPoint(x: 2 * current.x - prev.x, y: 2 * current.y - prev.y)
                    } else {
                        ctrl = current
                    }
                    let end = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    path.addQuadCurve(to: end, control: ctrl)
                    lastQuadControl = ctrl
                    lastCubicControl = nil
                    current = end
                }

            case "A", "a":
                let isRel = (command == "a")
                while hasMoreNumbers() {
                    guard let rx = readNumber(), let ry = readNumber(),
                          let xRot = readNumber(),
                          let largeArc = readFlag(), let sweep = readFlag(),
                          let x = readNumber(), let y = readNumber() else { break }
                    let end = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                    addSVGArc(
                        to: &path,
                        from: current,
                        to: end,
                        rx: abs(rx),
                        ry: abs(ry),
                        xAxisRotationDeg: xRot,
                        largeArc: largeArc,
                        sweep: sweep
                    )
                    current = end
                    lastCubicControl = nil
                    lastQuadControl = nil
                }

            case "Z", "z":
                path.closeSubpath()
                current = subpathStart
                lastCubicControl = nil
                lastQuadControl = nil

            default:
                idx += 1
            }
        }
        return path
    }

    /// W3C SVG 1.1 F.6.5 / F.6.6 椭圆弧转三次贝塞尔曲线
    private static func addSVGArc(
        to path: inout Path,
        from p1: CGPoint,
        to p2: CGPoint,
        rx rxIn: CGFloat,
        ry ryIn: CGFloat,
        xAxisRotationDeg: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        if p1 == p2 { return }
        if rxIn == 0 || ryIn == 0 {
            path.addLine(to: p2)
            return
        }

        let phi = xAxisRotationDeg * .pi / 180.0
        let cosPhi = CoreGraphics.cos(phi)
        let sinPhi = CoreGraphics.sin(phi)

        let dx2 = (p1.x - p2.x) / 2.0
        let dy2 = (p1.y - p2.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        var rx = rxIn
        var ry = ryIn
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1.0 {
            let s = CoreGraphics.sqrt(lambda)
            rx *= s
            ry *= s
        }

        let rx2 = rx * rx
        let ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let num = max(0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = max(1e-12, rx2 * y1p2 + ry2 * x1p2)
        let factor = CoreGraphics.sqrt(num / den) * (largeArc == sweep ? -1.0 : 1.0)

        let cxp = factor * (rx * y1p / ry)
        let cyp = factor * -(ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2.0

        func vectorAngle(ux: CGFloat, uy: CGFloat, vx: CGFloat, vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = CoreGraphics.sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            let ratio = min(max(dot / max(len, 1e-12), -1.0), 1.0)
            let sign: CGFloat = (ux * vy - uy * vx) < 0 ? -1.0 : 1.0
            return sign * CoreGraphics.acos(ratio)
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = vectorAngle(ux: 1, uy: 0, vx: ux, vy: uy)
        var dTheta = vectorAngle(ux: ux, uy: uy, vx: vx, vy: vy)

        if !sweep && dTheta > 0 {
            dTheta -= 2.0 * .pi
        } else if sweep && dTheta < 0 {
            dTheta += 2.0 * .pi
        }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / CGFloat(segments)
        let alpha = (4.0 / 3.0) * CoreGraphics.tan(delta / 4.0)

        func mapPoint(angle: CGFloat) -> CGPoint {
            let ca = CoreGraphics.cos(angle)
            let sa = CoreGraphics.sin(angle)
            let px = rx * ca
            let py = ry * sa
            return CGPoint(
                x: cosPhi * px - sinPhi * py + cx,
                y: sinPhi * px + cosPhi * py + cy
            )
        }

        func mapDeriv(angle: CGFloat) -> CGPoint {
            let ca = CoreGraphics.cos(angle)
            let sa = CoreGraphics.sin(angle)
            let dx = -rx * sa
            let dy = ry * ca
            return CGPoint(
                x: cosPhi * dx - sinPhi * dy,
                y: sinPhi * dx + cosPhi * dy
            )
        }

        for i in 0..<segments {
            let a1 = theta1 + CGFloat(i) * delta
            let a2 = a1 + delta
            let pt1 = mapPoint(angle: a1)
            let pt2 = mapPoint(angle: a2)
            let d1 = mapDeriv(angle: a1)
            let d2 = mapDeriv(angle: a2)
            let c1 = CGPoint(x: pt1.x + alpha * d1.x, y: pt1.y + alpha * d1.y)
            let c2 = CGPoint(x: pt2.x - alpha * d2.x, y: pt2.y - alpha * d2.y)
            path.addCurve(to: pt2, control1: c1, control2: c2)
        }
    }
}

/// 第三方中转站 API 节点标
private struct RelayNodeMark: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let ox = rect.minX
        let oy = rect.minY
        let r = min(w, h) * 0.14

        let top = CGPoint(x: ox + w * 0.50, y: oy + h * 0.22)
        let left = CGPoint(x: ox + w * 0.24, y: oy + h * 0.74)
        let right = CGPoint(x: ox + w * 0.76, y: oy + h * 0.74)

        var p = Path()
        p.move(to: top)
        p.addLine(to: left)
        p.move(to: top)
        p.addLine(to: right)
        p.move(to: left)
        p.addLine(to: right)

        for pt in [top, left, right] {
            p.addEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
        }
        return p
    }
}
