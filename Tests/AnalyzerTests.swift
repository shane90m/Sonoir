import Foundation
@main struct AnalyzerTests {
    static func main() {
        let a = SpectrumAnalyzer()
        testPunch(a)
        controls()
        print("PASS: MR5 contrast, limiter stress, isolation, silence and recovery")
        for rate in [44100,48000,96000,192000] {
            a.setSampleRate(Double(rate))
            a.reset()
            for _ in 0..<Int(ceil(75.0 * Double(rate)/8192)) {
                SMFixture(a.render,8192)
                _ = a.snapshot()
            }
            let measured = a.snapshot()
            precondition((450...451).contains(measured.frames))
            precondition(measured.levels.allSatisfy { $0.isFinite && $0 > -199 })
        }
        print("PASS: stereo FFT retains opposite-phase energy, 75 s completion at four rates")
    }
}

private func testPunch(_ analyzer:SpectrumAnalyzer) {
    let mr5=ListeningSystem.resolve("Edifier MR5",name:"External Headphones")
    for kick:Int32 in [64,112,96,128] {
        var improvement=0.0
        for phase:Int32 in 0..<4 {
            analyzer.reset()
            precondition(!analyzer.recentEnergy().punch)
            var guardEQ=BassGuard()
            for i in 1...16 {
                SMFeedKick(analyzer.render,kick,phase)
                _=analyzer.snapshot()
                if i%4==0 {
                    let recent=analyzer.recentEnergy()
                    guardEQ.update(recent.bands,stressed:0,active:recent.seconds>=3)
                    guardEQ.updatePunch(recent.seconds>=3 && recent.punch)
                }
            }
            func plan(_ trim:Float)->MixPlan {
                MixPlan.make([0,4.505,1.02,0,0,0,0,0,0,0],volume:1,rate:48000,speaker:false,
                    compensate:false,match:4,protect:true,endpoint:mr5,bassTrim:guardEQ.trim,punchTrim:trim)
            }
            let old=plan(0), new=plan(guardEQ.punchTrim)
            precondition(abs(old.bands[1]-new.bands[1]-new.transientReduction)<0.00001)
            precondition(old.gain==new.gain && old.reserve==new.reserve)
            let before=SMContrast(old.bands[1],old.gain)
            let after=SMContrast(new.bands[1],new.gain)
            precondition(after>=before && new.bands[1]>=old.bands[1]*0.5999)
            improvement+=after-before
            SMCheckStress(old.bands[1],new.bands[1])
            print("kick",kick,phase,"guard",guardEQ.trim[1],"applied",old.bands[1]-new.bands[1],"change",after-before)
        }
        precondition(improvement/4 > (kick==64 ? 0.05 : 0.3))
        print("mean contrast improvement",kick,improvement/4)
    }
}

private func controls() {
    for rate in [44100,48000,96000,192000,384000] {
        let silence=[Float](repeating:0,count:rate/2)
        for (bed,kick) in [(64,0),(0,112),(0,64),(0,0),(64,112),(64,3000),(180,112)] {
            var probe=BassContrast(rate:Double(rate))
            var wave=silence
            for i in wave.indices {
                let t=Double(i)/Double(rate)
                let sustain=0.25*sin(2*Double.pi*Double(bed)*t)
                let hit=sin(2*Double.pi*Double(kick)*t)*exp(-t/0.048)*(1-exp(-t/0.001))
                wave[i]=Float(sustain+0.7*hit)
            }
            for i in 1...6 {
                probe.feed(wave,silence)
                precondition(probe.detected == (bed==64 && kick==112 && i>=3))
            }
            for _ in 0..<5 {probe.feed(silence,silence)}
            precondition(!probe.detected)
        }
    }
}
