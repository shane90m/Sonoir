import Foundation
@main struct Tests {
 static func main() {
    let base:[Float]=[1,4.5,4,1,0,0,0,0,1,0.5]
    let mr5=ListeningSystem.resolve("Edifier MR5",name:"")
    for level:Float in [0.6,1] {
        let plan=MixPlan.make(base,volume:level,rate:48000,speaker:false,compensate:true,match:0,protect:true,endpoint:mr5)
        print("MR5-\(level)",plan.bands.map{String($0)}.joined(separator:" "),plan.gain)
    }
    var meter=TrackLevel()
    meter.add(0,seconds:42)
    meter.add(0.1,seconds:11)
    precondition(meter.reduction==0)
    meter.add(0.1,seconds:29)
    precondition(meter.reduction==4)
    meter.add(0.001,seconds:60)
    precondition(meter.reduction==4)
    for rate:Double in [44100,48000,96000,192000,384000] {
      for v:Float in [0,0.01,0.25,0.5,1] {
        for mask in 0..<16 {
            let m=MixPlan.make(base,volume:v,rate:rate,speaker:mask&1 != 0,compensate:mask&2 != 0,match:mask&4==0 ? 0:3,protect:mask&8 != 0)
            precondition(m.gain>=0 && m.gain<=v && m.gain>=v*0.6309)
            precondition(m.bands.allSatisfy{$0.isFinite && abs($0)<=12})
            if mask==0 { precondition(m.bands==base && m.gain==v) }
            if mask&1 != 0 {precondition(m.bands[0]<=0)}
            if rate==48000 && (v==1 || v==0.5) {
                print("v\(v)-mask\(mask)",m.bands.map{String($0)}.joined(separator:" "),m.gain)
            }
        }
      }
    }
 }
}
