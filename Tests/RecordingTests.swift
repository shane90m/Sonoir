import Foundation
@main struct RecordingTests {
    static func main() throws { setbuf(stdout,nil)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let a=SpectrumAnalyzer()
        for rate in [44100,48000,96000,192000,384000] {
            a.setSampleRate(Double(rate)); a.captureRecording(true)
            let start=Date()
            for _ in 0..<Int(ceil(8.0*Double(rate)/8192)) {
                SMFixture(a.render,8192)
                _=a.snapshot()
            }
            let m=a.recordingSnapshot()!
            print(rate,m.lufs,m.peak,m.correlation,Date().timeIntervalSince(start))
            precondition(m.valid && abs(m.correlation+1)<0.001 && abs(m.peak+12.041)<0.1)
            precondition(m.sections.count==1 && m.cuts.allSatisfy{$0==0})
            a.captureRecording(false)
            precondition(a.recordingSnapshot()==nil)
        }
        let store=RecordingStore(folder:root)
        let row=Array(repeating:1.0/64,count:64)
        var flat=RecordingProfile(sections:Array(repeating:row,count:10),lufs:-17,peak:-2,spread:5,correlation:0.7)
        var varied=flat
        let introRow=[1.0]+Array(repeating:0.0,count:63)
        varied.sections[0]=introRow
        varied.sections[1]=introRow
        store.open("intro")
        precondition(!store.hasSavedProfile("intro"))
        store.save("intro",varied)
        store.open("intro")
        precondition(store.hasSavedProfile("intro") && !store.hasSavedProfile("wrong"))
        var live=varied
        live.sections=Array(varied.sections.prefix(1))
        precondition(store.openingMatch("intro",live)==nil)
        live.sections.append(introRow)
        precondition(store.match("intro",live)==nil)
        precondition(store.openingMatch("intro",live) != nil)
        precondition(store.openingMatch("other",live)==nil)
        live.sections.append(introRow)
        precondition(store.openingMatch("intro",live)==nil)
        live.sections=Array(flat.sections.prefix(2))
        precondition(store.openingMatch("intro",live)==nil)
        live=varied
        live.sections=Array(varied.sections.prefix(2))
        store.save("intro",live)
        store.open("intro")
        precondition(store.openingMatch("intro",live)?.plays==1)
        print("PASS: immediate lookup, distinctive intro, divergence, wrong ID, short replay")
        var bump=flat
        for i in bump.sections.indices {bump.sections[i][24]=0.6}
        precondition(flat.cuts.allSatisfy{$0==0} && bump.cuts[3] == -1)
        var changing=bump
        changing.sections.replaceSubrange(0..<4,with:flat.sections.prefix(4))
        precondition(changing.cuts.allSatisfy{$0==0})
        changing=bump; changing.spread=13
        precondition(changing.cuts[3] == -0.5)
        store.open("a");store.save("a",bump)
        precondition(store.match("b",bump)==nil)
        store.open("b");precondition(store.match("b",bump)==nil)
        store.save("b",flat)
        store.open("a");precondition(store.match("a",bump)?.cuts[3] == -1)
        store.save("a",bump);precondition(store.match("a",bump)?.plays==2)
        flat.lufs = -9
        precondition(store.match("a",flat)==nil)
        store.save("a",flat);store.open("a")
        precondition(store.match("a",flat)?.levelCut==4 && store.match("a",bump)?.levelCut==0)
        precondition(store.openingMatch("a",flat)==nil)
        let tone=TonePreference.reference
        precondition(tone.depth==4.6 && tone.body==2.8 && tone.warmth==0.65)
        let light=tone.apply(flat)
        var sub=flat
        precondition(tone.apply(sub,subBassLimit:0.75)[0]==0.75 && light[0]==0)
        precondition(tone.apply(sub,subBassLimit:0.25)[0]==0.25)
        precondition(tone.apply(sub,subBassLimit:0.75).dropFirst().elementsEqual(light.dropFirst()))
        sub.sections=Array(flat.sections.prefix(2))
        precondition(tone.apply(sub,subBassLimit:0.75)[0]==0.375)
        sub.correlation = -0.5
        precondition(tone.apply(sub,subBassLimit:0.75)[0]==0)
        for energy in [0.0,0.35] {
            sub=flat
            for i in sub.sections.indices {
                for j in 2...6 {sub.sections[i][j]=energy/5}
            }
            precondition(tone.apply(sub,subBassLimit:0.75)[0]==0)
        }
        print("PASS: adaptive MR5 sub-bass, confidence, absent, dominant and opposite-phase bass")
        var rich=flat
        for i in rich.sections.indices {rich.sections[i][10]=0.7}
        precondition(light[1]>0 && light[1]<=4.6 && tone.apply(rich)[1]==0 && light[0]==0)
        precondition(tone.apply(bump)[3] == -1)
        let brokenRoot=root.appendingPathComponent("bad")
        try FileManager.default.createDirectory(at:brokenRoot,withIntermediateDirectories:true)
        let file=brokenRoot.appendingPathComponent(String(repeating:"1",count:64)+".json")
        let bytes=Data("broken".utf8)
        try bytes.write(to:file)
        let damaged=RecordingStore(folder:brokenRoot)
        damaged.open("song");damaged.save("song",flat)
        let after=try Data(contentsOf:file)
        precondition(!damaged.writable && after==bytes)
        print("PASS: stereo, independent IDs, variants, replay, transient and section guards, corrupt profiles protected")
    }
}
