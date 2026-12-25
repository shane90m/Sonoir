import Foundation
@main struct Audit {
 static func main() throws {
 let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SoundMax/track-memory-v14.json")
 let entries=try JSONDecoder().decode([String:TrackMemory.Entry].self,from:Data(contentsOf:url))
 let ready=entries.keys.sorted().compactMap{entries[$0]}.filter{$0.fingerprint?.isComplete == true}
 let saved=ready.flatMap{$0.corrections.values}
 print("entries",entries.count,"complete",ready.count,"learned",ready.filter{$0.learned}.count,"saved curves",saved.count,"nonzero",saved.filter{$0.contains{$0 != 0}}.count)
 let sample=ready.compactMap{$0.fingerprint?.levels}.filter{$0.count==10}
 guard sample.count<=100 else {print("Use a smaller cohort for leave-one-out testing");return}
 for shift in 0..<min(10,sample.count) {
 var changed=0, improved=0, worse=0
 for (i,track) in sample.enumerated(){
 var ref=AdaptiveReferences()
 for k in sample.indices {let j=(k+shift)%sample.count; if i==j {continue}; _=ref.correction(for:sample[j],key:"all",learn:true) }
 let delta=ref.correction(for:track,key:"unknown",learn:false).correction
 guard delta.contains(where:{$0 != 0}),let target=ref.entries["all"]?.levels else {continue}
 changed+=1
 func distance(_ v:[Float])->Float {zip(AdaptiveReferences.relative(v),target).reduce(Float.zero){$0+abs($1.0-$1.1)}}
 let d=distance(zip(track,delta).map(+))-distance(track)
 if d < -0.001 {improved+=1} else if d > 0.001 {worse+=1}
 }
 print("order",shift,"held out global proxy changed",changed,"closer",improved,"further",worse)
 }
 }
}
