#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
dir=$(mktemp -d "$PWD/build/identity.XXXXXX")
trap 'rm -rf "$dir"' EXIT
cat >"$dir/main.swift" <<'SWIFT'
import Foundation
// In-memory stand-in. Never read or modify the real preference domains.
final class Store {
    static let standard=Store()
    var db=[String:[String:Any]]()
    func persistentDomain(forName name:String)->[String:Any]? {db[name]}
    func setPersistentDomain(_ data:[String:Any],forName name:String){db[name]=data}
}
SWIFT
sed -n '/^enum SonoirPreferencesMigration/,/^}/p' Sonoir/SonoirApp.swift | sed 's/UserDefaults/Store/g' >>"$dir/main.swift"
cat >>"$dir/main.swift" <<'SWIFT'
#if PUBLIC_RELEASE
let source="uk.soundmax.SoundMaxBeta", target="uk.shane90m.sonoir.beta"
#else
let source="com.yourname.SoundMax", target="uk.shane90m.sonoir.personal"
#endif
let prefs=Store()
prefs.db[source]=["sm_keys_test":true,"curve":Data([3]),"volume":80]
prefs.db[target]=["volume":20]
SonoirPreferencesMigration.run(prefs,destination:"wrong")
precondition(prefs.db.count==2 && prefs.db[target]?.count==1)
SonoirPreferencesMigration.run(prefs,destination:target)
precondition(prefs.db[target]?["curve"] as? Data == Data([3]))
precondition(prefs.db[target]?["volume"] as? Int == 20)
precondition(prefs.db[source]?["volume"] as? Int == 80)
precondition(prefs.db[target]?["sm_keys_test"] as? Bool == true)
prefs.db[target]?.removeValue(forKey:"curve")
SonoirPreferencesMigration.run(prefs,destination:target)
precondition(prefs.db[target]?["curve"] == nil)
let fresh=Store()
SonoirPreferencesMigration.run(fresh,destination:target)
precondition(fresh.db[target]?.count==1)
print("PASS",target)
SWIFT
for mode in PUBLIC_RELEASE PERSONAL_BUILD; do
    swift -module-cache-path build/cache -D "$mode" "$dir/main.swift"
done
