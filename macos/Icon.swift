import AppKit
let out=CommandLine.arguments[1]
let size=1024
let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)!
NSColor.clear.setFill();NSBezierPath(rect:NSRect(x:0,y:0,width:size,height:size)).fill()
NSColor(red:0.11,green:0.12,blue:0.15,alpha:1).setFill();NSBezierPath(roundedRect:NSRect(x:82,y:82,width:860,height:860),xRadius:192,yRadius:192).fill()
let normalized:[CGPoint]=[CGPoint(x:0.49,y:0.03),CGPoint(x:0.91,y:0.24),CGPoint(x:0.96,y:0.67),CGPoint(x:0.52,y:0.96),CGPoint(x:0.08,y:0.75),CGPoint(x:0.06,y:0.32)]
let points:[CGPoint]=normalized.map{pt in let x:CGFloat=167+pt.x*690;let y:CGFloat=167+(1-pt.y)*690;return CGPoint(x:x,y:y)}
func lerp(_ a:CGPoint,_ b:CGPoint,_ f:CGFloat)->CGPoint{CGPoint(x:a.x+(b.x-a.x)*f,y:a.y+(b.y-a.y)*f)}
let path=NSBezierPath();path.move(to:lerp(points[0],points[5],0.25))
for i in 0..<points.count{let v=points[i],n=points[(i+1)%points.count],q=points[(i+points.count-1)%points.count]
    let start=lerp(v,q,0.25),end=lerp(v,n,0.25)
    if i>0{path.line(to:start)}
    path.curve(to:end,controlPoint1:lerp(start,v,2.0/3),controlPoint2:lerp(end,v,2.0/3))
}
path.close();NSColor(red:0.65,green:0.49,blue:0.83,alpha:1).setFill();path.fill()
NSColor(red:0.11,green:0.12,blue:0.15,alpha:1).setFill()
for x in [424.0,535.0]{NSBezierPath(roundedRect:NSRect(x:x,y:468,width:66,height:96),xRadius:33,yRadius:33).fill()}
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:out))
