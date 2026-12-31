import AppKit
for n in [16,32,128,256,512] {
 for scale in [1,2] {
 let s = n*scale
 let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:s,pixelsHigh:s,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
 let c = NSGraphicsContext.current!.cgContext
 c.scaleBy(x:CGFloat(s)/100,y:CGFloat(s)/100)
 let bg = NSBezierPath(roundedRect:NSRect(x:8,y:8,width:84,height:84),xRadius:19,yRadius:19)
 NSGradient(starting:NSColor(red:0.06,green:0.08,blue:0.17,alpha:1),ending:NSColor(red:0.17,green:0.29,blue:0.35,alpha:1))!.draw(in:bg,angle:70)
 for (i,h) in [16,35,58,26,42,18].enumerated() {
 (i < 3 ? NSColor(red:0.31,green:0.97,blue:0.8,alpha:1) : NSColor(red:0.72,green:0.65,blue:1,alpha:1)).setFill()
 NSBezierPath(roundedRect:NSRect(x:19+i*11,y:50-h/2,width:7,height:h),xRadius:3.5,yRadius:3.5).fill()
 }
 NSGraphicsContext.current = nil
 let suffix = scale == 2 ? "@2x" : ""
 try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"work/Pulse.iconset/icon_\(n)x\(n)\(suffix).png"))
 }
}
