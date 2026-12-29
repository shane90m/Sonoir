import AppKit
let artwork=NSImage(contentsOfFile:"Sonoir/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png")!
func menuMark() {
    let ribbon=NSBezierPath()
    func point(_ x:CGFloat,_ y:CGFloat)->NSPoint {NSPoint(x:x,y:y)}
    ribbon.move(to:point(91,87))
    ribbon.curve(to:point(16,65),controlPoint1:point(69,82),controlPoint2:point(24,97))
    ribbon.curve(to:point(52,41),controlPoint1:point(10,45),controlPoint2:point(37,44))
    ribbon.curve(to:point(9,13),controlPoint1:point(91,33),controlPoint2:point(33,22))
    ribbon.curve(to:point(84,35),controlPoint1:point(31,18),controlPoint2:point(76,3))
    ribbon.curve(to:point(48,59),controlPoint1:point(90,55),controlPoint2:point(63,56))
    ribbon.curve(to:point(91,87),controlPoint1:point(9,67),controlPoint2:point(67,78))
    ribbon.close()
    NSColor.black.setFill()
    ribbon.fill()
}
func png(_ n:Int,menu:Bool=false)->Data {
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)!
    let ctx=NSGraphicsContext.current!.cgContext
    let unit=CGFloat(n)/100
    ctx.scaleBy(x:unit,y:unit)
    if menu { menuMark() }
    else {
        NSGraphicsContext.current?.imageInterpolation = .high
        NSBezierPath(roundedRect:NSRect(x:8.4,y:9.1,width:82.2,height:82.2),xRadius:20.4,yRadius:20.4).addClip()
        artwork.draw(in:NSRect(x:0,y:0,width:100,height:100))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using:.png,properties:[:])!
}
func size(_ n:Int)->Data { var x=UInt32(n).bigEndian;return Data(bytes:&x,count:4) }
let output=URL(fileURLWithPath:CommandLine.arguments[1])
var icons=Data()
for (code,n) in [("icp4",16),("icp5",32),("ic11",32),("ic12",64),("ic07",128),("ic13",256),("ic08",256),("ic14",512),("ic09",512),("ic10",1024)] {
    let data=png(n)
    icons += Data(code.utf8)+size(data.count+8)+data
    if n==256 {try data.write(to:URL(fileURLWithPath:"build/Sonoir.png"))}
}
try (Data("icns".utf8)+size(icons.count+8)+icons).write(to:output)
for scale in [1,2] {
    try png(18*scale,menu:true).write(to:output.deletingLastPathComponent().appendingPathComponent(scale==1 ? "SonoirMenu.png":"SonoirMenu@2x.png"))
}
if CommandLine.arguments.contains("--catalog") {
    let dir=URL(fileURLWithPath:CommandLine.arguments[2])
    for n in [16,32,128,256,512] {
        let stem="icon_\(n)x\(n)"
        try png(n).write(to:dir.appendingPathComponent(stem+".png"))
        if n<512 {try png(n*2).write(to:dir.appendingPathComponent(stem+"@2x.png"))}
    }
}
