import CoreGraphics
import Foundation

public enum Layout: String, CaseIterable, Codable, Identifiable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, centerTwoThirds, rightTwoThirds
    case nextDisplay, previousDisplay, maximize, center, restore
    case topThird, middleThird, bottomThird
    case sixth1, sixth2, sixth3, sixth4, sixth5, sixth6
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .left: return L10n.text("왼쪽 반")
        case .right: return L10n.text("오른쪽 반")
        case .top: return L10n.text("위쪽 반")
        case .bottom: return L10n.text("아래쪽 반")
        case .topLeft: return L10n.text("왼쪽 위")
        case .topRight: return L10n.text("오른쪽 위")
        case .bottomLeft: return L10n.text("왼쪽 아래")
        case .bottomRight: return L10n.text("오른쪽 아래")
        case .leftThird: return L10n.text("왼쪽 열")
        case .centerThird: return L10n.text("가운데 열")
        case .rightThird: return L10n.text("오른쪽 열")
        case .leftTwoThirds: return L10n.text("왼쪽 두 열")
        case .centerTwoThirds: return L10n.text("가운데 넓게")
        case .rightTwoThirds: return L10n.text("오른쪽 두 열")
        case .nextDisplay: return L10n.text("다음 디스플레이")
        case .previousDisplay: return L10n.text("이전 디스플레이")
        case .maximize: return L10n.text("화면 채우기")
        case .center: return L10n.text("가운데 놓기")
        case .restore: return L10n.text("이전 크기")
        case .topThird: return L10n.text("위쪽 행")
        case .middleThird: return L10n.text("가운데 행")
        case .bottomThird: return L10n.text("아래쪽 행")
        case .sixth1: return L10n.text("1번 구역")
        case .sixth2: return L10n.text("2번 구역")
        case .sixth3: return L10n.text("3번 구역")
        case .sixth4: return L10n.text("4번 구역")
        case .sixth5: return L10n.text("5번 구역")
        case .sixth6: return L10n.text("6번 구역")
        }
    }
    /// All geometry uses Accessibility coordinates: primary-display top-left origin, y down.
    public func unitRect(portrait: Bool = false) -> CGRect? {
        let r: CGRect
        switch self {
        case .left: r = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .right: r = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .top: r = CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottom: r = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: r = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: r = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: r = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: r = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: r = CGRect(x: 0, y: 0, width: 1.0/3, height: 1)
        case .centerThird: r = CGRect(x: 1.0/3, y: 0, width: 1.0/3, height: 1)
        case .rightThird: r = CGRect(x: 2.0/3, y: 0, width: 1.0/3, height: 1)
        case .leftTwoThirds: r = CGRect(x: 0, y: 0, width: 2.0/3, height: 1)
        case .centerTwoThirds: r = CGRect(x: 1.0/6, y: 0, width: 2.0/3, height: 1)
        case .rightTwoThirds: r = CGRect(x: 1.0/3, y: 0, width: 2.0/3, height: 1)
        case .topThird: return CGRect(x: 0, y: 0, width: 1, height: 1.0/3)
        case .middleThird: return CGRect(x: 0, y: 1.0/3, width: 1, height: 1.0/3)
        case .bottomThird: return CGRect(x: 0, y: 2.0/3, width: 1, height: 1.0/3)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .sixth1, .sixth2, .sixth3, .sixth4, .sixth5, .sixth6:
            let i = [Layout.sixth1, .sixth2, .sixth3, .sixth4, .sixth5, .sixth6].firstIndex(of: self)!
            r = CGRect(x: Double(i)/6, y: 0, width: 1.0/6, height: 1)
        default: return nil
        }
        if portrait && [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .centerTwoThirds, .rightTwoThirds, .sixth1, .sixth2, .sixth3, .sixth4, .sixth5, .sixth6].contains(self) {
            return CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width)
        }
        return r
    }
}

public enum Geometry {
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
    public static func fit(unit: CGRect, in screen: CGRect, gap: CGFloat = 0, margin: CGFloat = 0) -> CGRect {
        let usable = screen.insetBy(dx: max(0, margin), dy: max(0, margin))
        let x1 = (usable.minX + usable.width * unit.minX).rounded()
        let x2 = (usable.minX + usable.width * unit.maxX).rounded()
        let y1 = (usable.minY + usable.height * unit.minY).rounded()
        let y2 = (usable.minY + usable.height * unit.maxY).rounded()
        let l = unit.minX > 0 ? gap / 2 : 0, r = unit.maxX < 1 ? gap / 2 : 0
        let t = unit.minY > 0 ? gap / 2 : 0, b = unit.maxY < 1 ? gap / 2 : 0
        return CGRect(x: x1+l, y: y1+t, width: max(1, x2-x1-l-r), height: max(1, y2-y1-t-b))
    }
    public static func clamp(_ rect: CGRect, to screen: CGRect) -> CGRect {
        let w = min(rect.width, screen.width), h = min(rect.height, screen.height)
        return CGRect(x: min(max(rect.minX, screen.minX), screen.maxX-w),
                      y: min(max(rect.minY, screen.minY), screen.maxY-h), width: w, height: h)
    }
    public static func transfer(_ rect: CGRect, from: CGRect, to: CGRect) -> CGRect {
        guard from.width > 0, from.height > 0 else { return clamp(rect, to: to) }
        return clamp(CGRect(x: to.minX + (rect.minX-from.minX)/from.width*to.width,
                            y: to.minY + (rect.minY-from.minY)/from.height*to.height,
                            width: rect.width/from.width*to.width, height: rect.height/from.height*to.height), to: to)
    }
    public static func approximately(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX-b.minX) <= tolerance && abs(a.minY-b.minY) <= tolerance &&
        abs(a.width-b.width) <= tolerance && abs(a.height-b.height) <= tolerance
    }
    /// Places the four actions above, below, left and right. Near a display
    /// edge the remaining space is used without covering the draggable anchor.
    public static func dividerActionFrames(around anchor: CGRect, in bounds: CGRect?,
                                           size: CGFloat, gap: CGFloat) -> [CGRect?] {
        let above = CGRect(x:anchor.midX-size/2,y:anchor.minY-gap-size,width:size,height:size)
        let below = CGRect(x:above.minX,y:anchor.maxY+gap,width:size,height:size)
        let left = CGRect(x:anchor.minX-gap-size,y:anchor.midY-size/2,width:size,height:size)
        let right = CGRect(x:anchor.maxX+gap,y:left.minY,width:size,height:size)
        let preferred = [above,below,left,right]
        guard let bounds, bounds.width >= size, bounds.height >= size else { return preferred.map(Optional.some) }
        var used = [anchor]
        var result: [CGRect?] = preferred.map { ideal in
            guard bounds.contains(ideal) else { return nil }
            used.append(ideal)
            return ideal
        }
        for index in result.indices where result[index] == nil {
            let ideal = preferred[index]
            let offsets: [CGFloat] = [-1,0,1,-2,2]
            let candidates = offsets.flatMap { x in offsets.map { y in
                clamp(ideal.offsetBy(dx:x*(size+gap),dy:y*(size+gap)),to:bounds)
            } }
            let available = candidates.filter { candidate in
                used.allSatisfy { !candidate.insetBy(dx:-2,dy:-2).intersects($0) }
            }.min { a,b in
                hypot(a.midX-ideal.midX,a.midY-ideal.midY) < hypot(b.midX-ideal.midX,b.midY-ideal.midY)
            }
            if let available { used.append(available) }
            result[index] = available
        }
        return result
    }

    public static func isPair(left: CGRect, right: CGRect, maximumGap: CGFloat = 32) -> Bool {
        PairAxis.sideBySide.isAdjacent(left,right,maximumGap:maximumGap)
    }
    public static func pairFrames(outer: CGRect, divider: CGFloat, gap: CGFloat,
                                  leftMin: CGFloat, rightMin: CGFloat) -> (CGRect, CGRect)? {
        guard outer.width >= leftMin+rightMin+gap else { return nil }
        let x = min(max(divider.rounded(), outer.minX+leftMin+gap/2), outer.maxX-rightMin-gap/2)
        return (CGRect(x: outer.minX, y: outer.minY, width: x-gap/2-outer.minX, height: outer.height),
                CGRect(x: x+gap/2, y: outer.minY, width: outer.maxX-x-gap/2, height: outer.height))
    }
}

/// Edge hit testing is independent of event delivery, enabling deterministic multi-display tests.
public enum SnapZone: String, CaseIterable, Codable {
    case top, left, right, topLeft, topRight, bottomLeft, bottomRight, bottomStart, bottomMiddle, bottomEnd
    public var defaultLayout: Layout {
        switch self {
        case .top: return .maximize
        case .left: return .left
        case .right: return .right
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        case .bottomStart: return .leftThird
        case .bottomMiddle: return .centerThird
        case .bottomEnd: return .rightThird
        }
    }
    public static func hit(_ point: CGPoint, screen: CGRect, threshold: CGFloat = 14, portrait: Bool = false) -> SnapZone? {
        guard screen.insetBy(dx: -1, dy: -1).contains(point) else { return nil }
        let x = point.x-screen.minX, y = point.y-screen.minY
        let left = x <= threshold, right = x >= screen.width-threshold
        let top = y <= threshold, bottom = y >= screen.height-threshold
        let corner: CGFloat = min(80, min(screen.width, screen.height)*0.1)
        if (left && y < corner) || (top && x < corner) { return .topLeft }
        if (right && y < corner) || (top && x > screen.width-corner) { return .topRight }
        if (left && y > screen.height-corner) || (bottom && x < corner) { return .bottomLeft }
        if (right && y > screen.height-corner) || (bottom && x > screen.width-corner) { return .bottomRight }
        if top { return .top }
        if portrait && (left || right) {
            return y < screen.height/3 ? .bottomStart : y < screen.height*2/3 ? .bottomMiddle : .bottomEnd
        }
        if left { return .left }
        if right { return .right }
        if bottom {
            if portrait { return x < screen.width/2 ? .left : .right }
            return x < screen.width/3 ? .bottomStart : x < screen.width*2/3 ? .bottomMiddle : .bottomEnd
        }
        return nil
    }
}
