import AppKit

// Draw at each native resolution so that the mark remains crisp in Finder.
let root=URL(fileURLWithPath:CommandLine.arguments[1])
for side in [16,32,128,256,512] {
    for factor in [1,2] {
        let pixels=side*factor
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)!
        let ctx=NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
        let rect=CGRect(x:92,y:92,width:840,height:840)
        let tile=NSBezierPath(roundedRect:rect,xRadius:191,yRadius:191)
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-CGFloat(pixels)*0.025),blur:CGFloat(pixels)*0.03,color:NSColor.black.withAlphaComponent(0.36).cgColor)
        NSColor.black.setFill();tile.fill()
        ctx.restoreGState()
        NSGradient(starting:NSColor(srgbRed:0.24,green:0.255,blue:0.29,alpha:1),ending:NSColor(srgbRed:0.045,green:0.053,blue:0.069,alpha:1))!.draw(in:tile,angle:-90)
        NSColor.white.withAlphaComponent(0.16).setStroke();tile.lineWidth=5;tile.stroke()
        for index in 0..<3 {
            let x=218+CGFloat(index)*169,y=289+CGFloat(index)*64
            let stripe=NSBezierPath()
            stripe.move(to:NSPoint(x:x,y:y));stripe.line(to:NSPoint(x:x+111,y:y))
            stripe.line(to:NSPoint(x:x+251,y:y+315));stripe.line(to:NSPoint(x:x+140,y:y+315));stripe.close()
            NSGradient(starting:NSColor(srgbRed:1,green:0.78,blue:0.485,alpha:1),ending:NSColor(srgbRed:1,green:0.55,blue:0.21,alpha:1))!.draw(in:stripe,angle:-90)
        }
        NSGraphicsContext.restoreGraphicsState()
        let file="icon_\(side)x\(side)"+(factor==2 ? "@2x":"")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(file))
    }
}
