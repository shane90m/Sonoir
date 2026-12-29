import Foundation

@main struct EquipmentTests {
    static func main(){
        for choices in [["less","less","Tie"],["less","full","Tie"],["Tie","Tie","Tie"]] {
            var trial=BassTrial(key:"jack")
            for (i,choice) in choices.enumerated() {
                let song=String(i)
                trial.heardVersion("A")
                precondition(!trial.vote("A",track:song))
                trial.heardVersion("B")
                if i>0 {precondition(!trial.vote("B",track:"0"))}
                let less=trial.mode("A")=="No 64 boost" ? "A":"B"
                let vote=choice=="Tie" ? "Tie" : choice=="less" ? less : less=="A" ? "B":"A"
                precondition(trial.vote(vote,track:song))
                precondition(trial.heard.isEmpty)
            }
            precondition(trial.complete && trial.reduce==(choices[1]=="less"))
        }
        print("PASS: three-track A/B order, duplicate and incomplete pairs, ties and majority")
        let suite="Sonoir.Tests."+UUID().uuidString
        let d=UserDefaults(suiteName:suite)!
        defer {d.removePersistentDomain(forName:suite)}
        d.set("Headphones",forKey:"sm164_equipment_h")
        d.set(true,forKey:"sm15_mr4_lg")
        precondition(ListeningSystem.selection("lg",legacyMR4:true,defaults:d)=="Edifier MR4")
        d.set("Bose Companion 3",forKey:"sonoir167_device_jack")
        let bose=ListeningSystem.selection("jack",legacyMR4:false,defaults:d)
        for name in ["External Headphones","USB Audio Interface"] {
            let system=ListeningSystem.resolve(bose,name:name)
            precondition(system.label=="Bose Companion 3" && system.family == .compact)
            precondition(system.caps == [0,1.75,2.25])
        }
        precondition(ListeningSystem.selection("lg",legacyMR4:true,defaults:d)=="Edifier MR4")
        d.set("Edifier MR5",forKey:"sonoir167_device_jack")
        let jack=ListeningSystem.selection("jack",legacyMR4:false,defaults:d)
        precondition(ListeningSystem.resolve(jack,name:"External Headphones").family == .mr5)
        precondition(ListeningSystem.selection("lg",legacyMR4:true,defaults:d)=="Edifier MR4")
        d.set("Edifier MR5",forKey:"sonoir167_device_lg")
        precondition(ListeningSystem.selection("lg",legacyMR4:true,defaults:d)=="Edifier MR5")
        precondition(d.bool(forKey:"sm15_mr4_lg"))
        precondition(ListeningSystem.selection("h",legacyMR4:false,defaults:d)=="Headphones")
        precondition(ListeningSystem.selection("new",legacyMR4:false,defaults:d)=="Automatic")
        precondition(ListeningSystem.resolve("Automatic",name:"Alex’s AirPods Pro").family == .adaptive)
        precondition(ListeningSystem.resolve("Automatic",name:"USB Audio Interface").family == .unknown)
        precondition(ListeningSystem.resolve("Automatic",name:"External Headphones").family == .headphones)
        precondition(ListeningSystem.resolve("Automatic",name:"MacBook Pro Speakers").family == .internalSpeaker)
        precondition(ListeningSystem.resolve("Edifier MR5",name:"LG ULTRAFINE").family == .mr5)
        precondition(Set(ListeningSystem.choices).count==ListeningSystem.choices.count)
        var guardEQ=BassGuard()
        let powers:[Double]=[0.05,0.68,0.03,0.03,0.05,0.04,0.04,0.04,0.03,0.01]
        for _ in 0..<6 {guardEQ.update(powers,stressed:0.11,active:true)}
        precondition(guardEQ.trim[1]>2 && guardEQ.trim[0]==0 && guardEQ.trim[2]==0)
        let mr5=ListeningSystem.resolve("Edifier MR5",name:"")
        precondition(mr5.caps == [0.75,4,3])
        precondition(ListeningSystem.library.allSatisfy{$0.family == .mr5 || $0.caps[0]==0})
        // Hardware attenuation happens after rendering. Software attenuation is in the plan.
        let base:[Float]=[0,4,1,0,0,0,0,0,0,0]
        func route(_ volume:Float,_ scalar:Float?)->MixPlan {
            MixPlan.make(base,volume:volume,listeningLevel:scalar,rate:48000,speaker:false,compensate:true,match:0,protect:true,endpoint:mr5)
        }
        let hardware=route(1,0.5), software=route(0.5,nil)
        precondition(hardware.bands==software.bands && hardware.reserve>0 && software.reserve==0)
        precondition(hardware.gain<1 && software.gain==0.5)
        var punch=BassGuard()
        for _ in 0..<4 {punch.updatePunch(true)}
        precondition(punch.punchTrim==1.5)
        for _ in 0..<6 {punch.updatePunch(false)}
        precondition(punch.punchTrim==0)
        for device in ListeningSystem.library {
            for depth:Float in [-2,0,1,4] {
                func trial(_ trim:Float)->MixPlan {
                    MixPlan.make([0.5,depth,2,0,0,0,0,0,0,0],volume:1,rate:48000,speaker:device.family == .mr4,
                        compensate:false,match:0,protect:true,endpoint:device,bassTrim:[0,0.25,0],punchTrim:trim)
                }
                let old=trial(0), new=trial(1.5)
                var expected=old.bands
                if device.family == .mr5 && depth>0 {expected[1]-=min(1.5,expected[1]*0.4)}
                precondition(new.bands==expected && new.gain==old.gain && new.reserve==old.reserve)
            }
        }
        var subGuard=BassGuard()
        subGuard.update([0.9,0.1,0,0,0,0,0,0,0,0],stressed:0,active:true)
        let guarded=MixPlan.make([0.75,5,5,0,0,0,0,0,0,0],volume:1,rate:48000,speaker:false,compensate:false,match:0,protect:true,endpoint:mr5,bassTrim:subGuard.trim)
        precondition(guarded.bands.prefix(3).elementsEqual([0.25,4,3]))
        func compare(_ boost:Float,_ trim:Float)->MixPlan {
            MixPlan.make([0,boost,2,0,0,0,0,0,0,0],volume:1,rate:48000,speaker:false,compensate:false,match:0,protect:true,endpoint:mr5,bassTrim:[0,trim,0])
        }
        precondition(compare(3.5,0).bands[1]<compare(4,0).bands[1])
        precondition(compare(4,0).gain==compare(4,2).gain)
        precondition(compare(-2,2).bands[1] == -2)
        var count=0
        for system in ListeningSystem.library {
            for rate:Double in [44100,48000,96000,192000,384000] {
                for volume:Float in [0,0.001,0.25,0.65,1] {
                    for mask in 0..<16 {
                        let base:[Float]=[3,4.5,2.5,0,0,0,0,0,0,0]
                        let m=MixPlan.make(base,volume:volume,rate:rate,speaker:system.family == .mr4,compensate:mask&1>0,match:mask&2>0 ? 3:0,protect:mask&4>0,endpoint:system,bassTrim:mask&8>0 ? guardEQ.trim:[0,0,0])
                        precondition(m.gain.isFinite && m.gain>=0 && m.gain<=volume)
                        precondition(m.bands[0]<=system.caps[0] && m.bands[1]<=system.caps[1] && m.bands[2]<=system.caps[2])
                        if system.family == .mr5 {precondition(m.bands[4]==0 && m.bands[7]==0)}
                        if system.family == .mr4 {precondition(m.bands[4] == -0.5)}
                        count+=1
                    }
                }
            }
        }
        for _ in 0..<12 {guardEQ.update(powers,stressed:0,active:false)}
        precondition(guardEQ.trim.allSatisfy{$0==0})
        let flat=[Float](repeating:0,count:10)
        var power=[Double](repeating:0,count:64)
        precondition(ListeningComparison(bands:flat,power:power,rate:48000)==nil)
        power[10]=1
        for depth:Float in [-2,0,3.73] {
            let plan=MixPlan(bands:[0.5,depth,1.02,-1,0,0,0,0,0,0],gain:0.631)
            let test=ListeningComparison(bands:plan.bands,power:power,rate:48000)!
            let reduced=test.render(plan,mode:"No 64 boost",ceiling:1)
            var expected=plan.bands
            expected[1]=min(0,depth)
            precondition(reduced.bands==expected && reduced.gain<=plan.gain)
            let full=test.render(plan,mode:"Processed",ceiling:1)
            precondition(full.bands==plan.bands && full.gain<=reduced.gain)
            if depth>0 {precondition(abs(20*log10(reduced.gain/full.gain)-depth)<0.1)}
            else {precondition(full.gain==reduced.gain)}
            precondition(test.render(plan,mode:"Flat",ceiling:1).bands==flat)
            for mode in ["Processed","No 64 boost","Flat"] {
                precondition(test.render(plan,mode:mode,ceiling:0).gain==0)
            }
        }
        power[10]=0
        power[36]=1
        for boost:Float in [-6,0,6] {
            var bands=flat
            bands[5]=boost
            let scale=ListeningComparison(bands:bands,power:power,rate:48000)!
            precondition(scale.flat<=1 && scale.processed<=1)
            precondition(abs(20*log10(scale.flat/scale.processed)-boost)<0.3)
        }
        print("PASS \(count) mix plans, \(ListeningSystem.library.count) equipment choices, legacy selection, output isolation, bass recovery and A/B")
    }
}
