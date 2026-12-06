import AppKit

enum SplitBarBrand {
    static let author = "SEONG HEON KIM"
    static let bugReportAddress = "kka0490098@gmail.com"
    static var bugReportLabel: String { "Bug reports: \(bugReportAddress)" }
    static let bugReportURL = URL(string:"mailto:\(bugReportAddress)")!

    static let menuBarIcon: NSImage = {
        let image = NSImage(size:NSSize(width:21,height:20),flipped:false) { _ in
            let frame = NSBezierPath(roundedRect:NSRect(x:1.8,y:2.8,width:17.4,height:14.4),xRadius:3,yRadius:3)
            NSGraphicsContext.saveGraphicsState()
            frame.addClip()
            NSColor.black.withAlphaComponent(0.20).setFill()
            NSBezierPath(rect:NSRect(x:2,y:3,width:8.5,height:14)).fill()
            NSColor.black.withAlphaComponent(0.53).setFill()
            NSBezierPath(rect:NSRect(x:10.5,y:3,width:8.5,height:14)).fill()
            NSColor.black.setFill()
            NSBezierPath(rect:NSRect(x:9.9,y:2.8,width:1.2,height:14.4)).fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.setStroke()
            frame.lineWidth = 1.2
            frame.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
    static let icon: NSImage = {
        if let url = Bundle.main.url(forResource:"AppIcon",withExtension:"icns"),
           let image = NSImage(contentsOf:url) { return image }
        return NSImage(systemSymbolName:"rectangle.split.2x1",accessibilityDescription:"SplitBar") ?? NSImage()
    }()

    static func inAppIcon(accent: NSColor) -> NSImage {
        NSImage(size:NSSize(width:128,height:128),flipped:false) { _ in
            let color = accent.usingColorSpace(.sRGB) ?? accent
            func mix(_ shade: NSColor, _ amount: CGFloat) -> NSColor {
                color.blended(withFraction:amount,of:shade) ?? color
            }

            let body = NSBezierPath(roundedRect:NSRect(x:14,y:14,width:100,height:100),xRadius:24,yRadius:24)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
            shadow.shadowOffset = NSSize(width:0,height:-2)
            shadow.shadowBlurRadius = 6
            shadow.set()
            color.setFill()
            body.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            body.addClip()
            let left = NSRect(x:14,y:14,width:50,height:100)
            let right = NSRect(x:64,y:14,width:50,height:100)
            NSGradient(starting:mix(.white,0.68),ending:mix(.white,0.45))?.draw(in:left,angle:-90)
            NSGradient(starting:mix(.white,0.23),ending:color)?.draw(in:right,angle:-90)
            NSColor.white.withAlphaComponent(0.88).setFill()
            NSBezierPath(rect:NSRect(x:62.5,y:14,width:3,height:100)).fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.white.withAlphaComponent(0.50).setStroke()
            body.lineWidth = 1.1
            body.stroke()

            let handle = NSBezierPath(roundedRect:NSRect(x:59,y:43,width:10,height:42),xRadius:5,yRadius:5)
            NSGraphicsContext.saveGraphicsState()
            shadow.shadowBlurRadius = 3
            shadow.set()
            color.setFill()
            handle.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting:mix(.white,0.19),ending:color)?.draw(in:handle,angle:-90)
            NSColor.white.setFill()
            for y in [58.0,64.0,70.0] {
                NSBezierPath(ovalIn:NSRect(x:62.4,y:y-1.6,width:3.2,height:3.2)).fill()
            }
            return true
        }
    }
}
