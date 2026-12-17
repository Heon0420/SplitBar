import AppKit

enum DividerActionIcon {
    case rotate, swap, undo, balance

    func image(label: String) -> NSImage {
        if self == .balance {
            let icon = NSImage(size:NSSize(width:18,height:18),flipped:false) { rect in
                SplitBarBrand.menuBarIcon.draw(in:rect.insetBy(dx:0,dy:0.5))
                return true
            }
            icon.isTemplate = true
            icon.accessibilityDescription = label
            return icon
        }
        let image = NSImage(size:NSSize(width:18,height:18),flipped:false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.scaleBy(x:0.9,y:0.9)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.7)
            context.setLineCap(.round)
            context.setLineJoin(.round)

            switch self {
            case .balance: return false
            case .rotate:
                context.beginTransparencyLayer(auxiliaryInfo:nil)
                let rings = CGMutablePath()
                rings.addEllipse(in:CGRect(x:2,y:2,width:10,height:10))
                rings.addEllipse(in:CGRect(x:8,y:8,width:10,height:10))
                context.addPath(rings)
                context.strokePath()
                context.setBlendMode(.clear)
                context.setLineWidth(4)
                stroke([CGPoint(x:5,y:5),CGPoint(x:15,y:15)],in:context)
                context.setBlendMode(.normal)
                context.endTransparencyLayer()
                context.setLineWidth(1.7)
                stroke([CGPoint(x:5,y:5),CGPoint(x:15,y:15)],in:context)
                stroke([CGPoint(x:5,y:9),CGPoint(x:5,y:5),CGPoint(x:9,y:5)],in:context)
                stroke([CGPoint(x:11,y:15),CGPoint(x:15,y:15),CGPoint(x:15,y:11)],in:context)
            case .swap:
                let center = CGPoint(x:10,y:10)
                context.addArc(center:center,radius:7.8,startAngle:0.26,endAngle:.pi-0.26,clockwise:false)
                context.strokePath()
                context.addArc(center:center,radius:7.8,startAngle:.pi+0.26,endAngle:2 * .pi-0.26,clockwise:false)
                context.strokePath()
                stroke([CGPoint(x:1.3,y:15),CGPoint(x:2.5,y:12),CGPoint(x:5.7,y:13.4)],in:context)
                stroke([CGPoint(x:14.3,y:6.6),CGPoint(x:17.5,y:8),CGPoint(x:18.7,y:5)],in:context)
            case .undo:
                context.move(to:CGPoint(x:4,y:16))
                context.addLine(to:CGPoint(x:14,y:16))
                context.addQuadCurve(to:CGPoint(x:17.5,y:12.5),control:CGPoint(x:17.5,y:16))
                context.addLine(to:CGPoint(x:17.5,y:8.5))
                context.addQuadCurve(to:CGPoint(x:14,y:5),control:CGPoint(x:17.5,y:5))
                context.addLine(to:CGPoint(x:3,y:5))
                context.strokePath()
                stroke([CGPoint(x:6.2,y:8.2),CGPoint(x:3,y:5),CGPoint(x:6.2,y:1.8)],in:context)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }

    private func stroke(_ points: [CGPoint], in context: CGContext) {
        context.addLines(between:points)
        context.strokePath()
    }
}
