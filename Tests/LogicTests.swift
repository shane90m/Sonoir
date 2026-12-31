import Foundation
import CoreAudio
@main struct LogicTests {
    static func main() throws {
        let bluetooth = DeviceInfo.Route(uid: "speaker", transport: kAudioDeviceTransportTypeBluetooth)
        let jack = DeviceInfo.Route(uid: "BuiltInHeadphoneOutputDevice", transport: kAudioDeviceTransportTypeBuiltIn)
        let internalSpeaker = DeviceInfo.Route(uid: "BuiltInSpeakerDevice", transport: kAudioDeviceTransportTypeBuiltIn)
        precondition(bluetooth.follows(jack) && jack.follows(bluetooth))
        precondition(!internalSpeaker.follows(bluetooth) && !bluetooth.follows(bluetooth))
        precondition(!DeviceInfo.Route(uid: "tap", transport: kAudioDeviceTransportTypeVirtual).follows(jack))
        print("PASS: Bluetooth and headphone jack switching, excluding speakers and virtual devices")
        let song = MusicTrack(["Name":"Title","Artist":"Test","Album":"Album"])!
        let replay = MusicTrack(["Name":"title","Artist":"test","Album":"Album"])!
        let remix = MusicTrack(["Name":"Title - remix","Artist":"Test","Album":"Album"])!
        precondition(song.id == replay.id && song.id != remix.id && song.id.hasPrefix("applemusic:"))
        precondition(MusicTrack(["Name":"Title"]) == nil)
        precondition(MusicReader.property("pTrk").descriptorType == MusicReader.code("obj "))
        // The same monitor can present different controls through a dock.
        precondition(!OutputVolume.useSystem(available:false, softwareOverride:false, savedLevel:1, keys:false))
        precondition(OutputVolume.useSystem(available:true, softwareOverride:nil, savedLevel:1, keys:false))
        precondition(!OutputVolume.useSystem(available:true, softwareOverride:true, savedLevel:1, keys:false))
        precondition(!OutputVolume.useSystem(available:true, softwareOverride:nil, savedLevel:1, keys:true))
        for saved:Float in [0, 0.35] {
            precondition(!OutputVolume.useSystem(available:true, softwareOverride:nil, savedLevel:saved, keys:false))
            precondition(OutputVolume.useSystem(available:true, softwareOverride:false, savedLevel:saved, keys:true))
        }
        let boost = [Float](repeating:4,count:10)
        let hardware = MixPlan.make(boost,volume:1,listeningLevel:0.25,rate:48000,speaker:false,compensate:true,match:0,protect:true)
        let software = MixPlan.make(boost,volume:0.25,rate:48000,speaker:false,compensate:true,match:0,protect:true)
        precondition(hardware.bands == software.bands && hardware.bands != boost)
        precondition(hardware.reserve > software.reserve && software.gain == 0.25)
        precondition(abs(hardware.gain - pow(10,-hardware.reserve/20)) < 0.0001)
        print("PASS: hybrid volume, fixed outputs, overrides, upgrade levels, contour and digital reserve")
        var h = Headroom()
        let bands:[Float] = [2,5,4,1,0,0,0,0,1,1]
        precondition(abs(Headroom.peak(bands,rate:48000)-6.22)<0.1)
        for i:UInt64 in 1...2 { h.update(frames:i*100,stressed:i*40,gains:bands,rate:48000,volume:1) }
        precondition(h.trim == 0.5 && h.apply(bands)[1] == 4.5)
        for i:UInt64 in 3...10 { h.update(frames:i*100,stressed:80,gains:bands,rate:48000,volume:1) }
        precondition(h.trim == 0)
        print("PASS: Music identifiers, Apple event descriptor, combined response and boost recovery")
        precondition(VolumeCommand.decode(0x0a00) == .up)
        precondition(VolumeCommand.decode(0x10a00) == .down)
        precondition(VolumeCommand.decode(0x70a00) == .mute)
        precondition(VolumeCommand.decode(0x100a00) == nil)
        precondition(!VolumeCommand.pressed(0x70a01) && !VolumeCommand.pressed(0x10b00))
        precondition(VolumeCommand.pressed(0x10a01))
        precondition(VolumeCommand.down.next(0.03,fine:false) == 0)
        precondition(VolumeCommand.up.next(0.99,fine:false) == 1)
        precondition(VolumeCommand.down.next(0.5,fine:true) == 0.49)
        print("PASS: volume commands, repeat, release, boundaries and precise steps")
        let ok = LocalPlayback.permitsTrack
        precondition(!ok(nil,"phone",true,false))
        precondition(!ok("mac","phone",true,false))
        precondition(!ok("mac","mac",false,false))
        precondition(!ok("mac",nil,true,true))
        precondition(ok("mac","mac",true,false))
        precondition(ok("mac",nil,true,false))
        let model = EQModel()
        let manual = model.baseline
        model.applyAutomatic(Array(repeating:3,count:10))
        precondition(model.baseline == manual && model.bands[0] == 3)
        model.applyAutomatic([1,2])
        precondition(model.bands.count == 10)
        model.pauseSaving = true
        model.bands = Array(repeating:4,count:10)
        precondition(model.baseline == manual)
        model.onDeviceChanged(deviceUID:"test-unknown",deviceName:"Fixture")
        precondition(model.bands == manual)
        var refs = AdaptiveReferences()
        for _ in 0..<5 { _ = refs.correction(for:manual,key:"house",learn:true) }
        precondition(refs.hasReference(for:"house") && refs.totalTracks == 5)
        precondition(refs.correction(for:manual,key:"house",learn:false).correction == AdaptiveReferences.zeros)
        print("PASS: baseline isolation, invalid bands, device fallback, reference threshold")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = TrackMemory(folderOverride:dir)
        store.setTags(["house"], trackID:"old", source:"lb")
        let fp = TrackMemory.Fingerprint(levels:Array(repeating:1,count:10),frames:480)
        store.setFingerprint(fp,trackID:"old")
        store.markLearned(trackID:"old")
        store.flush()
        let loaded = TrackMemory(folderOverride:dir)
        precondition(loaded.isLearned(trackID:"old"))
        precondition(loaded.fingerprint(trackID:"old")?.frames == 480)
        precondition(loaded.tags(trackID:"old",source:"lb")==["house"])
        let url = dir.appendingPathComponent("track-memory-v14.json")
        let bad = Data("malformed".utf8)
        try bad.write(to:url)
        let restored = TrackMemory(folderOverride:dir)
        restored.markLearned(trackID:"new")
        restored.flush()
        let original = try Data(contentsOf:url)
        precondition(original==bad)
        print("PASS: local/remote source rules, memory flush, fingerprint reload, unreadable store protected")
    }
}
