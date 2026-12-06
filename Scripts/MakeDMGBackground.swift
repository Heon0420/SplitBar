import AppKit

let size = NSSize(width:620,height:360)
let image = NSImage(size:size,flipped:true) { bounds in
    NSColor(white:0.97,alpha:1).setFill()
    NSBezierPath(rect:bounds).fill()
    let label = NSAttributedString(
        string:"Drag SplitBar to Applications.",
        attributes:[.font:NSFont.systemFont(ofSize:15,weight:.medium),.foregroundColor:NSColor(white:0.22,alpha:1)]
    )
    label.draw(at:NSPoint(x:(bounds.width-label.size().width)/2,y:94))

    let arrow = NSBezierPath()
    arrow.move(to:NSPoint(x:285,y:210))
    arrow.line(to:NSPoint(x:335,y:210))
    arrow.move(to:NSPoint(x:325,y:200))
    arrow.line(to:NSPoint(x:335,y:210))
    arrow.line(to:NSPoint(x:325,y:220))
    arrow.lineWidth = 2.5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(white:0.38,alpha:1).setStroke()
    arrow.stroke()
    return true
}

for scale in 1...2 {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes:nil,pixelsWide:Int(size.width)*scale,pixelsHigh:Int(size.height)*scale,
        bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0
    ), let context = NSGraphicsContext(bitmapImageRep:bitmap) else {
        fatalError("Could not render the installer background.")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x:CGFloat(scale),y:CGFloat(scale))
    image.draw(in:NSRect(origin:.zero,size:size),from:.zero,operation:.copy,fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    bitmap.size = size
    guard let data = bitmap.tiffRepresentation else { fatalError("Could not encode the installer background.") }
    try data.write(to:URL(fileURLWithPath:CommandLine.arguments[scale]))
}
