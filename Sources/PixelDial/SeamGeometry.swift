import CoreGraphics
import Vision

struct SeamObservation {
    // Relative to the two common marker rows: rightFraction = intercept + slope * leftFraction.
    let intercept: Double
    let slope: Double

    static let codes = ["PSLT", "PSLB", "PSRT", "PSRB"]

    static func find(in image: CGImage) -> Self? { scan(image).reading }

    static func scan(_ image: CGImage) -> (reading: Self?, hint: String) {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return (nil,L("正在识别标记…")) }
        func pixel(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * CGFloat(image.width), y: (1-p.y) * CGFloat(image.height))
        }
        var marks: [String: [CGPoint]] = [:]
        for mark in request.results ?? [] {
            guard let code = mark.payloadStringValue, codes.contains(code) else { continue }
            let corners = [mark.topLeft, mark.topRight, mark.bottomLeft, mark.bottomRight].map(pixel)
            func width(_ points: [CGPoint]) -> Double { hypot(points[1].x-points[0].x,points[1].y-points[0].y) }
            if let old = marks[code], width(old) >= width(corners) { continue }
            marks[code] = corners
        }
        let labels = [L("左上"), L("左下"), L("右上"), L("右下")]
        let missing = codes.indices.filter { marks[codes[$0]] == nil }.map { labels[$0] }
        if !missing.isEmpty { return (nil,L("已识别 %@/4。请让", marks.count) + missing.joined(separator:L("、")) + L("标记完整入镜。")) }
        let fit = fit(marks)
        return (fit,fit == nil ? L("已识别 4/4。请正对接缝、靠近一些，减少透视倾斜。") : L("已识别 4/4，正在核对稳定帧。"))
    }

    static func fit(_ marks: [String: [CGPoint]]) -> Self? {
        var edges: [CGPoint] = [], directions: [CGVector] = [], widths: [Double] = []
        for code in codes {
            guard let c = marks[code], c.count == 4 else { return nil }
            let dx = (c[1].x-c[0].x+c[3].x-c[2].x)/2, dy = (c[1].y-c[0].y+c[3].y-c[2].y)/2
            let w = hypot(dx,dy)
            guard w >= 16 else { return nil }
            directions.append(.init(dx: dx/w, dy: dy/w)); widths.append(w)
            let center = CGPoint(x: c.map(\.x).reduce(0,+)/4, y: c.map(\.y).reduce(0,+)/4)
            // The QR occupies 80% of the window, including a one-module margin on each side.
            let toGlass = (code.hasPrefix("PSL") ? 1.0 : -1.0) * 0.5/0.8 * 23/21
            edges.append(.init(x: center.x+dx*toGlass, y: center.y+dy*toGlass))
        }
        guard (0.84...1.19).contains(widths[0]/widths[1]), (0.84...1.19).contains(widths[2]/widths[3]) else { return nil }
        let dx = directions.map(\.dx).reduce(0,+), dy = directions.map(\.dy).reduce(0,+), norm = hypot(dx,dy)
        guard norm > 3.85 else { return nil }
        let heights = edges.map { (-dy*$0.x+dx*$0.y)/norm }
        let l = heights[1]-heights[0], r = heights[3]-heights[2]
        guard abs(l) > 35, abs(r) > 35, (0.55...1.8).contains(l/r) else { return nil }
        return .init(intercept: (heights[0]-heights[2])/r, slope: l/r)
    }

    func agrees(with other: Self) -> Bool {
        abs(intercept-other.intercept) < 0.012 && abs((intercept+slope)-(other.intercept+other.slope)) < 0.012
    }

    func mapping(targetIsLeft: Bool) -> (intercept: Double, slope: Double) {
        targetIsLeft ? (intercept,slope) : (-intercept/slope,1/slope)
    }
}

struct SeamSetup {
    let left: ScreenInfo, right: ScreenInfo
    let leftBounds: CGRect, rightBounds: CGRect
    let targetIsLeft: Bool
    var target: ScreenInfo { targetIsLeft ? left : right }
    var reference: ScreenInfo { targetIsLeft ? right : left }
    var targetBounds: CGRect { targetIsLeft ? leftBounds : rightBounds }
    var top: Double { max(leftBounds.minY, rightBounds.minY) }
    var span: Double { min(leftBounds.maxY, rightBounds.maxY)-top }
    var firstRow: Double { (top + span*0.24).rounded() }
    var lastRow: Double { (top + span*0.76).rounded() }
    var markerSize: Double { min(248, floor(span*0.29/2)*2, floor(min(leftBounds.width,rightBounds.width)*0.25/2)*2) }

    init?(_ screens: [ScreenInfo], referenceKey: String) {
        let candidates = screens.filter { !$0.isBuiltIn && CGDisplayIsInMirrorSet($0.id) == 0 }
        for a in candidates {
            for b in candidates where a.id != b.id {
                let l = CGDisplayBounds(a.id), r = CGDisplayBounds(b.id)
                guard abs(l.maxX-r.minX) <= 1, min(l.maxY,r.maxY)-max(l.minY,r.minY) >= 300 else { continue }
                left = a; right = b; leftBounds = l; rightBounds = r
                // Keep the system's main screen fixed. Otherwise honor the chosen reference.
                if a.id == CGMainDisplayID() { targetIsLeft = false }
                else if b.id == CGMainDisplayID() { targetIsLeft = true }
                else { targetIsLeft = a.key != referenceKey }
                return
            }
        }
        return nil
    }

    var stillCurrent: Bool {
        [left,right].allSatisfy { s in
            displayKey(s.id) == s.key && CGDisplayIsOnline(s.id) != 0 && CGDisplayIsInMirrorSet(s.id) == 0 &&
            CGDisplayCopyDisplayMode(s.id)?.ioDisplayModeID == s.current.id
        } && CGDisplayBounds(left.id) == leftBounds && CGDisplayBounds(right.id) == rightBounds
    }

    func closerMode(for observation: SeamObservation) -> ScreenMode? {
        let slope = observation.mapping(targetIsLeft: targetIsLeft).slope
        let desiredHeight = targetBounds.height*slope
        let mode = target.current
        let options = target.modes.filter { m in
            m.retina == mode.retina && abs(m.cg.refreshRate-mode.cg.refreshRate) < 0.2 &&
            abs(Double(m.width)/Double(m.height) - Double(mode.width)/Double(mode.height)) < 0.012
        }
        guard let best = options.min(by: { abs(Double($0.height)-desiredHeight) < abs(Double($1.height)-desiredHeight) }),
              abs(Double(best.height)-desiredHeight)+targetBounds.height*0.015 < abs(targetBounds.height-desiredHeight) else { return nil }
        return best
    }

    func frame(for observation: SeamObservation, mode: ScreenMode?) -> CGRect {
        let size = mode.map { CGSize(width: $0.width, height: $0.height) } ?? targetBounds.size
        let map = observation.mapping(targetIsLeft: targetIsLeft)
        let rowSpan = lastRow-firstRow
        let refY = firstRow + rowSpan*(map.intercept+map.slope/2)
        let targetLocalMid = (firstRow+lastRow)/2-targetBounds.minY
        return CGRect(x: targetIsLeft ? rightBounds.minX-size.width : leftBounds.maxX,
                      y: (refY-targetLocalMid*size.height/targetBounds.height).rounded(), width: size.width, height: size.height)
    }
}

