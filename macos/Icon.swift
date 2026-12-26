import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:n, pixelsHigh:n, bitsPerSample:8,
            samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let rect = NSRect(x:88,y:88,width:848,height:848)
        let path = NSBezierPath(roundedRect:rect,xRadius:190,yRadius:190)
        NSGradient(starting:NSColor(srgbRed:0.1,green:0.29,blue:0.86,alpha:1),
                   ending:NSColor(srgbRed:0.24,green:0.66,blue:1,alpha:1))!.draw(in:path,angle:75)
        ctx.setLineWidth(78)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.addArc(center:CGPoint(x:512,y:490),radius:255,startAngle: -.pi/4,endAngle: .pi*1.25,clockwise:false)
        ctx.strokePath()
        ctx.move(to:CGPoint(x:512,y:490))
        ctx.addLine(to:CGPoint(x:631,y:609))
        ctx.strokePath()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name))
    }
}
