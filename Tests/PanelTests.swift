import Foundation
import CoreGraphics
@main struct PanelTests {
 static func main(){
 var n=0
 for area in [CGRect(x:0,y:68,width:1440,height:800),CGRect(x:-1920,y:-300,width:1920,height:1040),CGRect(x:1920,y:600,width:1024,height:550),CGRect(x:0,y:1000,width:390,height:450)] {
 for x:CGFloat in [area.minX,area.midX,area.maxX-5] {
 for h:CGFloat in [585,620,750] {
 let frame=PanelPlacement.frame(anchor:CGRect(x:x,y:area.maxY,width:26,height:24),visible:area,size:CGSize(width:434,height:h))
 precondition(area.insetBy(dx:8,dy:8).contains(frame))
 precondition(frame.height==min(h,area.height-16) && frame.width==min(434,area.width-16))
 n+=1
 }}}
 print("PASS",n,"screen placement cases")
 }
}
