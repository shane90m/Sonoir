import Foundation
@main struct Migration {
 static func main() throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:folder)}
    let fm=FileManager.default
    let files=try fm.contentsOfDirectory(at:ProfileDB.root,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json"}
    for f in files {try fm.copyItem(at:f,to:folder.appendingPathComponent(f.lastPathComponent))}
    let db=ProfileDB(folder);print(db.summary);guard db.ready else {throw StorageError.invalid}
    var tones=[Float]();var diff:Float=0,changed=0
    for f in files {
        let bytes=try Data(contentsOf:folder.appendingPathComponent(f.lastPathComponent))
        let rows=try JSONDecoder().decode([RecordingProfile].self,from:bytes)
        let check=try db.read(f.deletingPathExtension().lastPathComponent)!
        for (a,b) in zip(rows,check) {
            tones.append(TonePreference().apply(b)[1])
            if a.cuts != b.cuts {changed+=1}
            for (x,y) in zip(TonePreference().apply(a),TonePreference().apply(b)){diff=max(diff,abs(x-y))}
        }
    }
    print("64Hz sorted",tones.sorted()); db.backup(); print("changed cuts",changed,"max tone delta",diff,db.message)
    precondition(ProfileDB(folder).summary==db.summary)
 }
}
